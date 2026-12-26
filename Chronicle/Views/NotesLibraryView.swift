//
//  NotesLibraryView.swift
//  Chronicle
//

import SwiftUI

nonisolated enum NotesLibraryDraftProtection {
    static func resolve(
        draftText: String,
        isSaving: Bool,
        hasPresentedEditor: Bool = false,
        isEditing: Bool = false
    ) -> DashboardDepartureProtection {
        DashboardDepartureProtection(
            hasUnsavedChanges: !draftText
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .isEmpty,
            hasPresentedEditor: hasPresentedEditor,
            isBusy: isSaving || isEditing
        )
    }
}

nonisolated struct NotesLibrarySaveTicket: Equatable, Sendable {
    let id: UUID
    let submittedText: String
}

/// Owns a single point-note write so an older completion cannot consume text the user typed
/// while that write was in flight or unlock a newer save.
nonisolated struct NotesLibrarySaveState: Equatable, Sendable {
    private(set) var activeTicket: NotesLibrarySaveTicket?

    var isSaving: Bool {
        activeTicket != nil
    }

    mutating func begin(
        text: String,
        id: UUID = UUID()
    ) -> NotesLibrarySaveTicket? {
        guard activeTicket == nil else { return nil }
        let ticket = NotesLibrarySaveTicket(id: id, submittedText: text)
        activeTicket = ticket
        return ticket
    }

    mutating func finish(
        ticket: NotesLibrarySaveTicket,
        currentDraft: String
    ) -> Bool? {
        guard activeTicket?.id == ticket.id else { return nil }
        activeTicket = nil
        return currentDraft.trimmingCharacters(in: .whitespacesAndNewlines) == ticket.submittedText
    }

    mutating func fail(ticket: NotesLibrarySaveTicket) -> Bool {
        guard activeTicket?.id == ticket.id else { return false }
        activeTicket = nil
        return true
    }
}

struct NotesLibraryView: View {
    let focusRequestGeneration: Int
    let onDepartureProtectionChange: (DashboardDepartureProtection) -> Void

    @State private var searchText = ""
    @State private var draftNote = ""
    @State private var markers: [MarkerRow] = []
    @State private var spans: [MarkerSpanRow] = []
    @State private var manualBlocks: [WorkBlockHistoryItem] = []
    @State private var reviewReferenceCounts: [String: Int] = [:]
    @State private var loadLifecycle = LatestLoadLifecycle(initiallyLoading: true)
    @State private var saveState = NotesLibrarySaveState()
    @State private var actionStatus: StatusMessage?
    @State private var deletionRequest: NotesLibraryDeletionRequest?
    @State private var deletingItemID: String?
    @State private var editingRequest: NotesLibraryEditRequest?
    @State private var isUpdatingItem = false
    @FocusState private var isDraftNoteFocused: Bool

    init(
        focusRequestGeneration: Int = 0,
        onDepartureProtectionChange: @escaping (DashboardDepartureProtection) -> Void = { _ in }
    ) {
        self.focusRequestGeneration = focusRequestGeneration
        self.onDepartureProtectionChange = onDepartureProtectionChange
    }

