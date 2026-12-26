//
//  QuickMarkerPanelView.swift
//  Chronicle
//
//  Created by Chronicle on 2026/2/4.
//

import Combine
import SwiftUI

struct QuickMarkerPanelView: View {
    private enum ScrollAnchor {
        static let composer = "quickMarker.scroll.composer"
    }

    private enum PendingPanelAction {
        case close
        case dailyLog
        case notes
        case protectedDeparture(DashboardDismissalContinuation)
    }

    let onDraftChange: (String) -> Void
    let onClose: () -> Void

    @EnvironmentObject private var appState: AppState
    @ObservedObject private var reportSettings = ReportSettings.shared
    @ObservedObject private var dailyExportState = DailyLogExportAction.state
    @State private var contextDate = Date()
    @State private var draftText = ""
    @State private var submissionState = QuickMarkerSubmissionState()
    @State private var pendingPanelAction: PendingPanelAction?

    init(
        onDraftChange: @escaping (String) -> Void = { _ in },
        onClose: @escaping () -> Void
    ) {
        self.onDraftChange = onDraftChange
        self.onClose = onClose
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            QuickCaptureHeader(
                mode: quickMarkerModeSelection,
                isSubmitting: submissionState.isSubmitting,
                onClose: requestClosePanel
            )

            ScrollViewReader { proxy in
                ScrollView {
                    panelWorkspace
                        .id(ScrollAnchor.composer)
                        .padding(.bottom, DesignSystem.Spacing.xs)
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("quickMarker.scroll")
                .onAppear {
                    resetPanelPresentation(using: proxy)
                }
                .onChange(of: appState.quickMarkerMode) { _, _ in
                    scrollToComposer(using: proxy)
                }
                .onReceive(
                    NotificationCenter.default.publisher(
                        for: .chronicleQuickMarkerPanelDidPresent
                    )
                ) { _ in
                    resetPanelPresentation(using: proxy)
                }
            }
        }
        .padding(DesignSystem.Spacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignSystem.Colors.paper)
        .onExitCommand(perform: requestClosePanel)
        .onReceive(Self.contextClock) { date in
            contextDate = date
        }
        .onAppear {
            QuickMarkerProtectedDepartureCoordinator.shared.registerDismissalHandler {
                requestProtectedDeparture($0)
            }
        }
        .confirmationDialog(
            L("quick_marker.route.unsaved.title"),
            isPresented: unsavedPanelConfirmationBinding,
            titleVisibility: .visible
        ) {
            Button(L("quick_marker.route.unsaved.leave"), role: .destructive) {
                confirmPendingPanelAction()
            }
            Button(L("actions.cancel"), role: .cancel) {
                cancelPendingPanelAction()
            }
        } message: {
            Text("quick_marker.route.unsaved.message")
        }
    }

    private var quickMarkerModeSelection: Binding<QuickMarkerMode> {
        Binding(
            get: { appState.quickMarkerMode },
            set: { requestedMode in
                DispatchQueue.main.async {
                    guard appState.quickMarkerMode != requestedMode else { return }
                    appState.quickMarkerMode = requestedMode
                }
            }
        )
    }

