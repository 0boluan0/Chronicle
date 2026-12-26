//
//  AppDelegate.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import AppKit
import Combine
import SwiftUI
import UserNotifications

extension Notification.Name {
    static let chronicleRetryArchiveStartup = Notification.Name("ChronicleRetryArchiveStartup")
    static let chronicleArchiveDidBecomeAvailable = Notification.Name("ChronicleArchiveDidBecomeAvailable")
    static let chroniclePrepareForArchiveWipe = Notification.Name("ChroniclePrepareForArchiveWipe")
}

enum RuntimeServiceActivationPolicy {
    static func shouldStartRuntime(
        archiveReady: Bool,
        runtimeServicesDisabled: Bool
    ) -> Bool {
        archiveReady && !runtimeServicesDisabled
    }

    static func shouldStartActivityTracking(
        onboardingCompleted: Bool,
        runtimeServicesDisabled: Bool
    ) -> Bool {
        onboardingCompleted && !runtimeServicesDisabled
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private lazy var appState = AppState.shared
    private lazy var activityTracker = ActivityTracker.shared
    private lazy var languageManager = AppLanguageManager.shared
    private lazy var shortcutSettings = QuickCaptureShortcutSettings.shared
    private let popover = NSPopover()
    private var statusItem: NSStatusItem?
    private var uiTestPopoverWindow: NSWindow?
    private var uiTestQuickMarkerWindow: NSWindow?
    private let statusMenu = NSMenu()
    private var dayChangeObserver: NSObjectProtocol?
    private var appActiveObserver: NSObjectProtocol?
    private var openPopoverObserver: NSObjectProtocol?
    private var retryArchiveObserver: NSObjectProtocol?
    private var prepareArchiveWipeObserver: NSObjectProtocol?
    private var languageCancellable: AnyCancellable?
    private var shortcutSettingsCancellable: AnyCancellable?
    private var onboardingCompletedCancellable: AnyCancellable?
    private var captureRuntimeCancellable: AnyCancellable?
    private var trackingStatusMenuItem: NSMenuItem?
    private var dashboardItem: NSMenuItem?
    private var quickMarkerItem: NSMenuItem?
    private var manualWorkItem: NSMenuItem?
    private var preferencesItem: NSMenuItem?
    private var integrationsItem: NSMenuItem?
    private var welcomeItem: NSMenuItem?
    private var pauseTrackingItem: NSMenuItem?
    private var quitItem: NSMenuItem?
    private var trackingPausedCancellable: AnyCancellable?
    private var reviewReminderTimer: Timer?
    private var runtimeServicesStarted = false
    private var activityTrackingStarted = false
    private var archiveInitializationInProgress = false
    private var archiveLifecycleGeneration: UInt64 = 0
    private var archiveShutdownRequested = false
    private var rejectedDuplicateLaunch = false
    private var applicationLaunchConfigured = false
    private var applicationTerminationReplyPending = false
    private var archiveStartupRecoveryController: ArchiveStartupRecoveryWindowController?
    #if DEBUG
    private var uiTestRuntimeFixtureWorkItem: DispatchWorkItem?
    private var uiTestRuntimeFixtureAttemptCount = 0
    private var uiTestRuntimeFixtureInjectionCompleted = false
    #endif
    private var isRunningUnitTests: Bool {
        AppRuntime.isRunningUnitTests
    }

    // All windows, including setup and recovery, are explicitly routed after
    // the startup election. A login item should stay in the menu bar.
    func applicationShouldOpenUntitledFile(_ sender: NSApplication) -> Bool { false }

    func applicationWillFinishLaunching(_ notification: Notification) {
        #if DEBUG
        // A process-local appearance also covers AppKit sheets and popovers.
        if AppRuntime.isUITestMode {
            switch ProcessInfo.processInfo.environment["CHRONICLE_UI_TEST_APPEARANCE"] {
            case "dark": NSApp.appearance = NSAppearance(named: .darkAqua)
            case "light": NSApp.appearance = NSAppearance(named: .aqua)
            default: break
            }
        }
        #endif
        guard AppRuntime.enforcesSingleApplicationInstance,
              let bundleIdentifier = Bundle.main.bundleIdentifier else {
            return
        }

        let currentApplication = NSRunningApplication.current
        let currentProcessIdentifier = currentApplication.processIdentifier
        var runningApplications = NSRunningApplication.runningApplications(
            withBundleIdentifier: bundleIdentifier
        )
        if !runningApplications.contains(where: {
            $0.processIdentifier == currentProcessIdentifier
        }) {
            runningApplications.append(currentApplication)
        }

        let eligibleApplications = runningApplications.filter {
            !$0.isTerminated && $0.processIdentifier > 0
        }
        let candidates = eligibleApplications.map {
            AppRuntime.RunningApplicationCandidate(
                processIdentifier: $0.processIdentifier,
                launchDate: $0.launchDate
            )
        }
        guard let canonicalCandidate = AppRuntime.canonicalRunningApplication(from: candidates),
              canonicalCandidate.processIdentifier != currentProcessIdentifier,
              let canonicalApplication = eligibleApplications.first(where: {
                  $0.processIdentifier == canonicalCandidate.processIdentifier
              }),
              !canonicalApplication.isTerminated else {
            return
        }

        // No archive, capture producer, projection service, hot key, or notification observer has
        // started at applicationWillFinishLaunching. Mark the duplicate before termination so the
        // termination callback cannot instantiate or drain those services on this process.
        rejectedDuplicateLaunch = true
        _ = canonicalApplication.activate(options: [])
        NSApp.terminate(nil)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard !rejectedDuplicateLaunch else { return }
        ArchiveStartupCoordinator.shared.prepare { [weak self] disposition in
            self?.handleArchiveStartupDisposition(disposition)
        }
    }

    private func handleArchiveStartupDisposition(_ disposition: ArchiveStartupDisposition) {
        guard !rejectedDuplicateLaunch, !applicationTerminationReplyPending else { return }
        switch disposition {
        case .ready:
            dismissArchiveStartupRecovery()
            completeApplicationLaunchAfterArchiveStartup()
        case .interruptedWipeCompleted:
            dismissArchiveStartupRecovery()
            NSApp.terminate(nil)
        case .blocked:
            presentArchiveStartupRecovery()
        }
    }

    private func presentArchiveStartupRecovery() {
        let coordinator = ArchiveStartupCoordinator.shared
        let failure = coordinator.failure ?? ArchiveStartupFailure(
            stage: .archivePreparationFailed,
            attemptNumber: 1,
            occurredAt: Date(),
            portableArchiveRecoveryOffered: false
        )
        if let controller = archiveStartupRecoveryController {
            controller.updateAfterBlockedRetry(failure)
            return
        }

        let controller = ArchiveStartupRecoveryWindowController(
            failure: failure,
            diagnosticsExportHandler: { url, currentFailure in
                try Self.exportArchiveStartupDiagnostics(
                    failure: currentFailure,
                    to: url
                )
            },
            retryHandler: { [weak self] in
                ArchiveStartupCoordinator.shared.prepare { [weak self] retryDisposition in
                    self?.handleArchiveStartupDisposition(retryDisposition)
                }
            },
            quitHandler: {
                NSApp.terminate(nil)
            }
        )
        archiveStartupRecoveryController = controller
        controller.present()
    }

    private func dismissArchiveStartupRecovery() {
        archiveStartupRecoveryController?.dismissForCompletedStartup()
        archiveStartupRecoveryController = nil
    }

    /// Builds and writes the small, allowlisted bootstrap payload without consulting Chronicle's
    /// defaults-backed language, logging, health, report, telemetry, or application-state services.
    nonisolated private static func exportArchiveStartupDiagnostics(
        failure: ArchiveStartupFailure,
        to destinationURL: URL
    ) throws {
        let operatingSystem = ProcessInfo.processInfo.operatingSystemVersion
        let metadata = ArchiveStartupDiagnosticsMetadata(
            generatedAt: Date(),
            appVersion: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleShortVersionString"
            ) as? String ?? "unknown",
            appBuild: Bundle.main.object(
                forInfoDictionaryKey: "CFBundleVersion"
            ) as? String ?? "unknown",
            bundleIdentifier: Bundle.main.bundleIdentifier ?? "unknown",
            operatingSystemMajorVersion: operatingSystem.majorVersion,
            operatingSystemMinorVersion: operatingSystem.minorVersion,
            operatingSystemPatchVersion: operatingSystem.patchVersion,
            isSandboxed: AppRuntime.isAppSandboxed
        )
        let stageCode: ArchiveStartupDiagnosticsStageCode
        switch failure.stage {
        case .criticalOperationUnavailable:
            stageCode = .criticalOperationUnavailable
        case .invalidTestFixture:
            stageCode = .invalidIsolatedRuntimeRequest
        case .wipeMarkerUnavailable:
            stageCode = .stableMarkerReadFailed
        case .archivePreparationFailed:
            stageCode = .archivePreparationFailed
        }
        let context = ArchiveStartupDiagnosticsContext(
            stageCode: stageCode,
            attempt: failure.attemptNumber,
            portableRecoveryOffered: failure.portableArchiveRecoveryOffered
        )
        let payload = try ArchiveStartupDiagnosticsEncoder.encode(
            metadata: metadata,
            context: context
        )
        try ArchiveStartupDiagnosticsSafeWriter().write(payload, to: destinationURL)
    }