    var body: some View {
        let results = filteredItems
        let emptyQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        VStack(alignment: .leading, spacing: 0) {
            header
                .frame(maxWidth: 948, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 18)
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    captureCard
                    StatusBannerView(
                        status: loadStatus,
                        accessibilityIdentifier: "notes.load.status"
                    )
                    StatusBannerView(
                        status: actionStatus,
                        accessibilityIdentifier: "notes.action.status"
                    )

                    if loadLifecycle.isLoading,
                       !loadLifecycle.hasSuccessfulLoad,
                       markers.isEmpty, spans.isEmpty, manualBlocks.isEmpty {
                        ProgressView("notes.library.loading")
                            .frame(maxWidth: .infinity, minHeight: 240)
                    } else if let loadError = loadLifecycle.errorDescription,
                              !loadLifecycle.hasSuccessfulLoad {
                        RecoverableContentUnavailableView(
                            title: "notes.library.load.error",
                            message: String(format: L("notes.library.load.failed"), loadError),
                            accessibilityIdentifier: "notes.load.error",
                            retryAccessibilityIdentifier: "notes.load.retry",
                            onRetry: load
                        )
                        .frame(minHeight: 240)
                    } else if results.isEmpty, !loadLifecycle.isLoading {
                        PagePlaceholder(
                            title: emptyQuery ? "notes.library.empty" : "notes.library.no_results",
                            detail: emptyQuery ? "notes.library.empty_detail" : "notes.library.no_results_detail",
                            icon: emptyQuery ? "note.text" : "magnifyingglass",
                            vignette: emptyQuery ? .notebook : .telescope
                        )
                        .frame(minHeight: 240)
                    } else {
                        let clock = TimeRecordClock(locale: AppLanguageManager.shared.currentLocale)
                        let days = JournalDay.group(results, by: \.timestamp, calendar: clock.calendar)
                        ForEach(days) { day in
                            Section {
                                ForEach(day.rows) { item in
                                    noteRow(item, clock: clock)
                                }
                            } header: {
                                JournalDayHeading(title: clock.dayTitle(day.id))
                                    .padding(.top, 9)
                                    .accessibilityIdentifier("notes.dayHeading")
                            }
                        }
                    }
                }
                .frame(maxWidth: 948, alignment: .leading)
                .padding(.horizontal, 28)
                .padding(.top, 8)
                .padding(.bottom, 24)
                .frame(maxWidth: .infinity)
            }
        }
        .background(DesignSystem.Colors.paper)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("notes.page")
        .onAppear {
            reportDepartureProtection()
            load()
        }
        .onChange(of: departureProtection) { _, protection in
            onDepartureProtectionChange(protection)
        }
        .onChange(of: focusRequestGeneration) { _, _ in
            DispatchQueue.main.async {
                isDraftNoteFocused = true
            }
        }
        .onChange(of: editingRequest?.id) { _, _ in
            reportDepartureProtection()
        }
        .onChange(of: isUpdatingItem) { _, _ in
            reportDepartureProtection()
        }
        .sheet(item: $editingRequest) { request in
            NotesLibraryEditSheet(
                request: request,
                onBusyChange: { isUpdatingItem = $0 },
                onCancel: { editingRequest = nil },
                onSaved: {
                    editingRequest = nil
                    actionStatus = StatusMessage(
                        text: L("notes.library.edit.saved"),
                        isError: false
                    )
                    load()
                }
            )
        }
        .confirmationDialog(
            L("notes.library.delete.title"),
            isPresented: deletionConfirmationBinding,
            titleVisibility: .visible
        ) {
            Button(L("notes.library.delete.confirm"), role: .destructive) {
                confirmDeletion()
            }
            Button(L("actions.cancel"), role: .cancel) {
                deletionRequest = nil
            }
        } message: {
            Text(deletionConfirmationMessage)
        }
    }

    private var header: some View {
        AdaptiveRow(leadingWidth: 260, spacing: 20) {
            PageHeading(title: "notes.library.title", detail: "notes.library.subtitle")
            HStack(spacing: 9) {
                PageSearchField(title: "notes.library.search", query: $searchText,
                                fieldID: "notes.search", clearID: "notes.clearSearch")
                    .frame(minWidth: 134, idealWidth: 190, maxWidth: 228)
                if loadLifecycle.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(L("notes.library.loading"))
                }
                Button {
                    load()
                } label: {
                    Image(systemName: "arrow.clockwise").frame(width: 24, height: 24)
                }
                .buttonStyle(SubtleButtonStyle())
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .disabled(loadLifecycle.isLoading)
                .help(L("actions.refresh"))
                .accessibilityLabel(L("actions.refresh"))
                .accessibilityIdentifier("notes.refresh")
                Button {
                    AppWindowRouter.shared.openQuickMarker(mode: .interval)
                } label: {
                    Label("notes.library.interval", systemImage: "timer")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("notes.interval.open")
            }
        }
    }

    private var captureCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("notes.library.capture.placeholder", text: $draftNote, axis: .vertical)
                .font(.system(size: 17))
                .lineSpacing(3).lineLimit(2...5)
                .foregroundStyle(DesignSystem.Colors.primaryText)
                .textFieldStyle(.plain)
                .focused($isDraftNoteFocused)
                .onSubmit { saveNote() }
                .accessibilityLabel(L("notes.library.capture.title"))
                .accessibilityIdentifier("notes.capture.text")
            HStack(spacing: 10) {
                Label("notes.library.capture.detail", systemImage: "clock")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 2)
                Button {
                    saveNote()
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("notes.library.capture.save", systemImage: "square.and.pencil")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(DesignSystem.StatusTone.info.buttonFill)
                .disabled(isSaving || draftNote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityLabel(L("notes.library.capture.save"))
                .accessibilityIdentifier("notes.capture.save")
                .fixedSize()
            }
        }
        .modifier(WritingPaper(focused: isDraftNoteFocused, inset: 17))
    }

    private var isSaving: Bool {
        saveState.isSaving
    }

    private var departureProtection: DashboardDepartureProtection {
        NotesLibraryDraftProtection.resolve(
            draftText: draftNote,
            isSaving: saveState.isSaving,
            hasPresentedEditor: editingRequest != nil,
            isEditing: isUpdatingItem
        )
    }

    private func reportDepartureProtection() {
        onDepartureProtectionChange(departureProtection)
    }

    private var allItems: [NotesLibraryItem] {
        let pointItems = markers.map { NotesLibraryItem.point($0) }
        let spanItems = spans.map { NotesLibraryItem.span($0) }
        let manualItems = manualBlocks.map { NotesLibraryItem.manualBlock($0) }
        return (pointItems + spanItems + manualItems).sorted { $0.timestamp > $1.timestamp }
    }

    private var filteredItems: [NotesLibraryItem] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return allItems }
        return allItems.filter { $0.text.localizedCaseInsensitiveContains(query) }
    }

    private var loadStatus: StatusMessage? {
        guard loadLifecycle.hasSuccessfulLoad,
              let errorDescription = loadLifecycle.errorDescription else { return nil }
        return StatusMessage(
            text: String(format: L("notes.library.load.partial"), errorDescription),
            isError: true
        )
    }

    private var deletionConfirmationBinding: Binding<Bool> {
        Binding(
            get: { deletionRequest != nil },
            set: { isPresented in
                if !isPresented { deletionRequest = nil }
            }
        )
    }

    private var deletionConfirmationMessage: String {
        guard let deletionRequest else { return L("notes.library.delete.message_fallback") }
        if deletionRequest.savedReviewCount == 1 {
            return String(format: L("notes.library.delete.message_reviewed_once"), deletionRequest.text)
        }
        if deletionRequest.savedReviewCount > 1 {
            return String(
                format: L("notes.library.delete.message_reviewed"),
                deletionRequest.text,
                deletionRequest.savedReviewCount
            )
        }
        return String(format: L("notes.library.delete.message"), deletionRequest.text)
    }

    private func noteRow(_ item: NotesLibraryItem, clock: TimeRecordClock) -> some View {
        let savedReviewCount = reviewReferenceCounts[item.id] ?? 0
        return JournalRow {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: clock.time(item.timestamp))
                        .font(.system(size: 14, weight: .medium).monospacedDigit())
                        .foregroundStyle(DesignSystem.Colors.primaryText)
                        .accessibilityLabel(Text(verbatim: clock.time(item.timestamp, includingDay: true)))
                    Label(LocalizedStringKey(item.kindKey), systemImage: item.systemImage)
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(width: 94, alignment: .leading)
                VStack(alignment: .leading, spacing: 7) {
                    Text(verbatim: item.text)
                        .font(.system(size: 15))
                        .lineSpacing(4)
                        .foregroundStyle(DesignSystem.Colors.primaryText)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                    if item.durationSeconds != nil || savedReviewCount > 0 {
                        MetadataLine {
                            if let duration = item.durationSeconds {
                                Text(TimeText.duration(duration, compact: true)).monospacedDigit()
                            }
                            if savedReviewCount > 0 {
                                let status = String(format: L("notes.library.reviewed_badge"), savedReviewCount)
                                Label(status, systemImage: "lock.fill")
                                    .accessibilityElement(children: .ignore)
                                    .accessibilityLabel(Text(verbatim: status))
                                    .accessibilityIdentifier("notes.item.\(item.id).reviewStatus")
                            }
                        }
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let editRequest = item.editRequest(savedReviewCount: savedReviewCount) {
                    Button {
                        actionStatus = nil
                        editingRequest = editRequest
                    } label: {
                        Image(systemName: "pencil").frame(width: 22, height: 22)
                    }
                    .buttonStyle(SubtleButtonStyle())
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .disabled(deletingItemID != nil || isUpdatingItem)
                    .help(L("notes.library.edit.action"))
                    .accessibilityLabel(L("notes.library.edit.action"))
                    .accessibilityIdentifier("notes.item.\(item.id).edit")
                }
                if item.canDelete {
                    Button(role: .destructive) {
                        requestDeletion(of: item, savedReviewCount: savedReviewCount)
                    } label: {
                        if deletingItemID == item.id {
                            HStack(spacing: 5) {
                                ProgressView()
                                    .controlSize(.small)
                                Text("notes.library.delete.deleting")
                                    .font(DesignSystem.Typography.caption)
                            }
                            .accessibilityLabel(L("notes.library.delete.deleting"))
                        } else {
                            Image(systemName: "trash").frame(width: 22, height: 22)
                        }
                    }
                    .buttonStyle(SubtleButtonStyle(tint: DesignSystem.Colors.danger))
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .disabled(deletingItemID != nil || isUpdatingItem)
                    .accessibilityLabel(L("actions.delete"))
                    .help(L("actions.delete"))
                    .accessibilityIdentifier("notes.item.\(item.id).delete")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("notes.item.\(item.id)")
    }

    private func saveNote() {
        let text = draftNote.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        guard let ticket = saveState.begin(text: text) else { return }
        reportDepartureProtection()
        DatabaseService.shared.insertMarker(
            timestamp: Int64(Date().timeIntervalSince1970),
            text: text
        ) { result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    guard let clearsDraft = saveState.finish(
                        ticket: ticket,
                        currentDraft: draftNote
                    ) else { return }
                    if clearsDraft {
                        draftNote = ""
                    }
                    reportDepartureProtection()
                    actionStatus = StatusMessage(text: L("notes.library.capture.saved"), isError: false)
                    load()
                case .failure(let error):
                    guard saveState.fail(ticket: ticket) else { return }
                    reportDepartureProtection()
                    let message = UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Point note save failed",
                        category: "ui"
                    )
                    actionStatus = StatusMessage(
                        text: String(format: L("notes.library.capture.failed"), message),
                        isError: true
                    )
                }
            }
        }
    }

    private func requestDeletion(of item: NotesLibraryItem, savedReviewCount: Int) {
        guard deletingItemID == nil else { return }
        guard let request = item.deletionRequest(savedReviewCount: savedReviewCount) else {
            actionStatus = StatusMessage(text: L("notes.library.manual.edit_in_review"), isError: false)
            return
        }
        deletionRequest = request
    }

    private func confirmDeletion() {
        guard deletingItemID == nil, let request = deletionRequest else { return }
        deletionRequest = nil
        deletingItemID = request.id
        actionStatus = nil

        let completion: (Result<Void, Error>) -> Void = { result in
            DispatchQueue.main.async {
                guard deletingItemID == request.id else { return }
                deletingItemID = nil
                switch result {
                case .success:
                    removeDeletedItem(request)
                    actionStatus = StatusMessage(
                        text: L("notes.library.delete.deleted"),
                        isError: false
                    )
                    load()
                case .failure(let error):
                    let message = UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Note deletion failed",
                        category: "ui"
                    )
                    actionStatus = StatusMessage(
                        text: String(format: L("notes.library.delete.failed"), message),
                        isError: true
                    )
                }
            }
        }

        switch request.target {
        case .point(let id):
            DatabaseService.shared.deleteMarker(id: id, completion: completion)
        case .span(let id):
            DatabaseService.shared.deleteMarkerSpan(id: id, completion: completion)
        }
    }

    private func removeDeletedItem(_ request: NotesLibraryDeletionRequest) {
        switch request.target {
        case .point(let id):
            markers.removeAll { $0.id == id }
        case .span(let id):
            spans.removeAll { $0.id == id }
        }
    }

    private func load() {
        let token = loadLifecycle.begin()
        let end = Int64(Date().timeIntervalSince1970) + 1
        let start: Int64 = 0
        let group = DispatchGroup()
        let accumulator = NotesLibraryLoadAccumulator()

        group.enter()
        DatabaseService.shared.fetchMarkersOverlappingRange(start: start, end: end) { result in
            accumulator.storeMarkers(result)
            group.leave()
        }
        group.enter()
        DatabaseService.shared.fetchMarkerSpansOverlappingRange(start: start, end: end) { result in
            accumulator.storeSpans(result)
            group.leave()
        }
        group.enter()
        DatabaseService.shared.fetchWorkBlockHistory(rangeStart: start, rangeEnd: end) { result in
            accumulator.storeManualBlocks(result.map { rows in
                rows.filter { $0.source == .manual }
            })
            group.leave()
        }
        group.enter()
        DatabaseService.shared.fetchCurrentReviewNoteReferenceCounts { result in
            accumulator.storeReviewReferenceCounts(result)
            group.leave()
        }
        group.notify(queue: .main) {
            let snapshot = accumulator.snapshot()
            let incomplete = L("notes.library.load.incomplete")
            let markerResult = notesLibraryPartialLoadResult(
                snapshot.markers,
                missingDescription: incomplete,
                context: "Point-note library refresh failed"
            )
            let spanResult = notesLibraryPartialLoadResult(
                snapshot.spans,
                missingDescription: incomplete,
                context: "Interval-note library refresh failed"
            )
            let blockResult = notesLibraryPartialLoadResult(
                snapshot.manualBlocks,
                missingDescription: incomplete,
                context: "Manual-work note library refresh failed"
            )
            let referenceResult = notesLibraryPartialLoadResult(
                snapshot.reviewReferenceCounts,
                missingDescription: incomplete,
                context: "Saved-review note reference refresh failed"
            )
            let failures = [
                notesLibraryFailure(
                    sectionName: L("notes.library.load.section.points"),
                    result: markerResult
                ),
                notesLibraryFailure(
                    sectionName: L("notes.library.load.section.intervals"),
                    result: spanResult
                ),
                notesLibraryFailure(
                    sectionName: L("notes.library.load.section.manual_blocks"),
                    result: blockResult
                ),
                notesLibraryFailure(
                    sectionName: L("notes.library.load.section.review_references"),
                    result: referenceResult
                )
            ].compactMap { $0 }
            let didLoadAnySection = markerResult.didSucceed
                || spanResult.didSucceed
                || blockResult.didSucceed

            guard loadLifecycle.complete(
                token: token,
                errorDescription: failures.isEmpty ? nil : failures.joined(separator: "; "),
                didLoadSuccessfully: didLoadAnySection
            ) else { return }

            markers = markerResult.resolving(preserving: markers)
            spans = spanResult.resolving(preserving: spans)
            manualBlocks = blockResult.resolving(preserving: manualBlocks)
            if case .success(let counts) = referenceResult {
                reviewReferenceCounts = Dictionary(
                    uniqueKeysWithValues: counts.map { ($0.id, $0.savedReviewCount) }
                )
            }
        }
    }
}

