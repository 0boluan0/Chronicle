//
//  AppState.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import Combine
import Foundation

enum DeveloperDiagnostics {
#if DEBUG
    static var showNavigationItems: Bool {
        showNavigationItems(
            environment: ProcessInfo.processInfo.environment,
            arguments: ProcessInfo.processInfo.arguments
        )
    }

    static func showNavigationItems(environment: [String: String], arguments: [String]) -> Bool {
        environment["CHRONICLE_SHOW_DEBUG"] == "1" || arguments.contains("--chronicle-show-debug")
    }
#else
    static let showNavigationItems = false
#endif
}

enum QuickMarkerMode: String, CaseIterable, Identifiable {
    case point
    case interval

    var id: String { rawValue }
}

enum QuickMarkerAction: String, CaseIterable, Identifiable {
    case toggle
    case start
    case stop

    var id: String { rawValue }
}

enum WindowTitlePrivacyMode: String, CaseIterable, Identifiable {
    case raw
    case lengthOnly
    case hashed

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .raw:
            return "preferences.window_titles.mode.raw"
        case .lengthOnly:
            return "preferences.window_titles.mode.length"
        case .hashed:
            return "preferences.window_titles.mode.hash"
        }
    }
}

enum CaptureTuningProfile: String, CaseIterable, Identifiable {
    case balanced
    case batterySaver
    case detailedReview

    var id: String { rawValue }
}

struct RuntimePerformanceSnapshot: Equatable {
    let dbWriteBacklog: Int
    let dbWriteLastLatencyMs: Int
    let dbWriteAverageLatencyMs: Int
    let dbWriteMaxLatencyMs: Int
    let dbWriteSampleCount: Int
    let captureWriteBacklog: Int
    let captureWriteLastLatencyMs: Int
    let captureWriteAverageLatencyMs: Int
    let captureWriteMaxLatencyMs: Int
    let captureWriteSampleCount: Int
    let captureWriteFailureCount: Int
    let captureProjectionFailureCount: Int
    let aggregationBacklog: Int
    let aggregationLastLatencyMs: Int
    let aggregationAverageLatencyMs: Int
    let aggregationMaxLatencyMs: Int
    let aggregationSampleCount: Int

    static let zero = RuntimePerformanceSnapshot(
        dbWriteBacklog: 0,
        dbWriteLastLatencyMs: 0,
        dbWriteAverageLatencyMs: 0,
        dbWriteMaxLatencyMs: 0,
        dbWriteSampleCount: 0,
        captureWriteBacklog: 0,
        captureWriteLastLatencyMs: 0,
        captureWriteAverageLatencyMs: 0,
        captureWriteMaxLatencyMs: 0,
        captureWriteSampleCount: 0,
        captureWriteFailureCount: 0,
        captureProjectionFailureCount: 0,
        aggregationBacklog: 0,
        aggregationLastLatencyMs: 0,
        aggregationAverageLatencyMs: 0,
        aggregationMaxLatencyMs: 0,
        aggregationSampleCount: 0
    )

    /// End-to-end capture delivery failures observed during this launch. Raw
    /// event writes and their Activity projection are separate durability
    /// stages, but either failure makes the visible timeline incomplete.
    var captureDeliveryFailureCount: Int {
        max(0, captureWriteFailureCount) + max(0, captureProjectionFailureCount)
    }

    func replacingCaptureWriteFailureCount(_ count: Int) -> RuntimePerformanceSnapshot {
        RuntimePerformanceSnapshot(
            dbWriteBacklog: dbWriteBacklog,
            dbWriteLastLatencyMs: dbWriteLastLatencyMs,
            dbWriteAverageLatencyMs: dbWriteAverageLatencyMs,
            dbWriteMaxLatencyMs: dbWriteMaxLatencyMs,
            dbWriteSampleCount: dbWriteSampleCount,
            captureWriteBacklog: captureWriteBacklog,
            captureWriteLastLatencyMs: captureWriteLastLatencyMs,
            captureWriteAverageLatencyMs: captureWriteAverageLatencyMs,
            captureWriteMaxLatencyMs: captureWriteMaxLatencyMs,
            captureWriteSampleCount: captureWriteSampleCount,
            captureWriteFailureCount: max(0, count),
            captureProjectionFailureCount: captureProjectionFailureCount,
            aggregationBacklog: aggregationBacklog,
            aggregationLastLatencyMs: aggregationLastLatencyMs,
            aggregationAverageLatencyMs: aggregationAverageLatencyMs,
            aggregationMaxLatencyMs: aggregationMaxLatencyMs,
            aggregationSampleCount: aggregationSampleCount
        )
    }
}

/// One truthful presentation state shared by the status item and its popover.
/// A capture-delivery failure outranks pause/recording because either the raw
/// event or its visible Activity projection was lost during this launch.
enum CaptureRuntimePresentationState: Equatable {
    case archivePreparing
    case archiveUnavailable
    case setupRequired
    case captureSaveFailed
    case paused
    case recording

    static func resolve(
        archiveReady: Bool,
        archiveErrorMessage: String?,
        onboardingCompleted: Bool,
        trackingPaused: Bool,
        captureDeliveryFailureCount: Int
    ) -> CaptureRuntimePresentationState {
        let hasArchiveError = archiveErrorMessage?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty == false

        if !archiveReady {
            return hasArchiveError ? .archiveUnavailable : .archivePreparing
        }
        if !onboardingCompleted {
            return .setupRequired
        }
        if captureDeliveryFailureCount > 0 {
            return .captureSaveFailed
        }
        return trackingPaused ? .paused : .recording
    }
}

enum TimelineFocusSource: Equatable {
    case insights
    case savedReview
}

struct TimelineFocusRange: Equatable {
    let title: String
    let startTime: Int64
    let endTime: Int64
    let source: TimelineFocusSource

    init(
        title: String,
        startTime: Int64,
        endTime: Int64,
        source: TimelineFocusSource = .insights
    ) {
        self.title = title
        self.startTime = startTime
        self.endTime = endTime
        self.source = source
    }
}

struct IdleRuntimeStatus: Equatable {
    var isIdle = false
    var suppressionMediaPlaying = false
    var suppressionFrontmostAllowed = false
    var suppressionResumeGrace = false

    var activeSuppressionReasons: [IdleSuppressionReason] {
        var reasons: [IdleSuppressionReason] = []
        if suppressionMediaPlaying { reasons.append(.mediaPlaying) }
        if suppressionFrontmostAllowed { reasons.append(.frontmostAllowed) }
        if suppressionResumeGrace { reasons.append(.resumeGrace) }
        return reasons
    }
}

enum IdleSuppressionReason: String, CaseIterable, Hashable {
    case mediaPlaying
    case frontmostAllowed
    case resumeGrace
}

final class IdleSampleState: ObservableObject {
    @Published private(set) var idleSeconds = 0

    func update(idleSeconds: Int) {
        guard self.idleSeconds != idleSeconds else { return }
        self.idleSeconds = idleSeconds
    }
}

final class IdleRuntimeState: ObservableObject {
    @Published private(set) var status = IdleRuntimeStatus()
    let samples = IdleSampleState()

    var isIdle: Bool { status.isIdle }
    var idleSeconds: Int { samples.idleSeconds }
    var suppressionMediaPlaying: Bool { status.suppressionMediaPlaying }
    var suppressionFrontmostAllowed: Bool { status.suppressionFrontmostAllowed }
    var suppressionResumeGrace: Bool { status.suppressionResumeGrace }

    func updateSample(idleSeconds: Int) {
        samples.update(idleSeconds: idleSeconds)
    }