    private func completeApplicationLaunchAfterArchiveStartup() {
        guard !applicationLaunchConfigured else { return }
        applicationLaunchConfigured = true
        _ = AppRuntime.prepareUITestDefaultsIfNeeded()
        if AppRuntime.isRunningUnitTests && !AppRuntime.isUITestMode {
            AppLogger.log("Unit test launch: app services skipped", category: "app")
            return
        }
        configureActivationPolicyUpdates()
        if !AppRuntime.isUITestMode {
            configurePopover()
            configureStatusItem()
        }
        configureLanguageUpdates()
        configureQuickCaptureShortcutUpdates()
        configureTrackingPauseUpdates()
        configureCaptureRuntimeUpdates()
        configureOnboardingCompletionUpdates()
        configureAppNotifications()
        LaunchAtLoginManager.shared.syncAppState(appState)
        AccessibilityPermissionManager.shared.syncAppState(appState)
        TelemetryService.shared.increment("app_launch")
        if AppRuntime.disablesRuntimeServices {
            if AppRuntime.uiTestForcesArchiveStartupFailure {
                appState.archiveReady = false
                appState.archiveStartupErrorMessage = UserFacingErrorMessage.message(
                    for: DatabaseError.migrationFailed("UI_TEST_MIGRATION_SENTINEL")
                )
            } else {
                appState.archiveReady = true
                appState.archiveStartupErrorMessage = nil
            }
            _ = appState.presentArchiveRecoveryNotice(
                transactionIDs: AppRuntime.uiTestArchiveRecoveryNoticeTransactionIDs
            )
            applyUITestIdleSuppressionFixtureIfNeeded()
            updateDynamicStatusMenuItems()
            updateStatusItemAppearance()
            AppLogger.log("Test mode launch: runtime services disabled", category: "app")
            openInitialRouteIfNeeded()
        } else {
            openInitialRouteIfNeeded()
            initializeArchiveAndStartRuntimeServices()
        }
        AppLogger.log("App launched")
    }

    private func applyUITestIdleSuppressionFixtureIfNeeded() {
        guard let reason = AppRuntime.uiTestIdleSuppressionReason else { return }
        appState.currentActiveAppName = "Video Player"
        appState.idleRuntime.updateSuppression(
            mediaPlaying: reason == "media" || reason == "all",
            frontmostAllowed: reason == "allowedApp" || reason == "all",
            resumeGrace: reason == "resumeGrace" || reason == "all"
        )
        appState.recordIdleSuppressionReasons(
            appState.idleRuntime.status.activeSuppressionReasons
        )
    }

    func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard !rejectedDuplicateLaunch else { return .terminateNow }
        if ArchiveCriticalOperationCoordinator.shared
            .permitsImmediateUnconditionalTermination {
            if applicationTerminationReplyPending {
                applicationTerminationReplyPending = false
                sender.reply(toApplicationShouldTerminate: true)
                // The existing deferred request has just been answered. If a
                // second termination query re-entered while it was pending,
                // do not create another terminateLater reply obligation.
                return .terminateNow
            }
            return .terminateNow
        }
        guard !applicationTerminationReplyPending else { return .terminateLater }

