//
//  QuickMarkerPanelController.swift
//  Chronicle
//
//  Created by Chronicle on 2026/2/4.
//

import AppKit
import SwiftUI

extension Notification.Name {
    static let chronicleQuickMarkerPanelDidPresent = Notification.Name(
        "ChronicleQuickMarkerPanelDidPresent"
    )
}

/// Owns the reversible Quick Capture half of an application departure.
/// Preparation hides the panel without destroying its SwiftUI state and blocks
/// hot-key reopening until the caller either commits or cancels the departure.
final class QuickMarkerProtectedDepartureCoordinator {
    static let shared = QuickMarkerProtectedDepartureCoordinator()

    private struct PanelActions {
        let isVisible: () -> Bool
        let present: () -> Void
        let hide: () -> Void
    }

    private enum Phase: Equatable {
        case awaitingConfirmation
        case prepared
        case committed
    }

    private struct Departure {
        let id: UUID
        let wasVisible: Bool
        var phase: Phase
        var continuation: DashboardDismissalContinuation?
    }

    private var panelActions: PanelActions?
    private var dismissalHandler: (
        (DashboardDismissalContinuation) -> DashboardDismissalRequestResult
    )?
    private var departure: Departure?
    private(set) var hasUnsavedDraft = false

    var allowsPresentation: Bool {
        departure == nil
    }

    func registerPanelActions(
        isVisible: @escaping () -> Bool,
        present: @escaping () -> Void,
        hide: @escaping () -> Void
    ) {
        panelActions = PanelActions(
            isVisible: isVisible,
            present: present,
            hide: hide
        )
    }

    func registerDismissalHandler(
        _ handler: @escaping (
            DashboardDismissalContinuation
        ) -> DashboardDismissalRequestResult
    ) {
        dismissalHandler = handler
    }

    func updateDraft(_ text: String) {
        hasUnsavedDraft = !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func requestPreparation(
        _ continuation: DashboardDismissalContinuation
    ) -> DashboardDismissalRequestResult {
        if let departure {
            // A previously approved destructive transition may fail after its
            // commit boundary and then ask the user to Quit. Reuse that exact
            // authorization; Quick Capture has remained blocked throughout.
            return departure.phase == .committed ? .allow : .deny
        }

        let id = UUID()
        departure = Departure(
            id: id,
            wasVisible: panelActions?.isVisible() == true,
            phase: .awaitingConfirmation,
            continuation: continuation
        )

        if let dismissalHandler {
            let result = dismissalHandler(
                DashboardDismissalContinuation(
                    approve: { [weak self] in
                        self?.approveConfirmation(id: id)
                    },
                    cancel: { [weak self] in
                        self?.cancelConfirmation(id: id)
                    }
                )
            )
            switch result {
            case .allow:
                guard prepare(id: id) else { return .deny }
                return .allow
            case .deny:
                restoreAndClear(id: id)
                return .deny
            case .awaitingConfirmation:
                // A hidden panel can retain an in-memory draft. Bring it
                // forward only for this confirmation; cancellation restores
                // its prior visibility.
                panelActions?.present()
                return .awaitingConfirmation
            }
        }

        // No rendered Quick Capture editor means no draft can exist. If the
        // cached draft says otherwise, fail closed instead of authorizing loss.
        guard !hasUnsavedDraft else {
            restoreAndClear(id: id)
            return .deny
        }
        guard prepare(id: id) else { return .deny }
        return .allow
    }

    @discardableResult
    func commitPreparedDeparture() -> Bool {
        guard var departure else { return false }
        if departure.phase == .committed {
            return true
        }
        guard departure.phase == .prepared else { return false }
        departure.phase = .committed
        departure.continuation = nil
        self.departure = departure
        panelActions?.hide()
        return true
    }

    func cancelPreparedDeparture() {
        guard let departure, departure.phase != .committed else { return }
        restoreAndClear(id: departure.id)
    }

    /// A close outside the protected protocol must resolve an outstanding
    /// confirmation instead of orphaning the archive-operation lease.
    func panelDidClose() {
        guard let departure,
              departure.phase == .awaitingConfirmation,
              let continuation = departure.continuation else { return }
        self.departure = nil
        panelActions?.hide()
        continuation.cancel()
    }

    private func approveConfirmation(id: UUID) {
        guard let continuation = departure?.continuation,
              prepare(id: id) else { return }
        continuation.approve()
    }

    private func cancelConfirmation(id: UUID) {
        guard let continuation = departure?.continuation,
              departure?.id == id,
              departure?.phase == .awaitingConfirmation else { return }
        restoreAndClear(id: id)
        continuation.cancel()
    }

    @discardableResult
    private func prepare(id: UUID) -> Bool {
        guard var departure,
              departure.id == id,
              departure.phase == .awaitingConfirmation else { return false }
        departure.phase = .prepared
        departure.continuation = nil
        self.departure = departure
        panelActions?.hide()
        return true
    }

    private func restoreAndClear(id: UUID) {
        guard let departure, departure.id == id else { return }
        self.departure = nil
        if departure.wasVisible {
            panelActions?.present()
        } else {
            panelActions?.hide()
        }
    }
}

final class QuickMarkerPanelController: NSWindowController, NSWindowDelegate {
    static let shared = QuickMarkerPanelController()
    private static let frameAutosaveName = "ChronicleQuickMarkerPanel"
    private static let minimumPanelSize = AppWindowMetrics.quickMarkerMinimum
    private var hasPreparedInitialFrame = false

