//
//  AppWindowRouter.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import AppKit
import Foundation

extension Notification.Name {
    static let chronicleRequestManualWorkBlock = Notification.Name("ChronicleRequestManualWorkBlock")
}

enum CaptureEntryAvailabilityPolicy {
    nonisolated static func isAvailable(
        onboardingCompleted: Bool,
        archiveReady: Bool,
        isUITestMode: Bool,
        requiresUnconditionalTermination: Bool
    ) -> Bool {
        (onboardingCompleted || isUITestMode)
            && archiveReady
            && !requiresUnconditionalTermination
    }
}

final class AppActivationCoordinator {
    static let shared = AppActivationCoordinator()

    private final class WeakWindow {
        weak var value: NSWindow?

        init(_ value: NSWindow) {
            self.value = value
        }
    }

    private var trackedWindows: [ObjectIdentifier: WeakWindow] = [:]
    private var observers: [NSObjectProtocol] = []
    private var isStarted = false

    private init() {}

    func start() {
        performOnMain { [weak self] in
            guard let self, !self.isStarted else { return }
            self.isStarted = true
            self.refreshActivationPolicy()
        }
    }

    func stop() {
        performOnMain { [weak self] in
            guard let self else { return }
            for observer in self.observers {
                NotificationCenter.default.removeObserver(observer)
            }
            self.observers.removeAll()
            self.trackedWindows.removeAll()
            self.isStarted = false
        }
    }

    func prepareForWindowPresentation() {
        performOnMain {
            _ = NSApp.setActivationPolicy(.regular)
        }
    }

    static func isStandardMainWindow(_ window: NSWindow) -> Bool {
        !(window is NSPanel) && window.styleMask.contains(.titled)
    }

    func registerStandardWindow(_ window: NSWindow) {
        performOnMain { [weak self, weak window] in
            guard let self, let window else { return }
            guard Self.isStandardMainWindow(window) else {
                self.refreshSoon()
                return
            }
            let identifier = ObjectIdentifier(window)
            guard self.trackedWindows[identifier] == nil else {
                self.refreshSoon()
                return
            }

            self.trackedWindows[identifier] = WeakWindow(window)
            let names: [Notification.Name] = [
                NSWindow.didBecomeKeyNotification,
                NSWindow.didBecomeMainNotification,
                NSWindow.didMiniaturizeNotification,
                NSWindow.didDeminiaturizeNotification,
                NSWindow.didResignKeyNotification,
                NSWindow.willCloseNotification
            ]
            for name in names {
                let observer = NotificationCenter.default.addObserver(
                    forName: name,
                    object: window,
                    queue: .main
                ) { [weak self] _ in
                    self?.refreshSoon()
                }
                self.observers.append(observer)
            }
            self.refreshSoon()
        }
    }

    func refreshSoon() {
        performOnMain { [weak self] in
            guard let self else { return }
            DispatchQueue.main.async { [weak self] in
                self?.refreshActivationPolicy()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in
                self?.refreshActivationPolicy()
            }
        }
    }

    private func refreshActivationPolicy() {
        trackedWindows = trackedWindows.filter { $0.value.value != nil }
        let hasVisibleWindow = trackedWindows.values.contains { tracked in
            guard let window = tracked.value else { return false }
            return window.isVisible && !window.isMiniaturized
        }
        _ = NSApp.setActivationPolicy(hasVisibleWindow ? .regular : .accessory)
    }

    private func performOnMain(_ action: @escaping () -> Void) {
        if Thread.isMainThread {
            action()
        } else {
            DispatchQueue.main.async(execute: action)
        }
    }
}

enum DashboardNavigationDestination {
    case time
    case pendingReview
    case timeline
    case notes
    case insights
    case integrations
#if DEBUG
    case debug
#endif

    @available(*, deprecated, renamed: "pendingReview")
    static var overview: Self { .pendingReview }

    @available(*, deprecated, renamed: "notes")
    static var markers: Self { .notes }

    @available(*, deprecated, renamed: "integrations")
    static var reports: Self { .integrations }

    @available(*, deprecated, renamed: "insights")
    static var stats: Self { .insights }

    var persistedSectionRawValue: String {
        switch self {
        case .time:
            return "time"
        case .pendingReview:
            return "overview"
        case .timeline:
            return "timeline"
        case .notes:
            return "markers"
        case .insights:
            return "stats"
        case .integrations:
            return "reports"
#if DEBUG
        case .debug:
            return "debug"
#endif
        }
    }