        if ArchiveCriticalOperationCoordinator.shared.requestTerminationWhenIdle({
            [weak self, weak sender] in
            guard let self, let sender,
                  self.applicationTerminationReplyPending else { return }
            if ArchiveCriticalOperationCoordinator.shared
                .permitsImmediateUnconditionalTermination {
                self.applicationTerminationReplyPending = false
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            guard ArchiveStartupCoordinator.shared
                .permitsLocalStateInitialization else {
                self.applicationTerminationReplyPending = false
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            _ = self.requestProtectedTermination(
                sender,
                replyWasAlreadyDeferred: true
            )
        }) {
            applicationTerminationReplyPending = true
            return .terminateLater
        }

        if ArchiveCriticalOperationCoordinator.shared
            .permitsImmediateUnconditionalTermination {
            return .terminateNow
        }
        guard ArchiveStartupCoordinator.shared.permitsLocalStateInitialization else {
            return .terminateNow
        }
        return requestProtectedTermination(sender, replyWasAlreadyDeferred: false)
    }

    private func requestProtectedTermination(
        _ sender: NSApplication,
        replyWasAlreadyDeferred: Bool
    ) -> NSApplication.TerminateReply {
        let rejectTermination: () -> Void = { [weak self, weak sender] in
            guard let self, let sender,
                  self.applicationTerminationReplyPending else { return }
            self.applicationTerminationReplyPending = false
            if ArchiveCriticalOperationCoordinator.shared
                .permitsImmediateUnconditionalTermination {
                sender.reply(toApplicationShouldTerminate: true)
                return
            }
            ArchiveCriticalOperationCoordinator.shared.cancelTerminationRequest()
            sender.reply(toApplicationShouldTerminate: false)
        }
        let result = ApplicationProtectedDepartureCoordinator.shared.requestDismissal(
            ApplicationProtectedDepartureContinuation(
                approve: { [weak self, weak sender] in
                    guard let self, let sender,
                          self.applicationTerminationReplyPending else { return }
                    self.applicationTerminationReplyPending = false
                    sender.reply(toApplicationShouldTerminate: true)
                },
                cancel: rejectTermination,
                block: rejectTermination
            )
        )
        switch result {
        case .allow:
            if replyWasAlreadyDeferred {
                applicationTerminationReplyPending = false
                sender.reply(toApplicationShouldTerminate: true)
                return .terminateLater
            }
            return .terminateNow
        case .deny:
            ArchiveCriticalOperationCoordinator.shared.cancelTerminationRequest()
            if replyWasAlreadyDeferred {
                applicationTerminationReplyPending = false
                sender.reply(toApplicationShouldTerminate: false)
                return .terminateLater
            }
            return .terminateCancel
        case .awaitingConfirmation:
            applicationTerminationReplyPending = true
            return .terminateLater
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        guard !rejectedDuplicateLaunch else { return }
        guard ArchiveStartupCoordinator.shared.permitsLocalStateInitialization else {
            return
        }
        AppRuntime.clearUITestDefaultsOnTerminateIfNeeded()
        guard !AppRuntime.disablesRuntimeServices else {
            return
        }
        archiveShutdownRequested = true
        archiveLifecycleGeneration &+= 1
        if runtimeServicesStarted {
            stopRuntimeWritersAndDrain(at: Date())
        } else {
            WorkBlockProjectionService.shared.stop()
            MarkerSpanService.shared.stopAcceptingRequests()
            shortcutSettings.deactivate()
        }
        reviewReminderTimer?.invalidate()
        reviewReminderTimer = nil
        if let openPopoverObserver {
            NotificationCenter.default.removeObserver(openPopoverObserver)
            self.openPopoverObserver = nil
        }
        if let retryArchiveObserver {
            NotificationCenter.default.removeObserver(retryArchiveObserver)
            self.retryArchiveObserver = nil
        }
        if let prepareArchiveWipeObserver {
            NotificationCenter.default.removeObserver(prepareArchiveWipeObserver)
            self.prepareArchiveWipeObserver = nil
        }
        if let dayChangeObserver {
            NotificationCenter.default.removeObserver(dayChangeObserver)
            self.dayChangeObserver = nil
        }
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
            self.appActiveObserver = nil
        }
        uiTestPopoverWindow?.close()
        uiTestPopoverWindow = nil
        trackingPausedCancellable?.cancel()
        trackingPausedCancellable = nil
        shortcutSettingsCancellable?.cancel()
        shortcutSettingsCancellable = nil
        onboardingCompletedCancellable?.cancel()
        onboardingCompletedCancellable = nil
        captureRuntimeCancellable?.cancel()
        captureRuntimeCancellable = nil
        AppActivationCoordinator.shared.stop()
    }

    private func configurePopover() {
        let rootView = LocalizedRootView {
            ContentView()
        }
        .environmentObject(appState)
        .environmentObject(languageManager)
        popover.contentViewController = NSHostingController(rootView: rootView)
        popover.behavior = .transient
        popover.delegate = self
        popover.contentSize = AppWindowMetrics.popoverDefault
    }

    private func configureStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        guard let button = statusItem?.button else { return }
        button.action = #selector(statusItemClicked)
        button.target = self
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        updateStatusItemAppearance()

        let trackingStatusMenuItem = NSMenuItem(
            title: trackingStatusMenuTitle,
            action: #selector(openCaptureHealth),
            keyEquivalent: ""
        )
        trackingStatusMenuItem.target = self
        trackingStatusMenuItem.isEnabled = captureRuntimeState == .captureSaveFailed
        trackingStatusMenuItem.image = trackingStatusMenuImage
        let dashboardItem = NSMenuItem(title: L("time.open"), action: #selector(openDashboard), keyEquivalent: "0")
        dashboardItem.target = self
        let quickMarkerItem = NSMenuItem(title: L("menu.quick_marker"), action: #selector(openQuickMarker), keyEquivalent: "")
        quickMarkerItem.target = self
        let manualWorkItem = NSMenuItem(title: L("menu.manual_work"), action: #selector(openManualWork), keyEquivalent: "")
        manualWorkItem.target = self
        let preferencesItem = NSMenuItem(title: L("menu.preferences"), action: #selector(openPreferences), keyEquivalent: ",")
        preferencesItem.target = self
        let integrationsItem = NSMenuItem(title: L("menu.open_integrations"), action: #selector(openIntegrations), keyEquivalent: "e")
        integrationsItem.target = self
        let welcomeItem = NSMenuItem(title: L("menu.welcome"), action: #selector(openWelcome), keyEquivalent: "")
        welcomeItem.target = self
        let pauseTrackingItem = NSMenuItem(
            title: appState.trackingPaused ? L("menu.resume_tracking") : L("menu.pause_tracking"),
            action: #selector(toggleTrackingPaused),
            keyEquivalent: ""
        )
        pauseTrackingItem.target = self
        let quitItem = NSMenuItem(title: L("menu.quit"), action: #selector(quitApp), keyEquivalent: "q")
        quitItem.target = self

        self.trackingStatusMenuItem = trackingStatusMenuItem
        self.dashboardItem = dashboardItem
        self.quickMarkerItem = quickMarkerItem
        self.manualWorkItem = manualWorkItem
        self.preferencesItem = preferencesItem
        self.integrationsItem = integrationsItem
        self.welcomeItem = welcomeItem
        self.pauseTrackingItem = pauseTrackingItem
        self.quitItem = quitItem
        updateQuickCaptureMenuShortcut()
        updateStatusMenuItemImages()

        statusMenu.addItem(trackingStatusMenuItem)
        statusMenu.addItem(dashboardItem)
        statusMenu.addItem(.separator())
        statusMenu.addItem(quickMarkerItem)
        statusMenu.addItem(manualWorkItem)
        statusMenu.addItem(.separator())
        statusMenu.addItem(integrationsItem)
        statusMenu.addItem(pauseTrackingItem)
        statusMenu.addItem(preferencesItem)
        statusMenu.addItem(welcomeItem)
        statusMenu.addItem(.separator())
        statusMenu.addItem(quitItem)
    }

    private func startReviewReminderTimer() {
        reviewReminderTimer?.invalidate()
        reviewReminderTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { _ in
            DailyReviewReminderNotificationService.shared.maybeSendReminder(now: Date())
        }
    }

    private func showQuickMarkerPanel() {
        if QuickMarkerPanelController.shared.window?.isVisible == true {
            QuickMarkerPanelController.shared.toggle()
        } else {
            AppWindowRouter.shared.open(.quickMarker)
        }
    }

    private func configureActivationPolicyUpdates() {
        AppActivationCoordinator.shared.start()
    }

    private func configureLanguageUpdates() {
        languageCancellable = languageManager.$currentLanguage
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.appState.exportNowMessage = nil
                self?.appState.exportNowMessageIsError = false
                self?.updateLocalizedStrings()
            }
        updateLocalizedStrings()
    }

    private func configureTrackingPauseUpdates() {
        trackingPausedCancellable = appState.$trackingPaused
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateTrackingPauseMenuTitle()
            }
        updateTrackingPauseMenuTitle()
    }

    private func configureCaptureRuntimeUpdates() {
        captureRuntimeCancellable = appState.$runtimePerformance
            .map(\.captureDeliveryFailureCount)
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateTrackingStatusMenuItem()
                self?.updateStatusItemAppearance()
            }
    }

    private func configureOnboardingCompletionUpdates() {
        onboardingCompletedCancellable = appState.$onboardingCompleted
            .removeDuplicates()
            .sink { [weak self] isCompleted in
                guard isCompleted else { return }
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.startRuntimeServicesIfNeeded()
                    self.startActivityTrackingIfNeeded()
                    if self.runtimeServicesStarted {
                        HealthCheckService.shared.runQuickChecks()
                    }
                    self.updateDynamicStatusMenuItems()
                    self.updateStatusItemAppearance()
                }
            }
    }

    private func configureQuickCaptureShortcutUpdates() {
        shortcutSettingsCancellable = shortcutSettings.$isEnabled
            .combineLatest(shortcutSettings.$shortcut)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in
                self?.updateQuickCaptureMenuShortcut()
            }
        updateQuickCaptureMenuShortcut()
    }

    private func updateQuickCaptureMenuShortcut() {
        guard shortcutSettings.isEnabled,
              shortcutSettings.shortcut.keyLabel.count == 1,
              let scalar = shortcutSettings.shortcut.keyLabel.unicodeScalars.first,
              !CharacterSet.controlCharacters.contains(scalar),
              !CharacterSet.whitespacesAndNewlines.contains(scalar) else {
            quickMarkerItem?.keyEquivalent = ""
            quickMarkerItem?.keyEquivalentModifierMask = []
            return
        }
        quickMarkerItem?.keyEquivalent = shortcutSettings.shortcut.keyLabel.lowercased()
        quickMarkerItem?.keyEquivalentModifierMask = shortcutSettings.shortcut.appKitModifierFlags
    }

    private func activateQuickCaptureShortcut() {
        guard AppRuntime.permitsSystemHotKeyRegistration else {
            shortcutSettings.deactivate()
            return
        }
        if case .failure(let error) = shortcutSettings.activate() {
            AppLogger.log(
                "Quick-capture shortcut activation failed: \(UserFacingErrorMessage.technicalDescription(for: error))",
                category: "ui"
            )
        }
    }

    private func updateLocalizedStrings() {
        updateTrackingStatusMenuItem()
        dashboardItem?.title = L("time.open")
        quickMarkerItem?.title = L("menu.quick_marker")
        manualWorkItem?.title = L("menu.manual_work")
        integrationsItem?.title = L("menu.open_integrations")
        preferencesItem?.title = L("menu.preferences")
        welcomeItem?.title = L("menu.welcome")
        updateTrackingPauseMenuTitle()
        quitItem?.title = L("menu.quit")
        updateStatusMenuItemImages()
        updateStatusItemAppearance()
        DashboardWindowController.shared.updateTitle()
        PreferencesWindowController.shared.updateTitle()
        OnboardingWindowController.shared.updateTitle()
    }

    private func updateTrackingPauseMenuTitle() {
        pauseTrackingItem?.title = appState.trackingPaused ? L("menu.resume_tracking") : L("menu.pause_tracking")
        updateTrackingStatusMenuItem()
        updateStatusMenuItemImages()
        updateStatusItemAppearance()
    }

    private var trackingStatusMenuTitle: String {
        switch captureRuntimeState {
        case .archivePreparing:
            return L("menu.status.archive_preparing")
        case .archiveUnavailable:
            return L("menu.status.archive_unavailable")
        case .setupRequired:
            return L("menu.status.setup_required")
        case .captureSaveFailed:
            return L("menu.status.capture_failed")
        case .paused:
            return L("menu.status.paused")
        case .recording:
            return L("menu.status.recording")
        }
    }

    private var trackingStatusMenuImage: NSImage? {
        let symbolName: String
        switch captureRuntimeState {
        case .archivePreparing:
            symbolName = "clock.arrow.circlepath"
        case .archiveUnavailable:
            symbolName = "exclamationmark.triangle.fill"
        case .setupRequired:
            symbolName = "checklist"
        case .captureSaveFailed:
            symbolName = "externaldrive.badge.exclamationmark"
        case .paused:
            symbolName = "pause.circle.fill"
        case .recording:
            symbolName = "record.circle"
        }
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: trackingStatusMenuTitle)
        image?.isTemplate = true
        return image
    }

    private func updateTrackingStatusMenuItem() {
        trackingStatusMenuItem?.title = trackingStatusMenuTitle
        trackingStatusMenuItem?.image = trackingStatusMenuImage
        trackingStatusMenuItem?.isEnabled = captureRuntimeState == .captureSaveFailed
    }

    private func updateStatusMenuItemImages() {
        dashboardItem?.image = menuImage(systemSymbolName: "chart.bar.fill", accessibilityKey: "time.open")
        quickMarkerItem?.image = menuImage(systemSymbolName: "square.and.pencil", accessibilityKey: "menu.quick_marker")
        manualWorkItem?.image = menuImage(systemSymbolName: "plus.rectangle.on.rectangle", accessibilityKey: "menu.manual_work")
        integrationsItem?.image = menuImage(systemSymbolName: "square.and.arrow.up", accessibilityKey: "menu.open_integrations")
        pauseTrackingItem?.image = menuImage(
            systemSymbolName: appState.trackingPaused ? "play.fill" : "pause.fill",
            accessibilityKey: appState.trackingPaused ? "menu.resume_tracking" : "menu.pause_tracking"
        )
        preferencesItem?.image = menuImage(systemSymbolName: "gearshape", accessibilityKey: "menu.preferences")
        quitItem?.image = menuImage(systemSymbolName: "power", accessibilityKey: "menu.quit")
    }

    private func menuImage(systemSymbolName: String, accessibilityKey: String) -> NSImage? {
        menuImage(systemSymbolName: systemSymbolName, accessibilityText: L(accessibilityKey))
    }

    private func menuImage(systemSymbolName: String, accessibilityText: String) -> NSImage? {
        let image = NSImage(systemSymbolName: systemSymbolName, accessibilityDescription: accessibilityText)
        image?.isTemplate = true
        return image
    }

    private func updateDynamicStatusMenuItems() {
        updateTrackingStatusMenuItem()
        updateTrackingPauseMenuTitle()
        let runtimeFeaturesAvailable = appState.archiveReady && appState.onboardingCompleted
        quickMarkerItem?.isEnabled = runtimeFeaturesAvailable
        manualWorkItem?.isEnabled = runtimeFeaturesAvailable
        pauseTrackingItem?.isEnabled = runtimeFeaturesAvailable
    }

    private func updateStatusItemAppearance() {
        guard let button = statusItem?.button else { return }
        let statusText = trackingStatusText
        button.image = statusBarImage(statusText: statusText)
        button.image?.isTemplate = true
        button.image?.accessibilityDescription = statusText
        button.toolTip = "\(L("app.name")) - \(statusText)"
        button.setAccessibilityLabel(L("app.name"))
        button.setAccessibilityValue(statusText)
    }

    private func statusBarImage(statusText: String) -> NSImage? {
        switch captureRuntimeState {
        case .archivePreparing:
            return NSImage(systemSymbolName: "clock.arrow.circlepath", accessibilityDescription: statusText)
        case .archiveUnavailable:
            return NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: statusText)
        case .setupRequired:
            return NSImage(systemSymbolName: "checklist", accessibilityDescription: statusText)
                ?? NSImage(systemSymbolName: "clock", accessibilityDescription: statusText)
        case .captureSaveFailed:
            return NSImage(
                systemSymbolName: "externaldrive.badge.exclamationmark",
                accessibilityDescription: statusText
            ) ?? NSImage(systemSymbolName: "exclamationmark.triangle.fill", accessibilityDescription: statusText)
        case .paused:
            return NSImage(systemSymbolName: "pause.circle.fill", accessibilityDescription: statusText)
                ?? NSImage(systemSymbolName: "pause.circle", accessibilityDescription: statusText)
        case .recording:
            if let image = NSImage(named: "StatusBarIcon") {
                image.isTemplate = true
                return image
            }
            return NSImage(systemSymbolName: "record.circle", accessibilityDescription: statusText)
                ?? NSImage(systemSymbolName: "clock", accessibilityDescription: statusText)
        }
    }

