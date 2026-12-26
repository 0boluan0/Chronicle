//
//  TagsRulesView.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import AppKit
import SwiftUI

nonisolated struct TaggingComposerDraft: Equatable, Sendable {
    let text: String
    let colorHex: String?

    init(text: String, colorHex: String? = nil) {
        self.text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.colorHex = colorHex?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated struct TaggingComposerSubmissionTicket: Equatable, Sendable {
    let id: UUID
    let draft: TaggingComposerDraft
}

/// Keeps category and rule composers single-flight while letting the user prepare the next
/// draft. A completion may clear only the exact text (and category color) it submitted.
nonisolated struct TaggingComposerSubmissionState: Equatable, Sendable {
    private(set) var activeTicket: TaggingComposerSubmissionTicket?

    var isSubmitting: Bool {
        activeTicket != nil
    }

    mutating func begin(
        draft: TaggingComposerDraft,
        id: UUID = UUID()
    ) -> TaggingComposerSubmissionTicket? {
        guard activeTicket == nil else { return nil }
        let ticket = TaggingComposerSubmissionTicket(id: id, draft: draft)
        activeTicket = ticket
        return ticket
    }

    mutating func finish(
        ticket: TaggingComposerSubmissionTicket,
        currentDraft: TaggingComposerDraft
    ) -> Bool? {
        guard activeTicket?.id == ticket.id else { return nil }
        activeTicket = nil
        return currentDraft == ticket.draft
    }

    mutating func fail(ticket: TaggingComposerSubmissionTicket) -> Bool {
        guard activeTicket?.id == ticket.id else { return false }
        activeTicket = nil
        return true
    }
}

nonisolated struct TagEditorDraftSnapshot: Equatable, Sendable {
    let name: String
    let colorHex: String?

    init(name: String, colorHex: String?) {
        self.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedColor = colorHex?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.colorHex = normalizedColor?.isEmpty == false ? normalizedColor : nil
    }

    init(tag: TagRow) {
        self.init(name: tag.name, colorHex: tag.color)
    }
}

nonisolated struct RuleEditorDraftSnapshot: Equatable, Sendable {
    let name: String
    let enabled: Bool
    let matchBundleId: String?
    let matchAppName: String?
    let matchWindowTitle: String?
    let matchMode: RuleMatchMode
    let tagId: Int64?
    let priority: Int

    init(rule: RuleRow) {
        self.init(
            originalName: rule.name,
            name: rule.name,
            enabled: rule.enabled,
            matchBundleId: rule.matchBundleId,
            matchAppName: rule.matchAppName,
            matchWindowTitle: rule.matchWindowTitle,
            matchMode: rule.matchMode,
            tagId: rule.tagId,
            priority: rule.priority
        )
    }

    init(
        originalName: String,
        name: String,
        enabled: Bool,
        matchBundleId: String?,
        matchAppName: String?,
        matchWindowTitle: String?,
        matchMode: RuleMatchMode,
        tagId: Int64?,
        priority: Int
    ) {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        self.name = trimmedName.isEmpty
            ? originalName.trimmingCharacters(in: .whitespacesAndNewlines)
            : trimmedName
        self.enabled = enabled
        self.matchBundleId = Self.normalized(matchBundleId)
        self.matchAppName = Self.normalized(matchAppName)
        self.matchWindowTitle = Self.normalized(matchWindowTitle)
        self.matchMode = matchMode
        self.tagId = tagId
        self.priority = priority
    }

    private static func normalized(_ value: String?) -> String? {
        let normalized = value?.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalized?.isEmpty == false ? normalized : nil
    }
}

private func tagsRulesActionLabel(_ title: String, systemImage: String) -> some View {
    ActionButtonLabel(title, systemImage: systemImage, fillsWidth: false)
}

private func notifyTaggingSetupDidChange() {
    NotificationCenter.default.post(name: .chronicleTaggingSetupDidChange, object: nil)
}

struct TagsManagementView: View {
    @State private var tags: [TagRow] = []
    @State private var newTagName = ""
    @State private var newTagColorHex: String? = TagColorPalette.defaultHex
    @State private var lastActionMessage: StatusMessage?
    @State private var activeColorPopoverId: UUID?
    @State private var newTagPopoverId = UUID()
    @State private var createState = TaggingComposerSubmissionState()
    @State private var rowProtections: [Int64: PreferencesDepartureProtection] = [:]
    @State private var savingTagIDs = Set<Int64>()
    @State private var isRestoringStarterCategories = false
    @FocusState private var isTagNameFocused: Bool

    let showHeader: Bool
    let onDepartureProtectionChange: (PreferencesDepartureProtection) -> Void

    init(
        showHeader: Bool = true,
        onDepartureProtectionChange: @escaping (PreferencesDepartureProtection) -> Void = { _ in }
    ) {
        self.showHeader = showHeader
        self.onDepartureProtectionChange = onDepartureProtectionChange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            if showHeader {
                VStack(alignment: .leading, spacing: 6) {
                    Text("tags.page.title")
                        .font(DesignSystem.Typography.title)
                    Text("tags.page.subtitle")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                }
            }

            StatusBannerView(status: lastActionMessage, accessibilityIdentifier: "tagsRules.status")

            tagReviewCard
            tagComposer
            tagLibrary
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            reportDepartureProtection()
            reloadTags()
        }
        .onDisappear {
            onDepartureProtectionChange(.clean)
        }
        .onChange(of: departureProtection) { _, _ in
            reportDepartureProtection()
        }
    }

    private var tagReviewCard: some View {
        SectionCard(title: "tags.review.title") {
            SummaryGrid(minimum: 98) {
                MetricValueView(title: "tags.review.total", value: "\(tags.count)",
                                systemImage: "rectangle.split.3x1", tone: .info)
                MetricValueView(title: "tags.review.starters", value: "\(starterCategoryCount)",
                                systemImage: "checklist", tone: missingStarterTags.isEmpty ? .info : .warning)
                MetricValueView(title: "tags.review.custom", value: "\(customCategoryCount)",
                                systemImage: "paintbrush.pointed", tone: .info)
            }
            Divider()
            HStack(spacing: 8) {
                Text(LocalizedStringKey(tagReviewHeadlineKey))
                    .font(.headline)
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if !missingStarterTags.isEmpty {
                    StatusPill(String(format: L("tags.review.starter_preview.missing"), missingStarterTags.count),
                               systemImage: "plus.circle", tone: .warning)
                }
            }
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 153), spacing: 12, alignment: .leading)],
                alignment: .leading, spacing: 10
            ) {
                ForEach(starterCategoryPreviewItems) { item in
                    HStack(spacing: 7) {
                        Circle().fill(item.color).frame(width: 9, height: 9)
                            .overlay { Circle().strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.displayName)
                                .font(.body)
                                .foregroundStyle(DesignSystem.Colors.primaryText)
                            if item.displayName != item.name {
                                Text(item.name)
                                    .font(DesignSystem.Typography.caption)
                                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                            }
                        }
                        .fixedSize(horizontal: false, vertical: true)
                        if !item.isReady {
                            Image(systemName: "plus.circle")
                                .foregroundStyle(DesignSystem.Colors.caution)
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(item.displayName == item.name
                        ? item.accessibilityLabel
                        : "\(item.displayName), \(item.accessibilityLabel)")
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("tags.review.starterPreview")

            Text(LocalizedStringKey(tagReviewDetailKey))
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    primaryTagReviewAction
                    secondaryTagReviewActions
                }
                VStack(alignment: .leading, spacing: 8) {
                    primaryTagReviewAction
                    secondaryTagReviewActions
                }
            }
        }
    }

    @ViewBuilder
    private var primaryTagReviewAction: some View {
        switch tagReviewState {
        case .empty, .missingStarters:
            Button {
                restoreStarterCategories()
            } label: {
                if isRestoringStarterCategories {
                    ProgressView().controlSize(.small)
                } else {
                    tagsRulesActionLabel(L("tags.review.restore_starters"), systemImage: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.info.buttonFill)
            .disabled(isRestoringStarterCategories)
            .accessibilityIdentifier("tags.review.restoreStarters")
        case .ready:
            Button {
                AppWindowRouter.shared.open(.settings(.tagWizard))
            } label: {
                tagsRulesActionLabel(L("tags.review.review_apps"), systemImage: "rectangle.grid.1x2")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.info.buttonFill)
            .accessibilityIdentifier("tags.review.reviewApps")
        }
    }

    private var secondaryTagReviewActions: some View {
        Button {
            focusTagComposer()
        } label: {
            tagsRulesActionLabel(L("tags.review.add_custom"), systemImage: "plus")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("tags.review.addCustom")
    }

    private var tagComposer: some View {
        SectionCard(title: "tags.create.title") {
            AdaptiveRow(leadingWidth: 200) {
                tagNameInput
                HStack(spacing: 12) {
                    tagColorButton
                    tagCreateButton
                }
            }
            Text("tags.create.hint")
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var tagNameInput: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Image(systemName: "rectangle.split.3x1")
                .font(DesignSystem.Typography.caption.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .frame(width: 18)

            TextField("tags.create.placeholder", text: $newTagName)
                .textFieldStyle(.plain)
                .focused($isTagNameFocused)
                .onSubmit {
                    addTag()
                }
                .accessibilityIdentifier("tags.create.name")

            if tagComposerHasText {
                Button {
                    newTagName = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DesignSystem.Typography.caption.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                }
                .buttonStyle(.plain)
                .help(L("actions.clear_input"))
                .accessibilityLabel(L("actions.clear_input"))
                .accessibilityIdentifier("tags.create.clearName")
            }
        }
        .padding(.horizontal, DesignSystem.Spacing.md)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isTagNameFocused ? DesignSystem.Colors.accentSkyBlue : DesignSystem.Colors.hairline,
                              lineWidth: isTagNameFocused ? 1.5 : 1)
                .allowsHitTesting(false)
        }
    }

    private var tagColorButton: some View {
        TagColorSwatchButton(
            hex: $newTagColorHex,
            activePopoverId: $activeColorPopoverId,
            popoverId: newTagPopoverId,
            showChooseButton: true,
            allowClear: true
        )
    }

    private var tagCreateButton: some View {
        Button {
            addTag()
        } label: {
            if createState.isSubmitting {
                ProgressView()
                    .controlSize(.small)
            } else {
                tagsRulesActionLabel(L("tags.create.add"), systemImage: "plus")
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(DesignSystem.StatusTone.info.buttonFill)
        .disabled(createState.isSubmitting || !tagComposerHasText)
        .accessibilityLabel(L("tags.create.add"))
        .accessibilityIdentifier("tags.create.add")
    }

    private var tagComposerHasText: Bool {
        !newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var departureProtection: PreferencesDepartureProtection {
        let composerColor = TagEditorDraftSnapshot(
            name: "",
            colorHex: newTagColorHex
        ).colorHex
        let defaultColor = TagEditorDraftSnapshot(
            name: "",
            colorHex: TagColorPalette.defaultHex
        ).colorHex
        let composer = PreferencesDepartureProtection(
            hasUnsavedChanges: tagComposerHasText || composerColor != defaultColor,
            hasPresentedEditor: activeColorPopoverId != nil,
            isBusy: createState.isSubmitting
                || !savingTagIDs.isEmpty
                || isRestoringStarterCategories
        )
        return PreferencesDepartureProtection.combining(
            [composer] + Array(rowProtections.values)
        )
    }

    private func reportDepartureProtection() {
        onDepartureProtectionChange(departureProtection)
    }

    private var tagLibrary: some View {
        SectionCard(title: "tags.library.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                HStack(spacing: 20) {
                    HStack(spacing: 5) {
                        Label("tags.summary.colored", systemImage: "paintpalette")
                        Text("\(customColorCount)")
                    }
                    HStack(spacing: 5) {
                        Label("tags.summary.default_color", systemImage: "circle.dotted")
                        Text("\(tags.count - customColorCount)")
                    }
                }
                .font(DesignSystem.Typography.caption.monospacedDigit())
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                Text("tags.library.hint")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)

                if tags.isEmpty {
                    EmptyStateView(
                        title: L("tags.empty.title"),
                        subtitle: L("tags.empty.subtitle"),
                        systemImage: "rectangle.split.3x1",
                        tone: .info
                    )
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(tags) { tag in
                            TagEditorRow(
                                tag: tag,
                                isSaving: savingTagIDs.contains(tag.id),
                                activePopoverId: $activeColorPopoverId,
                                onSave: updateTag,
                                onDelete: { deleteTag(id: tag.id) },
                                onDepartureProtectionChange: { protection in
                                    if protection == .clean {
                                        rowProtections.removeValue(forKey: tag.id)
                                    } else {
                                        rowProtections[tag.id] = protection
                                    }
                                }
                            )
                        }
                    }
                }
            }
        }
    }

    private var customColorCount: Int {
        tags.filter { tag in
            guard let color = tag.color?.trimmingCharacters(in: .whitespacesAndNewlines) else {
                return false
            }
            return !color.isEmpty
        }.count
    }

    private var starterCategoryCount: Int {
        tags.filter { tag in
            starterTagNameKeys.contains(normalizedTagName(tag.name))
        }.count
    }

    private var customCategoryCount: Int {
        max(0, tags.count - starterCategoryCount)
    }

    private var starterTagNameKeys: Set<String> {
        Set(DatabaseService.defaultTags.map { normalizedTagName($0.name) })
    }

    private var existingTagNameKeys: Set<String> {
        Set(tags.map { normalizedTagName($0.name) })
    }

    private var missingStarterTags: [(name: String, color: String)] {
        DatabaseService.defaultTags.filter { tag in
            !existingTagNameKeys.contains(normalizedTagName(tag.name))
        }
    }

    private var starterCategoryPreviewItems: [StarterCategoryPreviewItem] {
        DatabaseService.defaultTags.map { tag in
            let isReady = existingTagNameKeys.contains(normalizedTagName(tag.name))
            return StarterCategoryPreviewItem(
                name: tag.name,
                colorHex: tag.color,
                isReady: isReady,
                accessibilityLabel: isReady
                    ? String(format: L("tags.review.starter_preview.item_ready"), tag.name)
                    : String(format: L("tags.review.starter_preview.item_missing"), tag.name)
            )
        }
    }

    private enum TagsReviewState: Equatable {
        case empty
        case missingStarters
        case ready
    }

    private var tagReviewState: TagsReviewState {
        if tags.isEmpty {
            return .empty
        }
        if !missingStarterTags.isEmpty {
            return .missingStarters
        }
        return .ready
    }

    private var tagReviewHeadlineKey: String {
        switch tagReviewState {
        case .empty:
            return "tags.review.empty_headline"
        case .missingStarters:
            return "tags.review.missing_headline"
        case .ready:
            return "tags.review.ready_headline"
        }
    }

    private var tagReviewDetailKey: String {
        switch tagReviewState {
        case .empty:
            return "tags.review.empty_copy"
        case .missingStarters:
            return "tags.review.missing_copy"
        case .ready:
            return "tags.review.ready_copy"
        }
    }

    private func normalizedTagName(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private func reloadTags() {
        DatabaseService.shared.fetchTags { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let rows):
                    self.tags = rows
                    if self.lastActionMessage?.isError == true {
                        self.lastActionMessage = nil
                    }
                case .failure(let error):
                    self.lastActionMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "tags.status.fetch_failed",
                            context: "Load categories failed",
                            category: "db"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private func focusTagComposer() {
        if newTagName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            newTagName = L("tags.review.default_custom_name")
        }
        isTagNameFocused = true
    }

    private func restoreStarterCategories() {
        let tagsToRestore = missingStarterTags
        guard !tagsToRestore.isEmpty,
              !isRestoringStarterCategories else { return }
        isRestoringStarterCategories = true

        let group = DispatchGroup()
        var restoredCount = 0
        var firstError: Error?

        for tag in tagsToRestore {
            group.enter()
            DatabaseService.shared.insertTag(name: tag.name, color: tag.color) { result in
                switch result {
                case .success:
                    restoredCount += 1
                case .failure(let error):
                    if firstError == nil {
                        firstError = error
                    }
                }
                group.leave()
            }
        }

        group.notify(queue: .main) {
            self.isRestoringStarterCategories = false
            if let firstError {
                self.lastActionMessage = StatusMessage(
                    text: UserFacingErrorMessage.loggedFormattedMessage(
                        for: firstError,
                        formatKey: "tags.status.restore_failed",
                        context: "Restore starter categories failed",
                        category: "db"
                    ),
                    isError: true
                )
            } else {
                self.lastActionMessage = StatusMessage(
                    text: String(format: L("tags.status.restored_starters"), restoredCount),
                    isError: false
                )
                notifyTaggingSetupDidChange()
            }
            self.reloadTags()
        }
    }

    private func addTag() {
        let name = newTagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let draft = TaggingComposerDraft(text: name, colorHex: newTagColorHex)
        guard let ticket = createState.begin(draft: draft) else { return }
        DatabaseService.shared.insertTag(name: name, color: draft.colorHex) { result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    guard let clearsDraft = self.createState.finish(
                        ticket: ticket,
                        currentDraft: TaggingComposerDraft(
                            text: self.newTagName,
                            colorHex: self.newTagColorHex
                        )
                    ) else { return }
                    if clearsDraft {
                        self.newTagName = ""
                        self.newTagColorHex = TagColorPalette.defaultHex
                    }
                    self.lastActionMessage = StatusMessage(text: L("tags.status.added"), isError: false)
                    TelemetryService.shared.increment("tag_created")
                    notifyTaggingSetupDidChange()
                    self.reloadTags()
                case .failure(let error):
                    guard self.createState.fail(ticket: ticket) else { return }
                    self.lastActionMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "tags.status.add_failed",
                            context: "Create category failed",
                            category: "db"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private func updateTag(_ tag: TagRow) {
        guard savingTagIDs.insert(tag.id).inserted else { return }
        DatabaseService.shared.updateTag(tag: tag) { result in
            DispatchQueue.main.async {
                self.savingTagIDs.remove(tag.id)
                switch result {
                case .success:
                    self.lastActionMessage = StatusMessage(text: L("tags.status.updated"), isError: false)
                    notifyTaggingSetupDidChange()
                    self.reloadTags()
                case .failure(let error):
                    self.lastActionMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "tags.status.update_failed",
                            context: "Update category failed",
                            category: "db"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private func deleteTag(id: Int64) {
        guard savingTagIDs.insert(id).inserted else { return }
        DatabaseService.shared.deleteTag(id: id) { result in
            DispatchQueue.main.async {
                self.savingTagIDs.remove(id)
                switch result {
                case .success:
                    self.lastActionMessage = StatusMessage(text: L("tags.status.deleted"), isError: false)
                    notifyTaggingSetupDidChange()
                    self.reloadTags()
                case .failure(let error):
                    self.lastActionMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "tags.status.delete_failed",
                            context: "Delete category failed",
                            category: "db"
                        ),
                        isError: true
                    )
                }
            }
        }
    }
}

private struct StarterCategoryPreviewItem: Identifiable {
    let name: String
    let colorHex: String
    let isReady: Bool
    let accessibilityLabel: String

    var id: String {
        name.lowercased()
    }

    // The English preset name is also the identifier used in existing logs and rules.
    var displayName: String {
        switch name {
        case "Coding": L("tags.preset.coding")
        case "Study/Research": L("tags.preset.study")
        case "Communication": L("tags.preset.communication")
        case "Meetings": L("tags.preset.meetings")
        case "Writing": L("tags.preset.writing")
        case "Reading": L("tags.preset.reading")
        case "Entertainment": L("tags.preset.entertainment")
        case "Finance": L("tags.preset.finance")
        case "Utilities": L("tags.preset.utilities")
        case "System": L("tags.preset.system")
        case "Uncategorized": L("tags.preset.uncategorized")
        default: name
        }
    }

    var color: Color {
        Color(hex: colorHex) ?? DesignSystem.StatusTone.neutral.color
    }
}

struct RulesManagementView: View {
    @EnvironmentObject private var appState: AppState
    @State private var rules: [RuleRow] = []
    @State private var tags: [TagRow] = []
    @State private var appMappings: [AppMappingRow] = []
    @State private var ruleSuggestions: [RuleSuggestionRow] = []
    @State private var isLoadingSuggestions = false
    @State private var lastActionMessage: StatusMessage?
    @State private var newRuleName = ""
    @State private var createState = TaggingComposerSubmissionState()
    @State private var rowProtections: [Int64: PreferencesDepartureProtection] = [:]
    @State private var savingRuleIDs = Set<Int64>()
    @State private var isCreatingSuggestedRule = false
    @State private var isRecomputingTags = false
    @FocusState private var isRuleNameFocused: Bool

    let showHeader: Bool
    let onDepartureProtectionChange: (PreferencesDepartureProtection) -> Void

    init(
        showHeader: Bool = true,
        onDepartureProtectionChange: @escaping (PreferencesDepartureProtection) -> Void = { _ in }
    ) {
        self.showHeader = showHeader
        self.onDepartureProtectionChange = onDepartureProtectionChange
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            if showHeader {
                VStack(alignment: .leading, spacing: 6) {
                    Text("rules.page.title")
                        .font(DesignSystem.Typography.title)
                    Text("rules.page.subtitle")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                }
            }

            StatusBannerView(status: lastActionMessage, accessibilityIdentifier: "rules.status")

            rulesReviewCard
            if rulesReviewState == .suggestions { suggestedRulesSection }
            ruleComposer
            rulesList
            if rulesReviewState != .suggestions { suggestedRulesSection }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            reportDepartureProtection()
            reloadData()
        }
        .onDisappear {
            onDepartureProtectionChange(.clean)
        }
        .onChange(of: departureProtection) { _, _ in
            reportDepartureProtection()
        }
    }

    private var rulesReviewCard: some View {
        SectionCard(title: "rules.review.title") {
            if rulesReviewState != .empty {
                SummaryGrid(minimum: 110, spacing: 12) {
                    MetricValueView(
                        title: "rules.summary.active",
                        value: "\(enabledRuleCount)",
                        systemImage: "bolt.fill",
                        tone: enabledRuleCount == 0 ? .neutral : .info
                    )
                    MetricValueView(
                        title: "rules.summary.paused",
                        value: "\(disabledRuleCount)",
                        systemImage: "pause.circle",
                        tone: disabledRuleCount == 0 ? .neutral : .warning
                    )
                    MetricValueView(
                        title: "rules.summary.suggestions",
                        value: "\(ruleSuggestions.count)",
                        systemImage: "sparkles",
                        tone: ruleSuggestions.isEmpty ? .neutral : .info
                    )
                    MetricValueView(
                        title: "rules.summary.scoped",
                        value: "\(scopedRuleCount)",
                        systemImage: "app.connected.to.app.below.fill",
                        tone: scopedRuleCount == 0 ? .neutral : .info
                    )
                }
                Divider()
            }
            PreferenceLabel(icon: rulesReviewIconName, title: LocalizedStringKey(rulesReviewHeadlineKey),
                            detail: LocalizedStringKey(rulesReviewDetailKey), tone: rulesReviewTone)
            rulesReviewActions
        }
    }

    private var rulesReviewActions: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                primaryRulesReviewAction
                secondaryRulesReviewActions
            }
            VStack(alignment: .leading, spacing: 8) {
                primaryRulesReviewAction
                secondaryRulesReviewActions
            }
        }
    }

    @ViewBuilder
    private var primaryRulesReviewAction: some View {
        switch rulesReviewState {
        case .suggestions:
            if let suggestion = topRuleSuggestion {
                Button {
                    createRuleFromSuggestion(suggestion)
                } label: {
                    tagsRulesActionLabel(L("rules.review.accept_top_suggestion"), systemImage: "checkmark")
                }
                .buttonStyle(.borderedProminent)
                .tint(DesignSystem.StatusTone.info.buttonFill)
                .disabled(isCreatingSuggestedRule)
                .accessibilityIdentifier("rules.review.acceptTopSuggestion")
            }
        case .empty:
            Button {
                focusRuleComposer()
            } label: {
                tagsRulesActionLabel(L("rules.review.create_first"), systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.info.buttonFill)
            .accessibilityIdentifier("rules.review.createFirst")
        case .paused:
            Button {
                recomputeForCurrentRange()
            } label: {
                tagsRulesActionLabel(L("rules.recompute_range"), systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.info.buttonFill)
            .disabled(isRecomputingTags)
            .accessibilityIdentifier("rules.review.recompute")
        case .ready:
            Button {
                recomputeForCurrentRange()
            } label: {
                tagsRulesActionLabel(L("rules.review.apply_now"), systemImage: "arrow.triangle.2.circlepath")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.info.buttonFill)
            .disabled(isRecomputingTags)
            .accessibilityIdentifier("rules.review.applyNow")
        }
    }

    @ViewBuilder
    private var secondaryRulesReviewActions: some View {
        if rulesReviewState != .empty {
            Button {
                focusRuleComposer()
            } label: {
                tagsRulesActionLabel(L("rules.review.create_custom"), systemImage: "plus")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("rules.review.createCustom")
        }

        if rulesReviewState != .suggestions {
            Button {
                reloadData()
            } label: {
                tagsRulesActionLabel(L("wizard.refresh"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(isLoadingSuggestions)
            .accessibilityIdentifier("rules.review.refresh")
        }
    }

    private var ruleComposer: some View {
        SectionCard(title: "rules.create.title") {
            AdaptiveRow(leadingWidth: 180) {
                ruleNameInput
                ruleCreateButton
            }
            Text("rules.create.hint")
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rules.create.card")
    }

    private var ruleNameInput: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Image(systemName: "bolt.circle")
                .font(DesignSystem.Typography.caption.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .frame(width: 18)

            TextField("rules.create.placeholder", text: $newRuleName)
                .textFieldStyle(.plain)
                .focused($isRuleNameFocused)
                .onSubmit {
                    addRule()
                }
                .accessibilityIdentifier("rules.create.name")

            if ruleComposerHasText {
                Button {
                    newRuleName = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(DesignSystem.Typography.caption.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                }
                .buttonStyle(.plain)
                .help(L("actions.clear_input"))
                .accessibilityLabel(L("actions.clear_input"))
                .accessibilityIdentifier("rules.create.clearName")
            }
        }
        .padding(.horizontal, DesignSystem.Spacing.md)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(DesignSystem.Colors.inset)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .strokeBorder(isRuleNameFocused ? DesignSystem.Colors.accentSkyBlue : DesignSystem.Colors.hairline,
                              lineWidth: isRuleNameFocused ? 1.5 : 1)
                .allowsHitTesting(false)
        )
    }

    private var ruleCreateButton: some View {
        Button {
            addRule()
        } label: {
            if createState.isSubmitting {
                ProgressView()
                    .controlSize(.small)
            } else {
                tagsRulesActionLabel(L("rules.create.add"), systemImage: "plus")
            }
        }
        .buttonStyle(.borderedProminent)
        .tint(DesignSystem.StatusTone.info.buttonFill)
        .disabled(createState.isSubmitting || !ruleComposerHasText)
        .accessibilityLabel(L("rules.create.add"))
        .accessibilityIdentifier("rules.create.add")
    }

    private var ruleComposerHasText: Bool {
        !newRuleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var departureProtection: PreferencesDepartureProtection {
        let composer = PreferencesDepartureProtection(
            hasUnsavedChanges: ruleComposerHasText,
            hasPresentedEditor: false,
            isBusy: createState.isSubmitting
                || !savingRuleIDs.isEmpty
                || isCreatingSuggestedRule
                || isRecomputingTags
        )
        return PreferencesDepartureProtection.combining(
            [composer] + Array(rowProtections.values)
        )
    }

    private func reportDepartureProtection() {
        onDepartureProtectionChange(departureProtection)
    }

    private var rulesList: some View {
        SectionCard(title: rules.isEmpty ? "rules.library.order" : "rules.library.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("rules.library.hint")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                        Text("rules.library.note")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                    }

                    Spacer()

                    Button {
                        recomputeForCurrentRange()
                    } label: {
                        tagsRulesActionLabel(L("rules.recompute_range"), systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isRecomputingTags)
                }

                if !rules.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(rules) { rule in
                            RuleEditorRow(
                                rule: rule,
                                tags: tags,
                                appMappings: appMappings,
                                isSaving: savingRuleIDs.contains(rule.id),
                                onSave: updateRule,
                                onDelete: { deleteRule(id: rule.id) },
                                onDepartureProtectionChange: { protection in
                                    if protection == .clean {
                                        rowProtections.removeValue(forKey: rule.id)
                                    } else {
                                        rowProtections[rule.id] = protection
                                    }
                                }
                            )
                        }
                    }
                }
            }
        }
    }

    private var enabledRuleCount: Int {
        rules.filter(\.enabled).count
    }

    private var disabledRuleCount: Int {
        rules.count - enabledRuleCount
    }

    private var scopedRuleCount: Int {
        rules.filter { rule in
            (rule.matchBundleId?.isEmpty == false) || (rule.matchAppName?.isEmpty == false)
        }.count
    }

    private var topRuleSuggestion: RuleSuggestionRow? {
        ruleSuggestions.first
    }

    private enum RulesReviewState: Equatable {
        case suggestions
        case empty
        case paused
        case ready
    }

    private var rulesReviewState: RulesReviewState {
        if !ruleSuggestions.isEmpty {
            return .suggestions
        }
        if rules.isEmpty {
            return .empty
        }
        if enabledRuleCount == 0 || disabledRuleCount > 0 {
            return .paused
        }
        return .ready
    }

    private var rulesReviewHeadlineKey: String {
        switch rulesReviewState {
        case .suggestions:
            return "rules.review.suggestions_headline"
        case .empty:
            return "rules.review.empty_headline"
        case .paused:
            return "rules.review.paused_headline"
        case .ready:
            return "rules.review.ready_headline"
        }
    }

    private var rulesReviewDetailKey: String {
        switch rulesReviewState {
        case .suggestions:
            return "rules.review.suggestions_copy"
        case .empty:
            return "rules.review.empty_copy"
        case .paused:
            return "rules.review.paused_copy"
        case .ready:
            return "rules.review.ready_copy"
        }
    }

    private var rulesReviewIconName: String {
        switch rulesReviewState {
        case .suggestions:
            return "sparkles"
        case .empty:
            return "wand.and.stars"
        case .paused:
            return "pause.circle"
        case .ready:
            return "bolt.fill"
        }
    }

    private var rulesReviewTone: DesignSystem.StatusTone {
        switch rulesReviewState {
        case .suggestions:
            return .info
        case .empty:
            return .info
        case .paused:
            return .warning
        case .ready:
            return .success
        }
    }

    private func reloadData() {
        let group = DispatchGroup()
        var fetchedRules: [RuleRow] = []
        var fetchedTags: [TagRow] = []
        var fetchedMappings: [AppMappingRow] = []
        var fetchedSuggestions: [RuleSuggestionRow] = []
        var firstError: Error?
        isLoadingSuggestions = true

        group.enter()
        DatabaseService.shared.fetchRules { result in
            if case .success(let rows) = result {
                fetchedRules = rows
            } else if case .failure(let error) = result, firstError == nil {
                firstError = error
            }
            group.leave()
        }

        group.enter()
        DatabaseService.shared.fetchTags { result in
            if case .success(let rows) = result {
                fetchedTags = rows
            } else if case .failure(let error) = result, firstError == nil {
                firstError = error
            }
            group.leave()
        }

        group.enter()
        DatabaseService.shared.fetchAppMappings { result in
            if case .success(let rows) = result {
                fetchedMappings = rows
            } else if case .failure(let error) = result, firstError == nil {
                firstError = error
            }
            group.leave()
        }

        group.enter()
        DatabaseService.shared.fetchRuleSuggestions { result in
            if case .success(let rows) = result {
                fetchedSuggestions = rows
            } else if case .failure(let error) = result, firstError == nil {
                firstError = error
            }
            group.leave()
        }

        group.notify(queue: .main) {
            self.isLoadingSuggestions = false
            if let firstError {
                self.lastActionMessage = StatusMessage(
                    text: UserFacingErrorMessage.loggedFormattedMessage(
                        for: firstError,
                        formatKey: "rules.status.fetch_failed",
                        context: "Load category rules workspace failed",
                        category: "db"
                    ),
                    isError: true
                )
                return
            }
            self.rules = fetchedRules
            self.tags = fetchedTags
            self.appMappings = fetchedMappings
            self.ruleSuggestions = fetchedSuggestions
            if self.lastActionMessage?.isError == true {
                self.lastActionMessage = nil
            }
        }
    }

    private func focusRuleComposer() {
        if newRuleName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            newRuleName = L("rules.review.default_rule_name")
        }
        isRuleNameFocused = true
    }

    private func addRule() {
        let name = newRuleName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        let draft = TaggingComposerDraft(text: name)
        guard let ticket = createState.begin(draft: draft) else { return }
        DatabaseService.shared.insertRule(
            name: name,
            enabled: true,
            matchAppName: nil,
            matchWindowTitle: nil,
            matchMode: .contains,
            tagId: nil,
            priority: 0
        ) { result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    guard let clearsDraft = self.createState.finish(
                        ticket: ticket,
                        currentDraft: TaggingComposerDraft(text: self.newRuleName)
                    ) else { return }
                    if clearsDraft {
                        self.newRuleName = ""
                    }
                    self.lastActionMessage = StatusMessage(text: L("rules.status.added"), isError: false)
                    notifyTaggingSetupDidChange()
                    self.reloadData()
                case .failure(let error):
                    guard self.createState.fail(ticket: ticket) else { return }
                    self.lastActionMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "rules.status.add_failed",
                            context: "Create category rule failed",
                            category: "db"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private func updateRule(_ rule: RuleRow) {
        guard savingRuleIDs.insert(rule.id).inserted else { return }
        DatabaseService.shared.updateRule(rule: rule) { result in
            DispatchQueue.main.async {
                self.savingRuleIDs.remove(rule.id)
                switch result {
                case .success:
                    self.lastActionMessage = StatusMessage(text: L("rules.status.updated"), isError: false)
                    notifyTaggingSetupDidChange()
                    self.reloadData()
                case .failure(let error):
                    self.lastActionMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "rules.status.update_failed",
                            context: "Update category rule failed",
                            category: "db"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private func deleteRule(id: Int64) {
        guard savingRuleIDs.insert(id).inserted else { return }
        DatabaseService.shared.deleteRule(id: id) { result in
            DispatchQueue.main.async {
                self.savingRuleIDs.remove(id)
                switch result {
                case .success:
                    self.lastActionMessage = StatusMessage(text: L("rules.status.deleted"), isError: false)
                    notifyTaggingSetupDidChange()
                    self.reloadData()
                case .failure(let error):
                    self.lastActionMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "rules.status.delete_failed",
                            context: "Delete category rule failed",
                            category: "db"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private func recomputeForCurrentRange() {
        guard !isRecomputingTags else { return }
        isRecomputingTags = true
        let bounds = appState.dateRangeMode.bounds(for: appState.selectedDate)
        DatabaseService.shared.recomputeTags(rangeStart: bounds.start, rangeEnd: bounds.end) { result in
            DispatchQueue.main.async {
                self.isRecomputingTags = false
                switch result {
                case .success(let count):
                    self.lastActionMessage = StatusMessage(
                        text: String(format: L("rules.status.recomputed"), count),
                        isError: false
                    )
                case .failure(let error):
                    self.lastActionMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "rules.status.recompute_failed",
                            context: "Recompute categories for the selected range failed",
                            category: "db"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private var suggestedRulesSection: some View {
        SectionCard(title: "rules.suggestions.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                if !ruleSuggestions.isEmpty {
                    suggestedRulesHeader
                }

                if isLoadingSuggestions {
                    HStack(spacing: 8) {
                        ProgressView()
                            .controlSize(.small)
                        Text("rules.suggestions.loading")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                    }
                } else if ruleSuggestions.isEmpty {
                    ruleSuggestionsEmptyState
                } else {
                    ForEach(ruleSuggestions) { suggestion in
                        suggestedRuleCard(suggestion)
                    }
                }
            }
        }
    }

    private var suggestedRulesHeader: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 240), spacing: DesignSystem.Spacing.sm)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            Text("rules.suggestions.hint")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: DesignSystem.Spacing.sm) {
                Button {
                    reloadData()
                } label: {
                    tagsRulesActionLabel(L("rules.review.refresh_suggestions"), systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(isLoadingSuggestions)

                StatusPill(
                    String(format: L("rules.suggestions.count"), ruleSuggestions.count),
                    systemImage: "sparkles",
                    tone: ruleSuggestions.isEmpty ? .neutral : .info
                )
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityIdentifier("rules.suggestions.header")
    }

    private func suggestedRuleCard(_ suggestion: RuleSuggestionRow) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220), spacing: DesignSystem.Spacing.md)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                suggestedRuleIdentity(suggestion)
                suggestedRuleCreateButton(suggestion)
            }

            suggestedRuleEvidence(suggestion)
        }
        .padding(DesignSystem.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(DesignSystem.StatusTone.info.color.opacity(0.07))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .stroke(DesignSystem.StatusTone.info.color.opacity(0.18), lineWidth: 1)
        )
        .accessibilityIdentifier("rules.suggestions.card")
    }

    private func suggestedRuleIdentity(_ suggestion: RuleSuggestionRow) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(systemImage: "sparkles", tone: .info, accessibilityLabel: L("rules.suggestions.title"))

            VStack(alignment: .leading, spacing: 6) {
                Text(
                    String(
                        format: L("rules.suggestions.preview"),
                        suggestion.appName,
                        tagName(for: suggestion.tagId)
                    )
                )
                .font(.subheadline.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.primaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

                Text("rules.suggestions.reason")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func suggestedRuleCreateButton(_ suggestion: RuleSuggestionRow) -> some View {
        Button {
            createRuleFromSuggestion(suggestion)
        } label: {
            tagsRulesActionLabel(L("rules.suggestions.create"), systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
        .tint(DesignSystem.StatusTone.info.buttonFill)
        .disabled(isCreatingSuggestedRule)
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .trailing)
    }

    private func suggestedRuleEvidence(_ suggestion: RuleSuggestionRow) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 118), spacing: DesignSystem.Spacing.xs)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.xs
        ) {
            StatusPill(
                String(format: L("rules.suggestions.corrections"), suggestion.overrideCount),
                systemImage: "hand.point.left.fill",
                tone: .info
            )
            StatusPill(
                suggestionConfidenceText(suggestion),
                systemImage: "chart.bar.fill",
                tone: suggestion.confidence >= 0.85 ? .success : .info
            )
            StatusPill(
                suggestion.bundleId == nil ? L("rules.suggestions.scope_all") : L("rules.suggestions.scope_app"),
                systemImage: suggestion.bundleId == nil ? "scope" : "app.fill",
                tone: .neutral
            )
        }
        .accessibilityIdentifier("rules.suggestions.evidence")
    }

    private var ruleSuggestionsEmptyState: some View {
        AdaptiveRow(leadingWidth: 200) {
            PreferenceLabel(icon: "sparkles", title: "rules.suggestions.empty", detail: "rules.suggestions.empty_hint")
            Button {
                AppWindowRouter.shared.open(.settings(.tagWizard))
            } label: {
                tagsRulesActionLabel(L("rules.suggestions.empty.review_apps"), systemImage: "rectangle.grid.1x2")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("rules.suggestions.empty.reviewApps")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("rules.suggestions.emptyState")
    }

    private func tagName(for tagId: Int64) -> String {
        tags.first(where: { $0.id == tagId })?.name ?? L("Untagged")
    }

    private func suggestionConfidenceText(_ suggestion: RuleSuggestionRow) -> String {
        String(format: L("rules.suggestions.confidence"), suggestion.confidence * 100)
    }

    private func createRuleFromSuggestion(_ suggestion: RuleSuggestionRow) {
        guard !isCreatingSuggestedRule else { return }
        isCreatingSuggestedRule = true
        let tagNameText = tagName(for: suggestion.tagId)
        let ruleName = String(format: L("rules.suggestions.rule_name"), suggestion.appName, tagNameText)
        let suggestedBundleId = suggestion.bundleId?.trimmingCharacters(in: .whitespacesAndNewlines)
        let bundleId = (suggestedBundleId?.isEmpty == false) ? suggestedBundleId : nil
        let appName = bundleId == nil ? suggestion.appName : nil

        DatabaseService.shared.insertRule(
            name: ruleName,
            enabled: true,
            matchBundleId: bundleId,
            matchAppName: appName,
            matchWindowTitle: nil,
            matchMode: .equals,
            tagId: suggestion.tagId,
            priority: 5
        ) { result in
            DispatchQueue.main.async {
                self.isCreatingSuggestedRule = false
                switch result {
                case .success:
                    self.lastActionMessage = StatusMessage(
                        text: String(format: L("rules.suggestions.created"), suggestion.appName, tagNameText),
                        isError: false
                    )
                    notifyTaggingSetupDidChange()
                    self.reloadData()
                case .failure(let error):
                    self.lastActionMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "rules.suggestions.create_failed",
                            context: "Create suggested category rule failed",
                            category: "db"
                        ),
                        isError: true
                    )
                }
            }
        }
    }
}

private struct TagEditorRow: View {
    let tag: TagRow
    let isSaving: Bool
    let onSave: (TagRow) -> Void
    let onDelete: () -> Void
    let onDepartureProtectionChange: (PreferencesDepartureProtection) -> Void
    @Binding var activePopoverId: UUID?
    @State private var isHovering = false

    @State private var name: String
    @State private var colorHex: String?
    @State private var popoverId = UUID()
    @State private var isConfirmingDelete = false

    init(
        tag: TagRow,
        isSaving: Bool = false,
        activePopoverId: Binding<UUID?>,
        onSave: @escaping (TagRow) -> Void,
        onDelete: @escaping () -> Void,
        onDepartureProtectionChange: @escaping (PreferencesDepartureProtection) -> Void = { _ in }
    ) {
        self.tag = tag
        self.isSaving = isSaving
        self.onSave = onSave
        self.onDelete = onDelete
        self.onDepartureProtectionChange = onDepartureProtectionChange
        _activePopoverId = activePopoverId
        _name = State(initialValue: tag.name)
        _colorHex = State(initialValue: tag.color)
    }

    var body: some View {
        RowSurface(tone: rowTone, isHovering: isHovering) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220), spacing: DesignSystem.Spacing.md)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                tagIdentityEditor
                tagRowActions
            }
        }
        .onHover { hovering in
            isHovering = hovering
        }
        .disabled(isSaving)
        .onAppear {
            reportDepartureProtection()
        }
        .onDisappear {
            onDepartureProtectionChange(.clean)
        }
        .onChange(of: draftSnapshot) { _, _ in
            reportDepartureProtection()
        }
        .onChange(of: baselineSnapshot) { _, _ in
            reportDepartureProtection()
        }
        .onChange(of: isConfirmingDelete) { _, _ in
            reportDepartureProtection()
        }
        .onChange(of: activePopoverId) { _, _ in
            reportDepartureProtection()
        }
        .onChange(of: isSaving) { _, _ in
            reportDepartureProtection()
        }
        .confirmationDialog(
            L("tags.delete.confirm.title"),
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button(L("tags.delete.confirm.action"), role: .destructive) {
                onDelete()
            }

            Button(L("actions.cancel"), role: .cancel) {}
        } message: {
            Text(String(format: L("tags.delete.confirm.message"), tag.name))
        }
    }

    private var tagIdentityEditor: some View {
        HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
            TagColorSwatchButton(
                hex: $colorHex,
                activePopoverId: $activePopoverId,
                popoverId: popoverId,
                showChooseButton: false,
                allowClear: true
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("tags.row.name_label")
                    .font(DesignSystem.Typography.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.secondaryText)

                TextField(L("tags.row.name_placeholder"), text: $name)
                    .textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("tags.row.name")

                HStack(spacing: 6) {
                    StatusPill(colorStatusText, systemImage: colorStatusIcon, tone: rowTone)
                    Text(String(format: L("tags.row.id"), tag.id))
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var tagRowActions: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Spacer(minLength: 0)

            Button {
                saveTag()
            } label: {
                tagsRulesActionLabel(L("tags.row.save_category"), systemImage: "checkmark")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.info.buttonFill)
            .disabled(trimmedName.isEmpty)
            .accessibilityIdentifier("tags.row.save")

            Button {
                isConfirmingDelete = true
            } label: {
                tagsRulesActionLabel(L("tags.row.delete_category"), systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .accessibilityIdentifier("tags.row.delete")
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .trailing)
    }

    private func saveTag() {
        guard !trimmedName.isEmpty else { return }
        onSave(TagRow(id: tag.id, name: trimmedName, color: colorHex))
    }

    private var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var baselineSnapshot: TagEditorDraftSnapshot {
        TagEditorDraftSnapshot(tag: tag)
    }

    private var draftSnapshot: TagEditorDraftSnapshot {
        TagEditorDraftSnapshot(name: name, colorHex: colorHex)
    }

    private var departureProtection: PreferencesDepartureProtection {
        PreferencesDepartureProtection(
            hasUnsavedChanges: draftSnapshot != baselineSnapshot,
            hasPresentedEditor: isConfirmingDelete || activePopoverId == popoverId,
            isBusy: isSaving
        )
    }

    private func reportDepartureProtection() {
        onDepartureProtectionChange(departureProtection)
    }

    private var rowTone: DesignSystem.StatusTone {
        hasColor ? .info : .neutral
    }

    private var hasColor: Bool {
        guard let color = colorHex?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return false
        }
        return !color.isEmpty
    }

    private var colorStatusText: String {
        hasColor ? L("tags.row.colored") : L("tags.row.neutral")
    }

    private var colorStatusIcon: String {
        hasColor ? "paintpalette.fill" : "circle.dotted"
    }
}

private struct RuleEditorRow: View {
    let rule: RuleRow
    let tags: [TagRow]
    let appMappings: [AppMappingRow]
    let isSaving: Bool
    let onSave: (RuleRow) -> Void
    let onDelete: () -> Void
    let onDepartureProtectionChange: (PreferencesDepartureProtection) -> Void

    @State private var name: String
    @State private var enabled: Bool
    @State private var matchAppName: String
    @State private var matchWindowTitle: String
    @State private var matchMode: RuleMatchMode
    @State private var selectedTagId: Int64
    @State private var priority: Int
    @State private var selectedBundleId: String
    @State private var isHovering = false
    @State private var isConfirmingDelete = false

    private let unassignedTagId: Int64 = -1
    private let anyBundleId: String = "__any__"

    init(
        rule: RuleRow,
        tags: [TagRow],
        appMappings: [AppMappingRow],
        isSaving: Bool = false,
        onSave: @escaping (RuleRow) -> Void,
        onDelete: @escaping () -> Void,
        onDepartureProtectionChange: @escaping (PreferencesDepartureProtection) -> Void = { _ in }
    ) {
        self.rule = rule
        self.tags = tags
        self.appMappings = appMappings
        self.isSaving = isSaving
        self.onSave = onSave
        self.onDelete = onDelete
        self.onDepartureProtectionChange = onDepartureProtectionChange
        _name = State(initialValue: rule.name)
        _enabled = State(initialValue: rule.enabled)
        _matchAppName = State(initialValue: rule.matchAppName ?? "")
        _matchWindowTitle = State(initialValue: rule.matchWindowTitle ?? "")
        _matchMode = State(initialValue: rule.matchMode)
        _selectedTagId = State(initialValue: rule.tagId ?? unassignedTagId)
        _priority = State(initialValue: rule.priority)
        _selectedBundleId = State(initialValue: rule.matchBundleId ?? anyBundleId)
    }

    var body: some View {
        RowSurface(tone: ruleTone, isHovering: isHovering) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                HStack(alignment: .center, spacing: DesignSystem.Spacing.sm) {
                    IconWell(systemImage: enabled ? "bolt.fill" : "pause.circle", tone: ruleTone, accessibilityLabel: name)

                    VStack(alignment: .leading, spacing: 4) {
                        fieldCaption("rules.row.name_label")
                        TextField("rules.row.name_placeholder", text: $name)
                            .textFieldStyle(.roundedBorder)
                        HStack(spacing: 6) {
                            StatusPill(enabled ? L("rules.row.active") : L("rules.row.paused"), systemImage: enabled ? "bolt.fill" : "pause", tone: ruleTone)
                            StatusPill(tagStatusText, systemImage: "rectangle.split.3x1", tone: selectedTagId == unassignedTagId ? .warning : .info)
                            StatusPill(scopeStatusText, systemImage: scopeStatusIcon, tone: selectedBundleId == anyBundleId ? .neutral : .info)
                        }
                    }

                    Spacer()

                    Toggle("rules.row.enabled", isOn: $enabled)
                        .toggleStyle(.switch)
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 190), spacing: DesignSystem.Spacing.md)],
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.sm
                ) {
                    ruleDestinationEditor
                    ruleScopeEditor
                    rulePriorityEditor
                }

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    Text("rules.row.conditions_title")
                        .font(DesignSystem.Typography.caption.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.primaryText)
                    Text("rules.row.conditions_detail")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)

                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: 180), spacing: DesignSystem.Spacing.sm)],
                        alignment: .leading,
                        spacing: DesignSystem.Spacing.sm
                    ) {
                        ruleAppNameField
                        ruleWindowTitleField
                        ruleMatchModePicker
                    }
                }

                ruleRowActions
            }
        }
        .onHover { hovering in
            isHovering = hovering
        }
        .disabled(isSaving)
        .onAppear {
            reportDepartureProtection()
        }
        .onDisappear {
            onDepartureProtectionChange(.clean)
        }
        .onChange(of: draftSnapshot) { _, _ in
            reportDepartureProtection()
        }
        .onChange(of: baselineSnapshot) { _, _ in
            reportDepartureProtection()
        }
        .onChange(of: isConfirmingDelete) { _, _ in
            reportDepartureProtection()
        }
        .onChange(of: isSaving) { _, _ in
            reportDepartureProtection()
        }
        .confirmationDialog(
            L("rules.delete.confirm.title"),
            isPresented: $isConfirmingDelete,
            titleVisibility: .visible
        ) {
            Button(L("rules.delete.confirm.action"), role: .destructive) {
                onDelete()
            }

            Button(L("actions.cancel"), role: .cancel) {}
        } message: {
            Text(String(format: L("rules.delete.confirm.message"), rule.name))
        }
    }

    private var ruleRowActions: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Spacer(minLength: 0)

            Button {
                onSave(updatedRule)
            } label: {
                Label("rules.row.save_changes", systemImage: "checkmark")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.info.buttonFill)
            .accessibilityIdentifier("rules.row.save")

            Button {
                isConfirmingDelete = true
            } label: {
                Label("rules.row.delete_rule", systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .accessibilityIdentifier("rules.row.delete")
        }
        .frame(maxWidth: .infinity, minHeight: 34, alignment: .trailing)
    }

    private var ruleDestinationEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            fieldCaption("rules.row.destination")
            Picker("rules.row.destination", selection: $selectedTagId) {
                Text("rules.row.unassigned").tag(unassignedTagId)
                ForEach(tags) { tag in
                    Text(tag.name).tag(tag.id)
                }
            }
            .labelsHidden()
            .accessibilityIdentifier("rules.row.destination")
        }
        .frame(minWidth: 170, maxWidth: .infinity, alignment: .leading)
    }

    private var ruleScopeEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            fieldCaption("rules.row.scope")
            Picker("rules.row.scope", selection: $selectedBundleId) {
                Text(L("rules.any_app")).tag(anyBundleId)
                ForEach(appOptions) { app in
                    HStack(spacing: 6) {
                        Image(nsImage: icon(for: app))
                            .resizable()
                            .frame(width: 14, height: 14)
                            .cornerRadius(3)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(app.appName)
                            Text(app.bundleId)
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                    .tag(app.bundleId)
                }
            }
            .labelsHidden()
            .accessibilityIdentifier("rules.row.scope")
        }
        .frame(minWidth: 220, maxWidth: .infinity, alignment: .leading)
    }

    private var rulePriorityEditor: some View {
        VStack(alignment: .leading, spacing: 4) {
            fieldCaption("rules.row.priority_label")
            Stepper(value: $priority, in: -10...10) {
                Text(String(format: L("rules.row.priority_value"), priority))
            }
            .accessibilityIdentifier("rules.row.priority")
        }
        .frame(minWidth: 150, maxWidth: .infinity, alignment: .leading)
    }

    private var ruleAppNameField: some View {
        VStack(alignment: .leading, spacing: 4) {
            fieldCaption("rules.row.app_name_match")
            TextField("rules.row.app_name_placeholder", text: $matchAppName)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("rules.row.matchAppName")
        }
        .frame(minWidth: 170, maxWidth: .infinity, alignment: .leading)
    }

    private var ruleWindowTitleField: some View {
        VStack(alignment: .leading, spacing: 4) {
            fieldCaption("rules.row.window_title_match")
            TextField("rules.row.window_title_placeholder", text: $matchWindowTitle)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("rules.row.matchWindowTitle")
        }
        .frame(minWidth: 200, maxWidth: .infinity, alignment: .leading)
    }

    private var ruleMatchModePicker: some View {
        VStack(alignment: .leading, spacing: 4) {
            fieldCaption("rules.row.match_mode")
            Picker("rules.row.match_mode", selection: $matchMode) {
                ForEach(RuleMatchMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .labelsHidden()
            .accessibilityIdentifier("rules.row.mode")
        }
        .frame(minWidth: 140, maxWidth: .infinity, alignment: .leading)
    }

    private func fieldCaption(_ key: LocalizedStringKey) -> some View {
        Text(key)
            .font(DesignSystem.Typography.caption.weight(.semibold))
            .foregroundColor(DesignSystem.Colors.secondaryText)
    }

    private var updatedRule: RuleRow {
        let trimmedName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let appName = matchAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        let windowTitle = matchWindowTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagId = selectedTagId == unassignedTagId ? nil : selectedTagId
        let bundleId = selectedBundleId == anyBundleId ? nil : selectedBundleId
        return RuleRow(
            id: rule.id,
            name: trimmedName.isEmpty ? rule.name : trimmedName,
            enabled: enabled,
            matchBundleId: bundleId,
            matchAppName: appName.isEmpty ? nil : appName,
            matchWindowTitle: windowTitle.isEmpty ? nil : windowTitle,
            matchMode: matchMode,
            tagId: tagId,
            priority: priority
        )
    }

    private var baselineSnapshot: RuleEditorDraftSnapshot {
        RuleEditorDraftSnapshot(rule: rule)
    }

    private var draftSnapshot: RuleEditorDraftSnapshot {
        RuleEditorDraftSnapshot(rule: updatedRule)
    }

    private var departureProtection: PreferencesDepartureProtection {
        PreferencesDepartureProtection(
            hasUnsavedChanges: draftSnapshot != baselineSnapshot,
            hasPresentedEditor: isConfirmingDelete,
            isBusy: isSaving
        )
    }

    private func reportDepartureProtection() {
        onDepartureProtectionChange(departureProtection)
    }

    private var ruleTone: DesignSystem.StatusTone {
        enabled ? .success : .warning
    }

    private var selectedTag: TagRow? {
        tags.first(where: { $0.id == selectedTagId })
    }

    private var tagStatusText: String {
        selectedTag?.name ?? L("rules.row.unassigned")
    }

    private var scopeStatusText: String {
        if selectedBundleId == anyBundleId {
            return L("rules.scope.any")
        }
        return appOptions.first(where: { $0.bundleId == selectedBundleId })?.appName ?? L("rules.scope.selected")
    }

    private var scopeStatusIcon: String {
        selectedBundleId == anyBundleId ? "scope" : "app.fill"
    }

    private var appOptions: [AppMappingRow] {
        appMappings.sorted { $0.appName.localizedCaseInsensitiveCompare($1.appName) == .orderedAscending }
    }

    private func icon(for app: AppMappingRow) -> NSImage {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleId) {
            return NSWorkspace.shared.icon(forFile: url.path)
        }
        return DesignSystem.Images.genericAppIcon
    }
}