    func updateState(isIdle: Bool, idleSeconds: Int) {
        samples.update(idleSeconds: idleSeconds)
        updateStatus { status in
            status.isIdle = isIdle
        }
    }

    func updateSuppression(
        mediaPlaying: Bool,
        frontmostAllowed: Bool,
        resumeGrace: Bool
    ) {
        updateStatus { status in
            status.suppressionMediaPlaying = mediaPlaying
            status.suppressionFrontmostAllowed = frontmostAllowed
            status.suppressionResumeGrace = resumeGrace
        }
    }

    func reset() {
        samples.update(idleSeconds: 0)
        updateStatus { status in
            status = IdleRuntimeStatus()
        }
    }

    private func updateStatus(_ transform: (inout IdleRuntimeStatus) -> Void) {
        var next = status
        transform(&next)
        guard next != status else { return }
        status = next
    }
}

nonisolated struct ArchiveRecoveryNotice: Equatable, Identifiable, Sendable {
    let transactionIDs: [String]

    var id: String {
        transactionIDs.joined(separator: ",")
    }
}

final class AppState: ObservableObject {
    static let shared = AppState()

    @Published var isPopoverShown = false
    @Published var lastPopoverToggle: Date?
    @Published var onboardingCompleted: Bool {
        didSet { defaults.set(onboardingCompleted, forKey: Keys.onboardingCompleted) }
    }
    @Published var currentActiveAppName = "Unknown"
    @Published var currentActiveAppBundleId: String?
    @Published var lastRecordedAppChange: Date?
    /// A launch-time archive failure is distinct from an ordinary query error: capture never
    /// starts until this is cleared by a successful encrypted-database open.
    @Published var archiveStartupErrorMessage: String?
    /// A successfully recovered archive is usable, but the failed restore must
    /// not become invisible. SQLCipher owns the durable recovery terminal;
    /// AppState owns only its acknowledgeable presentation.
    @Published private(set) var archiveRecoveryNotice: ArchiveRecoveryNotice?
    @Published private(set) var archiveRecoveryObservedCount: Int
    @Published private(set) var lastArchiveRecoveryObservedAt: Date?
    /// False while the encrypted archive is being opened and after a startup failure. UI must
    /// never claim capture is running until this becomes true.
    @Published var archiveReady = AppRuntime.disablesRuntimeServices
    @Published var lastDbErrorMessage: String?
    @Published private(set) var normalizationAdjustmentDayKey: String? {
        didSet { defaults.set(normalizationAdjustmentDayKey, forKey: Keys.normalizationAdjustmentDayKey) }
    }
    @Published private(set) var autoMergedSegmentsToday = 0 {
        didSet { defaults.set(autoMergedSegmentsToday, forKey: Keys.autoMergedSegmentsToday) }
    }
    @Published private(set) var autoDroppedSegmentsToday = 0 {
        didSet { defaults.set(autoDroppedSegmentsToday, forKey: Keys.autoDroppedSegmentsToday) }
    }
    @Published private(set) var idleSuppressionReceiptDayKey: String? {
        didSet { defaults.set(idleSuppressionReceiptDayKey, forKey: Keys.idleSuppressionReceiptDayKey) }
    }
    @Published private(set) var idleSuppressionReasonsSeenToday: Set<IdleSuppressionReason> {
        didSet {
            defaults.set(
                idleSuppressionReasonsSeenToday.map(\.rawValue).sorted(),
                forKey: Keys.idleSuppressionReasonsSeenToday
            )
        }
    }
    @Published var trackingAggregationEnabled: Bool {
        didSet { defaults.set(trackingAggregationEnabled, forKey: Keys.trackingAggregationEnabled) }
    }
    @Published var minSessionDurationSeconds: Int {
        didSet { defaults.set(minSessionDurationSeconds, forKey: Keys.minSessionDurationSeconds) }
    }
    @Published var mergeGapSeconds: Int {
        didSet { defaults.set(mergeGapSeconds, forKey: Keys.mergeGapSeconds) }
    }
    @Published var switchDebounceSeconds: Int {
        didSet { defaults.set(switchDebounceSeconds, forKey: Keys.switchDebounceSeconds) }
    }
    @Published var rapidSwitchWindowSeconds: Int {
        didSet { defaults.set(rapidSwitchWindowSeconds, forKey: Keys.rapidSwitchWindowSeconds) }
    }
    @Published var rapidSwitchMinHops: Int {
        didSet { defaults.set(rapidSwitchMinHops, forKey: Keys.rapidSwitchMinHops) }
    }
    @Published var compactionEnabled: Bool {
        didSet { defaults.set(compactionEnabled, forKey: Keys.compactionEnabled) }
    }
    @Published var compactionLookbackDays: Int {
        didSet { defaults.set(compactionLookbackDays, forKey: Keys.compactionLookbackDays) }
    }
    @Published var lastCompactionDayKey: String? {
        didSet { defaults.set(lastCompactionDayKey, forKey: Keys.lastCompactionDayKey) }
    }
    @Published var lastCompactionAt: Date? {
        didSet { defaults.set(lastCompactionAt?.timeIntervalSince1970, forKey: Keys.lastCompactionAt) }
    }
    @Published var lastCompactionMergedCount: Int {
        didSet { defaults.set(lastCompactionMergedCount, forKey: Keys.lastCompactionMergedCount) }
    }
    @Published var lastCompactionDroppedCount: Int {
        didSet { defaults.set(lastCompactionDroppedCount, forKey: Keys.lastCompactionDroppedCount) }
    }
    @Published var ignoreChronicleSelf: Bool {
        didSet { defaults.set(ignoreChronicleSelf, forKey: Keys.ignoreChronicleSelf) }
    }
    @Published var windowTitleCaptureEnabled: Bool {
        didSet {
            defaults.set(windowTitleCaptureEnabled, forKey: Keys.windowTitleCaptureEnabled)
            if windowTitleCaptureEnabled && !oldValue {
                TelemetryService.shared.increment("window_title_capture_enabled")
            }
        }
    }
    @Published var windowTitlePrivacyMode: WindowTitlePrivacyMode {
        didSet { defaults.set(windowTitlePrivacyMode.rawValue, forKey: Keys.windowTitlePrivacyMode) }
    }
    @Published var windowTitleAllowedBundleIDs: [String] {
        didSet { defaults.set(windowTitleAllowedBundleIDs, forKey: Keys.windowTitleAllowedBundleIDs) }
    }
    var windowTitleCaptureRequiresAccessibility: Bool {
        windowTitleCaptureEnabled && !windowTitleAllowedBundleIDs.isEmpty
    }
    @Published var accessibilityAuthorized: Bool {
        didSet {
            defaults.set(accessibilityAuthorized, forKey: Keys.accessibilityAuthorized)
            if accessibilityAuthorized && !oldValue {
                TelemetryService.shared.increment("accessibility_permission_granted")
            }
        }
    }
    @Published var quickMarkerMode: QuickMarkerMode {
        didSet { defaults.set(quickMarkerMode.rawValue, forKey: Keys.quickMarkerMode) }
    }
    @Published var quickMarkerAction: QuickMarkerAction {
        didSet { defaults.set(quickMarkerAction.rawValue, forKey: Keys.quickMarkerAction) }
    }
    /// Convenience within the current process only. User-authored note text belongs in the
    /// encrypted archive, never in plaintext UserDefaults.
    @Published var quickMarkerLastText: String?
    @Published var launchAtLoginEnabled: Bool {
        didSet { defaults.set(launchAtLoginEnabled, forKey: Keys.launchAtLoginEnabled) }
    }
    @Published var showDockIcon: Bool {
        didSet { defaults.set(showDockIcon, forKey: Keys.showDockIcon) }
    }
    @Published var idleDetectionEnabled: Bool {
        didSet { defaults.set(idleDetectionEnabled, forKey: Keys.idleDetectionEnabled) }
    }
    @Published var suppressIdleWhileMediaPlaying: Bool {
        didSet { defaults.set(suppressIdleWhileMediaPlaying, forKey: Keys.suppressIdleWhileMediaPlaying) }
    }
    @Published var idleThresholdSeconds: Int {
        didSet { defaults.set(idleThresholdSeconds, forKey: Keys.idleThresholdSeconds) }
    }
    @Published var idleCheckIntervalSeconds: Int {
        didSet { defaults.set(idleCheckIntervalSeconds, forKey: Keys.idleCheckIntervalSeconds) }
    }
    @Published var idleHysteresisCount: Int {
        didSet { defaults.set(idleHysteresisCount, forKey: Keys.idleHysteresisCount) }
    }
    @Published var idleResumeGraceSeconds: Int {
        didSet { defaults.set(idleResumeGraceSeconds, forKey: Keys.idleResumeGraceSeconds) }
    }
    @Published var idleSuppressedBundleIDs: [String] {
        didSet { defaults.set(idleSuppressedBundleIDs, forKey: Keys.idleSuppressedBundleIDs) }
    }
    @Published var debugLoggingEnabled: Bool {
        didSet { defaults.set(debugLoggingEnabled, forKey: Keys.debugLoggingEnabled) }
    }
    @Published var telemetryEnabled: Bool {
        didSet { defaults.set(telemetryEnabled, forKey: Keys.telemetryEnabled) }
    }
    @Published var dailyReviewReminderEnabled: Bool {
        didSet { defaults.set(dailyReviewReminderEnabled, forKey: Keys.dailyReviewReminderEnabled) }
    }
    @Published var dailyReviewReminderTimeMinutes: Int {
        didSet {
            let clampedValue = Self.clampMinutesOfDay(dailyReviewReminderTimeMinutes)
            if dailyReviewReminderTimeMinutes != clampedValue {
                dailyReviewReminderTimeMinutes = clampedValue
            }
            defaults.set(clampedValue, forKey: Keys.dailyReviewReminderTimeMinutes)
        }
    }
    @Published var dailyReviewSystemNotificationEnabled: Bool {
        didSet { defaults.set(dailyReviewSystemNotificationEnabled, forKey: Keys.dailyReviewSystemNotificationEnabled) }
    }
    /// Runtime-only state shown in the menubar popover after the configured review time.
    @Published var dailyReviewReminderDue = false
    @Published var trackingPaused: Bool {
        didSet { defaults.set(trackingPaused, forKey: Keys.trackingPaused) }
    }
    let idleRuntime = IdleRuntimeState()
    var isIdle: Bool { idleRuntime.isIdle }
    var idleSeconds: Int { idleRuntime.idleSeconds }
    var idleSuppressionMediaPlaying: Bool { idleRuntime.suppressionMediaPlaying }
    var idleSuppressionFrontmostAllowed: Bool { idleRuntime.suppressionFrontmostAllowed }
    var idleSuppressionResumeGrace: Bool { idleRuntime.suppressionResumeGrace }
    @Published var selectedDate = Date()
    @Published var dateRangeMode: DateRangeMode {
        didSet { defaults.set(dateRangeMode.rawValue, forKey: Keys.dateRangeMode) }
    }
    @Published var searchQuery = ""
    @Published var includeIdleInTimeline: Bool {
        didSet { defaults.set(includeIdleInTimeline, forKey: Keys.includeIdleInTimeline) }
    }
    @Published var timelineFocusRange: TimelineFocusRange?
    @Published var includeIdleInCharts: Bool {
        didSet { defaults.set(includeIdleInCharts, forKey: Keys.includeIdleInCharts) }
    }
    @Published var countOverlaysInTotals: Bool {
        didSet { defaults.set(countOverlaysInTotals, forKey: Keys.countOverlaysInTotals) }
    }
    @Published var selectedTagFilterId: Int64 = -1
    @Published var selectedAppFilterName = "All Apps"
    @Published var rapidSwitchOverlays: [RapidSwitchOverlay] = []
    @Published var runtimePerformance = RuntimePerformanceSnapshot.zero
    @Published var exportNowMessage: String?
    @Published var exportNowMessageIsError: Bool = false
    let launchDate = Date()

