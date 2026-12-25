//
//  PreferencesView.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import AppKit
import SwiftUI

nonisolated struct PreferencesDepartureProtection: Equatable, Sendable {
    let hasUnsavedChanges: Bool
    let hasPresentedEditor: Bool
    let isBusy: Bool

    static let clean = Self(
        hasUnsavedChanges: false,
        hasPresentedEditor: false,
        isBusy: false
    )

    static func combining(_ protections: some Sequence<Self>) -> Self {
        protections.reduce(into: .clean) { result, protection in
            result = Self(
                hasUnsavedChanges: result.hasUnsavedChanges || protection.hasUnsavedChanges,
                hasPresentedEditor: result.hasPresentedEditor || protection.hasPresentedEditor,
                isBusy: result.isBusy || protection.isBusy
            )
        }
    }
}

nonisolated enum PreferencesDepartureDecision: Equatable, Sendable {
    case proceed
    case confirmDiscard
    case stayInPresentedEditor
    case waitUntilIdle
}

nonisolated enum PreferencesDepartureGate {
    static func decision(
        isLeaving: Bool,
        protection: PreferencesDepartureProtection
    ) -> PreferencesDepartureDecision {
        guard isLeaving else { return .proceed }
        if protection.isBusy { return .waitUntilIdle }
        if protection.hasPresentedEditor { return .stayInPresentedEditor }
        if protection.hasUnsavedChanges { return .confirmDiscard }
        return .proceed
    }
}

struct PreferencesView: View {
    enum Section: String, CaseIterable, Identifiable {
        case general
        case tags
        case support
        case privacy
#if DEBUG
        case debug
#endif

        var id: String { rawValue }

        var titleKey: LocalizedStringKey {
            LocalizedStringKey(titleStringKey)
        }

        var titleStringKey: String {
            switch self {
            case .general:
                return "preferences.general"
            case .tags:
                return "preferences.tags"
            case .support:
                return "preferences.support"
            case .privacy:
                return "preferences.privacy"
#if DEBUG
            case .debug:
                return "preferences.debug"
#endif
            }
        }

        var systemImage: String {
            switch self {
            case .general:
                return "gearshape"
            case .tags:
                return "rectangle.split.3x1"
            case .support:
                return "questionmark.circle"
            case .privacy:
                return "hand.raised"
#if DEBUG
            case .debug:
                return "ladybug"
#endif
            }
        }

        var subtitleKey: LocalizedStringKey {
            LocalizedStringKey(subtitleStringKey)
        }

        var subtitleStringKey: String {
            switch self {
            case .general:
                return "preferences.sidebar.general"
            case .tags:
                return "preferences.sidebar.tags"
            case .support:
                return "preferences.sidebar.support"
            case .privacy:
                return "preferences.sidebar.privacy"
#if DEBUG
            case .debug:
                return "preferences.sidebar.debug"
#endif
            }
        }

        static var allCases: [Section] {
            var sections: [Section] = [.general, .privacy, .tags, .support]
#if DEBUG
            if DeveloperDiagnostics.showNavigationItems {
                sections.append(.debug)
            }
#endif
            return sections
        }
    }

    private struct WindowCloseGuardBridge: NSViewRepresentable {
        final class Coordinator {
            let token = PreferencesWindowCloseGuardToken()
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

    private struct PendingDeparture {
        enum Action {
            case navigate(Section)
            case route(PreferencesNavigationDestination)
            case dismiss(
                DashboardDismissalContinuation,
                preparesApplicationDeparture: Bool
            )
        }

        let action: Action
    }

    @AppStorage("preferences.selectedSection") private var selectedSectionRaw = Section.general.rawValue
    @AppStorage("preferences.tags.selectedSubsection") private var selectedTagsSubsectionRaw = "tagsRules"
    @AppStorage("preferences.tagsRules.selectedSection") private var selectedTagsRulesSectionRaw = "tags"
    @State private var tagsDepartureProtection = PreferencesDepartureProtection.clean
    @State private var tagsEditSessionGeneration = 0
    @State private var pendingDeparture: PendingDeparture?
    @State private var showsBlockedDepartureAlert = false
    @State private var isApplicationDeparturePrepared = false
    @State private var navigationRegistrationID = UUID()

