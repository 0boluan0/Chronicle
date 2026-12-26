//
//  TagsPreferencesView.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import SwiftUI

struct TagsPreferencesView: View {
    private enum Subsection: String, CaseIterable, Identifiable {
        case tags, appMappings, rules

        var id: String { rawValue }

        var titleKey: LocalizedStringKey {
            switch self {
            case .tags: "tags_rules.tab.tags"
            case .appMappings: "preferences.app_mappings"
            case .rules: "tags_rules.tab.rules"
            }
        }
    }

    // The saved settings and deep links use the old, two-level selection.
    // Present them in one control and keep both keys compatible with older versions.
    @AppStorage("preferences.tags.selectedSubsection") private var selectedSubsectionRaw = "tagsRules"
    @AppStorage("preferences.tagsRules.selectedSection") private var selectedSectionRaw = "tags"

    @State private var setupSummary = TagsSetupSummary()
    @State private var setupSummaryRefreshSequence = 0
    @State private var setupSummaryLoadFailed = false
    @State private var tagsProtection = PreferencesDepartureProtection.clean
    @State private var rulesProtection = PreferencesDepartureProtection.clean
    @State private var wizardProtection = PreferencesDepartureProtection.clean
    @State private var appMappingsProtection = PreferencesDepartureProtection.clean
    @State private var subsectionEditSessionGeneration = 0
    @State private var pendingSubsection: Subsection?
    @State private var showsBlockedDepartureAlert = false

    let editSessionGeneration: Int
    let onDepartureProtectionChange: (PreferencesDepartureProtection) -> Void

    init(
        editSessionGeneration: Int = 0,
        onDepartureProtectionChange: @escaping (PreferencesDepartureProtection) -> Void = { _ in }
    ) {
        self.editSessionGeneration = editSessionGeneration
        self.onDepartureProtectionChange = onDepartureProtectionChange
    }

    private var selection: Subsection {
        if selectedSubsectionRaw == "appMappings" { return .appMappings }
        return selectedSectionRaw == "rules" ? .rules : .tags
    }

    private func select(_ subsection: Subsection) {
        switch subsection {
        case .appMappings:
            selectedSubsectionRaw = "appMappings"
        case .tags, .rules:
            selectedSectionRaw = subsection.rawValue
            selectedSubsectionRaw = "tagsRules"
        }
    }

    private var setupStage: TagsSetupStage {
        if setupSummaryLoadFailed {
            return .unavailable
        }
        if setupSummary.categoryCount == 0 {
            return .needsCategories
        }
        if setupSummary.appsNeedingReviewCount > 0 {
            return .needsAppReview
        }
        if setupSummary.suggestionCount > 0 {
            return .hasAutomationSuggestions
        }
        return .ready
    }