    var captureRuntimePresentationState: CaptureRuntimePresentationState {
        CaptureRuntimePresentationState.resolve(
            archiveReady: archiveReady,
            archiveErrorMessage: archiveStartupErrorMessage,
            onboardingCompleted: onboardingCompleted,
            trackingPaused: trackingPaused,
            captureDeliveryFailureCount: runtimePerformance.captureDeliveryFailureCount
        )
    }

    private let defaults: UserDefaults
    private var acknowledgedArchiveRecoveryTransactionIDs: Set<String>
    private var observedArchiveRecoveryTransactionIDs: Set<String>
    private var announcedArchiveRecoveryNoticeIDs: Set<String> = []

    private convenience init() {
        self.init(defaults: AppRuntime.configuredDefaults())
    }

    private init(defaults: UserDefaults) {
        self.defaults = defaults
        acknowledgedArchiveRecoveryTransactionIDs = Set(
            (defaults.stringArray(
                forKey: Keys.acknowledgedArchiveRecoveryTransactionIDs
            ) ?? []).filter(Self.isCanonicalRecoveryTransactionID)
        )
        observedArchiveRecoveryTransactionIDs = Set(
            (defaults.stringArray(
                forKey: Keys.observedArchiveRecoveryTransactionIDs
            ) ?? []).filter(Self.isCanonicalRecoveryTransactionID)
        )
        archiveRecoveryObservedCount = observedArchiveRecoveryTransactionIDs.count
        if let timestamp = defaults.object(
            forKey: Keys.lastArchiveRecoveryObservedAt
        ) as? Double,
           timestamp > 0 {
            lastArchiveRecoveryObservedAt = Date(timeIntervalSince1970: timestamp)
        } else {
            lastArchiveRecoveryObservedAt = nil
        }
        archiveRecoveryNotice = nil
        onboardingCompleted = defaults.object(forKey: Keys.onboardingCompleted) as? Bool ?? false
        let todayAdjustmentKey = Self.normalizationDayKey(for: Date())
        let storedAdjustmentKey = defaults.string(forKey: Keys.normalizationAdjustmentDayKey)
        normalizationAdjustmentDayKey = todayAdjustmentKey
        if storedAdjustmentKey == todayAdjustmentKey {
            autoMergedSegmentsToday = max(0, defaults.integer(forKey: Keys.autoMergedSegmentsToday))
            autoDroppedSegmentsToday = max(0, defaults.integer(forKey: Keys.autoDroppedSegmentsToday))
        } else {
            autoMergedSegmentsToday = 0
            autoDroppedSegmentsToday = 0
            defaults.set(todayAdjustmentKey, forKey: Keys.normalizationAdjustmentDayKey)
            defaults.set(0, forKey: Keys.autoMergedSegmentsToday)
            defaults.set(0, forKey: Keys.autoDroppedSegmentsToday)
        }
        let storedIdleSuppressionDayKey = defaults.string(forKey: Keys.idleSuppressionReceiptDayKey)
        idleSuppressionReceiptDayKey = todayAdjustmentKey
        if storedIdleSuppressionDayKey == todayAdjustmentKey {
            idleSuppressionReasonsSeenToday = Set(
                (defaults.stringArray(forKey: Keys.idleSuppressionReasonsSeenToday) ?? [])
                    .compactMap(IdleSuppressionReason.init(rawValue:))
            )
        } else {
            idleSuppressionReasonsSeenToday = []
            defaults.set(todayAdjustmentKey, forKey: Keys.idleSuppressionReceiptDayKey)
            defaults.set([], forKey: Keys.idleSuppressionReasonsSeenToday)
        }
        ignoreChronicleSelf = defaults.object(forKey: Keys.ignoreChronicleSelf) as? Bool ?? true
        windowTitleCaptureEnabled = defaults.object(forKey: Keys.windowTitleCaptureEnabled) as? Bool ?? Self.defaultWindowTitleCaptureEnabled
        if let raw = defaults.string(forKey: Keys.windowTitlePrivacyMode),
           let mode = WindowTitlePrivacyMode(rawValue: raw) {
            windowTitlePrivacyMode = mode
        } else {
            windowTitlePrivacyMode = .hashed
        }
        windowTitleAllowedBundleIDs = Array(
            Set(defaults.stringArray(forKey: Keys.windowTitleAllowedBundleIDs) ?? [])
        )
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        .sorted()
        if defaults.object(forKey: Keys.windowTitleAllowedBundleIDs) == nil {
            defaults.set([], forKey: Keys.windowTitleAllowedBundleIDs)
        }
        defaults.removeObject(forKey: Keys.legacyWindowTitleDenylist)
        accessibilityAuthorized = defaults.object(forKey: Keys.accessibilityAuthorized) as? Bool ?? false
        launchAtLoginEnabled = defaults.object(forKey: Keys.launchAtLoginEnabled) as? Bool ?? false
        showDockIcon = defaults.object(forKey: Keys.showDockIcon) as? Bool ?? false
        trackingAggregationEnabled = defaults.object(forKey: Keys.trackingAggregationEnabled) as? Bool ?? Self.defaultTrackingAggregationEnabled
        minSessionDurationSeconds = defaults.object(forKey: Keys.minSessionDurationSeconds) as? Int ?? Self.defaultMinSessionDurationSeconds
        mergeGapSeconds = defaults.object(forKey: Keys.mergeGapSeconds) as? Int ?? Self.defaultMergeGapSeconds
        switchDebounceSeconds = defaults.object(forKey: Keys.switchDebounceSeconds) as? Int ?? Self.defaultSwitchDebounceSeconds
        rapidSwitchWindowSeconds = defaults.object(forKey: Keys.rapidSwitchWindowSeconds) as? Int ?? Self.defaultRapidSwitchWindowSeconds
        rapidSwitchMinHops = defaults.object(forKey: Keys.rapidSwitchMinHops) as? Int ?? Self.defaultRapidSwitchMinHops
        compactionEnabled = defaults.object(forKey: Keys.compactionEnabled) as? Bool ?? Self.defaultCompactionEnabled
        compactionLookbackDays = defaults.object(forKey: Keys.compactionLookbackDays) as? Int ?? Self.defaultCompactionLookbackDays
        lastCompactionDayKey = defaults.string(forKey: Keys.lastCompactionDayKey)
        if let timestamp = defaults.object(forKey: Keys.lastCompactionAt) as? Double {
            lastCompactionAt = Date(timeIntervalSince1970: timestamp)
        } else {
            lastCompactionAt = nil
        }
        lastCompactionMergedCount = defaults.object(forKey: Keys.lastCompactionMergedCount) as? Int ?? 0
        lastCompactionDroppedCount = defaults.object(forKey: Keys.lastCompactionDroppedCount) as? Int ?? 0
        idleDetectionEnabled = defaults.object(forKey: Keys.idleDetectionEnabled) as? Bool ?? Self.defaultIdleDetectionEnabled
        suppressIdleWhileMediaPlaying = defaults.object(forKey: Keys.suppressIdleWhileMediaPlaying) as? Bool ?? Self.defaultSuppressIdleWhileMediaPlaying
        idleThresholdSeconds = defaults.object(forKey: Keys.idleThresholdSeconds) as? Int ?? Self.defaultIdleThresholdSeconds
        idleCheckIntervalSeconds = defaults.object(forKey: Keys.idleCheckIntervalSeconds) as? Int ?? Self.defaultIdleCheckIntervalSeconds
        idleHysteresisCount = defaults.object(forKey: Keys.idleHysteresisCount) as? Int ?? Self.defaultIdleHysteresisCount
        idleResumeGraceSeconds = defaults.object(forKey: Keys.idleResumeGraceSeconds) as? Int ?? Self.defaultIdleResumeGraceSeconds
        idleSuppressedBundleIDs = defaults.stringArray(forKey: Keys.idleSuppressedBundleIDs) ?? Self.defaultIdleSuppressedBundleIDs
        includeIdleInTimeline = defaults.object(forKey: Keys.includeIdleInTimeline) as? Bool ?? true
        includeIdleInCharts = defaults.object(forKey: Keys.includeIdleInCharts) as? Bool ?? false
        countOverlaysInTotals = defaults.object(forKey: Keys.countOverlaysInTotals) as? Bool ?? Self.defaultCountOverlaysInTotals
        if let raw = defaults.string(forKey: Keys.dateRangeMode),
           let mode = DateRangeMode(rawValue: raw) {
            dateRangeMode = mode
        } else {
            dateRangeMode = .day
        }
        if let storedDebug = defaults.object(forKey: Keys.debugLoggingEnabled) as? Bool {
            debugLoggingEnabled = storedDebug
        } else {
            debugLoggingEnabled = Self.defaultDebugLoggingEnabled
        }
        telemetryEnabled = defaults.object(forKey: Keys.telemetryEnabled) as? Bool ?? false
        let storedDailyReviewReminderEnabled = defaults.object(forKey: Keys.dailyReviewReminderEnabled) as? Bool ?? false
        dailyReviewReminderEnabled = AppRuntime.uiTestDailyReviewReminderEnabled ?? storedDailyReviewReminderEnabled
        dailyReviewReminderTimeMinutes = Self.clampMinutesOfDay(defaults.object(forKey: Keys.dailyReviewReminderTimeMinutes) as? Int ?? 18 * 60)
        dailyReviewSystemNotificationEnabled = defaults.object(forKey: Keys.dailyReviewSystemNotificationEnabled) as? Bool ?? false
        trackingPaused = defaults.object(forKey: Keys.trackingPaused) as? Bool ?? false
        if let storedMode = defaults.string(forKey: Keys.quickMarkerMode),
           let mode = QuickMarkerMode(rawValue: storedMode) {
            quickMarkerMode = mode
        } else {
            quickMarkerMode = .point
        }
        if let storedAction = defaults.string(forKey: Keys.quickMarkerAction),
           let action = QuickMarkerAction(rawValue: storedAction) {
            quickMarkerAction = action
        } else {
            quickMarkerAction = .toggle
        }
        quickMarkerLastText = nil
        defaults.removeObject(forKey: Keys.quickMarkerLastText)
    }