private struct NotesLibraryDeletionRequest: Identifiable {
    enum Target {
        case point(Int64)
        case span(Int64)
    }

    let id: String
    let target: Target
    let text: String
    let savedReviewCount: Int
}

private struct NotesLibraryEditRequest: Identifiable {
    enum Target {
        case point(MarkerRow)
        case span(MarkerSpanRow)
    }

    let id: String
    let target: Target
    let savedReviewCount: Int

    var originalText: String {
        switch target {
        case .point(let row): return row.text
        case .span(let row): return row.text
        }
    }

    var originalStartTime: Int64 {
        switch target {
        case .point(let row): return row.timestamp
        case .span(let row): return row.startTime
        }
    }

    var originalEndTime: Int64? {
        switch target {
        case .point: return nil
        case .span(let row): return row.endTime
        }
    }

    var isInterval: Bool {
        if case .span = target { return true }
        return false
    }
}

private struct NotesLibraryEditSheet: View {
    let request: NotesLibraryEditRequest
    let onBusyChange: (Bool) -> Void
    let onCancel: () -> Void
    let onSaved: () -> Void

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isTextFocused: Bool
    @State private var text: String
    @State private var startDate: Date
    @State private var endDate: Date
    @State private var isOngoing: Bool
    @State private var isSaving = false
    @State private var status: StatusMessage?