    var body: some View {
        PreferencesPageLayout(
            titleKey: "preferences.tags",
            descriptionKey: "preferences.tags.description",
            illustration: .index,
            statusText: setupStage == .ready ? nil : L(setupStage.statusKey),
            statusSystemImage: setupStage.statusIcon,
            tone: setupStage.tone
        ) {
            Picker(
                "preferences.tags.subsection",
                selection: Binding(
                    get: { selection },
                    set: { requestSubsection($0) }
                )
            ) {
                ForEach(Subsection.allCases) { subsection in
                    Text(subsection.titleKey).tag(subsection)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .accessibilityIdentifier("tagsRules.sectionPicker")

            Group {
                switch selection {
                case .tags:
                    TagsManagementView(showHeader: false) { protection in
                        tagsProtection = protection
                    }
                    .id("tags:\(editSessionGeneration):\(subsectionEditSessionGeneration)")
                case .rules:
                    RulesManagementView(showHeader: false) { protection in
                        rulesProtection = protection
                    }
                    .id("rules:\(editSessionGeneration):\(subsectionEditSessionGeneration)")
                case .appMappings:
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                        TaggingSetupWizardView { protection in
                            wizardProtection = protection
                        }
                        AppMappingsView(showHeader: false) { protection in
                            appMappingsProtection = protection
                        }
                    }
                    .id("appMappings:\(editSessionGeneration):\(subsectionEditSessionGeneration)")
                }
            }
        }
        .onAppear {
            reportDepartureProtection()
            reloadSetupSummary()
        }
        .onDisappear {
            onDepartureProtectionChange(.clean)
        }
        .onChange(of: effectiveDepartureProtection) { _, _ in
            reportDepartureProtection()
        }
        .onChange(of: editSessionGeneration) { _, _ in
            tagsProtection = .clean
            rulesProtection = .clean
            wizardProtection = .clean
            appMappingsProtection = .clean
            subsectionEditSessionGeneration &+= 1
        }
        .onReceive(NotificationCenter.default.publisher(for: ActivityTracker.didRecordSessionNotification)) { _ in
            reloadSetupSummary()
        }
        .onReceive(NotificationCenter.default.publisher(for: .chronicleTaggingSetupDidChange)) { _ in
            reloadSetupSummary()
        }
        .confirmationDialog(
            L("preferences.navigation.unsaved.title"),
            isPresented: pendingSubsectionConfirmationBinding,
            titleVisibility: .visible
        ) {
            Button(L("preferences.navigation.unsaved.discard"), role: .destructive) {
                confirmPendingSubsection()
            }
            .accessibilityIdentifier("preferences.tags.navigation.discard")

            Button(L("preferences.navigation.unsaved.keep"), role: .cancel) {
                pendingSubsection = nil
            }
            .accessibilityIdentifier("preferences.tags.navigation.keepEditing")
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

    private var effectiveDepartureProtection: PreferencesDepartureProtection {
        switch selection {
        case .tags:
            return tagsProtection
        case .rules:
            return rulesProtection
        case .appMappings:
            return .combining([wizardProtection, appMappingsProtection])
        }
    }

    private var pendingSubsectionConfirmationBinding: Binding<Bool> {
        Binding(
            get: { pendingSubsection != nil },
            set: { isPresented in
                if !isPresented {
                    pendingSubsection = nil
                }
            }
        )
    }

    private func requestSubsection(_ subsection: Subsection) {
        guard pendingSubsection == nil,
              !showsBlockedDepartureAlert else {
            return
        }
        let decision = PreferencesDepartureGate.decision(
            isLeaving: selection != subsection,
            protection: effectiveDepartureProtection
        )
        switch decision {
        case .proceed:
            select(subsection)
        case .confirmDiscard:
            pendingSubsection = subsection
        case .stayInPresentedEditor, .waitUntilIdle:
            showsBlockedDepartureAlert = true
        }
    }

    private func confirmPendingSubsection() {
        guard let subsection = pendingSubsection else { return }
        pendingSubsection = nil
        tagsProtection = .clean
        rulesProtection = .clean
        wizardProtection = .clean
        appMappingsProtection = .clean
        subsectionEditSessionGeneration &+= 1
        select(subsection)
    }

    private func reportDepartureProtection() {
        onDepartureProtectionChange(effectiveDepartureProtection)
    }

    private func reloadSetupSummary() {
        setupSummaryRefreshSequence += 1
        let refreshSequence = setupSummaryRefreshSequence

        let group = DispatchGroup()
        var fetchedTags: [TagRow] = []
        var fetchedMappings: [AppMappingRow] = []
        var fetchedSuggestions: [RuleSuggestionRow] = []
        var loadErrors: [Error] = []

        group.enter()
        DatabaseService.shared.fetchTags { result in
            switch result {
            case .success(let rows):
                fetchedTags = rows
            case .failure(let error):
                loadErrors.append(error)
            }
            group.leave()
        }

        group.enter()
        DatabaseService.shared.fetchAppMappings { result in
            switch result {
            case .success(let rows):
                fetchedMappings = rows
            case .failure(let error):
                loadErrors.append(error)
            }
            group.leave()
        }

        group.enter()
        DatabaseService.shared.fetchRuleSuggestions { result in
            switch result {
            case .success(let rows):
                fetchedSuggestions = rows
            case .failure(let error):
                loadErrors.append(error)
            }
            group.leave()
        }

        group.notify(queue: .main) {
            guard refreshSequence == self.setupSummaryRefreshSequence else { return }
            guard loadErrors.isEmpty else {
                self.setupSummaryLoadFailed = true
                for error in loadErrors {
                    UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Tags setup summary refresh",
                        category: "db"
                    )
                }
                return
            }
            self.setupSummaryLoadFailed = false

            let uncategorizedTagId = fetchedTags.first {
                $0.name.caseInsensitiveCompare("Uncategorized") == .orderedSame
            }?.id
            let appsNeedingReview = fetchedMappings.filter { mapping in
                mapping.tagId == nil || mapping.tagId == uncategorizedTagId
            }.count

            self.setupSummary = TagsSetupSummary(
                categoryCount: fetchedTags.count,
                appsNeedingReviewCount: appsNeedingReview,
                suggestionCount: fetchedSuggestions.count
            )
        }
    }
}

private struct TagsSetupSummary {
    var categoryCount = 0
    var appsNeedingReviewCount = 0
    var suggestionCount = 0
}

private enum TagsSetupStage {
    case unavailable
    case needsCategories
    case needsAppReview
    case hasAutomationSuggestions
    case ready

    var statusKey: String {
        switch self {
        case .unavailable:
            return "tags.setup.status.unavailable"
        case .needsCategories:
            return "tags.setup.status.categories"
        case .needsAppReview:
            return "tags.setup.status.apps"
        case .hasAutomationSuggestions:
            return "tags.setup.status.automation"
        case .ready:
            return "tags.setup.status.ready"
        }
    }

    var statusIcon: String {
        switch self {
        case .unavailable:
            return "exclamationmark.triangle.fill"
        case .needsCategories, .needsAppReview:
            return "exclamationmark.triangle.fill"
        case .hasAutomationSuggestions:
            return "sparkles"
        case .ready:
            return "checkmark.circle.fill"
        }
    }

    var tone: DesignSystem.StatusTone {
        switch self {
        case .unavailable:
            return .critical
        case .needsCategories, .needsAppReview:
            return .warning
        case .hasAutomationSuggestions:
            return .info
        case .ready:
            return .success
        }
    }
}