    private var selectedSection: Section {
        get {
            let candidate = Section(rawValue: selectedSectionRaw) ?? .general
            if Section.allCases.contains(candidate) {
                return candidate
            }
            return .general
        }
    }

    var body: some View {
        NavigationSplitView {
            VStack(alignment: .leading, spacing: 0) {
                sidebarHeader

                Divider()
                    .padding(.horizontal, DesignSystem.Spacing.md)

                List(selection: Binding<Section?>(
                    get: { selectedSection },
                    set: { newValue in
                        if let newValue {
                            requestNavigation(to: newValue)
                        }
                    }
                )) {
                    ForEach(Section.allCases) { section in
                        sidebarRow(for: section)
                            .tag(section)
                            .accessibilityIdentifier("preferences.section.\(section.rawValue)")
                    }
                }
                .listStyle(.sidebar)
            }
            .navigationSplitViewColumnWidth(min: 208, ideal: 240, max: 300)
        } detail: {
            detailView
                .frame(minWidth: 0, maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(
            minWidth: AppWindowMetrics.preferencesMinimum.width,
            minHeight: AppWindowMetrics.preferencesMinimum.height
        )
        .background(WindowCloseGuardBridge())
        .disabled(isApplicationDeparturePrepared)
        .onAppear {
            PreferencesNavigationRequestCenter.shared.register(
                id: navigationRegistrationID,
                navigationHandler: { destination in
                    requestNavigation(to: destination)
                },
                dismissalHandler: { continuation, preparesApplicationDeparture in
                    requestProtectedDismissal(
                        continuation,
                        preparesApplicationDeparture: preparesApplicationDeparture
                    )
                },
                cancelPreparedDismissalHandler: {
                    isApplicationDeparturePrepared = false
                }
            )
        }
        .onDisappear {
            PreferencesNavigationRequestCenter.shared.unregister(id: navigationRegistrationID)
            isApplicationDeparturePrepared = false
        }
        .confirmationDialog(
            L("preferences.navigation.unsaved.title"),
            isPresented: pendingDepartureConfirmationBinding,
            titleVisibility: .visible
        ) {
            Button(L("preferences.navigation.unsaved.discard"), role: .destructive) {
                confirmPendingDeparture()
            }
            .accessibilityIdentifier("preferences.navigation.discard")

            Button(L("preferences.navigation.unsaved.keep"), role: .cancel) {
                cancelPendingDeparture()
            }
            .accessibilityIdentifier("preferences.navigation.keepEditing")
        } message: {
            Text(L("preferences.navigation.unsaved.message"))
        }
        .alert(
            L("preferences.navigation.busy.title"),
            isPresented: $showsBlockedDepartureAlert
        ) {
            Button(L("preferences.navigation.unsaved.keep"), role: .cancel) {}
        } message: {
            Text(L("preferences.navigation.busy.message"))
        }
    }

    private var sidebarHeader: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("preferences.title")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, DesignSystem.Spacing.lg)
        .padding(.top, DesignSystem.Spacing.lg)
        .padding(.bottom, DesignSystem.Spacing.sm)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("preferences.sidebar.header")
    }

    private func sidebarRow(for section: Section) -> some View {
        return HStack(spacing: 10) {
            Image(systemName: section.systemImage)
                .foregroundStyle(selectedSection == section ? DesignSystem.Colors.accentSkyBlue : DesignSystem.Colors.secondaryText)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 2) {
                Text(section.titleKey)
                    .fontWeight(selectedSection == section ? .semibold : .regular)
                    .lineLimit(1)
                Text(section.subtitleKey)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 2)
        .help("\(L(section.titleStringKey)): \(L(section.subtitleStringKey))")
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(L(section.titleStringKey)): \(L(section.subtitleStringKey))")
    }