    init(
        request: NotesLibraryEditRequest,
        onBusyChange: @escaping (Bool) -> Void,
        onCancel: @escaping () -> Void,
        onSaved: @escaping () -> Void
    ) {
        self.request = request
        self.onBusyChange = onBusyChange
        self.onCancel = onCancel
        self.onSaved = onSaved
        _text = State(initialValue: request.originalText)
        _startDate = State(
            initialValue: Date(timeIntervalSince1970: TimeInterval(request.originalStartTime))
        )
        _endDate = State(
            initialValue: Date(
                timeIntervalSince1970: TimeInterval(
                    request.originalEndTime ?? max(
                        request.originalStartTime + 60,
                        Int64(Date().timeIntervalSince1970)
                    )
                )
            )
        )
        _isOngoing = State(initialValue: request.isInterval && request.originalEndTime == nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            VStack(alignment: .leading, spacing: 5) {
                Text("notes.library.edit.title")
                    .font(DesignSystem.Typography.title)
                Text("notes.library.edit.subtitle")
                    .font(.callout)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
            }

            StatusBannerView(
                status: status,
                accessibilityIdentifier: "notes.edit.status"
            )

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                Text("notes.library.edit.text")
                    .font(.headline)
                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .focused($isTextFocused)
                    .frame(minHeight: 100)
                    .modifier(WritingPaper(focused: isTextFocused, inset: 10))
                    .accessibilityLabel(L("notes.library.edit.text"))
                    .accessibilityIdentifier("notes.edit.text")

                DatePicker(
                    request.isInterval
                        ? "notes.library.edit.start"
                        : "notes.library.edit.timestamp",
                    selection: $startDate,
                    displayedComponents: [.date, .hourAndMinute]
                )
                .accessibilityIdentifier("notes.edit.start")

                if request.isInterval {
                    Toggle("notes.library.edit.ongoing", isOn: $isOngoing)
                        .accessibilityIdentifier("notes.edit.ongoing")
                    if !isOngoing {
                        DatePicker(
                            "notes.library.edit.end",
                            selection: $endDate,
                            in: startDate...,
                            displayedComponents: [.date, .hourAndMinute]
                        )
                        .accessibilityIdentifier("notes.edit.end")
                    }
                }
            }

            if request.savedReviewCount > 0 {
                Label(
                    String(
                        format: L("notes.library.edit.reviewed_hint"),
                        request.savedReviewCount
                    ),
                    systemImage: "lock.doc"
                )
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
            }

            HStack {
                Spacer()
                Button("actions.cancel") {
                    onCancel()
                    dismiss()
                }
                .disabled(isSaving)
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("notes.edit.cancel")
                Button {
                    save()
                } label: {
                    if isSaving {
                        ProgressView().controlSize(.small)
                    } else {
                        Text("actions.save")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!isValid || !isDirty || isSaving)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("notes.edit.save")
            }
        }
        .padding(DesignSystem.Spacing.xl)
        .frame(width: 540)
        .interactiveDismissDisabled(isSaving || isDirty)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("notes.edit.sheet")
    }