    func apply(to defaults: UserDefaults = AppRuntime.configuredDefaults()) {
        defaults.set(persistedSectionRawValue, forKey: "dashboard.selectedSection")
    }
}

/// Routes destination requests through the live dashboard before persisted
/// selection changes. When no dashboard exists yet, callers can still persist
/// the requested section before creating the window.
enum DashboardDismissalRequestResult: Equatable, Sendable {
    case allow
    case deny
    case awaitingConfirmation
}

struct DashboardDismissalContinuation {
    let approve: () -> Void
    let cancel: () -> Void
}

final class DashboardNavigationRequestCenter {
    static let shared = DashboardNavigationRequestCenter()

    private typealias Registration = (
        id: UUID,
        navigationHandler: (DashboardNavigationDestination) -> Void,
        dismissalHandler: (DashboardDismissalContinuation) -> DashboardDismissalRequestResult
    )

    private var registration: Registration?

    private init() {}

    func register(
        id: UUID,
        navigationHandler: @escaping (DashboardNavigationDestination) -> Void,
        dismissalHandler: @escaping (
            DashboardDismissalContinuation
        ) -> DashboardDismissalRequestResult
    ) {
        registration = (
            id: id,
            navigationHandler: navigationHandler,
            dismissalHandler: dismissalHandler
        )
    }

    func unregister(id: UUID) {
        guard registration?.id == id else { return }
        registration = nil
    }

    @discardableResult
    func request(_ destination: DashboardNavigationDestination) -> Bool {
        guard let handler = registration?.navigationHandler else { return false }
        handler(destination)
        return true
    }

    func requestDismissal(
        _ continuation: DashboardDismissalContinuation
    ) -> DashboardDismissalRequestResult {
        registration?.dismissalHandler(continuation) ?? .allow
    }
}

struct ApplicationProtectedDepartureContinuation {
    let approve: () -> Void
    let cancel: () -> Void
    let block: () -> Void
}

/// Serializes every user-authored draft guard that must approve before Quit or
/// a destructive archive transition. Quick Capture and Preferences prepare
/// reversibly first; Dashboard remains the final user decision, so no prompt
/// can appear after its discard confirmation.
final class ApplicationProtectedDepartureCoordinator {
    static let shared = ApplicationProtectedDepartureCoordinator(
        quickMarkerCoordinator: .shared,
        preferencesDismissalRequest: {
            PreferencesNavigationRequestCenter.shared.requestDismissal(
                $0,
                preparesApplicationDeparture: true
            )
        },
        cancelPreparedPreferencesDismissal: {
            PreferencesNavigationRequestCenter.shared.cancelPreparedDismissal()
        },
        dashboardDismissalRequest: {
            DashboardNavigationRequestCenter.shared.requestDismissal($0)
        }
    )

    private let quickMarkerCoordinator: QuickMarkerProtectedDepartureCoordinator
    private let preferencesDismissalRequest: (
        DashboardDismissalContinuation
    ) -> DashboardDismissalRequestResult
    private let cancelPreparedPreferencesDismissal: () -> Void
    private let dashboardDismissalRequest: (
        DashboardDismissalContinuation
    ) -> DashboardDismissalRequestResult
    private var activeRequestID: UUID?

    init(
        quickMarkerCoordinator: QuickMarkerProtectedDepartureCoordinator,
        preferencesDismissalRequest: @escaping (
            DashboardDismissalContinuation
        ) -> DashboardDismissalRequestResult = { _ in .allow },
        cancelPreparedPreferencesDismissal: @escaping () -> Void = {},
        dashboardDismissalRequest: @escaping (
            DashboardDismissalContinuation
        ) -> DashboardDismissalRequestResult
    ) {
        self.quickMarkerCoordinator = quickMarkerCoordinator
        self.preferencesDismissalRequest = preferencesDismissalRequest
        self.cancelPreparedPreferencesDismissal = cancelPreparedPreferencesDismissal
        self.dashboardDismissalRequest = dashboardDismissalRequest
    }

