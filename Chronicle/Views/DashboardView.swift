//
//  DashboardView.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import AppKit
import SwiftUI

nonisolated struct DashboardDepartureProtection: Equatable, Sendable {
    let hasUnsavedChanges: Bool
    let hasPresentedEditor: Bool
    let isBusy: Bool

    static let clean = Self(
        hasUnsavedChanges: false,
        hasPresentedEditor: false,
        isBusy: false
    )
}

nonisolated enum DashboardDepartureDecision: Equatable, Sendable {
    case proceed
    case confirmDiscard
    case stayInPresentedEditor
    case waitUntilIdle
}

nonisolated enum DashboardDepartureGate {
    static func decision(
        isLeaving: Bool,
        protection: DashboardDepartureProtection
    ) -> DashboardDepartureDecision {
        guard isLeaving else { return .proceed }
        if protection.isBusy { return .waitUntilIdle }
        if protection.hasPresentedEditor { return .stayInPresentedEditor }
        if protection.hasUnsavedChanges { return .confirmDiscard }
        return .proceed
    }
}

struct DashboardView: View {
    enum Section: String, Identifiable {
        case time
        case pendingReview = "overview"
        case timeline
        case notes = "markers"
        case insights = "stats"
        case integrations = "reports"
#if DEBUG
        case debug
#endif

        var id: String { accessibilityIdentifier }

        var accessibilityIdentifier: String {
            switch self {
            case .time: return "time"
            case .pendingReview: return "pendingReview"
            case .timeline: return "timeline"
            case .notes: return "notes"
            case .insights: return "insights"
            case .integrations: return "integrations"
#if DEBUG
            case .debug: return "debug"
#endif
            }
        }

        var titleKey: LocalizedStringKey {
            LocalizedStringKey(titleStringKey)
        }

        var titleStringKey: String {
            switch self {
            case .time: return "time.title"
            case .pendingReview: return "dashboard.pending_review"
            case .timeline: return "dashboard.timeline"
            case .notes: return "dashboard.notes"
            case .insights: return "dashboard.insights"
            case .integrations: return "dashboard.integrations"
#if DEBUG
            case .debug: return "dashboard.debug"
#endif
            }
        }

        var systemImage: String {
            switch self {
            case .time: return "chart.bar.fill"
            case .pendingReview: return "tray.full"
            case .timeline: return "clock"
            case .notes: return "note.text"
            case .insights: return "chart.xyaxis.line"
            case .integrations: return "square.and.arrow.up"
#if DEBUG
            case .debug: return "ladybug"
#endif
            }
        }

        var subtitleStringKey: String {
            switch self {
            case .time: return "time.sidebar"
            case .pendingReview: return "dashboard.sidebar.pending_review"
            case .timeline: return "dashboard.sidebar.timeline"
            case .notes: return "dashboard.sidebar.notes"
            case .insights: return "dashboard.sidebar.insights"
            case .integrations: return "dashboard.sidebar.integrations"
#if DEBUG
            case .debug: return "dashboard.sidebar.debug"
#endif
            }
        }

        static var allCases: [Section] {
            var sections: [Section] = [.time, .pendingReview, .timeline, .notes, .insights, .integrations]
#if DEBUG
            if DeveloperDiagnostics.showNavigationItems {
                sections.append(.debug)
            }
#endif
            return sections
        }

        static let defaultSelection: Section = .time

        static func validated(rawValue: String) -> Section {
            let candidate = Section(rawValue: rawValue) ?? defaultSelection
            return allCases.contains(candidate) ? candidate : defaultSelection
        }

        var windowTitle: String {
            String(
                format: L("dashboard.window_title_format"),
                L("app.name"),
                L(titleStringKey)
            )
        }
    }

    private struct WindowTitleBridge: NSViewRepresentable {
        @EnvironmentObject private var languageManager: AppLanguageManager

        let section: Section

        func makeNSView(context: Context) -> NSView {
            NSView(frame: .zero)
        }

        func updateNSView(_ nsView: NSView, context: Context) {
            _ = languageManager.currentLanguage
            let title = section.windowTitle
            DispatchQueue.main.async {
                nsView.window?.title = title
            }
        }
    }

    private struct WindowCloseGuardBridge: NSViewRepresentable {
        final class Coordinator {
            let token = DashboardWindowCloseGuardToken()
        }