    nonisolated deinit {}

    private enum Keys {
        static let onboardingCompleted = "onboarding.completed"
        static let acknowledgedArchiveRecoveryTransactionIDs =
            "archive.recovery.acknowledgedTransactionIDs"
        static let observedArchiveRecoveryTransactionIDs =
            "archive.recovery.observedTransactionIDs"
        static let lastArchiveRecoveryObservedAt =
            "archive.recovery.lastObservedAt"
        static let normalizationAdjustmentDayKey = "runtime.normalizationAdjustmentDayKey"
        static let autoMergedSegmentsToday = "runtime.autoMergedSegmentsToday"
        static let autoDroppedSegmentsToday = "runtime.autoDroppedSegmentsToday"
        static let idleSuppressionReceiptDayKey = "runtime.idleSuppressionReceiptDayKey"
        static let idleSuppressionReasonsSeenToday = "runtime.idleSuppressionReasonsSeenToday"
        static let ignoreChronicleSelf = "settings.ignoreChronicleSelf"
        static let windowTitleCaptureEnabled = "settings.windowTitleCaptureEnabled"
        static let windowTitlePrivacyMode = "settings.windowTitlePrivacyMode"
        static let windowTitleAllowedBundleIDs = "settings.windowTitleAllowedBundleIDs"
        static let legacyWindowTitleDenylist = "settings.windowTitle" + "Blocked" + "BundleIDs"
        static let accessibilityAuthorized = "settings.accessibilityAuthorized"
        static let quickMarkerMode = "settings.quickMarkerMode"
        static let quickMarkerAction = "settings.quickMarkerAction"
        static let quickMarkerLastText = "settings.quickMarkerLastText"
        static let launchAtLoginEnabled = "settings.launchAtLoginEnabled"
        static let showDockIcon = "settings.showDockIcon"
        static let trackingAggregationEnabled = "settings.trackingAggregationEnabled"
        static let minSessionDurationSeconds = "settings.minSessionDurationSeconds"
        static let mergeGapSeconds = "settings.mergeGapSeconds"
        static let switchDebounceSeconds = "settings.switchDebounceSeconds"
        static let rapidSwitchWindowSeconds = "settings.rapidSwitchWindowSeconds"
        static let rapidSwitchMinHops = "settings.rapidSwitchMinHops"
        static let compactionEnabled = "settings.compactionEnabled"
        static let compactionLookbackDays = "settings.compactionLookbackDays"
        static let lastCompactionDayKey = "settings.lastCompactionDayKey"
        static let lastCompactionAt = "settings.lastCompactionAt"
        static let lastCompactionMergedCount = "settings.lastCompactionMergedCount"
        static let lastCompactionDroppedCount = "settings.lastCompactionDroppedCount"
        static let idleDetectionEnabled = "settings.idleDetectionEnabled"
        static let suppressIdleWhileMediaPlaying = "settings.suppressIdleWhileMediaPlaying"
        static let idleThresholdSeconds = "settings.idleThresholdSeconds"
        static let idleCheckIntervalSeconds = "settings.idleCheckIntervalSeconds"
        static let idleHysteresisCount = "settings.idleHysteresisCount"
        static let idleResumeGraceSeconds = "settings.idleResumeGraceSeconds"
        static let idleSuppressedBundleIDs = "settings.idleSuppressedBundleIDs"
        static let includeIdleInTimeline = "settings.includeIdleInTimeline"
        static let includeIdleInCharts = "settings.includeIdleInCharts"
        static let countOverlaysInTotals = "settings.countOverlaysInTotals"
        static let dateRangeMode = "settings.dateRangeMode"
        static let debugLoggingEnabled = "settings.debugLoggingEnabled"
        static let telemetryEnabled = "settings.telemetryEnabled"
        static let dailyReviewReminderEnabled = "settings.dailyReviewReminderEnabled"
        static let dailyReviewReminderTimeMinutes = "settings.dailyReviewReminderTimeMinutes"
        static let dailyReviewSystemNotificationEnabled = "settings.dailyReviewSystemNotificationEnabled"
        static let trackingPaused = "settings.trackingPaused"
    }

