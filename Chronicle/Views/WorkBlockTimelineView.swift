//
//  WorkBlockTimelineView.swift
//  Chronicle
//

import Foundation
import SwiftUI

private struct TimelineHistorySnapshot {
    let rows: [WorkBlockHistoryItem]
    let notes: [ReviewSnapshotNoteRow]

    static let empty = TimelineHistorySnapshot(rows: [], notes: [])
}

struct WorkBlockTimelineView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var languageManager: AppLanguageManager
    @State private var rangeStart = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: Date())) ?? Date()
    @State private var rangeEnd = Date()
    @State private var searchText = ""
    @State private var loadState = LatestValueLoadState<TimelineHistorySnapshot>(
        initialValue: .empty,
        initiallyLoading: true
    )
    @State private var activeFocusRange: TimelineFocusRange?
    @State private var revisionRequest: ReviewRevisionRequest?
    @State private var revisionHistoryRequest: ReviewRevisionHistoryRequest?
    @State private var revisionStatus: StatusMessage?
    @State private var projectionLoadSequence: UInt64 = 0
    @State private var isPreparingProjectionForLoad = false
    @State private var projectionPreparationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(DesignSystem.Spacing.xl)
                .padding(.bottom, DesignSystem.Spacing.md)

            Divider()

            if activeFocusRange != nil {
                focusBanner
                    .padding(.horizontal, DesignSystem.Spacing.xl)
                    .padding(.top, DesignSystem.Spacing.md)
            }

            if let staleLoadStatus {
                StatusBannerView(
                    status: staleLoadStatus,
                    accessibilityIdentifier: "timeline.workBlocks.staleStatus"
                )
                .padding(.horizontal, DesignSystem.Spacing.xl)
                .padding(.top, DesignSystem.Spacing.md)
            }

            StatusBannerView(
                status: revisionStatus,
                accessibilityIdentifier: "timeline.workBlocks.revisionStatus"
            )
            .padding(.horizontal, DesignSystem.Spacing.xl)
            .padding(.top, revisionStatus == nil ? 0 : DesignSystem.Spacing.md)

            if isLoading, !hasSuccessfulRows {
                ProgressView("timeline.work_blocks.loading")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if let errorText, !hasSuccessfulRows {
                RecoverableContentUnavailableView(
                    title: "timeline.work_blocks.error",
                    message: errorText,
                    accessibilityIdentifier: "timeline.workBlocks.error",
                    retryAccessibilityIdentifier: "timeline.workBlocks.retry",
                    onRetry: load
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if filteredEntries.isEmpty {
                ContentUnavailableView(
                    "timeline.work_blocks.empty",
                    systemImage: "clock",
                    description: Text("timeline.work_blocks.empty_detail")
                )
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                            ForEach(dayGroups) { group in
                                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                                    Text(group.title)
                                        .font(.headline)
                                        .foregroundStyle(.secondary)
                                    ForEach(group.entries) { entry in
                                        switch entry {
                                        case .workBlock(let row):
                                            WorkBlockHistoryRow(
                                                item: row,
                                                isFocused: isFocused(row),
                                                focusSource: isFocused(row) ? activeFocusRange?.source : nil,
                                                onRevise: { snapshotID in
                                                    revisionStatus = nil
                                                    revisionRequest = ReviewRevisionRequest(snapshotID: snapshotID)
                                                },
                                                onShowHistory: { snapshotID in
                                                    revisionHistoryRequest = ReviewRevisionHistoryRequest(snapshotID: snapshotID)
                                                }
                                            )
                                            .id(entry.id)
                                        case .note(let note):
                                            ReviewNoteHistoryRow(
                                                note: note,
                                                isFocused: isFocused(note),
                                                showsReviewActions: !rows.contains {
                                                    $0.reviewSnapshotId == note.snapshotId
                                                },
                                                onRevise: {
                                                    revisionStatus = nil
                                                    revisionRequest = ReviewRevisionRequest(
                                                        snapshotID: note.snapshotId
                                                    )
                                                },
                                                onShowHistory: {
                                                    revisionHistoryRequest = ReviewRevisionHistoryRequest(
                                                        snapshotID: note.snapshotId
                                                    )
                                                }
                                            )
                                            .id(entry.id)
                                        }
                                    }
                                }
                            }
                        }
                        .padding(DesignSystem.Spacing.xl)
                        .frame(maxWidth: 980, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                    .onChange(of: focusedRowID) { _, rowID in
                        guard let rowID else { return }
                        DispatchQueue.main.async {
                            withAnimation { proxy.scrollTo(rowID, anchor: .center) }
                        }
                    }
                    .onAppear {
                        guard let rowID = focusedRowID else { return }
                        DispatchQueue.main.async {
                            proxy.scrollTo(rowID, anchor: .center)
                        }
                    }
                }
            }
        }
        .background(DesignSystem.Colors.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline.workBlocks.page")
        .onAppear {
            _ = consumePendingTimelineFocus()
            load()
        }
        .onChange(of: appState.timelineFocusRange) { _, focus in
            guard focus != nil else { return }
            guard consumePendingTimelineFocus() else { return }
            load()
        }
        .onReceive(NotificationCenter.default.publisher(for: WorkBlockProjectionService.didRefreshNotification)) { _ in
            guard !isPreparingProjectionForLoad else { return }
            projectionPreparationError = nil
            loadPersistedRows()
        }
        .onChange(of: rangeStart) { _, _ in
            reconcileFocusWithSelectedDates()
            loadPersistedRows()
        }
        .onChange(of: rangeEnd) { _, _ in
            reconcileFocusWithSelectedDates()
            loadPersistedRows()
        }
        .onChange(of: searchText) { _, query in
            if !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                activeFocusRange = nil
            }
        }
        .sheet(item: $revisionRequest) { request in
            ReviewRevisionSheet(snapshotID: request.snapshotID) { detail in
                revisionStatus = StatusMessage(
                    text: String(
                        format: L("review_revision.saved"),
                        detail.snapshot.id
                    ),
                    isError: false
                )
                load()
            }
            .environmentObject(languageManager)
            .environment(\.locale, languageManager.currentLocale)
        }
        .sheet(item: $revisionHistoryRequest) { request in
            ReviewRevisionHistorySheet(snapshotID: request.snapshotID)
                .environmentObject(languageManager)
                .environment(\.locale, languageManager.currentLocale)
        }
    }

    private var rows: [WorkBlockHistoryItem] { loadState.value.rows }
    private var notes: [ReviewSnapshotNoteRow] { loadState.value.notes }
    private var isLoading: Bool { loadState.isLoading }
    private var errorText: String? {
        projectionPreparationError ?? loadState.errorDescription
    }
    private var hasSuccessfulRows: Bool { loadState.hasSuccessfulValue }

    private var staleLoadStatus: StatusMessage? {
        guard hasSuccessfulRows, let errorText else { return nil }
        return StatusMessage(
            text: String(format: L("timeline.work_blocks.stale"), errorText),
            isError: true
        )
    }

    private var focusBanner: some View {
        let source = activeFocusRange?.source ?? .insights
        return RowSurface(tone: .info, isSelected: true) {
            HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
                IconWell(
                    systemImage: "scope",
                    tone: .info,
                    accessibilityLabel: L(source.titleLocalizationKey)
                )
                VStack(alignment: .leading, spacing: 3) {
                    Text(L(source.titleLocalizationKey))
                        .font(.subheadline.weight(.semibold))
                        .accessibilityIdentifier("timeline.workBlocks.focus.title")
                    if let activeFocusRange {
                        Text(String(
                            format: L(source.detailLocalizationKey),
                            activeFocusRange.title,
                            focusRangeText(activeFocusRange)
                        ))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: DesignSystem.Spacing.md)
                Button {
                    activeFocusRange = nil
                } label: {
                    Label("timeline.work_blocks.focus.clear", systemImage: "xmark")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .help(L(source.clearHelpLocalizationKey))
                .accessibilityIdentifier("timeline.workBlocks.focus.clear")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("timeline.workBlocks.focus.banner")
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 5) {
                    Text("timeline.work_blocks.title")
                        .font(.largeTitle.bold())
                        .accessibilityAddTraits(.isHeader)
                    Text("timeline.work_blocks.subtitle")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .accessibilityLabel(L("timeline.work_blocks.loading"))
                }
                Button {
                    load()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .disabled(isLoading)
                .help(L("actions.refresh"))
                .accessibilityLabel(L("actions.refresh"))
                .accessibilityIdentifier("timeline.workBlocks.refresh")
            }

            HStack(spacing: DesignSystem.Spacing.md) {
                TextField("timeline.work_blocks.search", text: $searchText)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 360)
                    .accessibilityIdentifier("timeline.workBlocks.search")

                if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .help(L("actions.clear_search"))
                    .accessibilityLabel(L("actions.clear_search"))
                    .accessibilityIdentifier("timeline.workBlocks.clearSearch")
                }

                DatePicker(
                    "timeline.work_blocks.from",
                    selection: $rangeStart,
                    in: ...rangeEnd,
                    displayedComponents: .date
                )
                    .labelsHidden()
                Text("timeline.work_blocks.to")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                DatePicker(
                    "timeline.work_blocks.until",
                    selection: $rangeEnd,
                    in: rangeStart...Date(),
                    displayedComponents: .date
                )
                    .labelsHidden()

                Button {
                    resetFilters()
                } label: {
                    Label("actions.reset_filters", systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.bordered)
                .disabled(!hasCustomFilters)
                .help(L("timeline.work_blocks.reset_filters_help"))
                .accessibilityIdentifier("timeline.workBlocks.resetFilters")
            }
        }
    }

    private var hasCustomFilters: Bool {
        let calendar = Calendar.current
        let today = Date()
        let defaultStart = calendar.date(
            byAdding: .day,
            value: -6,
            to: calendar.startOfDay(for: today)
        ) ?? today
        return !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !calendar.isDate(rangeStart, inSameDayAs: defaultStart)
            || !calendar.isDate(rangeEnd, inSameDayAs: today)
    }

    private func resetFilters() {
        let calendar = Calendar.current
        let today = Date()
        searchText = ""
        activeFocusRange = nil
        rangeStart = calendar.date(
            byAdding: .day,
            value: -6,
            to: calendar.startOfDay(for: today)
        ) ?? today
        rangeEnd = today
    }

    private var filteredEntries: [TimelineHistoryEntry] {
        let query = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        let blockEntries = rows.compactMap { row -> TimelineHistoryEntry? in
            guard query.isEmpty
                    || row.title.localizedCaseInsensitiveContains(query)
                    || (row.tagName?.localizedCaseInsensitiveContains(query) ?? false)
            else { return nil }
            return .workBlock(row)
        }
        let noteEntries = notes.compactMap { note -> TimelineHistoryEntry? in
            guard query.isEmpty || note.text.localizedCaseInsensitiveContains(query) else {
                return nil
            }
            return .note(note)
        }
        return (blockEntries + noteEntries).sorted {
            if $0.startTime != $1.startTime { return $0.startTime < $1.startTime }
            return $0.id < $1.id
        }
    }

    private var focusedRowID: String? {
        guard let activeFocusRange else { return nil }
        return rows
            .filter { isFocused($0) }
            .min {
                abs($0.startTime - activeFocusRange.startTime)
                    < abs($1.startTime - activeFocusRange.startTime)
            }?
            .id
    }

    private func isFocused(_ row: WorkBlockHistoryItem) -> Bool {
        guard let activeFocusRange else { return false }
        return row.endTime > activeFocusRange.startTime
            && row.startTime < activeFocusRange.endTime
    }

    private func isFocused(_ note: ReviewSnapshotNoteRow) -> Bool {
        guard let activeFocusRange else { return false }
        let noteEnd = note.endTime ?? (note.startTime + 1)
        return noteEnd > activeFocusRange.startTime
            && note.startTime < activeFocusRange.endTime
    }

    private var dayGroups: [WorkBlockHistoryDayGroup] {
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: filteredEntries) {
            calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval($0.startTime)))
        }
        return grouped.keys.sorted(by: >).map { day in
            WorkBlockHistoryDayGroup(
                day: day,
                entries: grouped[day, default: []].sorted {
                    if $0.startTime != $1.startTime { return $0.startTime < $1.startTime }
                    return $0.id < $1.id
                }
            )
        }
    }

    private func load() {
        let token = loadState.begin()
        projectionLoadSequence &+= 1
        let sequence = projectionLoadSequence
        isPreparingProjectionForLoad = true
        projectionPreparationError = nil

        WorkBlockProjectionBarrierService.shared.prepareProjection(
            through: Date(),
            boundary: .checkpointForRead
        ) { result in
            DispatchQueue.main.async {
                guard sequence == projectionLoadSequence,
                      loadState.isCurrent(token: token) else { return }
                isPreparingProjectionForLoad = false
                switch result {
                case .success:
                    loadPersistedRows()
                case .failure(let error):
                    projectionPreparationError = describeLoadFailure(error)
                    loadState.complete(
                        token: token,
                        result: Result<TimelineHistorySnapshot, Error>.failure(error),
                        describeFailure: { _ in projectionPreparationError ?? L("timeline.work_blocks.error") }
                    )
                }
            }
        }
    }

    private func loadPersistedRows() {
        if isPreparingProjectionForLoad {
            projectionLoadSequence &+= 1
            isPreparingProjectionForLoad = false
        }
        projectionPreparationError = nil
        let token = loadState.begin()
        fetchPersistedRows(token: token)
    }

    private func fetchPersistedRows(token: UInt64) {
        let calendar = Calendar.current
        let start = Int64(calendar.startOfDay(for: rangeStart).timeIntervalSince1970)
        let endDay = calendar.startOfDay(for: rangeEnd)
        let endDate = calendar.date(byAdding: .day, value: 1, to: endDay) ?? rangeEnd
        let end = Int64(endDate.timeIntervalSince1970)
        let group = DispatchGroup()
        let accumulator = TimelineHistoryLoadAccumulator()

        group.enter()
        DatabaseService.shared.fetchWorkBlockHistory(
            rangeStart: start,
            rangeEnd: end
        ) { result in
            accumulator.storeRows(result)
            group.leave()
        }

        group.enter()
        DatabaseService.shared.fetchReviewNoteHistory(
            rangeStart: start,
            rangeEnd: end
        ) { result in
            accumulator.storeNotes(result)
            group.leave()
        }

        group.notify(queue: .main) {
            loadState.complete(
                token: token,
                result: accumulator.result(),
                describeFailure: describeLoadFailure
            )
        }
    }

    private func describeLoadFailure(_ error: Error) -> String {
        UserFacingErrorMessage.loggedMessage(
            for: error,
            context: "Work-block timeline refresh failed",
            category: "ui"
        )
    }

    private func reconcileFocusWithSelectedDates() {
        guard let focus = activeFocusRange else { return }
        let calendar = Calendar.current
        let selectedStart = Int64(calendar.startOfDay(for: rangeStart).timeIntervalSince1970)
        let selectedEndDay = calendar.startOfDay(for: rangeEnd)
        let selectedEnd = Int64(
            (calendar.date(byAdding: .day, value: 1, to: selectedEndDay) ?? rangeEnd)
                .timeIntervalSince1970
        )
        if focus.endTime <= selectedStart || focus.startTime >= selectedEnd {
            activeFocusRange = nil
        }
    }

    @discardableResult
    private func consumePendingTimelineFocus() -> Bool {
        guard let focus = appState.timelineFocusRange else { return false }
        let calendar = Calendar.current
        let startDate = Date(timeIntervalSince1970: TimeInterval(focus.startTime))
        let inclusiveEnd = max(focus.startTime, focus.endTime - 1)
        let endDate = Date(timeIntervalSince1970: TimeInterval(inclusiveEnd))

        searchText = ""
        activeFocusRange = focus
        rangeStart = calendar.startOfDay(for: startDate)
        rangeEnd = calendar.startOfDay(for: endDate)
        appState.clearTimelineFocusRange()
        return true
    }

    private func focusRangeText(_ focus: TimelineFocusRange) -> String {
        let formatter = AppLanguageManager.shared.makeDateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(
            from: Date(timeIntervalSince1970: TimeInterval(focus.startTime)),
            to: Date(timeIntervalSince1970: TimeInterval(focus.endTime))
        )
    }
}