    private var trimmedText: String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var newStartTime: Int64? {
        epochSeconds(startDate)
    }

    private var newEndTime: Int64? {
        guard request.isInterval, !isOngoing else { return nil }
        return epochSeconds(endDate)
    }

    private var isValid: Bool {
        guard !trimmedText.isEmpty, let newStartTime else { return false }
        guard request.isInterval, !isOngoing else { return true }
        guard let newEndTime else { return false }
        return newEndTime > newStartTime
    }

    private var isDirty: Bool {
        guard let newStartTime else { return true }
        if trimmedText != request.originalText || newStartTime != request.originalStartTime {
            return true
        }
        guard request.isInterval else { return false }
        return newEndTime != request.originalEndTime
    }

    private func epochSeconds(_ date: Date) -> Int64? {
        let seconds = date.timeIntervalSince1970.rounded(.towardZero)
        guard seconds.isFinite,
              seconds >= 0,
              seconds < TimeInterval(DatabaseService.epochMillisThreshold) else {
            return nil
        }
        return Int64(seconds)
    }

    private func save() {
        guard !isSaving, isValid, isDirty, let newStartTime else { return }
        isSaving = true
        status = nil
        onBusyChange(true)

        let completion: (Result<Void, Error>) -> Void = { result in
            DispatchQueue.main.async {
                isSaving = false
                onBusyChange(false)
                switch result {
                case .success:
                    onSaved()
                    dismiss()
                case .failure(let error):
                    status = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "notes.library.edit.failed",
                            context: "Note update failed",
                            category: "ui"
                        ),
                        isError: true
                    )
                }
            }
        }

        switch request.target {
        case .point(let row):
            DatabaseService.shared.updatePointNote(
                id: row.id,
                expectedTimestamp: row.timestamp,
                expectedText: row.text,
                newTimestamp: newStartTime,
                newText: trimmedText,
                completion: completion
            )
        case .span(let row):
            DatabaseService.shared.updateIntervalNote(
                id: row.id,
                expectedStartTime: row.startTime,
                expectedEndTime: row.endTime,
                expectedText: row.text,
                newStartTime: newStartTime,
                newEndTime: newEndTime,
                newText: trimmedText,
                completion: completion
            )
        }
    }
}

