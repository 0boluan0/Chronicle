//
//  ActivityTracker.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import AppKit
import Combine
import CryptoKit
import Foundation
import MediaPlayer

enum ActivityTrackerPauseError: Error, LocalizedError, Equatable {
    case boundaryCheckpointFailed(String)
    case boundaryPersistenceFailed(String)
    case sessionTransitionFailed(String)
    case captureControlRecoveryFailed(String)
    case resumePersistenceFailed(String)
    case boundaryNotDurable
    case trackerStopped

    var errorDescription: String? {
        switch self {
        case .boundaryCheckpointFailed:
            return "Tracking pause failed: the durable boundary checkpoint could not be saved."
        case .boundaryPersistenceFailed:
            return "Tracking pause failed: the durable boundary could not be saved."
        case .sessionTransitionFailed:
            return "Tracking pause failed: the live session could not be closed."
        case .captureControlRecoveryFailed:
            return "Tracking remains paused: durable capture state could not be loaded."
        case .resumePersistenceFailed:
            return "Tracking resume failed: the durable resume marker could not be saved."
        case .boundaryNotDurable:
            return "Tracking remains paused until its durable boundary is saved."
        case .trackerStopped:
            return "The activity tracker is stopped."
        }
    }
}

protocol PauseBoundaryCheckpointStoring: AnyObject {
    func loadBoundaryTimestamp() -> Result<Int64?, Error>
    func saveBoundaryTimestamp(_ timestamp: Int64) -> Result<Void, Error>
    func clearBoundaryTimestamp() -> Result<Void, Error>
}

private enum PauseBoundaryCheckpointStoreError: Error, LocalizedError {
    case invalidValue
    case synchronizationFailed

    var errorDescription: String? {
        switch self {
        case .invalidValue:
            return "The saved pause-boundary checkpoint is invalid."
        case .synchronizationFailed:
            return "The pause-boundary checkpoint could not be synchronized to local storage."
        }
    }
}

final class UserDefaultsPauseBoundaryCheckpointStore: PauseBoundaryCheckpointStoring {
    static let storageKey = "tracking.pendingPauseBoundaryTimestamp"
    private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    func loadBoundaryTimestamp() -> Result<Int64?, Error> {
        guard let value = defaults.object(forKey: Self.storageKey) else {
            return .success(nil)
        }
        guard let number = value as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite,
              number.doubleValue.rounded(.towardZero) == number.doubleValue,
              number.int64Value > 0 else {
            return .failure(PauseBoundaryCheckpointStoreError.invalidValue)
        }
        return .success(number.int64Value)
    }

    func saveBoundaryTimestamp(_ timestamp: Int64) -> Result<Void, Error> {
        guard timestamp > 0 else {
            return .failure(PauseBoundaryCheckpointStoreError.invalidValue)
        }
        defaults.set(NSNumber(value: timestamp), forKey: Self.storageKey)
        guard defaults.synchronize() else {
            return .failure(PauseBoundaryCheckpointStoreError.synchronizationFailed)
        }
        return .success(())
    }

    func clearBoundaryTimestamp() -> Result<Void, Error> {
        defaults.removeObject(forKey: Self.storageKey)
        guard defaults.synchronize() else {
            return .failure(PauseBoundaryCheckpointStoreError.synchronizationFailed)
        }
        return .success(())
    }
}

/// The privacy-filtered foreground observation accepted by Chronicle's capture pipeline.
/// System callbacks and deterministic release fixtures both enter through this value so the
/// observation-to-RawEvent mapping, pause gate, durable writer, and normalizer cannot diverge.
nonisolated struct ForegroundApplicationObservation: Equatable, Sendable {
    let timestamp: Int64
    let bundleIdentifier: String?
    let appName: String
    let windowTitle: String?
}

final class ActivityTracker {
    static let shared = ActivityTracker(
        normalizer: .shared,
        pauseBoundaryCheckpointStore: UserDefaultsPauseBoundaryCheckpointStore(
            defaults: AppRuntime.configuredDefaults()
        ),
        startsRuntimeProducers: AppRuntime.permitsSystemActivityObservation,
        configuresProductionRuntime: !AppRuntime.disablesRuntimeServices
    )
    static let didRecordSessionNotification = Notification.Name("ChronicleActivityTrackerDidRecordSession")

    private let queue = DispatchQueue(label: "com.chronicle.activity-tracker")
    private let eventQueue = DispatchQueue(label: "com.chronicle.raw-events")
    private let lifecycleLock = NSLock()
    private let rawEventAcceptanceLock = NSLock()
    private let appState = AppState.shared
    private let normalizer: SessionNormalizer
    private let rawEventInserter: (
        _ event: RawEvent,
        _ completion: @escaping (Result<Int64, Error>) -> Void
    ) -> Void
    private let captureControlLoader: (
        _ completion: @escaping (Result<RawEvent?, Error>) -> Void
    ) -> Void
    private let resumeProducerScheduler: (_ work: @escaping () -> Void) -> Void
    private let resumeProducerRestartObserver: () -> Void
    private let pauseBoundaryCheckpointStore: PauseBoundaryCheckpointStoring
    private let startsRuntimeProducers: Bool
    private let configuresProductionRuntime: Bool
    private let windowTitleProvider: WindowTitleProviding = AXWindowTitleProvider()
    private var acceptsRawEvents: Bool
    // Guarded by rawEventAcceptanceLock. Never start a database write just
    // because an unused tracker is being torn down (e.g. during recovery).
    private var observationNeedsEnd = false
    private var pauseBarrierReady = true
    private var pendingPauseBoundaryTimestamp: Date?
    private var pauseBoundaryCheckpointLoadError: Error?
    private var isStopped = false
    private var rawEventLifecycleGeneration: UInt64 = 0
    private var lifecycleGeneration: UInt64 = 0
    private var lifecycleActive = false
    private var startupRecoveryInProgress = false
    /// A user may explicitly request resume after startup recovery failed. Keep the UI paused
    /// while the capture-control query and durable pause boundary are retried, then publish the
    /// resumed state only after the resume marker has been saved.
    private var resumeRequestedAfterStartupRecovery = false
    /// Accessed only on the main queue. It lets recovery clear only the pause
    /// failure it published, without erasing a newer archive error.
    private var publishedPauseFailureMessage: String?

    private var observer: NSObjectProtocol?
    private var availabilityObservers: [(NotificationCenter, NSObjectProtocol)] = []
    // Multiple signals can overlap. A wake event alone must not resume a still locked Mac.
    enum Interruption: Hashable { case systemSleep, displaySleep, inactiveSession, screenLocked }
    private var interruptions = Set<Interruption>()