private struct ColorSwatchView: View {
    let hex: String

    var body: some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(color ?? Color.gray.opacity(0.2))
            .frame(width: 18, height: 18)
            .overlay(
                RoundedRectangle(cornerRadius: 4)
                    .stroke(Color.gray.opacity(0.2), lineWidth: 1)
            )
    }

    private var color: Color? {
        Color(hex: hex)
    }
}

private enum TagColorPalette {
    struct Option: Identifiable {
        let hex: String
        let titleKey: String

        var id: String { hex }
    }

    static let options: [Option] = [
        Option(hex: "#EF4444", titleKey: "tags.color.option.red"),
        Option(hex: "#F97316", titleKey: "tags.color.option.orange"),
        Option(hex: "#F59E0B", titleKey: "tags.color.option.amber"),
        Option(hex: "#EAB308", titleKey: "tags.color.option.yellow"),
        Option(hex: "#84CC16", titleKey: "tags.color.option.lime"),
        Option(hex: "#22C55E", titleKey: "tags.color.option.green"),
        Option(hex: "#10B981", titleKey: "tags.color.option.emerald"),
        Option(hex: "#14B8A6", titleKey: "tags.color.option.teal"),
        Option(hex: "#06B6D4", titleKey: "tags.color.option.cyan"),
        Option(hex: "#0EA5E9", titleKey: "tags.color.option.sky"),
        Option(hex: "#3B82F6", titleKey: "tags.color.option.blue"),
        Option(hex: "#6366F1", titleKey: "tags.color.option.indigo"),
        Option(hex: "#8B5CF6", titleKey: "tags.color.option.violet"),
        Option(hex: "#A855F7", titleKey: "tags.color.option.purple"),
        Option(hex: "#EC4899", titleKey: "tags.color.option.pink"),
        Option(hex: "#F43F5E", titleKey: "tags.color.option.rose"),
        Option(hex: "#64748B", titleKey: "tags.color.option.slate"),
        Option(hex: "#6B7280", titleKey: "tags.color.option.gray"),
        Option(hex: "#A3A3A3", titleKey: "tags.color.option.silver"),
        Option(hex: "#111827", titleKey: "tags.color.option.ink")
    ]