    static let defaultWindowTitleCaptureEnabled = false
    static let defaultTrackingAggregationEnabled = true
    static let defaultMinSessionDurationSeconds = 5
    static let defaultMergeGapSeconds = 3
    static let defaultSwitchDebounceSeconds = 1
    static let defaultRapidSwitchWindowSeconds = 4
    static let defaultRapidSwitchMinHops = 3
    static let defaultCompactionEnabled = true
    static let defaultCompactionLookbackDays = 7
    static let defaultIdleDetectionEnabled = true
    static let defaultSuppressIdleWhileMediaPlaying = true
    static let defaultIdleThresholdSeconds = 300
    static let defaultIdleCheckIntervalSeconds = 3
    static let defaultIdleHysteresisCount = 2
    static let defaultIdleResumeGraceSeconds = 3
    static let defaultCountOverlaysInTotals = false

    var usesRecommendedTrackingSettings: Bool {
        trackingAggregationEnabled == Self.defaultTrackingAggregationEnabled &&
        minSessionDurationSeconds == Self.defaultMinSessionDurationSeconds &&
        mergeGapSeconds == Self.defaultMergeGapSeconds &&
        switchDebounceSeconds == Self.defaultSwitchDebounceSeconds &&
        rapidSwitchWindowSeconds == Self.defaultRapidSwitchWindowSeconds &&
        rapidSwitchMinHops == Self.defaultRapidSwitchMinHops &&
        compactionEnabled == Self.defaultCompactionEnabled &&
        compactionLookbackDays == Self.defaultCompactionLookbackDays &&
        idleDetectionEnabled == Self.defaultIdleDetectionEnabled &&
        suppressIdleWhileMediaPlaying == Self.defaultSuppressIdleWhileMediaPlaying &&
        idleThresholdSeconds == Self.defaultIdleThresholdSeconds &&
        idleCheckIntervalSeconds == Self.defaultIdleCheckIntervalSeconds &&
        idleHysteresisCount == Self.defaultIdleHysteresisCount &&
        idleResumeGraceSeconds == Self.defaultIdleResumeGraceSeconds &&
        countOverlaysInTotals == Self.defaultCountOverlaysInTotals
    }

    var currentCaptureTuningProfile: CaptureTuningProfile? {
        CaptureTuningProfile.allCases.first { matchesCaptureTuningProfile($0) }
    }

    func restoreRecommendedTrackingSettings() {
        trackingAggregationEnabled = Self.defaultTrackingAggregationEnabled
        minSessionDurationSeconds = Self.defaultMinSessionDurationSeconds
        mergeGapSeconds = Self.defaultMergeGapSeconds
        switchDebounceSeconds = Self.defaultSwitchDebounceSeconds
        rapidSwitchWindowSeconds = Self.defaultRapidSwitchWindowSeconds
        rapidSwitchMinHops = Self.defaultRapidSwitchMinHops
        compactionEnabled = Self.defaultCompactionEnabled
        compactionLookbackDays = Self.defaultCompactionLookbackDays
        idleDetectionEnabled = Self.defaultIdleDetectionEnabled
        suppressIdleWhileMediaPlaying = Self.defaultSuppressIdleWhileMediaPlaying
        idleThresholdSeconds = Self.defaultIdleThresholdSeconds
        idleCheckIntervalSeconds = Self.defaultIdleCheckIntervalSeconds
        idleHysteresisCount = Self.defaultIdleHysteresisCount
        idleResumeGraceSeconds = Self.defaultIdleResumeGraceSeconds
        countOverlaysInTotals = Self.defaultCountOverlaysInTotals
    }

    func focusTimelineRange(
        title: String,
        startTime: Int64,
        endTime: Int64,
        source: TimelineFocusSource = .insights
    ) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard endTime > startTime else {
            timelineFocusRange = nil
            return
        }