    private var canObserveDesktop: Bool {
        rawEventAcceptanceLock.lock()
        defer { rawEventAcceptanceLock.unlock() }
        return acceptsRawEvents && interruptions.isEmpty && !isStopped
    }

    private var windowContextTimer: Timer?
    private var lastObservedBundleId: String?
    private var lastObservedWindowTitle: String?
    private var lastSessionCheckpointAt: Date?
    private var idleDetector: IdleDetector?
    private var idleEnabledCancellable: AnyCancellable?
    private var trackingPausedCancellable: AnyCancellable?
    private var idleSettingsCancellables: Set<AnyCancellable> = []
    private var trackingSettingsCancellables: Set<AnyCancellable> = []
    private var idleSettingsWorkItem: DispatchWorkItem?
    private var idleConfig = IdleConfig(thresholdSeconds: 300, pollIntervalSeconds: 3, hysteresisCount: 2)
    private var idleSuppressedBundleIds: Set<String> = []
    private var suppressIdleWhileMediaPlaying = true
    private var idleResumeGraceSeconds = 3
    private var lastIdleExitAt: Date?
    private var lastMediaInfoLogAt: Date?

    private init(
        normalizer: SessionNormalizer,
        rawEventInserter: @escaping (
            _ event: RawEvent,
            _ completion: @escaping (Result<Int64, Error>) -> Void
        ) -> Void = { event, completion in
            DatabaseService.shared.insertRawEvent(event, completion: completion)
        },
        captureControlLoader: @escaping (
            _ completion: @escaping (Result<RawEvent?, Error>) -> Void
        ) -> Void = { completion in
            DatabaseService.shared.fetchLatestCaptureControlEvent(completion: completion)
        },
        resumeProducerScheduler: @escaping (_ work: @escaping () -> Void) -> Void = { work in
            DispatchQueue.main.async(execute: work)
        },
        resumeProducerRestartObserver: @escaping () -> Void = {},
        pauseBoundaryCheckpointStore: PauseBoundaryCheckpointStoring,
        initiallyPaused: Bool = AppState.shared.trackingPaused,
        startsRuntimeProducers: Bool = true,
        configuresProductionRuntime: Bool? = nil
    ) {
        self.normalizer = normalizer
        self.rawEventInserter = rawEventInserter
        self.captureControlLoader = captureControlLoader
        self.resumeProducerScheduler = resumeProducerScheduler
        self.resumeProducerRestartObserver = resumeProducerRestartObserver
        self.pauseBoundaryCheckpointStore = pauseBoundaryCheckpointStore
        self.startsRuntimeProducers = startsRuntimeProducers
        self.configuresProductionRuntime = configuresProductionRuntime
            ?? startsRuntimeProducers
        switch pauseBoundaryCheckpointStore.loadBoundaryTimestamp() {
        case .success(let timestamp):
            pendingPauseBoundaryTimestamp = timestamp.map {
                Date(timeIntervalSince1970: TimeInterval($0))
            }
            acceptsRawEvents = !initiallyPaused && timestamp == nil
            pauseBarrierReady = timestamp == nil
        case .failure(let error):
            pauseBoundaryCheckpointLoadError = error
            acceptsRawEvents = false
            pauseBarrierReady = false
        }
    }

    #if DEBUG
    static func makeTestInstance(
        normalizer: SessionNormalizer,
        rawEventInserter: @escaping (
            _ event: RawEvent,
            _ completion: @escaping (Result<Int64, Error>) -> Void
        ) -> Void = { event, completion in
            DatabaseService.shared.insertRawEvent(event, completion: completion)
        },
        captureControlLoader: @escaping (
            _ completion: @escaping (Result<RawEvent?, Error>) -> Void
        ) -> Void = { completion in
            DatabaseService.shared.fetchLatestCaptureControlEvent(completion: completion)
        },
        resumeProducerScheduler: @escaping (_ work: @escaping () -> Void) -> Void = { work in
            DispatchQueue.main.async(execute: work)
        },
        resumeProducerRestartObserver: @escaping () -> Void = {},
        pauseBoundaryCheckpointStore: PauseBoundaryCheckpointStoring,
        initiallyPaused: Bool = false,
        startsRuntimeProducers: Bool = true,
        configuresProductionRuntime: Bool? = nil
    ) -> ActivityTracker {
        ActivityTracker(
            normalizer: normalizer,
            rawEventInserter: rawEventInserter,
            captureControlLoader: captureControlLoader,
            resumeProducerScheduler: resumeProducerScheduler,
            resumeProducerRestartObserver: resumeProducerRestartObserver,
            pauseBoundaryCheckpointStore: pauseBoundaryCheckpointStore,
            initiallyPaused: initiallyPaused,
            startsRuntimeProducers: startsRuntimeProducers,
            configuresProductionRuntime: configuresProductionRuntime
        )
    }

    @discardableResult
    func enqueueRawEventForTesting(_ event: RawEvent, immediate: Bool) -> Bool {
        enqueueRawEvent(event) { [self] in
            normalizer.onRawEvent(event, immediate: immediate)
        }
    }

    /// Admits deterministic, privacy-filtered observations through the production foreground
    /// ingest as one all-or-nothing batch. The acceptance lock prevents a startup retry from
    /// enqueueing only a prefix and then duplicating it on the next attempt.
    @discardableResult
    func ingestForegroundObservationsForTesting(
        _ observations: [ForegroundApplicationObservation],
        immediate: Bool
    ) -> Bool {
        ingestForegroundObservations(observations, immediate: immediate)
    }

    func pauseTrackingForTesting(
        at timestamp: Date,
        completion: @escaping (Result<Void, ActivityTrackerPauseError>) -> Void
    ) {
        applyTrackingPausedState(true, timestamp: timestamp, completion: completion)
    }

    func resumeTrackingForTesting(
        at timestamp: Date,
        completion: @escaping (Result<Void, ActivityTrackerPauseError>) -> Void
    ) {
        applyTrackingPausedState(false, timestamp: timestamp, completion: completion)
    }

    @discardableResult
    func resumeRawEventAcceptanceForTesting() -> Bool {
        rawEventAcceptanceLock.lock()
        guard !isStopped, pauseBarrierReady else {
            rawEventAcceptanceLock.unlock()
            return false
        }
        acceptsRawEvents = true
        rawEventAcceptanceLock.unlock()
        return true
    }
    #endif

    var isRunning: Bool {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        return lifecycleActive || startupRecoveryInProgress
    }