        func makeCoordinator() -> Coordinator {
            Coordinator()
        }

        func makeNSView(context: Context) -> NSView {
            NSView(frame: .zero)
        }

        func updateNSView(_ nsView: NSView, context: Context) {
            let token = context.coordinator.token
            DispatchQueue.main.async {
                guard let window = nsView.window else { return }
                token.attach(to: window)
            }
        }

        static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
            coordinator.token.detach()
        }
    }

    private struct PendingDashboardDeparture {
        enum Action {
            case navigate(Section)
            case dismiss(DashboardDismissalContinuation)
        }

        let source: Section
        let action: Action
    }

    @EnvironmentObject private var appState: AppState
    @AppStorage("dashboard.selectedSection") private var selectedSectionRaw = Section.defaultSelection.rawValue
    @State private var archiveRecoveryGeneration = 0
    @State private var pendingReviewEditSessionGeneration = 0
    @State private var notesEditSessionGeneration = 0
    @State private var integrationsEditSessionGeneration = 0
    @State private var notesFocusRequestGeneration = 0
    @State private var integrationsFocusRequestGeneration = 0
    @State private var pendingReviewDepartureProtection = DashboardDepartureProtection.clean
    @State private var notesDepartureProtection = DashboardDepartureProtection.clean
    @State private var integrationsDepartureProtection = DashboardDepartureProtection.clean
    @State private var pendingDeparture: PendingDashboardDeparture?
    @State private var busyDepartureSource: Section?
    @State private var navigationRegistrationID = UUID()

    private var selectedSection: Section {
        Section.validated(rawValue: selectedSectionRaw)
    }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                sidebarHeader

                List(selection: Binding<Section?>(
                    get: { selectedSection },
                    set: { selection in
                        if let selection {
                            requestNavigation(to: selection)
                        }
                    }
                )) {
                    ForEach(Section.allCases) { section in
                        sidebarRow(for: section)
                            .tag(section)
                            .accessibilityIdentifier("dashboard.section.\(section.accessibilityIdentifier)")
                    }
                }
                .listStyle(.sidebar)
                .disabled(!appState.archiveReady)

                sidebarQuickActions
            }
            .navigationSplitViewColumnWidth(min: 178, ideal: 204, max: 254)
        } detail: {
            // Do not let the ideal size of a long scroll view dictate the minimum
            // height of the entire split view. On compact displays that pushed both
            // the sidebar and the top actions thousands of points above the window.
            GeometryReader { surface in
                detailPane
                    .frame(width: surface.size.width, height: surface.size.height, alignment: .top)
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .primaryAction) {
                Button {
                    openQuickNote()
                } label: {
                    Label("menu.quick_marker", systemImage: "square.and.pencil")
                }
                .help(L("menu.quick_marker"))
                .accessibilityIdentifier("dashboard.toolbar.quickCapture")
                .disabled(!appState.archiveReady)

                Button {
                    requestNavigation(to: .pendingReview)
                } label: {
                    Label("menu.review_pending", systemImage: "tray.full")
                }
                .help(L("menu.review_pending"))
                .accessibilityIdentifier("dashboard.toolbar.pendingReview")
                .disabled(!appState.archiveReady)

                Button {
                    AppWindowRouter.shared.open(.settings())
                } label: {
                    Label("preferences.title", systemImage: "gearshape")
                }
                .help(L("preferences.title"))
                .accessibilityIdentifier("dashboard.openPreferences")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(WindowTitleBridge(section: selectedSection))
        .background(WindowCloseGuardBridge())
        .onReceive(NotificationCenter.default.publisher(for: .chronicleArchiveDidBecomeAvailable)) { _ in
            archiveRecoveryGeneration &+= 1
        }
        .onAppear {
            DashboardNavigationRequestCenter.shared.register(
                id: navigationRegistrationID,
                navigationHandler: { destination in
                    requestNavigation(
                        to: Section.validated(rawValue: destination.persistedSectionRawValue)
                    )
                },
                dismissalHandler: { continuation in
                    requestProtectedDismissal(continuation)
                }
            )
        }
        .onChange(of: selectedSection, initial: true) { _, section in
            WorkBlockProjectionService.shared.setLiveReader(
                navigationRegistrationID,
                active: [.pendingReview, .timeline, .insights, .notes].contains(section)
            )
        }
        .onDisappear {
            WorkBlockProjectionService.shared.setLiveReader(navigationRegistrationID, active: false)
            DashboardNavigationRequestCenter.shared.unregister(id: navigationRegistrationID)
        }
        .confirmationDialog(
            L(pendingDepartureUnsavedTitleKey),
            isPresented: pendingDepartureConfirmationBinding,
            titleVisibility: .visible
        ) {
            Button(L(pendingDepartureDiscardKey), role: .destructive) {
                confirmPendingDeparture()
            }
            .accessibilityIdentifier(pendingDepartureDiscardAccessibilityIdentifier)

            Button(L(pendingDepartureKeepKey), role: .cancel) {
                cancelPendingDeparture()
            }
            .accessibilityIdentifier(pendingDepartureKeepAccessibilityIdentifier)
        } message: {
            Text(L(pendingDepartureUnsavedMessageKey))
        }
        .alert(
            L(busyDepartureTitleKey),
            isPresented: busyDepartureAlertBinding
        ) {
            Button(L(busyDepartureKeepKey), role: .cancel) {
                clearBusyDepartureAlert()
            }
        } message: {
            Text(L(busyDepartureMessageKey))
        }
    }

    private var detailPane: some View {
        VStack(spacing: 0) {
            if appState.archiveReady,
               let notice = appState.archiveRecoveryNotice {
                ArchiveRecoveryNoticeView(
                    notice: notice,
                    isPresentationVisible: true,
                    onReviewHistory: {
                        requestNavigation(to: .timeline)
                    },
                    onOpenHealth: {
                        AppWindowRouter.shared.open(.settings(.supportHealth))
                    }
                )
                .padding(.horizontal, DesignSystem.Spacing.lg)
                .padding(.top, DesignSystem.Spacing.md)

                Divider()
                    .padding(.top, DesignSystem.Spacing.md)
            }

            Group {
                if appState.archiveReady {
                    contentView
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .id(archiveRecoveryGeneration)
                } else {
                    archiveCapabilityView
                }
            }
        }
    }

    private var sidebarHeader: some View {
        HStack(spacing: 9) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().scaledToFit().frame(width: 39, height: 39)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text("app.name").font(.system(size: 17, weight: .semibold, design: .rounded))
                HStack(spacing: 5) {
                    Circle().fill(recordingIndicator.color).frame(width: 7, height: 7)
                        .accessibilityHidden(true)
                    Text(recordingIndicator.title)
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("dashboard.sidebar.header")
    }

    private var recordingIndicator: (title: LocalizedStringKey, color: Color) {
        switch appState.captureRuntimePresentationState {
        case .recording: return ("menu.status.recording", DesignSystem.Colors.positive)
        case .paused: return ("menu.status.paused", DesignSystem.Colors.caution)
        case .archivePreparing: return ("popover.tracking.archive_preparing", .secondary)
        case .archiveUnavailable: return ("popover.tracking.archive_unavailable", DesignSystem.Colors.danger)
        case .captureSaveFailed: return ("popover.tracking.capture_failed", DesignSystem.Colors.danger)
        case .setupRequired: return ("popover.tracking.setup_required", DesignSystem.Colors.caution)
        }
    }

    private func sidebarRow(for section: Section) -> some View {
        let isSelected = selectedSection == section
        return HStack(spacing: 10) {
            Image(systemName: section.systemImage)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                .frame(width: 20)
            Text(section.titleKey)
                .font(.system(size: 13.5, weight: isSelected ? .semibold : .regular))
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 7)
        .contentShape(Rectangle())
        .help(L(section.subtitleStringKey))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L(section.titleStringKey))
        .accessibilityHint(L(section.subtitleStringKey))
    }

    private var sidebarQuickActions: some View {
        VStack(alignment: .leading, spacing: 4) {
            Divider().padding(.bottom, 10)
            Text("dashboard.sidebar.actions")
                .font(DesignSystem.Typography.smallLabel)
                .foregroundStyle(.secondary)
                .padding(.bottom, 3)
            Button { openQuickNote() } label: {
                Label("popover.controller.quick_note", systemImage: "square.and.pencil")
            }
            .accessibilityIdentifier("dashboard.sidebar.quickNote")
            Button { AppWindowRouter.shared.openManualWorkBlock() } label: {
                Label("popover.controller.manual_work", systemImage: "calendar.badge.plus")
            }
            .accessibilityIdentifier("dashboard.sidebar.manualWork")
            Button { requestNavigation(to: .pendingReview) } label: {
                Label("menu.open_dashboard", systemImage: "tray.full")
            }
            .accessibilityIdentifier("dashboard.sidebar.pendingReview")
        }
        .labelStyle(.titleAndIcon)
        .buttonStyle(SidebarActionStyle())
        .disabled(!appState.archiveReady)
        .padding(.horizontal, 18)
        .padding(.bottom, 18)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.sidebar.quickActions")
    }

    private func openQuickNote() {
        appState.quickMarkerMode = .point
        appState.quickMarkerAction = .toggle
        AppWindowRouter.shared.open(.quickMarker)
    }

    private var pendingDepartureConfirmationBinding: Binding<Bool> {
        Binding(
            get: { pendingDeparture != nil },
            set: { isPresented in
                if !isPresented {
                    cancelPendingDeparture()
                }
            }
        )
    }

    private var busyDepartureAlertBinding: Binding<Bool> {
        Binding(
            get: { busyDepartureSource != nil },
            set: { isPresented in
                if !isPresented {
                    clearBusyDepartureAlert()
                }
            }
        )
    }

    private var pendingDepartureUsesNotesCopy: Bool {
        pendingDeparture?.source == .notes
    }

    private var pendingDepartureUsesIntegrationsCopy: Bool {
        pendingDeparture?.source == .integrations
    }

    private var pendingDepartureUnsavedTitleKey: String {
        if pendingDepartureUsesNotesCopy {
            return "notes.library.navigation.unsaved.title"
        }
        if pendingDepartureUsesIntegrationsCopy {
            return "reports.navigation.unsaved.title"
        }
        return "pending_review.navigation.unsaved.title"
    }

    private var pendingDepartureUnsavedMessageKey: String {
        if pendingDepartureUsesNotesCopy {
            return "notes.library.navigation.unsaved.message"
        }
        if pendingDepartureUsesIntegrationsCopy {
            return "reports.navigation.unsaved.message"
        }
        return "pending_review.navigation.unsaved.message"
    }

    private var pendingDepartureDiscardKey: String {
        if pendingDepartureUsesNotesCopy {
            return "notes.library.navigation.unsaved.discard"
        }
        if pendingDepartureUsesIntegrationsCopy {
            return "reports.navigation.unsaved.discard"
        }
        return "pending_review.navigation.unsaved.discard"
    }

    private var pendingDepartureKeepKey: String {
        if pendingDepartureUsesNotesCopy {
            return "notes.library.navigation.unsaved.keep"
        }
        if pendingDepartureUsesIntegrationsCopy {
            return "reports.navigation.unsaved.keep"
        }
        return "pending_review.navigation.unsaved.keep"
    }

    private var pendingDepartureDiscardAccessibilityIdentifier: String {
        if pendingDepartureUsesNotesCopy {
            return "notes.navigation.discard"
        }
        if pendingDepartureUsesIntegrationsCopy {
            return "reports.navigation.discard"
        }
        return "pendingReview.navigation.discard"
    }

    private var pendingDepartureKeepAccessibilityIdentifier: String {
        if pendingDepartureUsesNotesCopy {
            return "notes.navigation.keepEditing"
        }
        if pendingDepartureUsesIntegrationsCopy {
            return "reports.navigation.keepEditing"
        }
        return "pendingReview.navigation.keepEditing"
    }

    private var busyDepartureUsesNotesCopy: Bool {
        busyDepartureSource == .notes
    }

    private var busyDepartureUsesIntegrationsCopy: Bool {
        busyDepartureSource == .integrations
    }

    private var busyDepartureTitleKey: String {
        if busyDepartureUsesNotesCopy {
            return "notes.library.navigation.busy.title"
        }
        if busyDepartureUsesIntegrationsCopy {
            return "reports.navigation.busy.title"
        }
        return "pending_review.navigation.busy.title"
    }

    private var busyDepartureMessageKey: String {
        if busyDepartureUsesNotesCopy {
            return "notes.library.navigation.busy.message"
        }
        if busyDepartureUsesIntegrationsCopy {
            return "reports.navigation.busy.message"
        }
        return "pending_review.navigation.busy.message"
    }

    private var busyDepartureKeepKey: String {
        if busyDepartureUsesNotesCopy {
            return "notes.library.navigation.unsaved.keep"
        }
        if busyDepartureUsesIntegrationsCopy {
            return "reports.navigation.unsaved.keep"
        }
        return "pending_review.navigation.unsaved.keep"
    }

    private func requestNavigation(to destination: Section) {
        guard pendingDeparture == nil,
              busyDepartureSource == nil else {
            return
        }

        let source = selectedSection
        let protection = departureProtection(for: source)
        let decision = DashboardDepartureGate.decision(
            isLeaving: source != destination,
            protection: protection
        )

        switch decision {
        case .proceed:
            commitNavigation(to: destination)
        case .confirmDiscard:
            pendingDeparture = PendingDashboardDeparture(
                source: source,
                action: .navigate(destination)
            )
        case .stayInPresentedEditor:
            break
        case .waitUntilIdle:
            if !protection.hasPresentedEditor {
                busyDepartureSource = source
            }
        }
    }

    private func requestProtectedDismissal(
        _ continuation: DashboardDismissalContinuation
    ) -> DashboardDismissalRequestResult {
        guard pendingDeparture == nil,
              busyDepartureSource == nil else {
            return .deny
        }

        let source = selectedSection
        let protection = departureProtection(for: source)
        let decision = DashboardDepartureGate.decision(
            isLeaving: true,
            protection: protection
        )
        switch decision {
        case .proceed:
            return .allow
        case .confirmDiscard:
            pendingDeparture = PendingDashboardDeparture(
                source: source,
                action: .dismiss(continuation)
            )
            AppWindowRouter.shared.openDashboardPreservingSelection()
            return .awaitingConfirmation
        case .stayInPresentedEditor:
            AppWindowRouter.shared.openDashboardPreservingSelection()
            return .deny
        case .waitUntilIdle:
            AppWindowRouter.shared.openDashboardPreservingSelection()
            if !protection.hasPresentedEditor {
                busyDepartureSource = source
            }
            return .deny
        }
    }

    private func confirmPendingDeparture() {
        guard let departure = pendingDeparture else { return }
        pendingDeparture = nil
        resetEditSession(for: departure.source)

        switch departure.action {
        case .navigate(let destination):
            commitNavigation(to: destination)
        case .dismiss(let continuation):
            continuation.approve()
        }
    }

    private func cancelPendingDeparture() {
        guard let departure = pendingDeparture else { return }
        pendingDeparture = nil
        if departure.source == .notes {
            notesFocusRequestGeneration &+= 1
        }
        if departure.source == .integrations {
            integrationsFocusRequestGeneration &+= 1
        }
        if case .dismiss(let continuation) = departure.action {
            continuation.cancel()
        }
    }

    private func clearBusyDepartureAlert() {
        let source = busyDepartureSource
        busyDepartureSource = nil
        if source == .notes {
            notesFocusRequestGeneration &+= 1
        }
    }

    private func departureProtection(for section: Section) -> DashboardDepartureProtection {
        switch section {
        case .pendingReview:
            return pendingReviewDepartureProtection
        case .notes:
            return notesDepartureProtection
        case .integrations:
            return integrationsDepartureProtection
        case .time, .timeline, .insights:
            return .clean
#if DEBUG
        case .debug:
            return .clean
#endif
        }
    }

    private func resetEditSession(for section: Section) {
        switch section {
        case .pendingReview:
            pendingReviewDepartureProtection = .clean
            pendingReviewEditSessionGeneration &+= 1
        case .notes:
            notesDepartureProtection = .clean
            notesEditSessionGeneration &+= 1
        case .integrations:
            integrationsDepartureProtection = .clean
            integrationsEditSessionGeneration &+= 1
        case .time, .timeline, .insights:
            break
#if DEBUG
        case .debug:
            break
#endif
        }
    }

    private func commitNavigation(to destination: Section) {
        guard selectedSection != destination else { return }
        switch selectedSection {
        case .pendingReview:
            pendingReviewDepartureProtection = .clean
        case .notes:
            notesDepartureProtection = .clean
        case .integrations:
            integrationsDepartureProtection = .clean
        case .time, .timeline, .insights:
            break
#if DEBUG
        case .debug:
            break
#endif
        }
        selectedSectionRaw = destination.rawValue
    }

    private var archiveUnavailableMessage: String? {
        guard let message = appState.archiveStartupErrorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty else {
            return nil
        }
        return message
    }

    @ViewBuilder
    private var archiveCapabilityView: some View {
        if let archiveUnavailableMessage {
            archiveUnavailableView(message: archiveUnavailableMessage)
        } else {
            VStack(spacing: DesignSystem.Spacing.lg) {
                ProgressView()
                    .controlSize(.large)
                Text("popover.tracking.archive_preparing")
                    .font(DesignSystem.Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Text("archive.preparing.detail")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 520)
            }
            .padding(DesignSystem.Spacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("dashboard.archivePreparing")
        }
    }

    private func archiveUnavailableView(message: String) -> some View {
        VStack(spacing: DesignSystem.Spacing.lg) {
            IconWell(
                systemImage: "externaldrive.badge.exclamationmark",
                tone: .critical,
                accessibilityLabel: L("archive.unavailable.title")
            )
            .frame(width: 52, height: 52)

            VStack(spacing: DesignSystem.Spacing.sm) {
                Text("archive.unavailable.title")
                    .font(DesignSystem.Typography.title)
                    .accessibilityAddTraits(.isHeader)
                Text("archive.unavailable.detail")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 560)
            }

            Text(message)
                .font(.caption)
                .foregroundStyle(DesignSystem.StatusTone.critical.color)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .padding(DesignSystem.Spacing.md)
                .frame(maxWidth: 560)
                .background(
                    RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                        .fill(DesignSystem.StatusTone.critical.color.opacity(0.07))
                )

            HStack(spacing: DesignSystem.Spacing.sm) {
                Button {
                    NotificationCenter.default.post(name: .chronicleRetryArchiveStartup, object: nil)
                } label: {
                    ActionButtonLabel(
                        LocalizedStringKey("archive.unavailable.retry"),
                        systemImage: "arrow.clockwise"
                    )
                }
                .buttonStyle(.borderedProminent)
                .tint(DesignSystem.Colors.accentSkyBlue)
                .accessibilityIdentifier("dashboard.retryArchive")

                Button {
                    AppWindowRouter.shared.open(.settings(.portableArchiveRestore))
                } label: {
                    ActionButtonLabel(
                        LocalizedStringKey("archive.unavailable.restore_portable_archive"),
                        systemImage: "externaldrive.badge.timemachine"
                    )
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("dashboard.restorePortableArchive")
            }
        }
        .padding(DesignSystem.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dashboard.archiveUnavailable")
    }

    @ViewBuilder
    private var contentView: some View {
        switch selectedSection {
        case .time:
            TimeOverviewView()
        case .pendingReview:
            PendingReviewView { protection in
                guard selectedSection == .pendingReview else { return }
                pendingReviewDepartureProtection = protection
            }
            .id(pendingReviewEditSessionGeneration)
        case .timeline:
            WorkBlockTimelineView()
        case .notes:
            NotesLibraryView(
                focusRequestGeneration: notesFocusRequestGeneration
            ) { protection in
                guard selectedSection == .notes else { return }
                notesDepartureProtection = protection
            }
            .id(notesEditSessionGeneration)
        case .insights:
            WorkBlockInsightsView()
        case .integrations:
            ExportIntegrationsView(
                focusRequestGeneration: integrationsFocusRequestGeneration
            ) { protection in
                guard selectedSection == .integrations else { return }
                integrationsDepartureProtection = protection
            }
            .id(integrationsEditSessionGeneration)
#if DEBUG
        case .debug:
            DashboardDebugView()
#endif
        }
    }
}

private struct SidebarActionStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 13))
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 25, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.56 : 1)
            .background {
                RoundedRectangle(cornerRadius: 6)
                    .fill(.primary.opacity(configuration.isPressed ? 0.08 : 0))
                    .padding(.horizontal, -5)
            }
    }
}

#Preview {
    DashboardView()
        .environmentObject(AppState.shared)
}