        timelineFocusRange = TimelineFocusRange(
            title: trimmedTitle,
            startTime: startTime,
            endTime: endTime,
            source: source
        )
    }

    func clearTimelineFocusRange() {
        timelineFocusRange = nil
    }

    func applyCaptureTuningProfile(_ profile: CaptureTuningProfile) {
        switch profile {
        case .balanced:
            restoreRecommendedTrackingSettings()
        case .batterySaver:
            applyCaptureTuningValues(
                trackingAggregationEnabled: true,
                minSessionDurationSeconds: 15,
                mergeGapSeconds: 5,
                switchDebounceSeconds: 2,
                rapidSwitchWindowSeconds: 6,
                rapidSwitchMinHops: 4,
                compactionEnabled: true,
                compactionLookbackDays: 14,
                idleDetectionEnabled: true,
                suppressIdleWhileMediaPlaying: true,
                idleThresholdSeconds: 420,
                idleCheckIntervalSeconds: 8,
                idleHysteresisCount: 3,
                idleResumeGraceSeconds: 5,
                countOverlaysInTotals: false
            )
        case .detailedReview:
            applyCaptureTuningValues(
                trackingAggregationEnabled: true,
                minSessionDurationSeconds: 2,
                mergeGapSeconds: 1,
                switchDebounceSeconds: 0,
                rapidSwitchWindowSeconds: 3,
                rapidSwitchMinHops: 2,
                compactionEnabled: true,
                compactionLookbackDays: 3,
                idleDetectionEnabled: true,
                suppressIdleWhileMediaPlaying: true,
                idleThresholdSeconds: 180,
                idleCheckIntervalSeconds: 2,
                idleHysteresisCount: 1,
                idleResumeGraceSeconds: 1,
                countOverlaysInTotals: true
            )
        }
    }

    func matchesCaptureTuningProfile(_ profile: CaptureTuningProfile) -> Bool {
        switch profile {
        case .balanced:
            return usesRecommendedTrackingSettings
        case .batterySaver:
            return captureTuningValuesMatch(
                trackingAggregationEnabled: true,
                minSessionDurationSeconds: 15,
                mergeGapSeconds: 5,
                switchDebounceSeconds: 2,
                rapidSwitchWindowSeconds: 6,
                rapidSwitchMinHops: 4,
                compactionEnabled: true,
                compactionLookbackDays: 14,
                idleDetectionEnabled: true,
                suppressIdleWhileMediaPlaying: true,
                idleThresholdSeconds: 420,
                idleCheckIntervalSeconds: 8,
                idleHysteresisCount: 3,
                idleResumeGraceSeconds: 5,
                countOverlaysInTotals: false
            )
        case .detailedReview:
            return captureTuningValuesMatch(
                trackingAggregationEnabled: true,
                minSessionDurationSeconds: 2,
                mergeGapSeconds: 1,
                switchDebounceSeconds: 0,
                rapidSwitchWindowSeconds: 3,
                rapidSwitchMinHops: 2,
                compactionEnabled: true,
                compactionLookbackDays: 3,
                idleDetectionEnabled: true,
                suppressIdleWhileMediaPlaying: true,
                idleThresholdSeconds: 180,
                idleCheckIntervalSeconds: 2,
                idleHysteresisCount: 1,
                idleResumeGraceSeconds: 1,
                countOverlaysInTotals: true
            )
        }
    }

    private func applyCaptureTuningValues(
        trackingAggregationEnabled: Bool,
        minSessionDurationSeconds: Int,
        mergeGapSeconds: Int,
        switchDebounceSeconds: Int,
        rapidSwitchWindowSeconds: Int,
        rapidSwitchMinHops: Int,
        compactionEnabled: Bool,
        compactionLookbackDays: Int,
        idleDetectionEnabled: Bool,
        suppressIdleWhileMediaPlaying: Bool,
        idleThresholdSeconds: Int,
        idleCheckIntervalSeconds: Int,
        idleHysteresisCount: Int,
        idleResumeGraceSeconds: Int,
        countOverlaysInTotals: Bool
    ) {
        self.trackingAggregationEnabled = trackingAggregationEnabled
        self.minSessionDurationSeconds = minSessionDurationSeconds
        self.mergeGapSeconds = mergeGapSeconds
        self.switchDebounceSeconds = switchDebounceSeconds
        self.rapidSwitchWindowSeconds = rapidSwitchWindowSeconds
        self.rapidSwitchMinHops = rapidSwitchMinHops
        self.compactionEnabled = compactionEnabled
        self.compactionLookbackDays = compactionLookbackDays
        self.idleDetectionEnabled = idleDetectionEnabled
        self.suppressIdleWhileMediaPlaying = suppressIdleWhileMediaPlaying
        self.idleThresholdSeconds = idleThresholdSeconds
        self.idleCheckIntervalSeconds = idleCheckIntervalSeconds
        self.idleHysteresisCount = idleHysteresisCount
        self.idleResumeGraceSeconds = idleResumeGraceSeconds
        self.countOverlaysInTotals = countOverlaysInTotals
    }

    private func captureTuningValuesMatch(
        trackingAggregationEnabled: Bool,
        minSessionDurationSeconds: Int,
        mergeGapSeconds: Int,
        switchDebounceSeconds: Int,
        rapidSwitchWindowSeconds: Int,
        rapidSwitchMinHops: Int,
        compactionEnabled: Bool,
        compactionLookbackDays: Int,
        idleDetectionEnabled: Bool,
        suppressIdleWhileMediaPlaying: Bool,
        idleThresholdSeconds: Int,
        idleCheckIntervalSeconds: Int,
        idleHysteresisCount: Int,
        idleResumeGraceSeconds: Int,
        countOverlaysInTotals: Bool
    ) -> Bool {
        self.trackingAggregationEnabled == trackingAggregationEnabled &&
        self.minSessionDurationSeconds == minSessionDurationSeconds &&
        self.mergeGapSeconds == mergeGapSeconds &&
        self.switchDebounceSeconds == switchDebounceSeconds &&
        self.rapidSwitchWindowSeconds == rapidSwitchWindowSeconds &&
        self.rapidSwitchMinHops == rapidSwitchMinHops &&
        self.compactionEnabled == compactionEnabled &&
        self.compactionLookbackDays == compactionLookbackDays &&
        self.idleDetectionEnabled == idleDetectionEnabled &&
        self.suppressIdleWhileMediaPlaying == suppressIdleWhileMediaPlaying &&
        self.idleThresholdSeconds == idleThresholdSeconds &&
        self.idleCheckIntervalSeconds == idleCheckIntervalSeconds &&
        self.idleHysteresisCount == idleHysteresisCount &&
        self.idleResumeGraceSeconds == idleResumeGraceSeconds &&
        self.countOverlaysInTotals == countOverlaysInTotals
    }

    private static var defaultDebugLoggingEnabled: Bool {
#if DEBUG
        return true
#else
        return false
#endif
    }

    private static var defaultIdleSuppressedBundleIDs: [String] {
        [
            "com.apple.Safari",
            "com.google.Chrome",
            "com.microsoft.edgemac",
            "org.mozilla.firefox",
            "com.apple.QuickTimePlayerX",
            "org.videolan.vlc",
            "com.colliderli.iina",
            "com.apple.Preview",
            "com.apple.iWork.Keynote",
            "com.microsoft.Powerpoint",
            "us.zoom.xos",
            "com.microsoft.teams",
            "com.microsoft.teams2"
        ]
    }

    /// Publishes only authenticated SQLCipher rollback terminals that have not
    /// been explicitly acknowledged. Returning true lets the app bring the
    /// non-modal recovery surface forward exactly when a new notice appears.
    @discardableResult
    func presentArchiveRecoveryNotice(
        transactionIDs: [String],
        observedAt: Date = Date()
    ) -> Bool {
        let authenticated = Set(
            transactionIDs.filter(Self.isCanonicalRecoveryTransactionID)
        )
        let newlyObserved = authenticated
            .subtracting(observedArchiveRecoveryTransactionIDs)
        if !newlyObserved.isEmpty {
            observedArchiveRecoveryTransactionIDs.formUnion(newlyObserved)
            archiveRecoveryObservedCount = observedArchiveRecoveryTransactionIDs.count
            lastArchiveRecoveryObservedAt = observedAt
            defaults.set(
                observedArchiveRecoveryTransactionIDs.sorted(),
                forKey: Keys.observedArchiveRecoveryTransactionIDs
            )
            defaults.set(
                observedAt.timeIntervalSince1970,
                forKey: Keys.lastArchiveRecoveryObservedAt
            )
        }
        let pending = authenticated
            .subtracting(acknowledgedArchiveRecoveryTransactionIDs)
            .sorted()
        guard !pending.isEmpty else {
            archiveRecoveryNotice = nil
            return false
        }
        let notice = ArchiveRecoveryNotice(transactionIDs: pending)
        guard archiveRecoveryNotice != notice else { return false }
        archiveRecoveryNotice = notice
        return true
    }

    /// The ID comparison prevents a delayed action from an older window from
    /// dismissing a newer recovery event that arrived in the meantime.
    func dismissArchiveRecoveryNotice(id: String) {
        guard let notice = archiveRecoveryNotice,
              notice.id == id else { return }
        acknowledgedArchiveRecoveryTransactionIDs.formUnion(notice.transactionIDs)
        defaults.set(
            acknowledgedArchiveRecoveryTransactionIDs.sorted(),
            forKey: Keys.acknowledgedArchiveRecoveryTransactionIDs
        )
        archiveRecoveryNotice = nil
    }

    func clearArchiveRecoveryNotice() {
        archiveRecoveryNotice = nil
    }

    func shouldAnnounceArchiveRecoveryNotice(id: String) -> Bool {
        announcedArchiveRecoveryNoticeIDs.insert(id).inserted
    }

    nonisolated private static func isCanonicalRecoveryTransactionID(_ value: String) -> Bool {
        UUID(uuidString: value)?.uuidString == value
    }

    static func makeTestInstance(defaults: UserDefaults) -> AppState {
        AppState(defaults: defaults)
    }

    func recordNormalizationAdjustment(
        merged: Int,
        dropped: Int,
        at date: Date = Date()
    ) {
        let safeMerged = max(0, merged)
        let safeDropped = max(0, dropped)
        guard safeMerged > 0 || safeDropped > 0 else { return }

        resetNormalizationAdjustmentDayIfNeeded(for: date)

        autoMergedSegmentsToday = Self.saturatedAdd(autoMergedSegmentsToday, safeMerged)
        autoDroppedSegmentsToday = Self.saturatedAdd(autoDroppedSegmentsToday, safeDropped)
    }

    func normalizationAdjustmentCounts(
        at date: Date = Date()
    ) -> (merged: Int, dropped: Int) {
        resetNormalizationAdjustmentDayIfNeeded(for: date)
        return (autoMergedSegmentsToday, autoDroppedSegmentsToday)
    }

    func recordIdleSuppressionReasons(
        _ reasons: [IdleSuppressionReason],
        at date: Date = Date()
    ) {
        resetIdleSuppressionReceiptDayIfNeeded(for: date)
        let next = idleSuppressionReasonsSeenToday.union(reasons)
        guard next != idleSuppressionReasonsSeenToday else { return }
        idleSuppressionReasonsSeenToday = next
    }

    func idleSuppressionReasonsSeen(
        at date: Date = Date()
    ) -> [IdleSuppressionReason] {
        resetIdleSuppressionReceiptDayIfNeeded(for: date)
        return IdleSuppressionReason.allCases.filter {
            idleSuppressionReasonsSeenToday.contains($0)
        }
    }

    private func resetNormalizationAdjustmentDayIfNeeded(for date: Date) {
        let dayKey = Self.normalizationDayKey(for: date)
        guard normalizationAdjustmentDayKey != dayKey else { return }
        normalizationAdjustmentDayKey = dayKey
        autoMergedSegmentsToday = 0
        autoDroppedSegmentsToday = 0
    }

    private func resetIdleSuppressionReceiptDayIfNeeded(for date: Date) {
        let dayKey = Self.normalizationDayKey(for: date)
        guard idleSuppressionReceiptDayKey != dayKey else { return }
        idleSuppressionReceiptDayKey = dayKey
        idleSuppressionReasonsSeenToday = []
    }

    private static func normalizationDayKey(for date: Date) -> String {
        let components = Calendar.current.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    private static func saturatedAdd(_ lhs: Int, _ rhs: Int) -> Int {
        guard rhs <= Int.max - lhs else { return Int.max }
        return lhs + rhs
    }

    private static func clampMinutesOfDay(_ value: Int) -> Int {
        Swift.min(Swift.max(0, value), 23 * 60 + 59)
    }
}