    func requestDismissal(
        _ continuation: ApplicationProtectedDepartureContinuation
    ) -> DashboardDismissalRequestResult {
        guard activeRequestID == nil else { return .deny }
        let requestID = UUID()
        activeRequestID = requestID

        let quickMarkerResult = quickMarkerCoordinator.requestPreparation(
            DashboardDismissalContinuation(
                approve: { [weak self] in
                    self?.continueAfterQuickMarkerApproval(
                        requestID: requestID,
                        continuation: continuation
                    )
                },
                cancel: { [weak self] in
                    guard self?.finishCancellation(requestID: requestID) == true else {
                        return
                    }
                    continuation.cancel()
                }
            )
        )
        switch quickMarkerResult {
        case .allow:
            return requestPreferencesDismissal(
                requestID: requestID,
                continuation: continuation,
                notifyForImmediateResult: false
            )
        case .deny:
            _ = finishCancellation(requestID: requestID)
            return .deny
        case .awaitingConfirmation:
            return .awaitingConfirmation
        }
    }

    private func continueAfterQuickMarkerApproval(
        requestID: UUID,
        continuation: ApplicationProtectedDepartureContinuation
    ) {
        guard activeRequestID == requestID else { return }
        _ = requestPreferencesDismissal(
            requestID: requestID,
            continuation: continuation,
            notifyForImmediateResult: true
        )
    }

    private func requestPreferencesDismissal(
        requestID: UUID,
        continuation: ApplicationProtectedDepartureContinuation,
        notifyForImmediateResult: Bool
    ) -> DashboardDismissalRequestResult {
        guard activeRequestID == requestID else { return .deny }
        let result = preferencesDismissalRequest(
            DashboardDismissalContinuation(
                approve: { [weak self] in
                    self?.continueAfterPreferencesApproval(
                        requestID: requestID,
                        continuation: continuation
                    )
                },
                cancel: { [weak self] in
                    guard self?.finishCancellation(requestID: requestID) == true else {
                        return
                    }
                    continuation.cancel()
                }
            )
        )
        switch result {
        case .allow:
            return requestDashboardDismissal(
                requestID: requestID,
                continuation: continuation,
                notifyForImmediateResult: notifyForImmediateResult
            )
        case .deny:
            guard finishCancellation(requestID: requestID) else { return .deny }
            if notifyForImmediateResult {
                continuation.block()
            }
            return .deny
        case .awaitingConfirmation:
            return .awaitingConfirmation
        }
    }

    private func continueAfterPreferencesApproval(
        requestID: UUID,
        continuation: ApplicationProtectedDepartureContinuation
    ) {
        guard activeRequestID == requestID else { return }
        _ = requestDashboardDismissal(
            requestID: requestID,
            continuation: continuation,
            notifyForImmediateResult: true
        )
    }

    private func requestDashboardDismissal(
        requestID: UUID,
        continuation: ApplicationProtectedDepartureContinuation,
        notifyForImmediateResult: Bool
    ) -> DashboardDismissalRequestResult {
        guard activeRequestID == requestID else { return .deny }
        let result = dashboardDismissalRequest(
            DashboardDismissalContinuation(
                approve: { [weak self] in
                    guard self?.finishApproval(requestID: requestID) == true else {
                        return
                    }
                    continuation.approve()
                },
                cancel: { [weak self] in
                    guard self?.finishCancellation(requestID: requestID) == true else {
                        return
                    }
                    continuation.cancel()
                }
            )
        )
        switch result {
        case .allow:
            guard finishApproval(requestID: requestID) else { return .deny }
            if notifyForImmediateResult {
                continuation.approve()
            }
            return .allow
        case .deny:
            guard finishCancellation(requestID: requestID) else { return .deny }
            if notifyForImmediateResult {
                continuation.block()
            }
            return .deny
        case .awaitingConfirmation:
            return .awaitingConfirmation
        }
    }

    @discardableResult
    private func finishApproval(requestID: UUID) -> Bool {
        guard activeRequestID == requestID else { return false }
        guard quickMarkerCoordinator.commitPreparedDeparture() else {
            activeRequestID = nil
            quickMarkerCoordinator.cancelPreparedDeparture()
            cancelPreparedPreferencesDismissal()
            return false
        }
        activeRequestID = nil
        return true
    }

    @discardableResult
    private func finishCancellation(requestID: UUID) -> Bool {
        guard activeRequestID == requestID else { return false }
        activeRequestID = nil
        quickMarkerCoordinator.cancelPreparedDeparture()
        cancelPreparedPreferencesDismissal()
        return true
    }
}

