//
//  AppWindowScenes.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import AppKit
import SwiftUI

enum AppWindowSceneID {
    static let dashboard = "dashboard"
    static let settings = "settings"
    static let welcome = "welcome"
}

enum AppWindowMetrics {
    static let dashboardDefault = CGSize(width: 1_068, height: 756)
    static let dashboardMinimum = CGSize(width: 680, height: 500)
    static let preferencesDefault = CGSize(width: 860, height: 640)
    static let preferencesMinimum = CGSize(width: 640, height: 500)
    static let welcomeDefault = CGSize(width: 980, height: 720)
    static let welcomeMinimum = CGSize(width: 600, height: 460)
    static let quickMarkerDefault = CGSize(width: 800, height: 560)
    static let quickMarkerMinimum = CGSize(width: 520, height: 420)
    static let popoverDefault = CGSize(width: 380, height: 600)
    static let popoverMinimum = CGSize(width: 340, height: 460)

    /// Limit the *outer* frame. A toolbar or a title bar can make a window
    /// wider or taller than the content size passed to AppKit.
    static func initialFrameSize(_ preferred: CGSize, minimum: CGSize, visible: CGSize) -> CGSize {
        CGSize(width: max(minimum.width, min(preferred.width, visible.width - 32)),
               height: max(minimum.height, min(preferred.height, visible.height)))
    }

    /// Only used for first presentation, after trying the user's saved frame.
    @MainActor static func centerNewWindow(_ window: NSWindow) {
        if let space = (window.screen ?? NSScreen.main)?.visibleFrame {
            var frame = window.frame
            frame.size = initialFrameSize(frame.size, minimum: window.minSize, visible: space.size)
            if frame.size != window.frame.size { window.setFrame(frame, display: false) }
        }
        window.center()
    }
}

struct AppWindowRouterCommands: Commands {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    @ObservedObject private var archiveStartupCoordinator: ArchiveStartupCoordinator

    init(archiveStartupCoordinator: ArchiveStartupCoordinator) {
        _archiveStartupCoordinator = ObservedObject(
            wrappedValue: archiveStartupCoordinator
        )
    }

    private var appState: AppState? {
        archiveStartupCoordinator.appState
    }

    private var captureEntryAvailable: Bool {
        guard let appState else { return false }
        return CaptureEntryAvailabilityPolicy.isAvailable(
            onboardingCompleted: appState.onboardingCompleted,
            archiveReady: appState.archiveReady,
            isUITestMode: AppRuntime.allowsCaptureBeforeOnboarding,
            requiresUnconditionalTermination: ArchiveCriticalOperationCoordinator.shared
                .requiresUnconditionalTermination
        )
    }

    private func title(_ key: String, fallback: String) -> String {
        guard appState != nil else { return fallback }
        return L(key)
    }

    var body: some Commands {
        // Command actions exist before the encrypted archive is ready. Register the
        // presentation handles now so initial routing cannot race the AppKit fallback.
        // All actions that read defaults or use the archive remain gated below.
        let _ = AppWindowRouter.shared.registerSceneHandlers(
            openScene: { id in openWindow(id: id) },
            dismissScene: { id in dismissWindow(id: id) }
        )

        return CommandMenu("Chronicle") {
            Group {
                Button(title("time.open", fallback: "Open Time Overview")) {
                    AppWindowRouter.shared.openDashboard(destination: .time)
                }
                .keyboardShortcut("0", modifiers: [.command])

                Button(title("menu.open_dashboard", fallback: "Open Pending Review")) {
                    TelemetryService.shared.increment("dashboard_opened")
                    AppWindowRouter.shared.openDashboard()
                }
                .keyboardShortcut("1", modifiers: [.command])

                Button(title("dashboard.timeline", fallback: "Timeline")) {
                    AppWindowRouter.shared.openDashboard(destination: .timeline)
                }
                .keyboardShortcut("2", modifiers: [.command])

                Button(title("dashboard.notes", fallback: "Notes")) {
                    AppWindowRouter.shared.openDashboard(destination: .notes)
                }
                .keyboardShortcut("3", modifiers: [.command])

                Button(title("dashboard.insights", fallback: "Insights")) {
                    AppWindowRouter.shared.openDashboard(destination: .insights)
                }
                .keyboardShortcut("4", modifiers: [.command])

                Button(title("dashboard.integrations", fallback: "Integrations")) {
                    AppWindowRouter.shared.openDashboard(destination: .integrations)
                }
                .keyboardShortcut("5", modifiers: [.command])

                Divider()

                Button(title("menu.quick_marker", fallback: "Quick Marker")) {
                    AppWindowRouter.shared.openQuickMarker(mode: .point)
                }
                .keyboardShortcut("m", modifiers: [.command, .shift])
                .disabled(!captureEntryAvailable)

                Button(title("menu.review_pending", fallback: "Review Pending")) {
                    TelemetryService.shared.increment("dashboard_opened")
                    AppWindowRouter.shared.openDashboard(destination: .pendingReview)
                }
                .keyboardShortcut("r", modifiers: [.command, .shift])

                Button(title("menu.open_integrations", fallback: "Open Integrations")) {
                    AppWindowRouter.shared.openDashboard(destination: .integrations)
                }
                .keyboardShortcut("e", modifiers: [.command])

                Divider()

                Button(title("preferences.title", fallback: "Preferences")) {
                    TelemetryService.shared.increment("preferences_opened")
                    AppWindowRouter.shared.open(.settings())
                }
                .keyboardShortcut(",", modifiers: [.command])

                Button(title("menu.app_health", fallback: "App Health")) {
                    TelemetryService.shared.increment("support_opened")
                    AppWindowRouter.shared.open(.settings(.supportHealth))
                }

                Button(title("menu.check_updates", fallback: "Check for Updates")) {
                    AppAboutPanelPresenter.checkForUpdates()
                }

                Button(title("menu.welcome", fallback: "Welcome")) {
                    TelemetryService.shared.increment("onboarding_reopened")
                    AppWindowRouter.shared.open(.welcome)
                }

                Divider()

                Button(title("menu.about", fallback: "About Chronicle")) {
                    AppAboutPanelPresenter.show()
                }
            }
            .disabled(appState == nil)
        }
    }
}