private enum TimelineHistoryEntry: Identifiable {
    case workBlock(WorkBlockHistoryItem)
    case note(ReviewSnapshotNoteRow)

    var id: String {
        switch self {
        case .workBlock(let row): return row.id
        case .note(let note): return "review-note:\(note.snapshotId):\(note.ordinal):\(note.id)"
        }
    }

    var startTime: Int64 {
        switch self {
        case .workBlock(let row): return row.startTime
        case .note(let note): return note.startTime
        }
    }
}

private enum TimelineHistoryLoadError: Error {
    case incomplete
}

private final class TimelineHistoryLoadAccumulator: @unchecked Sendable {
    private let lock = NSLock()
    private var rows: Result<[WorkBlockHistoryItem], Error>?
    private var notes: Result<[ReviewSnapshotNoteRow], Error>?

    func storeRows(_ result: Result<[WorkBlockHistoryItem], Error>) {
        lock.lock()
        rows = result
        lock.unlock()
    }

    func storeNotes(_ result: Result<[ReviewSnapshotNoteRow], Error>) {
        lock.lock()
        notes = result
        lock.unlock()
    }

    func result() -> Result<TimelineHistorySnapshot, Error> {
        lock.lock()
        let rowResult = rows
        let noteResult = notes
        lock.unlock()
        guard let rowResult, let noteResult else {
            return .failure(TimelineHistoryLoadError.incomplete)
        }
        do {
            return .success(TimelineHistorySnapshot(
                rows: try rowResult.get(),
                notes: try noteResult.get()
            ))
        } catch {
            return .failure(error)
        }
    }
}