    /// Applies a user-requested pause state without allowing a failed startup recovery to become
    /// a false green "recording" state. A resume request retries startup recovery in-process when
    /// the tracker never became active; `trackingPaused` remains true until the durable resume
    /// marker is written successfully.
    func requestTrackingPausedState(_ paused: Bool) {
        if paused {
            lifecycleLock.lock()
            resumeRequestedAfterStartupRecovery = false
            lifecycleLock.unlock()
            publishTrackingPausedState(true)
            return
        }

        lifecycleLock.lock()
        if lifecycleActive {
            lifecycleLock.unlock()
            publishTrackingPausedState(false)
            return
        }

        rawEventAcceptanceLock.lock()
        let canRetryStartup = !isStopped
        rawEventAcceptanceLock.unlock()
        if canRetryStartup {
            resumeRequestedAfterStartupRecovery = true
        }
        let shouldRetryStartup = canRetryStartup && !startupRecoveryInProgress
        lifecycleLock.unlock()

        if shouldRetryStartup {
            start()
        }
    }

    func start() {
        lifecycleLock.lock()
        guard !lifecycleActive, !startupRecoveryInProgress else {
            lifecycleLock.unlock()
            return
        }
        startupRecoveryInProgress = true
        lifecycleGeneration &+= 1
        let generation = lifecycleGeneration
        lifecycleLock.unlock()

        rawEventAcceptanceLock.lock()
        isStopped = false
        rawEventLifecycleGeneration = generation
        acceptsRawEvents = false
        rawEventAcceptanceLock.unlock()
        normalizer.startTracking()
        captureControlLoader { [weak self] result in
            DispatchQueue.main.async {
                self?.completeStartupRecovery(result, generation: generation)
            }
        }
    }

    private func completeStartupRecovery(
        _ controlResult: Result<RawEvent?, Error>,
        generation: UInt64
    ) {
        lifecycleLock.lock()
        guard startupRecoveryInProgress, lifecycleGeneration == generation else {
            lifecycleLock.unlock()
            return
        }
        rawEventAcceptanceLock.lock()
        guard !isStopped else {
            rawEventAcceptanceLock.unlock()
            startupRecoveryInProgress = false
            lifecycleLock.unlock()
            return
        }

        let requiresPauseRecovery = pendingPauseBoundaryTimestamp != nil
            || pauseBoundaryCheckpointLoadError != nil
        let recoveredPaused: Bool
        let needsDurablePauseEstablishment: Bool
        switch controlResult {
        case .failure(let error):
            acceptsRawEvents = false
            pauseBarrierReady = false
            pauseBoundaryCheckpointLoadError = error
            rawEventAcceptanceLock.unlock()
            startupRecoveryInProgress = false
            resumeRequestedAfterStartupRecovery = false
            lifecycleLock.unlock()
            appState.trackingPaused = true
            publishPauseFailure(.captureControlRecoveryFailed(error.localizedDescription))
            return
        case .success(let event):
            if requiresPauseRecovery {
                recoveredPaused = true
            } else if event?.type == .trackingPaused {
                recoveredPaused = true
            } else if event?.type == .trackingResumed {
                recoveredPaused = false
            } else {
                recoveredPaused = appState.trackingPaused
            }
            needsDurablePauseEstablishment = requiresPauseRecovery
                || (event == nil && recoveredPaused)
        }

        acceptsRawEvents = !recoveredPaused && pauseBarrierReady && !requiresPauseRecovery
        rawEventAcceptanceLock.unlock()
        startupRecoveryInProgress = false
        lifecycleActive = true
        let shouldResumeAfterRecovery = resumeRequestedAfterStartupRecovery
        resumeRequestedAfterStartupRecovery = false
        lifecycleLock.unlock()

        if appState.trackingPaused != recoveredPaused {
            appState.trackingPaused = recoveredPaused
        }

        if needsDurablePauseEstablishment {
            // Re-establish a valid durable checkpoint/marker even in headless tests. Runtime
            // producer registration is independent from recovery of the privacy boundary.
            applyTrackingPausedState(true) { [weak self] result in
                guard shouldResumeAfterRecovery, case .success = result else { return }
                self?.resumeAfterStartupRecovery()
            }
        } else if shouldResumeAfterRecovery {
            resumeAfterStartupRecovery()
        }

        if configuresProductionRuntime {
            configureTrackingQuality()
            configureTrackingPauseState()
            normalizer.scheduleCompactionIfNeeded()
        }

        guard startsRuntimeProducers else {
            AppLogger.log(
                configuresProductionRuntime
                    ? "Activity tracker production runtime recovered without system observers"
                    : "Activity tracker test lifecycle recovered",
                category: "tracker"
            )
            return
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else {
                return
            }
            self?.handleActivation(app, immediate: false)
        }
        observeDesktopAvailability()
        configureIdleDetection()
        startWindowContextPolling()

        if !needsDurablePauseEstablishment,
           !recoveredPaused,
           let app = NSWorkspace.shared.frontmostApplication {
            handleActivation(app, immediate: true)
        }
        AppLogger.log("Activity tracker started", category: "tracker")
    }

    func stop(at timestamp: Date? = nil) {
        stop(at: timestamp, acceptanceClosed: nil)
    }

    #if DEBUG
    func stopForTesting(at timestamp: Date, acceptanceClosed: @escaping () -> Void) {
        stop(at: timestamp, acceptanceClosed: acceptanceClosed)
    }
    #endif