    private var captureRuntimeState: CaptureRuntimePresentationState {
        appState.captureRuntimePresentationState
    }

    private var trackingStatusText: String {
        switch captureRuntimeState {
        case .archivePreparing:
            return L("popover.tracking.archive_preparing")
        case .archiveUnavailable:
            return L("popover.tracking.archive_unavailable")
        case .setupRequired:
            return L("popover.tracking.setup_required")
        case .captureSaveFailed:
            return L("popover.tracking.capture_failed")
        case .paused:
            return L("popover.tracking.paused")
        case .recording:
            return L("popover.tracking.running")
        }
    }

    @objc private func statusItemClicked(_ sender: Any?) {
        guard let button = statusItem?.button else { return }
        guard let event = NSApp.currentEvent else {
            togglePopover()
            return
        }

        if event.type == .rightMouseUp || event.type == .rightMouseDown || event.modifierFlags.contains(.control) {
            updateDynamicStatusMenuItems()
            statusMenu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
        } else {
            togglePopover()
        }
    }

    @objc private func togglePopover() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            popover.performClose(nil)
            appState.isPopoverShown = false
        } else {
            showPopover(from: button)
        }
        appState.lastPopoverToggle = Date()
        AppLogger.log("Popover toggled: \(appState.isPopoverShown)", category: "ui")
    }

    private func showPopover(from button: NSStatusBarButton) {
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        NSApp.activate(ignoringOtherApps: true)
        appState.isPopoverShown = true
        TelemetryService.shared.increment("popover_opened")
    }

    private func configureAppNotifications() {
        UNUserNotificationCenter.current().delegate = self
        openPopoverObserver = NotificationCenter.default.addObserver(
            forName: .chronicleRequestOpenPopover,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.openPopoverIfNeeded()
        }
        retryArchiveObserver = NotificationCenter.default.addObserver(
            forName: .chronicleRetryArchiveStartup,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.initializeArchiveAndStartRuntimeServices()
        }
        prepareArchiveWipeObserver = NotificationCenter.default.addObserver(
            forName: .chroniclePrepareForArchiveWipe,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.stopRuntimeServicesForArchiveWipe()
        }
    }

    private func stopRuntimeServicesForArchiveWipe() {
        cancelProductionLikeRuntimeFixtureDriver()
        archiveShutdownRequested = true
        archiveLifecycleGeneration &+= 1
        if runtimeServicesStarted {
            stopRuntimeWritersAndDrain(at: Date())
        } else {
            // Wipe itself is the final serial database barrier. Invalidating these producers
            // prevents a delayed multi-stage callback from appending work behind it.
            WorkBlockProjectionService.shared.stop()
            MarkerSpanService.shared.stopAcceptingRequests()
            shortcutSettings.deactivate()
        }

        guard !runtimeServicesStarted else {
            assertionFailure("Runtime writers must be stopped before archive wipe preparation returns.")
            return
        }

        QuickMarkerPanelController.shared.window?.close()
        reviewReminderTimer?.invalidate()
        reviewReminderTimer = nil
        if let dayChangeObserver {
            NotificationCenter.default.removeObserver(dayChangeObserver)
            self.dayChangeObserver = nil
        }
        if let appActiveObserver {
            NotificationCenter.default.removeObserver(appActiveObserver)
            self.appActiveObserver = nil
        }
        runtimeServicesStarted = false
        appState.archiveReady = false
        appState.archiveStartupErrorMessage = nil
        appState.clearArchiveRecoveryNotice()
        updateDynamicStatusMenuItems()
        updateStatusItemAppearance()
    }

    /// Stops every producer before ActivityTracker places its strict final database drain.
    /// MarkerSpan's lifecycle lock makes its final close the last possible stage of any marker
    /// pipeline, while WorkBlockProjection's token invalidates delayed main-queue callbacks.
    private func stopRuntimeWritersAndDrain(at timestamp: Date) {
        cancelProductionLikeRuntimeFixtureDriver()
        WorkBlockProjectionService.shared.stop()
        MarkerSpanService.shared.stopAcceptingRequestsAndEndAllOpenSpans(at: timestamp) { result in
            if case .failure(let error) = result {
                AppLogger.log(
                    "Failed to close marker spans during shutdown: \(UserFacingErrorMessage.technicalDescription(for: error))",
                    category: "markers"
                )
            }
        }
        shortcutSettings.deactivate()
        activityTracker.stop(at: timestamp)
        activityTrackingStarted = false
        runtimeServicesStarted = false
    }

    private func initializeArchiveAndStartRuntimeServices() {
        guard !archiveShutdownRequested, !archiveInitializationInProgress else { return }
        archiveInitializationInProgress = true
        let lifecycleGeneration = archiveLifecycleGeneration
        appState.archiveReady = false
        updateDynamicStatusMenuItems()
        updateStatusItemAppearance()
        DatabaseService.shared.initializeIfNeeded { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                guard !self.archiveShutdownRequested,
                      self.archiveLifecycleGeneration == lifecycleGeneration else {
                    self.archiveInitializationInProgress = false
                    return
                }
                self.archiveInitializationInProgress = false
                switch result {
                case .success(let outcome):
                    self.appState.archiveStartupErrorMessage = nil
                    self.appState.archiveReady = true
                    NotificationCenter.default.post(
                        name: .chronicleArchiveDidBecomeAvailable,
                        object: nil
                    )
                    self.startRuntimeServicesIfNeeded()
                    if self.appState.presentArchiveRecoveryNotice(
                        transactionIDs: outcome.recoveredPreviousArchiveTransactionIDs
                    ), self.appState.onboardingCompleted {
                        AppWindowRouter.shared.openDashboardPreservingSelection()
                    }
                case .failure(let error):
                    self.appState.archiveReady = false
                    self.appState.archiveStartupErrorMessage = UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Archive initialization failed; runtime capture was not started",
                        category: "db"
                    )
                    self.updateDynamicStatusMenuItems()
                    self.updateStatusItemAppearance()
                    if DatabaseService.shared.completedInterruptedWipe {
                        ArchiveCriticalOperationCoordinator.shared
                            .requireUnconditionalTermination()
                        NSApp.terminate(nil)
                    }
                }
            }
        }
    }

    private func startRuntimeServicesIfNeeded() {
        guard !archiveShutdownRequested,
              !runtimeServicesStarted,
              RuntimeServiceActivationPolicy.shouldStartRuntime(
                  archiveReady: appState.archiveReady,
                  runtimeServicesDisabled: AppRuntime.disablesRuntimeServices
              ) else { return }
        runtimeServicesStarted = true
        MarkerSpanService.shared.resumeAcceptingRequests()
        startActivityTrackingIfNeeded()
        WorkBlockProjectionService.shared.start()
        HotKeyManager.shared.onHotKeyPressed = { [weak self] in
            self?.showQuickMarkerPanel()
        }
        activateQuickCaptureShortcut()
        HealthCheckService.shared.runQuickChecks()
        ReportService.shared.autoExportIfNeeded(currentDate: Date())
        dayChangeObserver = NotificationCenter.default.addObserver(
            forName: NSNotification.Name.NSCalendarDayChanged,
            object: nil,
            queue: .main
        ) { _ in
            MarkerSpanService.shared.endAllOpenSpans(at: Date())
            ReportService.shared.autoExportIfNeeded(currentDate: Date())
        }
        startReviewReminderTimer()
        DailyReviewReminderNotificationService.shared.maybeSendReminder(now: Date())
        appActiveObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            guard let self else { return }
            AccessibilityPermissionManager.shared.syncAppState(self.appState)
            if self.shortcutSettings.runtimeStatus == .unavailable {
                self.activateQuickCaptureShortcut()
            }
            DailyReviewReminderNotificationService.shared.maybeSendReminder(now: Date())
            ReportService.shared.autoExportIfNeeded(currentDate: Date())
        }
        updateDynamicStatusMenuItems()
        updateStatusItemAppearance()
    }

    private func startActivityTrackingIfNeeded() {
        guard runtimeServicesStarted,
              !activityTrackingStarted,
              RuntimeServiceActivationPolicy.shouldStartActivityTracking(
                  onboardingCompleted: appState.onboardingCompleted,
                  runtimeServicesDisabled: AppRuntime.disablesRuntimeServices
              ) else { return }
        activityTrackingStarted = true
        activityTracker.start()
        #if DEBUG
        DispatchQueue.main.async { [weak self] in
            self?.scheduleProductionLikeRuntimeFixtureIfNeeded()
        }
        #endif
    }

    private func cancelProductionLikeRuntimeFixtureDriver() {
        #if DEBUG
        uiTestRuntimeFixtureWorkItem?.cancel()
        uiTestRuntimeFixtureWorkItem = nil
        uiTestRuntimeFixtureInjectionCompleted = true
        #endif
    }

    #if DEBUG
    private func scheduleProductionLikeRuntimeFixtureIfNeeded() {
        guard !archiveShutdownRequested,
              runtimeServicesStarted,
              activityTrackingStarted,
              !uiTestRuntimeFixtureInjectionCompleted,
              uiTestRuntimeFixtureWorkItem == nil,
              let fixture = AppRuntime.uiTestRuntimeFixture else {
            return
        }

        let observations = fixture.captureObservations
        guard !observations.isEmpty else {
            uiTestRuntimeFixtureInjectionCompleted = true
            return
        }

        attemptProductionLikeRuntimeFixtureInjection(
            fixture: fixture,
            observations: observations
        )
    }

    private func attemptProductionLikeRuntimeFixtureInjection(
        fixture: AppRuntime.UITestRuntimeFixture,
        observations: [AppRuntime.UITestCaptureObservation]
    ) {
        uiTestRuntimeFixtureWorkItem = nil
        guard !archiveShutdownRequested,
              runtimeServicesStarted,
              activityTrackingStarted,
              !uiTestRuntimeFixtureInjectionCompleted else {
            return
        }

        uiTestRuntimeFixtureAttemptCount += 1
        let foregroundObservations = observations.map { observation in
            ForegroundApplicationObservation(
                timestamp: observation.timestamp,
                bundleIdentifier: observation.bundleIdentifier,
                appName: observation.appName,
                windowTitle: nil
            )
        }
        if activityTracker.ingestForegroundObservationsForTesting(
            foregroundObservations,
            immediate: true
        ) {
            uiTestRuntimeFixtureInjectionCompleted = true
            AppLogger.log(
                "Production-like UI runtime fixture accepted kind=\(fixture.kind.rawValue) "
                    + "events=\(foregroundObservations.count)",
                category: "tracker"
            )
            return
        }

        guard uiTestRuntimeFixtureAttemptCount < 200 else {
            uiTestRuntimeFixtureInjectionCompleted = true
            let message = "Production-like UI runtime fixture could not enter ActivityTracker "
                + "after startup recovery."
            AppLogger.log(message, category: "tracker")
            let safeMessage = UserFacingErrorMessage.message(for: DatabaseError.unknown(message))
            appState.lastDbErrorMessage = safeMessage
            return
        }
        let workItem = DispatchWorkItem { [weak self] in
            self?.attemptProductionLikeRuntimeFixtureInjection(
                fixture: fixture,
                observations: observations
            )
        }
        uiTestRuntimeFixtureWorkItem = workItem
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.1, execute: workItem)
    }
    #endif

    private func openPopoverIfNeeded() {
        guard let button = statusItem?.button else { return }
        if popover.isShown {
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        showPopover(from: button)
        appState.lastPopoverToggle = Date()
        AppLogger.log("Popover opened by request", category: "ui")
    }

    @objc private func openPreferences() {
        TelemetryService.shared.increment("preferences_opened")
        AppWindowRouter.shared.open(.settings())
    }

    @objc private func openCaptureHealth() {
        AppWindowRouter.shared.open(.settings(.supportHealth))
    }

    @objc private func openDashboard() {
        TelemetryService.shared.increment("dashboard_opened")
        AppWindowRouter.shared.openDashboard(destination: .time)
    }

    @objc private func openQuickMarker() {
        appState.quickMarkerMode = .point
        appState.quickMarkerAction = .toggle
        AppWindowRouter.shared.open(.quickMarker)
    }

    @objc private func openManualWork() {
        AppWindowRouter.shared.openManualWorkBlock()
    }

    @objc private func openIntegrations() {
        AppWindowRouter.shared.openDashboard(destination: .integrations)
    }

    @objc private func openWelcome() {
        TelemetryService.shared.increment("onboarding_reopened")
        AppWindowRouter.shared.open(.welcome)
    }

    @objc private func toggleTrackingPaused() {
        if appState.trackingPaused {
            setTrackingPaused(false)
            return
        }

        confirmPauseTrackingFromMenu()
    }

    private func confirmPauseTrackingFromMenu() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = L("popover.tracking.pause_confirm.title")
        alert.informativeText = L("popover.tracking.pause_confirm.message")
        alert.addButton(withTitle: L("popover.tracking.pause_confirm.action"))
        alert.addButton(withTitle: L("actions.cancel"))
        NSApp.activate(ignoringOtherApps: true)

        guard alert.runModal() == .alertFirstButtonReturn else {
            AppLogger.log("Tracking pause cancelled from menu", category: "tracker")
            return
        }

        setTrackingPaused(true)
    }

    private func setTrackingPaused(_ isPaused: Bool) {
        activityTracker.requestTrackingPausedState(isPaused)
        let state = isPaused ? "paused" : "resume requested"
        AppLogger.log("Tracking state changed from menu: \(state)", category: "tracker")
    }

    @objc private func quitApp() {
        AppLogger.log("Quit requested", category: "app")
        NSApp.terminate(nil)
    }

    func popoverDidClose(_ notification: Notification) {
        appState.isPopoverShown = false
        appState.lastPopoverToggle = Date()
        AppLogger.log("Popover closed", category: "ui")
    }

    private func openInitialRouteIfNeeded() {
        if AppRuntime.uiTestLaunchRoute == "popover" {
            openPopoverPreviewWindow()
            return
        }

        if AppRuntime.uiTestLaunchRoute == "quickMarker" {
            openQuickMarkerPreviewWindow()
            return
        }

        if let route = AppRuntime.uiTestLaunchRoute.flatMap(Self.uiTestRoute(from:)) {
            AppWindowRouter.shared.open(route)
            return
        }

        if AppRuntime.shouldPresentOnboarding && !appState.onboardingCompleted {
            AppWindowRouter.shared.open(.welcome)
        }
    }

    private func openPopoverPreviewWindow() {
        if let window = uiTestPopoverWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = LocalizedRootView {
            ContentView()
        }
        .environmentObject(appState)
        .environmentObject(languageManager)

        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: AppWindowMetrics.popoverDefault),
            styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = L("app.name")
        window.minSize = AppWindowMetrics.popoverMinimum
        window.contentViewController = NSHostingController(rootView: rootView)
        window.setContentSize(AppWindowMetrics.popoverDefault)
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        uiTestPopoverWindow = window
    }

    private func openQuickMarkerPreviewWindow() {
        if let window = uiTestQuickMarkerWindow {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let rootView = LocalizedRootView {
            QuickMarkerPanelView { [weak self] in
                self?.uiTestQuickMarkerWindow?.close()
            }
        }
        .environmentObject(appState)
        .environmentObject(languageManager)

        let hostingController = NSHostingController(rootView: rootView)
        let window = NSWindow(contentViewController: hostingController)
        window.title = L("quick_marker.title")
        #if DEBUG
        let contentSize = AppRuntime.uiTestUsesMinimumQuickMarkerSize
            ? AppWindowMetrics.quickMarkerMinimum
            : AppWindowMetrics.quickMarkerDefault
        #else
        let contentSize = AppWindowMetrics.quickMarkerDefault
        #endif
        window.setContentSize(contentSize)
        window.minSize = AppWindowMetrics.quickMarkerMinimum
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        uiTestQuickMarkerWindow = window
    }

    private nonisolated static func uiTestRoute(from rawValue: String) -> AppWindowRoute? {
        switch rawValue {
        case "dashboard":
            return .dashboard
        case "settings":
            return .settings()
        case "settingsExport":
            return .integrations
        case "settingsSupport":
            return .settings(.support)
        case "settingsSupportHealth":
            return .settings(.supportHealth)
        case "settingsTags":
            return .settings(.tagsRules)
        case "settingsPrivacy":
            return .settings(.privacy)
#if DEBUG
        case "settingsDebug":
            return .settings(.debug)
#endif
        case "tagWizard":
            return .settings(.tagWizard)
        case "welcome":
            return .welcome
        case "quickMarker":
            return .quickMarker
        default:
            return nil
        }
    }
}