private struct NotesLibraryLoadSnapshot {
    let markers: Result<[MarkerRow], Error>?
    let spans: Result<[MarkerSpanRow], Error>?
    let manualBlocks: Result<[WorkBlockHistoryItem], Error>?
    let reviewReferenceCounts: Result<[ReviewNoteReferenceCount], Error>?
}

private final class NotesLibraryLoadAccumulator {
    private let lock = NSLock()
    private var markers: Result<[MarkerRow], Error>?
    private var spans: Result<[MarkerSpanRow], Error>?
    private var manualBlocks: Result<[WorkBlockHistoryItem], Error>?
    private var reviewReferenceCounts: Result<[ReviewNoteReferenceCount], Error>?

    func storeMarkers(_ result: Result<[MarkerRow], Error>) {
        lock.lock()
        markers = result
        lock.unlock()
    }

    func storeSpans(_ result: Result<[MarkerSpanRow], Error>) {
        lock.lock()
        spans = result
        lock.unlock()
    }

    func storeManualBlocks(_ result: Result<[WorkBlockHistoryItem], Error>) {
        lock.lock()
        manualBlocks = result
        lock.unlock()
    }

    func storeReviewReferenceCounts(_ result: Result<[ReviewNoteReferenceCount], Error>) {
        lock.lock()
        reviewReferenceCounts = result
        lock.unlock()
    }