    private func stop(at timestamp: Date?, acceptanceClosed: (() -> Void)?) {
        lifecycleLock.lock()
        defer { lifecycleLock.unlock() }
        lifecycleGeneration &+= 1
        startupRecoveryInProgress = false
        lifecycleActive = false
        resumeRequestedAfterStartupRecovery = false
        // Reject every producer before cancellation/drain so a callback racing stop cannot enter
        // behind the final eventQueue barrier and recreate a session after the flush.
        rawEventAcceptanceLock.lock()
        isStopped = true
        interruptions.removeAll()
        rawEventLifecycleGeneration = lifecycleGeneration
        acceptsRawEvents = false
        // Production stop time is captured only after acceptance is closed. An event that won
        // the lock immediately before stop therefore cannot carry a later timestamp than the
        // final boundary. Tests may still inject an exact timestamp.
        let stopTimestamp = timestamp ?? Date()
        if observationNeedsEnd {
            // Queue the raw boundary after every admitted event. The live
            // flush below must still run if this last raw write fails.
            enqueueAcceptedRawEvent(Self.observationEnd(at: stopTimestamp)) {}
        }
        rawEventAcceptanceLock.unlock()
        acceptanceClosed?()

        for (center, token) in availabilityObservers { center.removeObserver(token) }
        availabilityObservers.removeAll()
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            self.observer = nil
        }
        windowContextTimer?.invalidate()
        windowContextTimer = nil
        lastObservedBundleId = nil
        lastObservedWindowTitle = nil
        lastSessionCheckpointAt = nil
        idleEnabledCancellable?.cancel()
        idleEnabledCancellable = nil
        trackingPausedCancellable?.cancel()
        trackingPausedCancellable = nil
        idleSettingsWorkItem?.cancel()
        idleSettingsWorkItem = nil
        idleSettingsCancellables.removeAll()
        trackingSettingsCancellables.removeAll()
        queue.sync {
            self.idleDetector?.stop()
            self.idleDetector = nil
        }
        eventQueue.sync {}
        let flushed = DispatchSemaphore(value: 0)
        normalizer.stopTracking(at: stopTimestamp) { result in
            if case .failure(let error) = result {
                AppLogger.log(
                    "Failed to close tracking state during stop: \(error.localizedDescription)",
                    category: "tracker"
                )
            }
            flushed.signal()
        }
        flushed.wait()
        AppLogger.log("Activity tracker stopped", category: "tracker")
    }

    func rolloverCurrentSession(
        at cutoff: Date,
        completion: @escaping (Result<SessionNormalizer.RolloverResult?, Error>) -> Void
    ) {
        // Serialize behind raw-event persistence. SessionNormalizer then serializes the
        // database rollover against its own activation and idle state transitions.
        rawEventAcceptanceLock.lock()
        guard !isStopped else {
            rawEventAcceptanceLock.unlock()
            completion(.failure(ActivityTrackerPauseError.trackerStopped))
            return
        }
        eventQueue.async { [self] in
            let transitionFinished = DispatchSemaphore(value: 0)
            normalizer.rolloverCurrentSession(at: cutoff) { result in
                transitionFinished.signal()
                completion(result)
            }
            transitionFinished.wait()
        }
        rawEventAcceptanceLock.unlock()
    }

    /// Persists the open session through a read cutoff without splitting it.
    /// The raw-event queue forms the same serialization barrier used by review
    /// completion, so projections started from the callback cannot miss an
    /// activation that Chronicle had already accepted.
    func checkpointCurrentSessionForRead(
        at cutoff: Date,
        completion: @escaping (Result<Int64?, Error>) -> Void
    ) {
        rawEventAcceptanceLock.lock()
        guard !isStopped else {
            rawEventAcceptanceLock.unlock()
            completion(.failure(ActivityTrackerPauseError.trackerStopped))
            return
        }
        eventQueue.async { [self] in
            let transitionFinished = DispatchSemaphore(value: 0)
            normalizer.checkpointCurrentSessionForRead(at: cutoff) { result in
                transitionFinished.signal()
                completion(result)
            }
            transitionFinished.wait()
        }
        rawEventAcceptanceLock.unlock()
    }

    private func observeDesktopAvailability() {
        let workspace = NSWorkspace.shared.notificationCenter
        let distributed = DistributedNotificationCenter.default()
        let signals: [(NotificationCenter, Notification.Name, Interruption, Bool)] = [
            (workspace, NSWorkspace.willSleepNotification, .systemSleep, true),
            (workspace, NSWorkspace.didWakeNotification, .systemSleep, false),
            (workspace, NSWorkspace.screensDidSleepNotification, .displaySleep, true),
            (workspace, NSWorkspace.screensDidWakeNotification, .displaySleep, false),
            (workspace, NSWorkspace.sessionDidResignActiveNotification, .inactiveSession, true),
            (workspace, NSWorkspace.sessionDidBecomeActiveNotification, .inactiveSession, false),
            (distributed, Notification.Name("com.apple.screenIsLocked"), .screenLocked, true),
            (distributed, Notification.Name("com.apple.screenIsUnlocked"), .screenLocked, false)
        ]
        for (center, name, reason, interrupted) in signals {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.setDesktopInterruption(reason, active: interrupted, at: Date())
            }
            availabilityObservers.append((center, token))
        }
    }

    private static func observationEnd(at time: Date) -> RawEvent {
        RawEvent(id: nil, timestamp: Int64(time.timeIntervalSince1970),
                 type: .observationEnded, bundleId: nil, appName: nil, windowTitle: nil, payload: nil)
    }

    /// Desktop interruptions end an observation, never the user's recording preference.
    /// Keep a timestamp-only boundary for raw replay and stop the live session even if the
    /// insert fails. Subsequent reads and activations are serialized behind the close.
    func setDesktopInterruption(_ reason: Interruption, active: Bool, at time: Date) {
        rawEventAcceptanceLock.lock()
        guard !isStopped else { rawEventAcceptanceLock.unlock(); return }
        let wasAvailable = interruptions.isEmpty
        if active { interruptions.insert(reason) } else { interruptions.remove(reason) }
        let available = interruptions.isEmpty
        let accepting = acceptsRawEvents
        guard available != wasAvailable else { rawEventAcceptanceLock.unlock(); return }
        if !available, accepting {
            observationNeedsEnd = false
            let event = Self.observationEnd(at: time)
            eventQueue.async { [self] in
                let closed = DispatchSemaphore(value: 0)
                rawEventInserter(event) { [self] result in
                    if case .failure = result {
                        AppLogger.log("Could not persist desktop interruption", category: "tracker")
                    }
                    normalizer.pauseTracking(at: time) { _ in closed.signal() }
                }
                closed.wait()
            }
        }
        rawEventAcceptanceLock.unlock()
        guard startsRuntimeProducers else { return }
        lastObservedBundleId = nil
        lastObservedWindowTitle = nil
        lastSessionCheckpointAt = nil
        if !available {
            queue.async { [weak self] in self?.idleDetector?.stop() }
            clearIdleStatus()
        } else if accepting, !appState.trackingPaused {
            if let app = NSWorkspace.shared.frontmostApplication {
                handleActivation(app, immediate: true)
            }
            setIdleDetectionEnabled(appState.idleDetectionEnabled)
        }
    }

    private func handleActivation(_ app: NSRunningApplication, immediate: Bool) {
        // Preserve the privacy boundary before asking Accessibility for any title. The shared
        // ingest repeats this check under admission so a concurrent pause cannot persist the
        // already privacy-filtered observation either.
        guard canObserveDesktop, !appState.trackingPaused else { return }
        let appName = app.localizedName ?? app.bundleIdentifier ?? "Unknown"
        let bundleId = app.bundleIdentifier
        let windowTitle = capturedWindowTitle(bundleId: bundleId)
        _ = ingestForegroundObservations(
            [
                ForegroundApplicationObservation(
                    timestamp: Int64(Date().timeIntervalSince1970),
                    bundleIdentifier: bundleId,
                    appName: appName,
                    windowTitle: windowTitle
                )
            ],
            immediate: immediate
        )
    }

    /// The single foreground ingest used by both NSWorkspace and the deterministic release
    /// provider. Window-title policy is resolved by the provider before this boundary; every
    /// accepted observation then shares the production pause gate, RawEvent mapping, writer, and
    /// SessionNormalizer handoff.
    @discardableResult
    private func ingestForegroundObservations(
        _ observations: [ForegroundApplicationObservation],
        immediate: Bool
    ) -> Bool {
        guard !observations.isEmpty else { return true }
        guard !appState.trackingPaused else { return false }

        let events = observations.map { observation in
            RawEvent(
                id: nil,
                timestamp: observation.timestamp,
                type: .appActivated,
                bundleId: observation.bundleIdentifier,
                appName: observation.appName,
                windowTitle: observation.windowTitle,
                payload: nil
            )
        }

        rawEventAcceptanceLock.lock()
        guard acceptsRawEvents, interruptions.isEmpty else {
            rawEventAcceptanceLock.unlock()
            return false
        }
        for event in events {
            enqueueAcceptedRawEvent(event) { [self] in
                normalizer.onRawEvent(event, immediate: immediate)
            }
        }
        rawEventAcceptanceLock.unlock()

        if let latest = observations.last {
            lastObservedBundleId = latest.bundleIdentifier
            lastObservedWindowTitle = latest.windowTitle
            updateAppState(
                activeAppName: latest.appName,
                bundleId: latest.bundleIdentifier
            )
        }
        return true
    }

    private func startWindowContextPolling() {
        windowContextTimer?.invalidate()
        let timer = Timer(timeInterval: 3, repeats: true) { [weak self] _ in
            self?.observeWindowContextChange()
        }
        RunLoop.main.add(timer, forMode: .common)
        windowContextTimer = timer
    }

    private func observeWindowContextChange() {
        guard canObserveDesktop else { return }
        checkpointCurrentSessionIfNeeded()

        guard !appState.trackingPaused,
              appState.windowTitleCaptureEnabled,
              appState.accessibilityAuthorized,
              let app = NSWorkspace.shared.frontmostApplication else {
            return
        }

        let bundleId = app.bundleIdentifier
        let windowTitle = capturedWindowTitle(bundleId: bundleId)
        guard bundleId != lastObservedBundleId || windowTitle != lastObservedWindowTitle else {
            return
        }

        handleActivation(app, immediate: false)
    }

    private func checkpointCurrentSessionIfNeeded(at timestamp: Date = Date()) {
        guard !appState.trackingPaused else { return }
        if let lastSessionCheckpointAt,
           timestamp.timeIntervalSince(lastSessionCheckpointAt) < 30 {
            return
        }

        lastSessionCheckpointAt = timestamp
        normalizer.checkpointCurrentSession(at: timestamp)
    }

    private func capturedWindowTitle(bundleId: String?) -> String? {
        let allowedBundleIds = Set(appState.windowTitleAllowedBundleIDs)
        guard Self.shouldCaptureWindowTitle(
            enabled: appState.windowTitleCaptureEnabled,
            authorized: appState.accessibilityAuthorized,
            bundleId: bundleId,
            allowedBundleIds: allowedBundleIds
        ) else {
            return nil
        }

        let rawWindowTitle = windowTitleProvider.currentWindowTitle(bundleId: bundleId)
        return Self.sanitizeWindowTitle(
            rawWindowTitle,
            bundleId: bundleId,
            mode: appState.windowTitlePrivacyMode,
            allowedBundleIds: allowedBundleIds
        )
    }

    private func configureTrackingQuality() {
        trackingSettingsCancellables.removeAll()

        appState.$trackingAggregationEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                guard let self else { return }
                if !enabled {
                    self.normalizer.updateAggregationConfig(
                        minDuration: 1,
                        mergeGap: 0,
                        debounce: 0
                    )
                } else {
                    self.normalizer.updateAggregationConfig(
                        minDuration: self.appState.minSessionDurationSeconds,
                        mergeGap: self.appState.mergeGapSeconds,
                        debounce: self.appState.switchDebounceSeconds
                    )
                }
            }
            .store(in: &trackingSettingsCancellables)

        appState.$minSessionDurationSeconds
            .combineLatest(appState.$mergeGapSeconds, appState.$switchDebounceSeconds)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] minDuration, mergeGap, debounce in
                self?.normalizer.updateAggregationConfig(
                    minDuration: minDuration,
                    mergeGap: mergeGap,
                    debounce: debounce
                )
            }
            .store(in: &trackingSettingsCancellables)

        appState.$rapidSwitchWindowSeconds
            .combineLatest(appState.$rapidSwitchMinHops)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] windowSeconds, minHops in
                self?.normalizer.updateRapidSwitchConfig(windowSeconds: windowSeconds, minHops: minHops)
            }
            .store(in: &trackingSettingsCancellables)

        appState.$compactionEnabled
            .combineLatest(appState.$compactionLookbackDays)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled, days in
                self?.normalizer.updateCompactionConfig(enabled: enabled, days: days)
            }
            .store(in: &trackingSettingsCancellables)

        normalizer.updateAggregationConfig(
            minDuration: appState.minSessionDurationSeconds,
            mergeGap: appState.mergeGapSeconds,
            debounce: appState.switchDebounceSeconds
        )
        normalizer.updateRapidSwitchConfig(
            windowSeconds: appState.rapidSwitchWindowSeconds,
            minHops: appState.rapidSwitchMinHops
        )
        normalizer.updateCompactionConfig(enabled: appState.compactionEnabled, days: appState.compactionLookbackDays)
    }

    private func configureIdleDetection() {
        idleEnabledCancellable = appState.$idleDetectionEnabled
            .receive(on: DispatchQueue.main)
            .sink { [weak self] enabled in
                self?.setIdleDetectionEnabled(enabled)
            }

        idleSettingsCancellables.removeAll()
        appState.$idleThresholdSeconds
            .combineLatest(appState.$idleCheckIntervalSeconds, appState.$idleHysteresisCount)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] threshold, interval, hysteresis in
                self?.updateIdleConfig(threshold: threshold, interval: interval, hysteresis: hysteresis)
                self?.normalizer.updateIdleThreshold(seconds: threshold)
            }
            .store(in: &idleSettingsCancellables)

        appState.$idleSuppressedBundleIDs
            .receive(on: DispatchQueue.main)
            .sink { [weak self] bundleIds in
                self?.queue.async {
                    self?.idleSuppressedBundleIds = Set(bundleIds)
                }
            }
            .store(in: &idleSettingsCancellables)

        appState.$suppressIdleWhileMediaPlaying
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.queue.async {
                    self?.suppressIdleWhileMediaPlaying = value
                }
            }
            .store(in: &idleSettingsCancellables)

        appState.$idleResumeGraceSeconds
            .receive(on: DispatchQueue.main)
            .sink { [weak self] value in
                self?.queue.async {
                    self?.idleResumeGraceSeconds = value
                }
            }
            .store(in: &idleSettingsCancellables)

        updateIdleConfig(
            threshold: appState.idleThresholdSeconds,
            interval: appState.idleCheckIntervalSeconds,
            hysteresis: appState.idleHysteresisCount,
            scheduleRebuild: false
        )

        idleSuppressedBundleIds = Set(appState.idleSuppressedBundleIDs)
        suppressIdleWhileMediaPlaying = appState.suppressIdleWhileMediaPlaying
        idleResumeGraceSeconds = appState.idleResumeGraceSeconds

        rebuildIdleDetector(startIfEnabled: appState.idleDetectionEnabled && !appState.trackingPaused)
    }

    private func configureTrackingPauseState() {
        trackingPausedCancellable?.cancel()
        trackingPausedCancellable = appState.$trackingPaused
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] paused in
                self?.applyRequestedTrackingPausedState(paused)
            }
    }

    private func applyRequestedTrackingPausedState(_ paused: Bool) {
        if !paused {
            rawEventAcceptanceLock.lock()
            let alreadyResumed = !isStopped && pauseBarrierReady && acceptsRawEvents
            rawEventAcceptanceLock.unlock()
            if alreadyResumed {
                return
            }
        }
        applyTrackingPausedState(paused)
    }

    private func resumeAfterStartupRecovery() {
        applyTrackingPausedState(false) { [weak self] result in
            guard case .success = result else { return }
            self?.publishTrackingPausedState(false)
        }
    }

    private func publishTrackingPausedState(_ paused: Bool) {
        let update = {
            self.appState.trackingPaused = paused
        }
        if Thread.isMainThread {
            update()
        } else {
            DispatchQueue.main.async(execute: update)
        }
    }

    private func setIdleDetectionEnabled(_ enabled: Bool) {
        queue.async { [self] in
            if enabled && canObserveDesktop && !appState.trackingPaused {
                idleDetector?.start()
            } else {
                idleDetector?.stop()
                clearIdleStatus()
            }
        }
    }

    private func updateIdleConfig(threshold: Int, interval: Int, hysteresis: Int, scheduleRebuild: Bool = true) {
        let clampedThreshold = max(30, threshold)
        let clampedInterval = max(1, min(interval, 10))
        let clampedHysteresis = max(1, hysteresis)

        queue.async {
            self.idleConfig = IdleConfig(
                thresholdSeconds: clampedThreshold,
                pollIntervalSeconds: clampedInterval,
                hysteresisCount: clampedHysteresis
            )
            if scheduleRebuild {
                self.scheduleIdleDetectorRebuild()
            }
        }
    }

    private func scheduleIdleDetectorRebuild() {
        idleSettingsWorkItem?.cancel()
        let workItem = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.rebuildIdleDetector(startIfEnabled: self.appState.idleDetectionEnabled)
        }
        idleSettingsWorkItem = workItem
        queue.asyncAfter(deadline: .now() + 0.3, execute: workItem)
    }

    private func rebuildIdleDetector(startIfEnabled enabled: Bool) {
        idleDetector?.stop()
        idleDetector = makeIdleDetector()
        if enabled && canObserveDesktop && !appState.trackingPaused {
            idleDetector?.start()
        }
    }

    private func makeIdleDetector() -> IdleDetector {
        let detector = IdleDetector(
            thresholdSeconds: TimeInterval(idleConfig.thresholdSeconds),
            pollInterval: TimeInterval(idleConfig.pollIntervalSeconds),
            consecutiveSamples: idleConfig.hysteresisCount
        )

        detector.onSample = { [weak self] idleSeconds in
            self?.updateIdleSample(idleSeconds)
        }

        detector.suppressionProvider = { [weak self] in
            self?.evaluateIdleSuppression() ?? .none
        }

        detector.onStateChange = { [weak self] (state: IdleDetector.State, idleSeconds: TimeInterval) in
            guard let self else { return }
            DispatchQueue.main.async { [weak self] in
                self?.handleIdleStateChange(state, idleSeconds: idleSeconds)
            }
        }

        return detector
    }

    private func handleIdleStateChange(_ state: IdleDetector.State, idleSeconds: TimeInterval) {
        guard canObserveDesktop, !appState.trackingPaused else { return }
        let now = Date()
        if state == .idle {
            let payload = RawEventPayload.idle(idleSeconds: idleSeconds).toJSONString()
            let event = RawEvent(
                id: nil,
                timestamp: Int64(now.timeIntervalSince1970),
                type: .idleEnter,
                bundleId: nil,
                appName: nil,
                windowTitle: nil,
                payload: payload
            )
            enqueueRawEvent(event) {
                self.normalizer.onRawEvent(event, immediate: true)
            }
        } else {
            let frontmost = NSWorkspace.shared.frontmostApplication
            let appName = frontmost?.localizedName ?? frontmost?.bundleIdentifier
            let bundleId = frontmost?.bundleIdentifier
            let windowTitle = capturedWindowTitle(bundleId: bundleId)
            lastObservedBundleId = bundleId
            lastObservedWindowTitle = windowTitle
            let event = RawEvent(
                id: nil,
                timestamp: Int64(now.timeIntervalSince1970),
                type: .idleExit,
                bundleId: bundleId,
                appName: appName,
                windowTitle: windowTitle,
                payload: nil
            )
            enqueueRawEvent(event) {
                self.normalizer.onRawEvent(event, immediate: true)
            }
            lastIdleExitAt = now
        }
        updateIdleState(isIdle: state == .idle, idleSeconds: idleSeconds)
    }

    private func updateIdleSample(_ idleSeconds: TimeInterval) {
        DispatchQueue.main.async {
            self.appState.idleRuntime.updateSample(idleSeconds: Int(idleSeconds))
        }
    }

    private func evaluateIdleSuppression() -> IdleDetector.SuppressionStatus {
        let frontmost = NSWorkspace.shared.frontmostApplication
        let bundleId = frontmost?.bundleIdentifier
        let mediaPlaying = suppressIdleWhileMediaPlaying && isMediaPlaying()
        let frontmostAllowed = bundleId.map { idleSuppressedBundleIds.contains($0) } ?? false
        let resumeGrace = shouldSuppressDueToResumeGrace()
        let runtimeStatus = IdleRuntimeStatus(
            isIdle: false,
            suppressionMediaPlaying: mediaPlaying,
            suppressionFrontmostAllowed: frontmostAllowed,
            suppressionResumeGrace: resumeGrace
        )

        DispatchQueue.main.async {
            self.appState.idleRuntime.updateSuppression(
                mediaPlaying: mediaPlaying,
                frontmostAllowed: frontmostAllowed,
                resumeGrace: resumeGrace
            )
            self.appState.recordIdleSuppressionReasons(runtimeStatus.activeSuppressionReasons)
        }

        return IdleDetector.SuppressionStatus(
            isSuppressed: mediaPlaying || frontmostAllowed || resumeGrace,
            mediaPlaying: mediaPlaying,
            frontmostAllowed: frontmostAllowed
        )
    }

    private func shouldSuppressDueToResumeGrace() -> Bool {
        guard let lastIdleExitAt else { return false }
        return Date().timeIntervalSince(lastIdleExitAt) < TimeInterval(idleResumeGraceSeconds)
    }

    private func isMediaPlaying() -> Bool {
        let center = MPNowPlayingInfoCenter.default()
        if let playbackRate = center.nowPlayingInfo?[MPNowPlayingInfoPropertyPlaybackRate] as? NSNumber,
           playbackRate.doubleValue > 0 {
            return true
        }
        if let timestamp = lastMediaInfoLogAt, Date().timeIntervalSince(timestamp) < 10 {
            return false
        }
        lastMediaInfoLogAt = Date()
        return false
    }

    private func updateIdleState(isIdle: Bool, idleSeconds: TimeInterval) {
        DispatchQueue.main.async {
            self.appState.idleRuntime.updateState(
                isIdle: isIdle,
                idleSeconds: Int(idleSeconds)
            )
        }
    }

    private func updateAppState(activeAppName: String, bundleId: String?) {
        DispatchQueue.main.async {
            self.appState.currentActiveAppName = activeAppName
            self.appState.currentActiveAppBundleId = bundleId
        }
    }

    @discardableResult
    private func enqueueRawEvent(_ event: RawEvent, process: @escaping () -> Void) -> Bool {
        rawEventAcceptanceLock.lock()
        guard acceptsRawEvents, interruptions.isEmpty else {
            rawEventAcceptanceLock.unlock()
            return false
        }
        enqueueAcceptedRawEvent(event, process: process)
        rawEventAcceptanceLock.unlock()
        return true
    }

    /// Called only while `rawEventAcceptanceLock` owns admission for this event.
    private func enqueueAcceptedRawEvent(_ event: RawEvent, process: @escaping () -> Void) {
        switch event.type {
        case .appActivated, .idleEnter, .idleExit: observationNeedsEnd = true
        case .trackingPaused, .observationEnded: observationNeedsEnd = false
        case .trackingResumed, .markerAdded: break
        }
        eventQueue.async { [self] in
            let semaphore = DispatchSemaphore(value: 0)
            rawEventInserter(event) { result in
                switch result {
                case .success:
                    process()
                case .failure(let error):
                    AppLogger.log("Insert raw event failed: \(error.localizedDescription)", category: "tracker")
                }
                semaphore.signal()
            }
            semaphore.wait()
        }
    }

    private func applyTrackingPausedState(
        _ paused: Bool,
        timestamp: Date? = nil,
        completion: ((Result<Void, ActivityTrackerPauseError>) -> Void)? = nil
    ) {
        if paused {
            // Closing acceptance and placing the flush barrier are one atomic operation with
            // respect to enqueueRawEvent. Every event accepted before this point is therefore
            // persisted and handed to SessionNormalizer before the barrier; every later event
            // is rejected until tracking resumes.
            rawEventAcceptanceLock.lock()
            guard !isStopped else {
                rawEventAcceptanceLock.unlock()
                completion?(.failure(.trackerStopped))
                return
            }
            acceptsRawEvents = false
            observationNeedsEnd = false
            pauseBarrierReady = false
            // Capture the production timestamp only after acceptance is closed. An event that
            // won the lock immediately before pause can never have a later timestamp than the
            // boundary that will close it. Tests may inject an exact timestamp.
            let requestedPauseTimestamp = pendingPauseBoundaryTimestamp ?? timestamp ?? Date()
            let pauseEpoch = Int64(requestedPauseTimestamp.timeIntervalSince1970)
            let pauseTimestamp = Date(timeIntervalSince1970: TimeInterval(pauseEpoch))
            pendingPauseBoundaryTimestamp = pauseTimestamp
            let checkpointError: ActivityTrackerPauseError?
            switch pauseBoundaryCheckpointStore.saveBoundaryTimestamp(pauseEpoch) {
            case .success:
                pauseBoundaryCheckpointLoadError = nil
                checkpointError = nil
            case .failure(let error):
                pauseBoundaryCheckpointLoadError = error
                checkpointError = .boundaryCheckpointFailed(error.localizedDescription)
            }
            eventQueue.async { [self] in
                let pauseEvent = RawEvent(
                    id: nil,
                    timestamp: Int64(pauseTimestamp.timeIntervalSince1970),
                    type: .trackingPaused,
                    bundleId: nil,
                    appName: nil,
                    windowTitle: nil,
                    payload: nil
                )
                let barrierFinished = DispatchSemaphore(value: 0)
                rawEventInserter(pauseEvent) { [self] result in
                    let boundaryError: ActivityTrackerPauseError?
                    switch result {
                    case .success:
                        boundaryError = nil
                    case .failure(let error):
                        boundaryError = .boundaryPersistenceFailed(error.localizedDescription)
                    }

                    // Always close live state, even when marker persistence fails. Resume remains
                    // disabled until a retry durably records this same original boundary.
                    normalizer.pauseTracking(at: pauseTimestamp) { [self] pauseResult in
                        let pauseError: ActivityTrackerPauseError?
                        switch pauseResult {
                        case .success:
                            pauseError = nil
                        case .failure(let error):
                            pauseError = .sessionTransitionFailed(error.localizedDescription)
                        }
                        var finalError = checkpointError ?? boundaryError ?? pauseError
                        var checkpointClearError: Error?

                        if finalError == nil {
                            switch pauseBoundaryCheckpointStore.clearBoundaryTimestamp() {
                            case .success:
                                break
                            case .failure(let error):
                                checkpointClearError = error
                                finalError = .boundaryCheckpointFailed(error.localizedDescription)
                            }
                        }

                        rawEventAcceptanceLock.lock()
                        if finalError == nil {
                            pauseBarrierReady = true
                            pendingPauseBoundaryTimestamp = nil
                            pauseBoundaryCheckpointLoadError = nil
                        } else {
                            pauseBarrierReady = false
                            if let checkpointClearError {
                                pauseBoundaryCheckpointLoadError = checkpointClearError
                            }
                        }
                        rawEventAcceptanceLock.unlock()

                        if let finalError {
                            publishPauseFailure(finalError)
                            keepAppPausedAfterBoundaryFailure()
                            completion?(.failure(finalError))
                        } else {
                            clearPublishedPauseFailure()
                            completion?(.success(()))
                        }
                        barrierFinished.signal()
                    }
                }
                // Keep the raw-event queue behind the pause until the session transition and its
                // database update have completed, not merely until flushCurrentSession is queued.
                barrierFinished.wait()
            }
            rawEventAcceptanceLock.unlock()

            lastSessionCheckpointAt = nil
            queue.async {
                self.idleDetector?.stop()
            }
            clearIdleStatus()
            return
        }

        rawEventAcceptanceLock.lock()
        guard !isStopped else {
            rawEventAcceptanceLock.unlock()
            completion?(.failure(.trackerStopped))
            return
        }
        guard pauseBarrierReady else {
            rawEventAcceptanceLock.unlock()
            let error = ActivityTrackerPauseError.boundaryNotDurable
            publishPauseFailure(error)
            keepAppPausedAfterBoundaryFailure()
            completion?(.failure(error))
            return
        }
        acceptsRawEvents = false
        let generation = rawEventLifecycleGeneration
        let resumeTimestamp = timestamp ?? Date()
        let resumeEvent = RawEvent(
            id: nil,
            timestamp: Int64(resumeTimestamp.timeIntervalSince1970),
            type: .trackingResumed,
            bundleId: nil,
            appName: nil,
            windowTitle: nil,
            payload: nil
        )
        eventQueue.async { [self] in
            let persisted = DispatchSemaphore(value: 0)
            rawEventInserter(resumeEvent) { [self] result in
                self.rawEventAcceptanceLock.lock()
                let isCurrent = !self.isStopped && self.rawEventLifecycleGeneration == generation
                if isCurrent, case .success = result {
                    self.acceptsRawEvents = true
                }
                self.rawEventAcceptanceLock.unlock()

                if !isCurrent {
                    completion?(.failure(.trackerStopped))
                } else {
                    switch result {
                    case .failure(let error):
                        let resumeError = ActivityTrackerPauseError.resumePersistenceFailed(
                            error.localizedDescription
                        )
                        self.publishPauseFailure(resumeError)
                        self.keepAppPausedAfterBoundaryFailure()
                        completion?(.failure(resumeError))
                    case .success:
                        self.clearPublishedPauseFailure()
                        self.resumeProducerScheduler {
                            self.finishSuccessfulResume(generation: generation)
                        }
                        completion?(.success(()))
                    }
                }
                persisted.signal()
            }
            persisted.wait()
        }
        rawEventAcceptanceLock.unlock()
    }

    private func finishSuccessfulResume(generation: UInt64) {
        lifecycleLock.lock()
        rawEventAcceptanceLock.lock()
        let isCurrent = lifecycleActive
            && !isStopped
            && rawEventLifecycleGeneration == generation
        rawEventAcceptanceLock.unlock()
        lifecycleLock.unlock()
        guard isCurrent else { return }

        resumeProducerRestartObserver()
        lastSessionCheckpointAt = nil
        if startsRuntimeProducers, let app = NSWorkspace.shared.frontmostApplication {
            handleActivation(app, immediate: true)
        }
        if startsRuntimeProducers, canObserveDesktop, appState.idleDetectionEnabled {
            queue.async {
                self.idleDetector?.start()
            }
        }
    }

    private func publishPauseFailure(_ error: ActivityTrackerPauseError) {
        let safeMessage = UserFacingErrorMessage.loggedMessage(
            for: error,
            context: "Persist capture pause boundary failed",
            category: "tracker"
        )
        DispatchQueue.main.async {
            self.publishedPauseFailureMessage = safeMessage
            self.appState.lastDbErrorMessage = safeMessage
        }
    }

    private func clearPublishedPauseFailure() {
        DispatchQueue.main.async {
            if let publishedMessage = self.publishedPauseFailureMessage,
               self.appState.lastDbErrorMessage == publishedMessage {
                self.appState.lastDbErrorMessage = nil
            }
            self.publishedPauseFailureMessage = nil
        }
    }

    private func keepAppPausedAfterBoundaryFailure() {
        DispatchQueue.main.async {
            if !self.appState.trackingPaused {
                self.appState.trackingPaused = true
            }
        }
    }

    private func clearIdleStatus() {
        DispatchQueue.main.async {
            self.appState.idleRuntime.reset()
        }
    }

    static func shouldCaptureWindowTitle(
        enabled: Bool,
        authorized: Bool,
        bundleId: String?,
        allowedBundleIds: Set<String>
    ) -> Bool {
        guard enabled, authorized, let bundleId else { return false }
        return allowedBundleIds.contains(bundleId)
    }

    static func sanitizeWindowTitle(
        _ title: String?,
        bundleId: String?,
        mode: WindowTitlePrivacyMode,
        allowedBundleIds: Set<String>
    ) -> String? {
        guard let bundleId, allowedBundleIds.contains(bundleId) else { return nil }
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty else {
            return nil
        }
        switch mode {
        case .raw:
            return title
        case .lengthOnly:
            if isLengthOnlyToken(title) {
                return title
            }
            return "length:\(title.count)"
        case .hashed:
            if isHashedToken(title) {
                return title
            }
            let digest = SHA256.hash(data: Data(title.utf8))
            let hex = digest.compactMap { String(format: "%02x", $0) }.joined()
            return "sha256:\(hex)"
        }
    }

    private static func isLengthOnlyToken(_ title: String) -> Bool {
        guard title.hasPrefix("length:") else { return false }
        let suffix = title.dropFirst("length:".count)
        guard !suffix.isEmpty else { return false }
        return suffix.allSatisfy { $0.isNumber }
    }

    private static func isHashedToken(_ title: String) -> Bool {
        guard title.hasPrefix("sha256:") else { return false }
        let suffix = title.dropFirst("sha256:".count)
        guard suffix.count == 16 || suffix.count == 64 else { return false }
        return suffix.allSatisfy { ch in
            ch.isHexDigit
        }
    }
}

private struct IdleConfig {
    let thresholdSeconds: Int
    let pollIntervalSeconds: Int
    let hysteresisCount: Int
}