final class DailyLogExportState: ObservableObject {
    @Published fileprivate(set) var isRunning = false

    fileprivate func setRunning(_ value: Bool) {
        isRunning = value
    }
}

enum DailyLogExportAction {
    enum Source {
        case menu
        case popover

        var clickedEvent: String {
            switch self {
            case .menu:
                return "menu_export_daily_clicked"
            case .popover:
                return "export_daily_clicked"
            }
        }

        var successEvent: String {
            switch self {
            case .menu:
                return "menu_export_daily_success"
            case .popover:
                return "export_daily_success"
            }
        }

        var failureEvent: String {
            switch self {
            case .menu:
                return "menu_export_daily_failure"
            case .popover:
                return "export_daily_failure"
            }
        }
    }

    struct Presentation {
        let titleKey: String
        let symbolName: String
    }

    static let state = DailyLogExportState()
    static var isRunning: Bool {
        state.isRunning || ReportService.shared.activeExportOperations.contains(.daily)
    }
    private static var feedbackToken: UUID?

    static func presentation(
        settings: ReportSettings? = nil,
        now: Date = Date(),
        isRunning: Bool = Self.isRunning
    ) -> Presentation {
        let settings = settings ?? .shared
        if isRunning {
            return Presentation(titleKey: "menu.exporting", symbolName: "arrow.clockwise")
        }
        if settings.dailyFolderBookmark == nil {
            return Presentation(titleKey: "menu.export_setup", symbolName: "folder.badge.plus")
        }
        if settings.dailyExportFailed(for: now) {
            return Presentation(titleKey: "menu.export_retry", symbolName: "exclamationmark.triangle")
        }
        if settings.dailyExportSucceeded(for: now) {
            return Presentation(titleKey: "menu.export_saved_today", symbolName: "checkmark.seal")
        }
        return Presentation(titleKey: "menu.export_now", symbolName: "doc.badge.plus")
    }