private nonisolated struct TelemetryPayload: Codable {
    let generatedAt: String
    let appVersion: String
    let appBuild: String
    let telemetryEnabled: Bool
    let counters: [String: Int]
}

nonisolated final class TelemetryService: @unchecked Sendable {
    static let shared = TelemetryService()

    private let queue = DispatchQueue(label: "com.chronicle.telemetry", qos: .utility)
    private let defaults: UserDefaults

    private init(defaults: UserDefaults = AppRuntime.configuredDefaults()) {
        self.defaults = defaults
    }

    func increment(_ key: String, by delta: Int = 1) {
        guard delta != 0 else { return }
        queue.async {
            guard self.defaults.bool(forKey: Self.telemetryEnabledDefaultsKey) else { return }
            let fullKey = Self.counterKeyPrefix + key
            let current = self.defaults.integer(forKey: fullKey)
            self.defaults.set(max(0, current + delta), forKey: fullKey)
        }
    }

    func exportJSON(completion: @escaping (Result<Data, Error>) -> Void) {
        queue.async {
            do {
                let payload = TelemetryPayload(
                    generatedAt: Self.iso8601String(for: Date()),
                    appVersion: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0",
                    appBuild: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0",
                    telemetryEnabled: self.defaults.bool(forKey: Self.telemetryEnabledDefaultsKey),
                    counters: self.readCounters()
                )
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                let data = try encoder.encode(payload)
                completion(.success(data))
            } catch {
                completion(.failure(error))
            }
        }
    }

    static func defaultFileName(for date: Date = Date()) -> String {
        "chronicle-telemetry-\(fileTimestampFormatter.string(from: date)).json"
    }

    private func readCounters() -> [String: Int] {
        var counters: [String: Int] = [:]
        for key in Self.counterKeys {
            counters[key] = defaults.integer(forKey: Self.counterKeyPrefix + key)
        }
        return counters
    }

    private static let counterKeyPrefix = "telemetry.counter."
    private static let telemetryEnabledDefaultsKey = "settings.telemetryEnabled"
    private static func iso8601String(for date: Date) -> String {
        iso8601Formatter.string(from: date)
    }

    private static let iso8601Formatter: ISO8601DateFormatter = {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter
    }()

    private static let fileTimestampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        return formatter
    }()

    private static let counterKeys: [String] = [
        "app_launch",
        "onboarding_started",
        "popover_opened",
        "dashboard_opened",
        "preferences_opened",
        "support_opened",
        "onboarding_completed",
        "onboarding_skipped",
        "menu_export_daily_success",
        "menu_export_daily_failure",
        "menu_export_daily_clicked",
        "export_daily_success",
        "export_daily_failure",
        "export_daily_clicked",
        "export_daily_copy_clicked",
        "export_weekly_success",
        "export_weekly_failure",
        "export_weekly_clicked",
        "export_weekly_copy_clicked",
        "export_csv_success",
        "export_csv_failure",
        "export_csv_clicked",
        "export_timesheet_success",
        "export_timesheet_failure",
        "export_timesheet_clicked",
        "export_folder_set_daily",
        "export_folder_set_weekly",
        "export_folder_set_csv",
        "quick_marker_opened",
        "marker_point_created",
        "marker_span_started",
        "marker_span_stopped",
        "tag_created",
        "wizard_opened",
        "wizard_applied",
        "rule_created_from_context",
        "window_title_capture_enabled",
        "accessibility_permission_prompted",
        "accessibility_permission_granted",
        "daily_review_reminder_shown",
        "daily_review_notification_sent",
        "daily_review_notification_opened",
        "support_identity_copied",
        "diagnostics_export_success",
        "diagnostics_export_failure",
        "feedback_bundle_success",
        "feedback_bundle_failure",
        "telemetry_export_success",
        "telemetry_export_failure",
        "capture_write_failure",
        "check_updates_opened",
        "releases_page_opened"
    ]