private struct WorkBlockHistoryDayGroup: Identifiable {
    let day: Date
    let entries: [TimelineHistoryEntry]

    var id: Date { day }
    var title: String {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .full
        return formatter.string(from: day)
    }
}

private struct ReviewNoteHistoryRow: View {
    let note: ReviewSnapshotNoteRow
    let isFocused: Bool
    let showsReviewActions: Bool
    let onRevise: () -> Void
    let onShowHistory: () -> Void

    var body: some View {
        SectionCard {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(
                    systemImage: note.kind == .point ? "note.text" : "timer",
                    tone: .info,
                    accessibilityLabel: L(kindKey)
                )
                VStack(alignment: .leading, spacing: 5) {
                    Text(note.text)
                        .font(.body)
                        .textSelection(.enabled)
                    HStack(spacing: 8) {
                        Label(LocalizedStringKey(kindKey), systemImage: "checkmark.seal.fill")
                        Text(Self.timeRange(note))
                        Text(String(
                            format: L("timeline.review_notes.saved_in"),
                            note.snapshotId
                        ))
                        if continuesBefore {
                            Text("timeline.review_notes.continues_before")
                        }
                        if continuesAfter {
                            Text("timeline.review_notes.continues_after")
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer(minLength: DesignSystem.Spacing.sm)
                if showsReviewActions {
                    HStack(spacing: 6) {
                        Button(action: onShowHistory) {
                            Label(
                                "timeline.work_blocks.history",
                                systemImage: "clock.arrow.circlepath"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier(
                            "timeline.review.\(note.snapshotId).history"
                        )

                        Button(action: onRevise) {
                            Label(
                                "timeline.work_blocks.revise",
                                systemImage: "pencil.and.list.clipboard"
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .accessibilityIdentifier(
                            "timeline.review.\(note.snapshotId).revise"
                        )
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(DesignSystem.Colors.accentSkyBlue, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityIdentifier("timeline.reviewNote.\(note.snapshotId):\(note.ordinal)")
    }

    private var kindKey: String {
        note.kind == .point
            ? "timeline.review_notes.point"
            : "timeline.review_notes.interval"
    }

    private var continuesBefore: Bool {
        note.kind == .interval && note.sourceStartTime < note.startTime
    }

    private var continuesAfter: Bool {
        guard note.kind == .interval, let visibleEnd = note.endTime else { return false }
        return note.sourceEndTime == nil || (note.sourceEndTime ?? visibleEnd) > visibleEnd
    }

    private static func timeRange(_ note: ReviewSnapshotNoteRow) -> String {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("j:mm")
        let start = formatter.string(
            from: Date(timeIntervalSince1970: TimeInterval(note.startTime))
        )
        guard let endTime = note.endTime else { return start }
        let end = formatter.string(
            from: Date(timeIntervalSince1970: TimeInterval(endTime))
        )
        return "\(start)–\(end)"
    }
}

private struct WorkBlockHistoryRow: View {
    let item: WorkBlockHistoryItem
    let isFocused: Bool
    let focusSource: TimelineFocusSource?
    let onRevise: (Int64) -> Void
    let onShowHistory: (Int64) -> Void
    @State private var isExpanded = false
    @State private var evidence: [WorkBlockActivityEvidence] = []
    @State private var isLoadingEvidence = false

    var body: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                    HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(Self.timeRange(item))
                                .font(.caption.monospacedDigit())
                            Text(Self.durationText(item.durationSeconds))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(width: 112, alignment: .leading)

                        VStack(alignment: .leading, spacing: 5) {
                            Text(item.title)
                                .font(.headline)
                            HStack(spacing: 8) {
                                Label(
                                    item.source == .manual ? L("pending_review.source.manual") : L("pending_review.source.automatic"),
                                    systemImage: item.source == .manual ? "person.fill" : "sparkles"
                                )
                                if let tag = item.tagName {
                                    Label(tag, systemImage: "tag")
                                }
                            }
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        }

                        Spacer()

                        Label(
                            item.isReviewed ? L("timeline.work_blocks.reviewed") : L("timeline.work_blocks.pending"),
                            systemImage: item.isReviewed ? "checkmark.seal.fill" : "tray.full"
                        )
                        .font(.caption.weight(.medium))
                        .foregroundStyle(item.isReviewed ? Color.green : DesignSystem.Colors.accentSkyBlue)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilitySummary)
                    .accessibilityIdentifier("timeline.workBlock.\(item.id).summary")

                    if let snapshotID = item.reviewSnapshotId {
                        HStack(spacing: 6) {
                            Button {
                                onShowHistory(snapshotID)
                            } label: {
                                Label("timeline.work_blocks.history", systemImage: "clock.arrow.circlepath")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(L("timeline.work_blocks.history_help"))
                            .accessibilityIdentifier("timeline.review.\(snapshotID).history")

                            Button {
                                onRevise(snapshotID)
                            } label: {
                                Label("timeline.work_blocks.revise", systemImage: "pencil.and.list.clipboard")
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                            .help(L("timeline.work_blocks.revise_help"))
                            .accessibilityIdentifier("timeline.review.\(snapshotID).revise")
                        }
                    }
                }

                if item.isReviewed && item.reviewNotesCaptureVersion == nil {
                    Label(
                        "timeline.review_notes.legacy_unavailable",
                        systemImage: "note.text"
                    )
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }

                if item.evidenceDeleted {
                    Label("timeline.work_blocks.evidence_deleted", systemImage: "trash")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if item.evidenceCount > 0,
                          item.reviewSnapshotBlockId != nil || item.sourceWorkBlockId != nil {
                    DisclosureGroup(isExpanded: $isExpanded) {
                        VStack(alignment: .leading, spacing: 5) {
                            if isLoadingEvidence {
                                ProgressView().controlSize(.small)
                            } else if evidence.isEmpty {
                                Text("timeline.work_blocks.evidence_unavailable")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(evidence) { activity in
                                    HStack(spacing: 8) {
                                        Text(Self.timeText(activity.startTime))
                                            .font(.caption2.monospacedDigit())
                                            .frame(width: 44, alignment: .leading)
                                        Text(activity.appName)
                                            .font(.caption.weight(.medium))
                                        if let title = Self.displayableTitle(activity.windowTitle) {
                                            Text(title)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer()
                                    }
                                }
                            }
                        }
                        .padding(.top, 5)
                    } label: {
                        Text(String(format: L("pending_review.evidence.count"), item.evidenceCount))
                            .font(.caption)
                    }
                    .onChange(of: isExpanded) { _, expanded in
                        if expanded, evidence.isEmpty { loadEvidence() }
                    }
                    .accessibilityIdentifier("workBlock.evidence")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .overlay {
            if isFocused {
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(DesignSystem.Colors.accentSkyBlue, lineWidth: 2)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityIdentifier("timeline.workBlock.\(item.id)")
    }

    private func loadEvidence() {
        isLoadingEvidence = true
        if let snapshotBlockID = item.reviewSnapshotBlockId {
            DatabaseService.shared.fetchReviewSnapshotActivityEvidence(
                snapshotBlockId: snapshotBlockID
            ) { result in
                DispatchQueue.main.async {
                    isLoadingEvidence = false
                    if case .success(let rows) = result { evidence = rows }
                }
            }
            return
        }
        guard let workBlockID = item.sourceWorkBlockId else {
            isLoadingEvidence = false
            return
        }
        DatabaseService.shared.fetchActivityEvidence(workBlockId: workBlockID) { result in
            DispatchQueue.main.async {
                isLoadingEvidence = false
                if case .success(let rows) = result {
                    evidence = rows.enumerated().map { index, activity in
                        WorkBlockActivityEvidence(
                            id: "work-block:\(workBlockID):\(index):\(activity.id)",
                            activity: activity
                        )
                    }
                }
            }
        }
    }

    private static func timeRange(_ item: WorkBlockHistoryItem) -> String {
        "\(timeText(item.startTime))–\(timeText(item.endTime))"
    }

    private static func durationText(_ seconds: Int64) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 { return String(format: L("duration.hours_minutes"), hours, minutes) }
        return String(format: L("duration.minutes"), minutes)
    }

    // AX groups on macOS can drop custom values. Keep the focus context in
    // the spoken summary so a highlighted row is identifiable without color.
    private var accessibilitySummary: String {
        let source = item.source == .manual
            ? L("pending_review.source.manual")
            : L("pending_review.source.automatic")
        let category = item.tagName.map {
            String(format: L("timeline.work_blocks.accessibility.category"), $0)
        } ?? L("timeline.work_blocks.accessibility.no_category")
        let status = item.isReviewed
            ? L("timeline.work_blocks.reviewed")
            : L("timeline.work_blocks.pending")
        let summary = String(
            format: L("timeline.work_blocks.accessibility.summary"),
            item.title,
            Self.timeRange(item),
            Self.durationText(item.durationSeconds),
            source,
            category,
            status
        )
        guard let focusSource else { return summary }
        return summary + " · " + L(focusSource.rowValueLocalizationKey)
    }

    private static func timeText(_ timestamp: Int64) -> String {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("j:mm")
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }

    private static func displayableTitle(_ title: String?) -> String? {
        guard let title, !title.hasPrefix("sha256:"), !title.hasPrefix("length:") else { return nil }
        return title
    }
}

private extension TimelineFocusSource {
    var titleLocalizationKey: String {
        switch self {
        case .insights: "timeline.work_blocks.focus.title"
        case .savedReview: "timeline.work_blocks.focus.saved_review.title"
        }
    }

    var detailLocalizationKey: String {
        switch self {
        case .insights: "timeline.work_blocks.focus.detail"
        case .savedReview: "timeline.work_blocks.focus.saved_review.detail"
        }
    }

    var clearHelpLocalizationKey: String {
        switch self {
        case .insights: "timeline.work_blocks.focus.clear_help"
        case .savedReview: "timeline.work_blocks.focus.saved_review.clear_help"
        }
    }

    var rowValueLocalizationKey: String {
        switch self {
        case .insights: "timeline.work_blocks.focus.row_value"
        case .savedReview: "timeline.work_blocks.focus.saved_review.row_value"
        }
    }
}

private struct ReviewRevisionRequest: Identifiable {
    let snapshotID: Int64
    var id: Int64 { snapshotID }
}

private struct ReviewRevisionHistoryRequest: Identifiable {
    let snapshotID: Int64
    var id: Int64 { snapshotID }
}