    private var panelWorkspace: some View {
        QuickCaptureColumns {
            captureEntry
        } context: {
            panelSideRail
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickMarker.workspace")
    }

    private var captureEntry: some View {
        QuickMarkerEntryView(
            submissionState: $submissionState,
            timestampProvider: { Date() },
            autoFocus: true,
            triggerSource: .hotkey,
            onDraftChange: {
                draftText = $0
                onDraftChange($0)
            },
            onSubmit: AppRuntime.isUITestMode ? nil : onClose,
            onCancel: requestClosePanel
        )
    }

    private var panelSideRail: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            panelSideRailSection(
                titleKey: "quick_marker.side.context_title",
                accessibilityIdentifier: "quickMarker.contextSection"
            ) {
                contextStrip
            }
            Divider()
            panelSideRailSection(
                titleKey: "quick_marker.side.route_title",
                accessibilityIdentifier: "quickMarker.routeSection"
            ) {
                captureRouteStrip
                captureRouteActions
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickMarker.sideRail")
    }

    private func panelSideRailSection<Content: View>(
        titleKey: LocalizedStringKey,
        accessibilityIdentifier: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            Text(titleKey)
                .font(DesignSystem.Typography.sectionHeader)
                .foregroundStyle(DesignSystem.Colors.primaryText)
                .accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func panelActionLabel(_ title: String, systemImage: String) -> some View {
        ActionButtonLabel(title, systemImage: systemImage)
    }

    private var contextStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            contextItem(
                titleKey: "quick_marker.context.local_title",
                detail: L("quick_marker.context.local_detail"),
                systemImage: "lock.shield",
                tone: .success,
                accessibilityIdentifier: "quickMarker.context.local"
            )
            contextItem(
                titleKey: "quick_marker.context.time_title",
                detail: currentTimeText,
                systemImage: "clock",
                tone: .info,
                accessibilityIdentifier: "quickMarker.context.time"
            )
            contextItem(
                titleKey: "quick_marker.context.app_title",
                detail: currentAppName,
                systemImage: "app",
                tone: .neutral,
                accessibilityIdentifier: "quickMarker.context.app"
            )
            contextItem(
                titleKey: "quick_marker.context.log_title",
                detail: dailyLogContextDetail,
                systemImage: dailyLogContextIconName,
                tone: dailyLogContextTone,
                accessibilityIdentifier: "quickMarker.context.dailyLog"
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickMarker.context")
    }

    private var captureRouteStrip: some View {
        let session = appState.quickMarkerMode == .interval
        return VStack(alignment: .leading, spacing: 12) {
            captureRouteItem(
                titleKey: session ? "quick_marker.guidance.interval_title" : "quick_marker.route.capture_title",
                detailKey: session ? "quick_marker.intent.interval_start_detail" : "quick_marker.route.capture_detail",
                systemImage: session ? "timer" : "square.and.pencil",
                tone: .info,
                accessibilityIdentifier: "quickMarker.route.capture"
            )
            captureRouteItem(
                titleKey: "quick_marker.route.review_title",
                detailKey: "quick_marker.route.review_detail",
                systemImage: "clock.arrow.circlepath",
                tone: .success,
                accessibilityIdentifier: "quickMarker.route.review"
            )
            captureRouteItem(
                titleKey: dailyLogRouteTitleKey,
                detailKey: dailyLogRouteDetailKey,
                systemImage: dailyLogRouteIconName,
                tone: dailyLogContextTone,
                accessibilityIdentifier: "quickMarker.route.closeout"
            )
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickMarker.route")
    }

    private var captureRouteActions: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            if draftHasContext {
                unsavedRouteWarning
            }

            ActionButtonStack {
                Button {
                    requestDailyLogRouteAction()
                } label: {
                    dailyLogRouteActionLabel
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .tint(DesignSystem.Colors.accentSkyBlue)
                .disabled(dailyExportState.isRunning)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("quickMarker.route.dailyLogAction")

                Button {
                    requestOpenNotes()
                } label: {
                    panelActionLabel(L("quick_marker.status.open_notes"), systemImage: "note.text")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .frame(maxWidth: .infinity)
                .accessibilityIdentifier("quickMarker.route.openNotes")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickMarker.route.actions")
    }

    private func resetPanelPresentation(using proxy: ScrollViewProxy) {
        contextDate = Date()
        scrollToComposer(using: proxy)

        // The editor claims focus just after appearing. Reassert the top anchor
        // once that focus transition settles so a previously compact or scrolled
        // panel always reopens with the composer in view.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) {
            scrollToComposer(using: proxy)
        }
    }

    private func scrollToComposer(using proxy: ScrollViewProxy) {
        proxy.scrollTo(ScrollAnchor.composer, anchor: .top)
    }

    private var unsavedRouteWarning: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text("quick_marker.route.unsaved.warning_title")
                    .font(DesignSystem.Typography.smallLabel)
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                Text(L(appState.quickMarkerMode == .interval
                       ? "quick_marker.route.unsaved.session_detail" : "quick_marker.route.unsaved.warning_detail"))
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "pencil.and.outline")
                .foregroundStyle(DesignSystem.Colors.caution)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(DesignSystem.Colors.caution.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("quickMarker.route.unsavedWarning")
    }

    private func captureRouteItem(
        titleKey: LocalizedStringKey,
        detailKey: LocalizedStringKey,
        systemImage: String,
        tone: DesignSystem.StatusTone,
        accessibilityIdentifier: String
    ) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Image(systemName: systemImage)
                .font(DesignSystem.Typography.smallLabel)
                .foregroundColor(tone.color)
                .frame(width: 14)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 3) {
                Text(titleKey)
                    .font(DesignSystem.Typography.smallLabel)
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(detailKey)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 0)
        }
        .frame(minWidth: 132, maxWidth: .infinity, minHeight: 36, alignment: .topLeading)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func contextItem(
        titleKey: LocalizedStringKey,
        detail: String,
        systemImage: String,
        tone: DesignSystem.StatusTone,
        accessibilityIdentifier: String
    ) -> some View {
        let title = Label(titleKey, systemImage: systemImage)
            .font(DesignSystem.Typography.caption)
            .foregroundStyle(DesignSystem.Colors.secondaryText)
        let value = Text(verbatim: detail)
            .font(DesignSystem.Typography.smallLabel)
            .foregroundStyle(tone == .info ? DesignSystem.Colors.primaryText : tone.color)
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                title.fixedSize()
                Spacer(minLength: 0)
                value.fixedSize()
            }
            VStack(alignment: .leading, spacing: 4) {
                title
                value.fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
                    .padding(.leading, 20)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 20, alignment: .leading)
        .help(detail)
        .accessibilityElement(children: .combine)
        .accessibilityHint(detail)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var currentAppName: String {
        let appName = appState.currentActiveAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        if appName.isEmpty || appName == "Unknown" {
            return L("quick_marker.context.app_unknown")
        }
        return appName
    }

    private var currentTimeText: String {
        Self.timeFormatter.string(from: contextDate)
    }

    private var draftHasContext: Bool {
        !draftText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var dailyLogContextDetail: String {
        if dailyExportState.isRunning {
            return L("quick_marker.context.log_saving")
        }
        if dailyLogFailedToday {
            return L("quick_marker.context.log_failed")
        }
        if dailyLogSavedToday {
            return L("quick_marker.context.log_saved")
        }
        if reportSettings.dailyFolderBookmark == nil {
            return L("quick_marker.context.log_needs_folder")
        }
        return L("quick_marker.context.log_ready")
    }

    private var dailyLogContextIconName: String {
        if dailyExportState.isRunning {
            return "arrow.clockwise"
        }
        if dailyLogFailedToday {
            return "exclamationmark.triangle.fill"
        }
        if dailyLogSavedToday {
            return "checkmark.seal"
        }
        if reportSettings.dailyFolderBookmark == nil {
            return "folder.badge.plus"
        }
        return "doc.badge.plus"
    }

    private var dailyLogContextTone: DesignSystem.StatusTone {
        if dailyExportState.isRunning {
            return .info
        }
        if dailyLogFailedToday {
            return .critical
        }
        if dailyLogSavedToday {
            return .success
        }
        if reportSettings.dailyFolderBookmark == nil {
            return .warning
        }
        return .info
    }

    private var dailyLogRouteTitleKey: LocalizedStringKey {
        if dailyExportState.isRunning {
            return "quick_marker.route.closeout_saving_title"
        }
        if dailyLogFailedToday {
            return "quick_marker.route.closeout_failed_title"
        }
        if dailyLogSavedToday {
            return "quick_marker.route.closeout_saved_title"
        }
        if reportSettings.dailyFolderBookmark == nil {
            return "quick_marker.route.closeout_setup_title"
        }
        return "quick_marker.route.closeout_title"
    }

    private var dailyLogRouteDetailKey: LocalizedStringKey {
        if dailyExportState.isRunning {
            return "quick_marker.route.closeout_saving_detail"
        }
        if dailyLogFailedToday {
            return "quick_marker.route.closeout_failed_detail"
        }
        if dailyLogSavedToday {
            return "quick_marker.route.closeout_saved_detail"
        }
        if reportSettings.dailyFolderBookmark == nil {
            return "quick_marker.route.closeout_setup_detail"
        }
        return "quick_marker.route.closeout_detail"
    }

    private var dailyLogRouteIconName: String {
        if dailyExportState.isRunning {
            return "arrow.clockwise"
        }
        if dailyLogFailedToday {
            return "exclamationmark.triangle.fill"
        }
        if dailyLogSavedToday {
            return "checkmark.seal.fill"
        }
        if reportSettings.dailyFolderBookmark == nil {
            return "folder.badge.plus"
        }
        return "doc.badge.plus"
    }

    private var dailyLogRouteActionTitleKey: String {
        if dailyExportState.isRunning {
            return "quick_marker.status.saving_daily_log"
        }
        if reportSettings.dailyFolderBookmark == nil {
            return "quick_marker.status.set_log_folder"
        }
        if dailyLogFailedToday {
            return "quick_marker.status.retry_daily_log"
        }
        if dailyLogSavedToday {
            return "quick_marker.status.open_daily_log"
        }
        return "quick_marker.status.review_daily_log"
    }

    private var dailyLogRouteActionIconName: String {
        if dailyExportState.isRunning {
            return "arrow.clockwise"
        }
        if reportSettings.dailyFolderBookmark == nil {
            return "folder.badge.plus"
        }
        if dailyLogFailedToday {
            return "arrow.clockwise"
        }
        if dailyLogSavedToday {
            return "doc.text.magnifyingglass"
        }
        return "doc.text"
    }

    @ViewBuilder
    private var dailyLogRouteActionLabel: some View {
        if dailyExportState.isRunning {
            ProgressActionButtonLabel(L(dailyLogRouteActionTitleKey))
        } else {
            panelActionLabel(L(dailyLogRouteActionTitleKey), systemImage: dailyLogRouteActionIconName)
        }
    }

    private var dailyLogSavedToday: Bool {
        reportSettings.dailyExportSucceeded(for: contextDate)
    }

    private var dailyLogFailedToday: Bool {
        reportSettings.dailyExportFailed(for: contextDate)
    }

    private var unsavedPanelConfirmationBinding: Binding<Bool> {
        Binding(
            get: { pendingPanelAction != nil },
            set: { isPresented in
                if !isPresented {
                    cancelPendingPanelAction()
                }
            }
        )
    }

    private func requestProtectedDeparture(
        _ continuation: DashboardDismissalContinuation
    ) -> DashboardDismissalRequestResult {
        guard pendingPanelAction == nil else { return .deny }
        guard draftHasContext else { return .allow }
        pendingPanelAction = .protectedDeparture(continuation)
        return .awaitingConfirmation
    }

    private func requestClosePanel() {
        guard !draftHasContext else {
            pendingPanelAction = .close
            return
        }
        onClose()
    }

    private func requestDailyLogRouteAction() {
        guard !draftHasContext else {
            pendingPanelAction = .dailyLog
            return
        }
        performDailyLogRouteAction()
    }

    private func requestOpenNotes() {
        guard !draftHasContext else {
            pendingPanelAction = .notes
            return
        }
        openNotes()
    }

    private func confirmPendingPanelAction() {
        guard let action = pendingPanelAction else { return }
        pendingPanelAction = nil

        switch action {
        case .close:
            onClose()
        case .dailyLog:
            performDailyLogRouteAction()
        case .notes:
            openNotes()
        case .protectedDeparture(let continuation):
            continuation.approve()
        }
    }

    private func cancelPendingPanelAction() {
        guard let action = pendingPanelAction else { return }
        pendingPanelAction = nil
        if case .protectedDeparture(let continuation) = action {
            continuation.cancel()
        }
    }

    private func performDailyLogRouteAction() {
        if reportSettings.dailyFolderBookmark == nil {
            AppWindowRouter.shared.openDashboard(destination: .integrations)
        } else {
            appState.selectedDate = Date()
            AppWindowRouter.shared.openDashboard(destination: .integrations)
        }
        onClose()
    }

    private func openNotes() {
        AppWindowRouter.shared.openDashboard(destination: .notes)
        onClose()
    }

    private static let contextClock = Timer
        .publish(every: 30, on: .main, in: .common)
        .autoconnect()

    private static var timeFormatter: DateFormatter {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.timeStyle = .short
        formatter.dateStyle = .none
        return formatter
    }
}

/// Reflow the context column without replacing the editor or its draft on resize.
struct QuickCaptureColumns<Editor: View, Context: View>: View {
    @ViewBuilder let editor: () -> Editor
    @ViewBuilder let context: () -> Context

    var body: some View {
        AdaptiveRow(leadingWidth: 354, spacing: DesignSystem.Spacing.md,
                    rowSpacing: DesignSystem.Spacing.md, alignTop: true, sidebarWidth: 238) {
            editor().frame(maxWidth: .infinity, alignment: .topLeading)
            context()
        }
    }
}

/// Keep the native mode picker outside the scroll view so its segments remain
/// reachable while the editor and the context column move underneath it.
struct QuickCaptureHeader: View {
    @Binding var mode: QuickMarkerMode
    let isSubmitting: Bool
    let onClose: () -> Void
    @State private var isCloseHovering = false

    var body: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            (mode == .point ? JournalVignette.notebook : .watch).image(side: 39)
            panelHeaderCopy
            Spacer(minLength: DesignSystem.Spacing.sm)
            modeSelector
                .fixedSize()
                .disabled(isSubmitting)
            headerCloseButton
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickMarker.panelHeaderRow")
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("quickMarker.panelHeader")
    }

    private var modeSelector: some View {
        Picker(L("quick_marker.capture.mode_label"), selection: $mode) {
            Text(L("quick_marker.mode.point")).tag(QuickMarkerMode.point)
            Text(L("quick_marker.mode.interval")).tag(QuickMarkerMode.interval)
        }
        .labelsHidden()
        .pickerStyle(.segmented)
        .accessibilityIdentifier("quickMarker.mode")
    }

    private var panelHeaderCopy: some View {
        Text(L("quick_marker.title"))
            .font(DesignSystem.Typography.title)
            .foregroundStyle(DesignSystem.Colors.primaryText)
            .accessibilityAddTraits(.isHeader)
            .accessibilityHint(L("quick_marker.subtitle"))
    }

    private var headerCloseButton: some View {
        Button {
            onClose()
        } label: {
            Image(systemName: "xmark")
                .font(.caption.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .frame(width: 28, height: 28)
                .background(isCloseHovering ? DesignSystem.Colors.hairline : DesignSystem.Colors.inset, in: Circle())
        }
        .buttonStyle(.borderless)
        .contentShape(Circle())
        .onHover { isCloseHovering = $0 }
        .help(L("actions.close"))
        .accessibilityLabel(L("actions.close"))
        .accessibilityIdentifier("quickMarker.headerClose")
    }
}

#Preview {
    QuickMarkerPanelView(onClose: {})
        .environmentObject(AppState.shared)
}