    @ViewBuilder
    private var detailView: some View {
        switch selectedSection {
        case .general:
            PreferencesSectionScrollView(
                acceptedScrollTargets: [PreferencesScrollTarget.idleDetection]
            ) {
                GeneralPreferencesView()
            }
        case .tags:
            PreferencesSectionScrollView {
                TagsPreferencesView(
                    editSessionGeneration: tagsEditSessionGeneration,
                    onDepartureProtectionChange: { protection in
                        tagsDepartureProtection = protection
                    }
                )
            }
        case .support:
            PreferencesSectionScrollView {
                SupportPreferencesView()
            }
        case .privacy:
            PreferencesSectionScrollView(
                acceptedScrollTargets: [PreferencesScrollTarget.portableArchive]
            ) {
                PrivacyPreferencesView()
            }
#if DEBUG
        case .debug:
            PreferencesSectionScrollView {
                DebugPreferencesView()
            }
#endif
        }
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

    private func departureProtection(for section: Section) -> PreferencesDepartureProtection {
        section == .tags ? tagsDepartureProtection : .clean
    }

    private func requestNavigation(to destination: Section) {
        guard pendingDeparture == nil,
              !showsBlockedDepartureAlert,
              !isApplicationDeparturePrepared else {
            return
        }
        let source = selectedSection
        handleDepartureDecision(
            PreferencesDepartureGate.decision(
                isLeaving: source != destination,
                protection: departureProtection(for: source)
            ),
            pendingAction: .navigate(destination)
        ) {
            commitNavigation(to: destination)
        }
    }

    private func requestNavigation(to destination: PreferencesNavigationDestination) {
        guard pendingDeparture == nil,
              !showsBlockedDepartureAlert,
              !isApplicationDeparturePrepared else {
            return
        }
        let source = selectedSection
        let isLeaving = destination.changesSelection(
            currentSectionRawValue: source.rawValue,
            currentTagsSubsectionRawValue: selectedTagsSubsectionRaw,
            currentTagsRulesSectionRawValue: selectedTagsRulesSectionRaw
        )
        handleDepartureDecision(
            PreferencesDepartureGate.decision(
                isLeaving: isLeaving,
                protection: departureProtection(for: source)
            ),
            pendingAction: .route(destination)
        ) {
            destination.apply()
        }
    }

    private func requestProtectedDismissal(
        _ continuation: DashboardDismissalContinuation,
        preparesApplicationDeparture: Bool
    ) -> DashboardDismissalRequestResult {
        if isApplicationDeparturePrepared {
            return .allow
        }
        guard pendingDeparture == nil,
              !showsBlockedDepartureAlert else {
            return .deny
        }

        let decision = PreferencesDepartureGate.decision(
            isLeaving: true,
            protection: departureProtection(for: selectedSection)
        )
        switch decision {
        case .proceed:
            return .allow
        case .confirmDiscard:
            pendingDeparture = PendingDeparture(
                action: .dismiss(
                    continuation,
                    preparesApplicationDeparture: preparesApplicationDeparture
                )
            )
            AppWindowRouter.shared.openSettingsPreservingSelection()
            return .awaitingConfirmation
        case .stayInPresentedEditor, .waitUntilIdle:
            showsBlockedDepartureAlert = true
            AppWindowRouter.shared.openSettingsPreservingSelection()
            return .deny
        }
    }

    private func handleDepartureDecision(
        _ decision: PreferencesDepartureDecision,
        pendingAction: PendingDeparture.Action,
        proceed: () -> Void
    ) {
        switch decision {
        case .proceed:
            proceed()
        case .confirmDiscard:
            pendingDeparture = PendingDeparture(action: pendingAction)
        case .stayInPresentedEditor, .waitUntilIdle:
            showsBlockedDepartureAlert = true
        }
    }

    private func confirmPendingDeparture() {
        guard let departure = pendingDeparture else { return }
        pendingDeparture = nil
        switch departure.action {
        case .navigate(let destination):
            commitNavigation(to: destination)
        case .route(let destination):
            resetTagsEditSessionIfNeeded()
            destination.apply()
        case .dismiss(let continuation, let preparesApplicationDeparture):
            if preparesApplicationDeparture {
                isApplicationDeparturePrepared = true
            }
            continuation.approve()
        }
    }

    private func cancelPendingDeparture() {
        guard let departure = pendingDeparture else { return }
        pendingDeparture = nil
        if case .dismiss(let continuation, _) = departure.action {
            continuation.cancel()
        }
    }

    private func resetTagsEditSessionIfNeeded() {
        guard selectedSection == .tags else { return }
        tagsDepartureProtection = .clean
        tagsEditSessionGeneration &+= 1
    }

    private func commitNavigation(to destination: Section) {
        guard selectedSection != destination else { return }
        resetTagsEditSessionIfNeeded()
        selectedSectionRaw = destination.rawValue
    }
}

#Preview {
    PreferencesView()
        .padding()
}