    func snapshot() -> NotesLibraryLoadSnapshot {
        lock.lock()
        defer { lock.unlock() }
        return NotesLibraryLoadSnapshot(
            markers: markers,
            spans: spans,
            manualBlocks: manualBlocks,
            reviewReferenceCounts: reviewReferenceCounts
        )
    }
}

private func notesLibraryPartialLoadResult<Value>(
    _ result: Result<Value, Error>?,
    missingDescription: String,
    context: String
) -> PartialLoadResult<Value> {
    guard let result else { return .failure(missingDescription) }
    switch result {
    case .success(let value):
        return .success(value)
    case .failure(let error):
        return .failure(
            UserFacingErrorMessage.loggedMessage(
                for: error,
                context: context,
                category: "ui"
            )
        )
    }
}

private func notesLibraryFailure<Value>(
    sectionName: String,
    result: PartialLoadResult<Value>
) -> String? {
    guard let errorDescription = result.errorDescription else { return nil }
    return "\(sectionName): \(errorDescription)"
}

private enum NotesLibraryItem: Identifiable {
    case point(MarkerRow)
    case span(MarkerSpanRow)
    case manualBlock(WorkBlockHistoryItem)

    var id: String {
        switch self {
        case .point(let row): return "point:\(row.id)"
        case .span(let row): return "span:\(row.id)"
        case .manualBlock(let row): return "manual:\(row.id)"
        }
    }