/// Installs a transparent close guard without taking ownership away from the
/// delegate that SwiftUI (or an AppKit fallback controller) already uses.
final class DashboardWindowCloseGuardToken {
    private final class DelegateProxy: NSObject, NSWindowDelegate {
        weak var owner: DashboardWindowCloseGuardToken?
        weak var downstream: NSWindowDelegate?

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            owner?.windowShouldClose(sender) ?? (downstream?.windowShouldClose?(sender) ?? true)
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector)
                || downstream?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if downstream?.responds(to: selector) == true {
                return downstream
            }
            return super.forwardingTarget(for: selector)
        }
    }

    private let proxy = DelegateProxy()
    private weak var window: NSWindow?
    private var bypassesNextClose = false

    init() {
        proxy.owner = self
    }

    func attach(to window: NSWindow) {
        if self.window === window, window.delegate === proxy {
            return
        }

        detach()
        self.window = window
        proxy.downstream = window.delegate
        window.delegate = proxy
    }

    func detach() {
        if window?.delegate === proxy {
            window?.delegate = proxy.downstream
        }
        window = nil
        proxy.downstream = nil
        bypassesNextClose = false
    }

    private func windowShouldClose(_ sender: NSWindow) -> Bool {
        if bypassesNextClose {
            bypassesNextClose = false
            return proxy.downstream?.windowShouldClose?(sender) ?? true
        }

        let result = DashboardNavigationRequestCenter.shared.requestDismissal(
            DashboardDismissalContinuation(
                approve: { [weak self, weak sender] in
                    guard let self, let sender, self.window === sender else { return }
                    self.bypassesNextClose = true
                    sender.performClose(nil)
                },
                cancel: {}
            )
        )
        guard result == .allow else { return false }
        return proxy.downstream?.windowShouldClose?(sender) ?? true
    }
}

enum PreferencesNavigationDestination {
    case general
    case idleDetection
    case tagsRules
    case tagWizard
    case support
    case supportHealth
    case privacy
    case portableArchiveRestore
#if DEBUG
    case debug
#endif

    var persistedSectionRawValue: String {
        switch self {
        case .general, .idleDetection:
            return "general"
        case .tagsRules, .tagWizard:
            return "tags"
        case .support, .supportHealth:
            return "support"
        case .privacy, .portableArchiveRestore:
            return "privacy"
#if DEBUG
        case .debug:
            return "debug"
#endif
        }
    }

    var persistedTagsSubsectionRawValue: String? {
        switch self {
        case .tagsRules:
            return "tagsRules"
        case .tagWizard:
            return "appMappings"
        default:
            return nil
        }
    }

    var persistedTagsRulesSectionRawValue: String? {
        switch self {
        case .tagsRules:
            return "tags"
        default:
            return nil
        }
    }

    func changesSelection(
        currentSectionRawValue: String,
        currentTagsSubsectionRawValue: String,
        currentTagsRulesSectionRawValue: String
    ) -> Bool {
        guard currentSectionRawValue == persistedSectionRawValue else { return true }
        guard let persistedTagsSubsectionRawValue else { return false }
        guard currentTagsSubsectionRawValue == persistedTagsSubsectionRawValue else { return true }
        guard let persistedTagsRulesSectionRawValue else { return false }
        return currentTagsRulesSectionRawValue != persistedTagsRulesSectionRawValue
    }

    func apply(to defaults: UserDefaults = AppRuntime.configuredDefaults()) {
        defaults.removeObject(forKey: PreferencesScrollTarget.defaultsKey)
        defaults.removeObject(forKey: PreferencesPortableArchiveRestoreRequest.defaultsKey)
        switch self {
        case .general:
            defaults.set("general", forKey: "preferences.selectedSection")
        case .idleDetection:
            defaults.set("general", forKey: "preferences.selectedSection")
            defaults.set(
                PreferencesScrollTarget.idleDetection,
                forKey: PreferencesScrollTarget.defaultsKey
            )
        case .tagsRules:
            defaults.set("tags", forKey: "preferences.selectedSection")
            defaults.set("tagsRules", forKey: "preferences.tags.selectedSubsection")
            defaults.set("tags", forKey: "preferences.tagsRules.selectedSection")
        case .tagWizard:
            defaults.set("tags", forKey: "preferences.selectedSection")
            defaults.set("appMappings", forKey: "preferences.tags.selectedSubsection")
        case .support:
            defaults.set("support", forKey: "preferences.selectedSection")
            defaults.set(false, forKey: "preferences.support.openHealthReport")
        case .supportHealth:
            defaults.set("support", forKey: "preferences.selectedSection")
            defaults.set(true, forKey: "preferences.support.openHealthReport")
        case .privacy:
            defaults.set("privacy", forKey: "preferences.selectedSection")
        case .portableArchiveRestore:
            defaults.set("privacy", forKey: "preferences.selectedSection")
            defaults.set(
                PreferencesScrollTarget.portableArchive,
                forKey: PreferencesScrollTarget.defaultsKey
            )
            PreferencesPortableArchiveRestoreRequest.request(in: defaults)
#if DEBUG
        case .debug:
            defaults.set("debug", forKey: "preferences.selectedSection")
#endif
        }
    }
}