private struct SceneWindowConfiguration {
    let titleKey: String?
    let autosaveName: String?
    let minSize: CGSize?
    let initialSize: CGSize
    let resizable: Bool
    let restorable: Bool
}

private struct WindowConfigurationBridge: NSViewRepresentable {
    @EnvironmentObject private var languageManager: AppLanguageManager

    let configuration: SceneWindowConfiguration

    final class Coordinator {
        private var restoredAutosaveNames = Set<String>()

        func shouldRestoreFrame(for autosaveName: String) -> Bool {
            restoredAutosaveNames.insert(autosaveName).inserted
        }
    }

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        let title = configuration.titleKey.map(L)
        let configuration = configuration
        let coordinator = context.coordinator
        DispatchQueue.main.async {
            guard let window = nsView.window else { return }
            AppActivationCoordinator.shared.registerStandardWindow(window)
            if let title {
                window.title = title
            }
            if !AppRuntime.isUITestMode, let autosaveName = configuration.autosaveName, window.frameAutosaveName.isEmpty {
                window.setFrameAutosaveName(autosaveName)
            }
            if let minSize = configuration.minSize {
                window.minSize = NSSize(width: minSize.width, height: minSize.height)
            }
            if configuration.resizable {
                window.styleMask.insert(.resizable)
            } else {
                window.styleMask.remove(.resizable)
            }
            window.isRestorable = configuration.restorable && !AppRuntime.isUITestMode
            if let autosaveName = configuration.autosaveName,
               coordinator.shouldRestoreFrame(for: autosaveName),
               AppRuntime.isUITestMode || !window.setFrameUsingName(autosaveName) {
                // The protected startup placeholder can have a zero ideal size. Use
                // the scene's intended size when no frame was saved by the user.
                window.setContentSize(configuration.initialSize)
                AppWindowMetrics.centerNewWindow(window)
            }
        }
    }
}

struct DashboardWindowSceneRoot: View {
    var body: some View {
        LocalizedRootView {
            DashboardView()
                .frame(
                    minWidth: AppWindowMetrics.dashboardMinimum.width,
                    minHeight: AppWindowMetrics.dashboardMinimum.height
                )
                .background(
                    WindowConfigurationBridge(
                        configuration: SceneWindowConfiguration(
                            titleKey: nil,
                            autosaveName: "ChronicleDashboardWindow",
                            minSize: AppWindowMetrics.dashboardMinimum,
                            initialSize: AppWindowMetrics.dashboardDefault,
                            resizable: true,
                            restorable: true
                        )
                    )
                )
        }
    }
}

struct PreferencesWindowSceneRoot: View {
    var body: some View {
        LocalizedRootView {
            PreferencesView()
                .background(
                    WindowConfigurationBridge(
                        configuration: SceneWindowConfiguration(
                            titleKey: "preferences.title",
                            autosaveName: "ChroniclePreferencesWindow",
                            minSize: AppWindowMetrics.preferencesMinimum,
                            initialSize: AppWindowMetrics.preferencesDefault,
                            resizable: true,
                            restorable: true
                        )
                    )
                )
        }
    }
}

struct WelcomeWindowSceneRoot: View {
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        LocalizedRootView {
            OnboardingView(onClose: {
                dismissWindow(id: AppWindowSceneID.welcome)
            })
            .frame(
                minWidth: AppWindowMetrics.welcomeMinimum.width,
                minHeight: AppWindowMetrics.welcomeMinimum.height
            )
            .background(
                WindowConfigurationBridge(
                    configuration: SceneWindowConfiguration(
                        titleKey: "onboarding.title",
                        autosaveName: "ChronicleOnboardingWindow",
                        minSize: AppWindowMetrics.welcomeMinimum,
                        initialSize: AppWindowMetrics.welcomeDefault,
                        resizable: true,
                        restorable: false
                    )
                )
            )
        }
    }
}