    static let defaultHex = "#3B82F6"

    static func localizedName(for hex: String?) -> String {
        guard let normalized = hex?.trimmingCharacters(in: .whitespacesAndNewlines),
              !normalized.isEmpty else {
            return L("tags.summary.default_color")
        }
        if let option = options.first(where: { $0.hex.caseInsensitiveCompare(normalized) == .orderedSame }) {
            return L(option.titleKey)
        }
        return normalized.uppercased()
    }
}

private struct TagColorSwatchButton: View {
    @Environment(\.locale) private var locale

    @Binding var hex: String?
    @Binding var activePopoverId: UUID?
    let popoverId: UUID
    let showChooseButton: Bool
    let allowClear: Bool

    var body: some View {
        HStack(spacing: 6) {
            Button {
                activePopoverId = popoverId
            } label: {
                ColorSwatchView(hex: hex ?? "")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                String(
                    format: L("tags.color.swatch.accessibility"),
                    TagColorPalette.localizedName(for: hex)
                )
            )
            .accessibilityHint(L("tags.color.swatch.hint"))
            .popover(isPresented: popoverBinding) {
                TagColorPopoverContent(
                    hex: $hex,
                    allowClear: allowClear
                )
                .padding(10)
                .frame(width: 220)
                .environment(\.locale, locale)
            }

            if showChooseButton {
                Button("tags.color.choose") {
                    activePopoverId = popoverId
                }
                .buttonStyle(.bordered)
            }
        }
    }