/// Routes settings destinations and every window/application dismissal through
/// the currently rendered Preferences view before persisted navigation changes.
final class PreferencesNavigationRequestCenter {
    static let shared = PreferencesNavigationRequestCenter()

    private typealias Registration = (
        id: UUID,
        navigationHandler: (PreferencesNavigationDestination) -> Void,
        dismissalHandler: (
            DashboardDismissalContinuation,
            Bool
        ) -> DashboardDismissalRequestResult,
        cancelPreparedDismissalHandler: () -> Void
    )

    private var registration: Registration?
    private var authorizesNextWindowClose = false

    private init() {}

    func register(
        id: UUID,
        navigationHandler: @escaping (PreferencesNavigationDestination) -> Void,
        dismissalHandler: @escaping (
            DashboardDismissalContinuation,
            Bool
        ) -> DashboardDismissalRequestResult,
        cancelPreparedDismissalHandler: @escaping () -> Void
    ) {
        authorizesNextWindowClose = false
        registration = (
            id: id,
            navigationHandler: navigationHandler,
            dismissalHandler: dismissalHandler,
            cancelPreparedDismissalHandler: cancelPreparedDismissalHandler
        )
    }

    func unregister(id: UUID) {
        guard registration?.id == id else { return }
        registration = nil
        authorizesNextWindowClose = false
    }

    @discardableResult
    func request(_ destination: PreferencesNavigationDestination) -> Bool {
        guard let handler = registration?.navigationHandler else { return false }
        handler(destination)
        return true
    }

    func requestDismissal(
        _ continuation: DashboardDismissalContinuation,
        preparesApplicationDeparture: Bool = false
    ) -> DashboardDismissalRequestResult {
        guard let handler = registration?.dismissalHandler else { return .allow }
        let guardedContinuation: DashboardDismissalContinuation
        if preparesApplicationDeparture {
            guardedContinuation = continuation
        } else {
            guardedContinuation = DashboardDismissalContinuation(
                approve: { [weak self] in
                    self?.authorizesNextWindowClose = true
                    continuation.approve()
                },
                cancel: continuation.cancel
            )
        }
        return handler(guardedContinuation, preparesApplicationDeparture)
    }

    func cancelPreparedDismissal() {
        registration?.cancelPreparedDismissalHandler()
    }

    func authorizeNextWindowClose() {
        authorizesNextWindowClose = true
    }

    func consumeApprovedWindowClose() -> Bool {
        guard authorizesNextWindowClose else { return false }
        authorizesNextWindowClose = false
        return true
    }
}

/// Installs a transparent close guard around SwiftUI's or AppKit's existing
/// settings-window delegate.
final class PreferencesWindowCloseGuardToken {
    private final class DelegateProxy: NSObject, NSWindowDelegate {
        weak var owner: PreferencesWindowCloseGuardToken?
        weak var downstream: NSWindowDelegate?

        func windowShouldClose(_ sender: NSWindow) -> Bool {
            owner?.windowShouldClose(sender) ?? (downstream?.windowShouldClose?(sender) ?? true)
        }

        override func responds(to selector: Selector!) -> Bool {
            super.responds(to: selector)
                || downstream?.responds(to: selector) == true
        }

        override func forwardingTarget(for selector: Selector!) -> Any? {
            if downstream?.responds(to: selector) == true {
                return downstream
            }
            return super.forwardingTarget(for: selector)
        }
    }

    private let proxy = DelegateProxy()
    private weak var window: NSWindow?
    init() {
        proxy.owner = self
    }

    func attach(to window: NSWindow) {
        if self.window === window, window.delegate === proxy {
            return
        }
        detach()
        self.window = window
        proxy.downstream = window.delegate
        window.delegate = proxy
    }