    private init() {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: AppWindowMetrics.quickMarkerDefault),
            styleMask: [.titled, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.minSize = Self.minimumPanelSize
        if !AppRuntime.isUITestMode { panel.setFrameAutosaveName(Self.frameAutosaveName) }
        panel.title = L("quick_marker.title")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.isMovableByWindowBackground = true
        panel.isFloatingPanel = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true

        let rootView = LocalizedRootView {
            QuickMarkerPanelView(
                onDraftChange: {
                    QuickMarkerProtectedDepartureCoordinator.shared.updateDraft($0)
                },
                onClose: { [weak panel] in
                    panel?.close()
                }
            )
        }
        .environmentObject(AppState.shared)
        .environmentObject(AppLanguageManager.shared)

        panel.contentViewController = NSHostingController(rootView: rootView)

        super.init(window: panel)
        window?.delegate = self
        QuickMarkerProtectedDepartureCoordinator.shared.registerPanelActions(
            isVisible: { [weak panel] in panel?.isVisible == true },
            present: { [weak self] in self?.presentPanel() },
            hide: { [weak panel] in panel?.orderOut(nil) }
        )
    }

    @available(*, unavailable, message: "Use QuickMarkerPanelController.shared instead.")
    required init?(coder: NSCoder) {
        return nil
    }

    func toggle() {
        guard QuickMarkerProtectedDepartureCoordinator.shared.allowsPresentation else { return }
        guard let window else { return }
        if window.isVisible {
            window.orderOut(nil)
        } else {
            show()
        }
    }

    func show() {
        guard QuickMarkerProtectedDepartureCoordinator.shared.allowsPresentation else { return }
        presentPanel()
    }

    private func presentPanel() {
        guard let window else { return }
        preparePanelFrameIfNeeded(for: window)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        NotificationCenter.default.post(
            name: .chronicleQuickMarkerPanelDidPresent,
            object: window
        )
    }

    func closePanel() {
        guard QuickMarkerProtectedDepartureCoordinator.shared.allowsPresentation else { return }
        window?.close()
    }

    func windowWillClose(_ notification: Notification) {
        QuickMarkerProtectedDepartureCoordinator.shared.panelDidClose()
        window?.orderOut(nil)
    }

    private func preparePanelFrameIfNeeded(for window: NSWindow) {
        window.minSize = Self.minimumPanelSize
        guard !hasPreparedInitialFrame else { return }
        if AppRuntime.isUITestMode || !window.setFrameUsingName(Self.frameAutosaveName) {
            adjustPanelSize(for: window)
            window.center()
        }
        hasPreparedInitialFrame = true
    }

    private func adjustPanelSize(for window: NSWindow) {
        #if DEBUG
        if AppRuntime.isUITestMode && AppRuntime.uiTestUsesMinimumQuickMarkerSize {
            window.setContentSize(Self.minimumPanelSize)
            return
        }
        #endif
        guard let screen = window.screen ?? NSScreen.main ?? NSScreen.screens.first else { return }
        let targetWidth = max(
            Self.minimumPanelSize.width,
            min(screen.visibleFrame.width * 0.56, 980)
        )
        let targetHeight = max(
            Self.minimumPanelSize.height,
            min(max(AppWindowMetrics.quickMarkerDefault.height, screen.visibleFrame.height * 0.58), screen.visibleFrame.height - 80)
        )
        let targetSize = NSSize(width: targetWidth, height: targetHeight)
        if window.frame.size != targetSize {
            window.setContentSize(targetSize)
        }
    }
}