#if DEBUG
    static var counterKeysForTesting: [String] {
        counterKeys
    }
#endif
}

final class RuntimePerformanceMonitor {
    static let shared = RuntimePerformanceMonitor()

    struct Token {
        fileprivate let kind: Kind
        fileprivate let startedAt: DispatchTime
    }

    fileprivate enum Kind {
        case dbWrite
        case captureWrite
        case aggregation
    }

    private let queue = DispatchQueue(label: "com.chronicle.runtime-performance")
    private let maxSamples = 120
    private let snapshotPublisher: (RuntimePerformanceSnapshot) -> Void

    private var dbWriteBacklog = 0
    private var dbWriteSamples: [Int] = []
    private var captureWriteBacklog = 0
    private var captureWriteSamples: [Int] = []
    private var captureWriteFailureCount = 0
    private var captureProjectionFailureCount = 0
    private var aggregationBacklog = 0
    private var aggregationSamples: [Int] = []

    private init(
        snapshotPublisher: @escaping (RuntimePerformanceSnapshot) -> Void = { snapshot in
            DispatchQueue.main.async {
                AppState.shared.runtimePerformance = snapshot
            }
        }
    ) {
        self.snapshotPublisher = snapshotPublisher
    }

    #if DEBUG
    static func makeTestInstance() -> RuntimePerformanceMonitor {
        RuntimePerformanceMonitor(snapshotPublisher: { _ in })
    }
    #endif

    func beginDBWrite() -> Token {
        let token = Token(kind: .dbWrite, startedAt: .now())
        queue.async {
            self.dbWriteBacklog += 1
            self.publishLocked()
        }
        return token
    }

    func endDBWrite(_ token: Token) {
        complete(token)
    }

    /// Measures the user-visible capture delivery path from submission until the
    /// encrypted RawEvents insert finishes. It intentionally excludes event
    /// contents and records only bounded, in-memory operational aggregates.
    func beginCaptureWrite() -> Token {
        let token = Token(kind: .captureWrite, startedAt: .now())
        queue.async {
            self.captureWriteBacklog += 1
        }
        return token
    }

    func endCaptureWrite(_ token: Token, succeeded: Bool) {
        complete(token, succeeded: succeeded)
    }

    /// Records a durable RawEvent whose Activity projection could not be
    /// inserted or given its correct boundary. This launch-scoped signal must
    /// only be used for visible Timeline/Review loss, not optional enrichment
    /// such as tag resolution.
    func recordCaptureProjectionFailure() {
        queue.async {
            self.captureProjectionFailureCount += 1
            self.publishLocked()
        }
    }

    func beginAggregation() -> Token {
        let token = Token(kind: .aggregation, startedAt: .now())
        queue.async {
            self.aggregationBacklog += 1
            self.publishLocked()
        }
        return token
    }

    func endAggregation(_ token: Token) {
        complete(token)
    }

    private func complete(_ token: Token, succeeded: Bool = true) {
        let elapsedMs = elapsedMilliseconds(since: token.startedAt)
        queue.async {
            var shouldPublish = true
            switch token.kind {
            case .dbWrite:
                self.dbWriteBacklog = max(0, self.dbWriteBacklog - 1)
                self.append(elapsedMs, into: &self.dbWriteSamples)
            case .captureWrite:
                self.captureWriteBacklog = max(0, self.captureWriteBacklog - 1)
                self.append(elapsedMs, into: &self.captureWriteSamples)
                if !succeeded {
                    self.captureWriteFailureCount += 1
                }
                // Raw-event inserts are also DB writes. Their paired DB token
                // publishes the combined snapshot, avoiding duplicate UI work.
                shouldPublish = false
            case .aggregation:
                self.aggregationBacklog = max(0, self.aggregationBacklog - 1)
                self.append(elapsedMs, into: &self.aggregationSamples)
            }
            if shouldPublish {
                self.publishLocked()
            }
        }
    }

    private func append(_ value: Int, into samples: inout [Int]) {
        samples.append(max(0, value))
        if samples.count > maxSamples {
            samples.removeFirst(samples.count - maxSamples)
        }
    }

    private func elapsedMilliseconds(since start: DispatchTime) -> Int {
        let now = DispatchTime.now()
        let nanos = now.uptimeNanoseconds &- start.uptimeNanoseconds
        return Int(nanos / 1_000_000)
    }

    private func publishLocked() {
        snapshotPublisher(snapshotLocked())
    }

    /// Returns a queue-consistent snapshot for diagnostics. Health checks use
    /// this instead of waiting for the main-thread presentation copy to catch up.
    func currentSnapshot() -> RuntimePerformanceSnapshot {
        queue.sync {
            snapshotLocked()
        }
    }

    private func snapshotLocked() -> RuntimePerformanceSnapshot {
        RuntimePerformanceSnapshot(
            dbWriteBacklog: dbWriteBacklog,
            dbWriteLastLatencyMs: dbWriteSamples.last ?? 0,
            dbWriteAverageLatencyMs: average(dbWriteSamples),
            dbWriteMaxLatencyMs: dbWriteSamples.max() ?? 0,
            dbWriteSampleCount: dbWriteSamples.count,
            captureWriteBacklog: captureWriteBacklog,
            captureWriteLastLatencyMs: captureWriteSamples.last ?? 0,
            captureWriteAverageLatencyMs: average(captureWriteSamples),
            captureWriteMaxLatencyMs: captureWriteSamples.max() ?? 0,
            captureWriteSampleCount: captureWriteSamples.count,
            captureWriteFailureCount: captureWriteFailureCount,
            captureProjectionFailureCount: captureProjectionFailureCount,
            aggregationBacklog: aggregationBacklog,
            aggregationLastLatencyMs: aggregationSamples.last ?? 0,
            aggregationAverageLatencyMs: average(aggregationSamples),
            aggregationMaxLatencyMs: aggregationSamples.max() ?? 0,
            aggregationSampleCount: aggregationSamples.count
        )
    }

    private func average(_ values: [Int]) -> Int {
        guard !values.isEmpty else { return 0 }
        let total = values.reduce(0, +)
        return total / values.count
    }
}