    func detach() {
        if window?.delegate === proxy {
            window?.delegate = proxy.downstream
        }
        window = nil
        proxy.downstream = nil
    }

    private func windowShouldClose(_ sender: NSWindow) -> Bool {
        if PreferencesNavigationRequestCenter.shared.consumeApprovedWindowClose() {
            return proxy.downstream?.windowShouldClose?(sender) ?? true
        }

        let result = PreferencesNavigationRequestCenter.shared.requestDismissal(
            DashboardDismissalContinuation(
                approve: { [weak self, weak sender] in
                    guard let self, let sender, self.window === sender else { return }
                    sender.performClose(nil)
                },
                cancel: {}
            )
        )
        guard result == .allow else { return false }
        return proxy.downstream?.windowShouldClose?(sender) ?? true
    }
}

enum PreferencesScrollTarget {
    static let defaultsKey = "preferences.scrollTarget"
    static let idleDetection = "preferences.general.idleDetection"
    static let portableArchive = "preferences.privacy.portableArchive"
}

enum PreferencesPortableArchiveRestoreRequest {
    static let defaultsKey = "preferences.privacy.portableArchiveRestoreRequest"

    static func request(in defaults: UserDefaults = AppRuntime.configuredDefaults()) {
        defaults.set(UUID().uuidString, forKey: defaultsKey)
    }
}

enum AppWindowRoute {
    case dashboard
    case integrations
    case settings(PreferencesNavigationDestination? = nil)
    case welcome
    case quickMarker
}

final class AppWindowRouter {
    static let shared = AppWindowRouter()

    private var openSceneHandler: ((String) -> Void)?
    private var dismissSceneHandler: ((String) -> Void)?
    private var hasPendingManualWorkRequest = false

    private init() {}

    func registerSceneHandlers(
        openScene: @escaping (String) -> Void,
        dismissScene: @escaping (String) -> Void
    ) {
        openSceneHandler = openScene
        dismissSceneHandler = dismissScene
    }

    func open(_ route: AppWindowRoute) {
        DispatchQueue.main.async {
            switch route {
            case .dashboard:
                self.openDashboardScene(destination: .pendingReview)
            case .integrations:
                self.openDashboardScene(destination: .integrations)
            case .settings(let destination):
                self.openSettings(destination: destination)
            case .welcome:
                self.openScene(id: AppWindowSceneID.welcome) {
                    OnboardingWindowController.shared.show()
                }
            case .quickMarker:
                guard self.captureEntryAvailable else {
                    self.routeUnavailableCaptureEntryIfNeeded()
                    return
                }
                QuickMarkerPanelController.shared.show()
            }
        }
    }

    func openDashboard(destination: DashboardNavigationDestination = .pendingReview) {
        DispatchQueue.main.async {
            self.openDashboardScene(destination: destination)
        }
    }

    /// Brings the main window forward without rewriting the user's persisted
    /// destination. Startup recovery notices belong above every dashboard
    /// section, so presenting one must not silently move the user elsewhere.
    func openDashboardPreservingSelection() {
        DispatchQueue.main.async {
            self.openScene(id: AppWindowSceneID.dashboard) {
                DashboardWindowController.shared.show()
            }
        }
    }

    /// Brings Settings forward without applying a destination that could
    /// replace an editor protected by the live Preferences view.
    func openSettingsPreservingSelection() {
        DispatchQueue.main.async {
            self.openScene(id: AppWindowSceneID.settings) {
                PreferencesWindowController.shared.show()
            }
        }
    }

    /// Opens the capture panel with an explicit semantic mode. Use this for
    /// labeled entry points such as “Add Note” and “Interval Note” so the
    /// panel never inherits an unrelated mode from its previous use.
    func openQuickMarker(
        mode: QuickMarkerMode,
        action: QuickMarkerAction = .toggle
    ) {
        DispatchQueue.main.async {
            guard self.captureEntryAvailable else {
                self.routeUnavailableCaptureEntryIfNeeded()
                return
            }
            AppState.shared.quickMarkerMode = mode
            AppState.shared.quickMarkerAction = action
            QuickMarkerPanelController.shared.show()
        }
    }