    var timestamp: Int64 {
        switch self {
        case .point(let row): return row.timestamp
        case .span(let row): return row.startTime
        case .manualBlock(let row): return row.startTime
        }
    }

    var text: String {
        switch self {
        case .point(let row): return row.text
        case .span(let row): return row.text
        case .manualBlock(let row): return row.title
        }
    }

    var durationSeconds: Int64? {
        switch self {
        case .point: return nil
        case .span(let row): return row.endTime.map { max(0, $0 - row.startTime) }
        case .manualBlock(let row): return row.durationSeconds
        }
    }

    var systemImage: String {
        switch self {
        case .point: return "note.text"
        case .span: return "timer"
        case .manualBlock: return "person.fill"
        }
    }

    var kindKey: String {
        switch self {
        case .point: return "notes.library.kind.note"
        case .span: return "notes.library.kind.interval"
        case .manualBlock: return "notes.library.kind.manual_block"
        }
    }

    var isManualBlock: Bool {
        if case .manualBlock = self { return true }
        return false
    }

    var canDelete: Bool {
        !isManualBlock
    }

    func editRequest(savedReviewCount: Int) -> NotesLibraryEditRequest? {
        switch self {
        case .point(let row):
            return NotesLibraryEditRequest(
                id: id,
                target: .point(row),
                savedReviewCount: savedReviewCount
            )
        case .span(let row):
            return NotesLibraryEditRequest(
                id: id,
                target: .span(row),
                savedReviewCount: savedReviewCount
            )
        case .manualBlock:
            return nil
        }
    }

    func deletionRequest(savedReviewCount: Int) -> NotesLibraryDeletionRequest? {
        switch self {
        case .point(let row):
            return NotesLibraryDeletionRequest(
                id: id,
                target: .point(row.id),
                text: row.text,
                savedReviewCount: savedReviewCount
            )
        case .span(let row):
            return NotesLibraryDeletionRequest(
                id: id,
                target: .span(row.id),
                text: row.text,
                savedReviewCount: savedReviewCount
            )
        case .manualBlock:
            return nil
        }
    }
}