    static func perform(source: Source = .menu, onStateChanged: (() -> Void)? = nil) {
        guard !isRunning else {
            presentFeedback(message: L("menu.exporting"), isError: false)
            onStateChanged?()
            return
        }
        TelemetryService.shared.increment(source.clickedEvent)
        guard ReportSettings.shared.dailyFolderBookmark != nil else {
            presentFeedback(message: L("reports.folder.not_set"), isError: true)
            onStateChanged?()
            AppWindowRouter.shared.openDashboard(destination: .integrations)
            return
        }

        state.setRunning(true)
        onStateChanged?()
        presentFeedback(message: L("menu.exporting"), isError: false)
        let started = ReportService.shared.generateDailyReport(date: Date()) { result in
            DispatchQueue.main.async {
                state.setRunning(false)
                switch result {
                case .success(let info):
                    let message = String(format: L("export.now.success"), info.fileName)
                    ReportSettings.shared.recordExportSuccess(kind: .daily, fileName: info.fileName)
                    TelemetryService.shared.increment(source.successEvent)
                    presentFeedback(message: message, isError: false)
                    onStateChanged?()
                case .failure(let error):
                    let safeErrorMessage = UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Export daily report from the menu failed",
                        category: "report"
                    )
                    let message = String(format: L("export.now.failed"), safeErrorMessage)
                    ReportSettings.shared.recordExportFailure(kind: .daily)
                    TelemetryService.shared.increment(source.failureEvent)
                    presentFeedback(message: message, isError: true)
                    onStateChanged?()
                }
            }
        }
        if !started {
            state.setRunning(false)
            presentFeedback(message: L("reports.status.already_running"), isError: false)
            onStateChanged?()
        }
    }

    private static func presentFeedback(message: String, isError: Bool) {
        let token = UUID()
        feedbackToken = token
        AppState.shared.exportNowMessage = message
        AppState.shared.exportNowMessageIsError = isError

        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) {
            guard feedbackToken == token else { return }
            AppState.shared.exportNowMessage = nil
            AppState.shared.exportNowMessageIsError = false
        }
    }
}

extension AppDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        defer { completionHandler() }

        guard response.notification.request.content.userInfo[DailyReviewReminderNotificationService.routeUserInfoKey] as? String == DailyReviewReminderNotificationService.dailyReviewRouteValue else {
            return
        }

        TelemetryService.shared.increment("daily_review_notification_opened")
        AppWindowRouter.shared.openDashboard(destination: .pendingReview)
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        guard notification.request.content.userInfo[DailyReviewReminderNotificationService.routeUserInfoKey] as? String == DailyReviewReminderNotificationService.dailyReviewRouteValue else {
            completionHandler([])
            return
        }

        completionHandler([.banner, .sound])
    }
}