    func openManualWorkBlock() {
        DispatchQueue.main.async {
            guard self.captureEntryAvailable else {
                self.routeUnavailableCaptureEntryIfNeeded()
                return
            }
            self.hasPendingManualWorkRequest = true
            self.openDashboardScene(destination: .pendingReview)
            NotificationCenter.default.post(name: .chronicleRequestManualWorkBlock, object: nil)
        }
    }

    func consumeManualWorkBlockRequest() -> Bool {
        guard hasPendingManualWorkRequest else { return false }
        hasPendingManualWorkRequest = false
        return true
    }

    func close(_ route: AppWindowRoute) {
        DispatchQueue.main.async {
            switch route {
            case .dashboard, .integrations:
                let dismissDashboard = {
                    self.dismissScene(id: AppWindowSceneID.dashboard) {
                        DashboardWindowController.shared.close()
                    }
                }
                let result = DashboardNavigationRequestCenter.shared.requestDismissal(
                    DashboardDismissalContinuation(
                        approve: dismissDashboard,
                        cancel: {}
                    )
                )
                if result == .allow {
                    dismissDashboard()
                }
            case .settings:
                let dismissSettings = {
                    self.dismissScene(id: AppWindowSceneID.settings) {
                        PreferencesWindowController.shared.close()
                    }
                }
                let result = PreferencesNavigationRequestCenter.shared.requestDismissal(
                    DashboardDismissalContinuation(
                        approve: dismissSettings,
                        cancel: {}
                    )
                )
                if result == .allow {
                    PreferencesNavigationRequestCenter.shared.authorizeNextWindowClose()
                    dismissSettings()
                }
            case .welcome:
                self.dismissScene(id: AppWindowSceneID.welcome) {
                    OnboardingWindowController.shared.close()
                }
            case .quickMarker:
                QuickMarkerPanelController.shared.closePanel()
            }
        }
    }

    /// Closes the dashboard after its live departure guard has already
    /// approved the exact destructive transition. Keeping this in the same
    /// main-thread turn avoids a second guard request and leaves no user-event
    /// window in which a new draft can appear before archive shutdown starts.
    func closeDashboardAfterApprovedDismissal() {
        let close = { [self] in
            dismissScene(id: AppWindowSceneID.dashboard) {
                DashboardWindowController.shared.close()
            }
        }
        if Thread.isMainThread {
            close()
        } else {
            DispatchQueue.main.async(execute: close)
        }
    }

    private func openSettings(destination: PreferencesNavigationDestination?) {
        if let destination,
           !PreferencesNavigationRequestCenter.shared.request(destination) {
            applySettingsDestination(destination)
        }
        self.openScene(id: AppWindowSceneID.settings) {
            PreferencesWindowController.shared.show()
        }
    }

    private var captureEntryAvailable: Bool {
        CaptureEntryAvailabilityPolicy.isAvailable(
            onboardingCompleted: AppState.shared.onboardingCompleted,
            archiveReady: AppState.shared.archiveReady,
            isUITestMode: AppRuntime.allowsCaptureBeforeOnboarding,
            requiresUnconditionalTermination: ArchiveCriticalOperationCoordinator.shared
                .requiresUnconditionalTermination
        )
    }

    private func routeUnavailableCaptureEntryIfNeeded() {
        guard !AppState.shared.onboardingCompleted,
              !AppRuntime.allowsCaptureBeforeOnboarding else { return }
        openWelcomeScene()
    }

    private func openWelcomeScene() {
        openScene(id: AppWindowSceneID.welcome) {
            OnboardingWindowController.shared.show()
        }
    }

    private func openDashboardScene(destination: DashboardNavigationDestination) {
        if !DashboardNavigationRequestCenter.shared.request(destination) {
            destination.apply()
        }
        self.openScene(id: AppWindowSceneID.dashboard) {
            DashboardWindowController.shared.show()
        }
    }

    private func applySettingsDestination(_ destination: PreferencesNavigationDestination) {
        destination.apply()
    }

    private func openScene(id: String, fallback: () -> Void) {
        AppActivationCoordinator.shared.prepareForWindowPresentation()
        guard let openSceneHandler else {
            fallback()
            return
        }
        NSApp.activate(ignoringOtherApps: true)
        openSceneHandler(id)
    }

    private func dismissScene(id: String, fallback: () -> Void) {
        guard let dismissSceneHandler else {
            fallback()
            AppActivationCoordinator.shared.refreshSoon()
            return
        }
        dismissSceneHandler(id)
        AppActivationCoordinator.shared.refreshSoon()
    }
}