    private var popoverBinding: Binding<Bool> {
        Binding(
            get: { activePopoverId == popoverId },
            set: { newValue in
                if !newValue {
                    DispatchQueue.main.async {
                        if activePopoverId == popoverId {
                            activePopoverId = nil
                        }
                    }
                }
            }
        )
    }
}

private struct TagColorPopoverContent: View {
    @Binding var hex: String?
    let allowClear: Bool

    @State private var colorSelection: Color

    init(hex: Binding<String?>, allowClear: Bool) {
        _hex = hex
        _colorSelection = State(initialValue: Color(hex: hex.wrappedValue ?? TagColorPalette.defaultHex) ?? .blue)
        self.allowClear = allowClear
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("tags.color.current")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(.secondary)

                ColorSwatchView(hex: hex ?? "")

                if allowClear {
                    Button("tags.color.clear") {
                        hex = nil
                        colorSelection = Color(hex: TagColorPalette.defaultHex) ?? .blue
                    }
                    .buttonStyle(.borderless)
                }
            }

            LazyVGrid(columns: paletteColumns, alignment: .leading, spacing: 6) {
                ForEach(TagColorPalette.options) { option in
                    let isSelected = selectedColorHex.caseInsensitiveCompare(option.hex) == .orderedSame
                    Button {
                        selectPalette(option.hex)
                    } label: {
                        Circle()
                            .fill(Color(hex: option.hex) ?? .clear)
                            .frame(width: 16, height: 16)
                            .overlay(
                                Circle()
                                    .stroke(isSelected ? Color.primary : Color.clear, lineWidth: 2)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        String(format: L("tags.color.palette.accessibility"), L(option.titleKey))
                    )
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                }
            }

            ColorPicker("tags.color.more", selection: $colorSelection, supportsOpacity: false)
                .onChange(of: colorSelection) { _, newValue in
                    if let hexValue = newValue.toHexString() {
                        hex = hexValue
                    }
                }
        }
        .onChange(of: hex) { _, newValue in
            if let hexValue = newValue, let parsed = Color(hex: hexValue) {
                colorSelection = parsed
            }
        }
    }

    private var selectedColorHex: String {
        hex ?? ""
    }

    private var paletteColumns: [GridItem] {
        Array(repeating: GridItem(.fixed(16), spacing: 6), count: 10)
    }

    private func selectPalette(_ colorHex: String) {
        hex = colorHex
        if let parsed = Color(hex: colorHex) {
            colorSelection = parsed
        }
    }
}

#Preview {
    TagsPreferencesView()
        .padding()
        .environmentObject(AppState.shared)
}
