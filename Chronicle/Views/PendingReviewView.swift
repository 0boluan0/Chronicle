//
//  PendingReviewView.swift
//  Chronicle
//

import SwiftUI

nonisolated enum PendingReviewCompletionGate {
    static func canComplete(
        hasPendingWork: Bool,
        isLoading: Bool,
        isCompleting: Bool,
        isApplyingStructuralEdit: Bool,
        dirtyBlockCount: Int,
        savingBlockCount: Int
    ) -> Bool {
        hasPendingWork
            && !isLoading
            && !isCompleting
            && !isApplyingStructuralEdit
            && dirtyBlockCount == 0
            && savingBlockCount == 0
    }
}

nonisolated enum ManualWorkBlockSubmissionGate {
    static func canSubmit(
        title: String,
        start: Date,
        end: Date,
        now: Date,
        isSaving: Bool,
        earliestAllowed: Date? = nil,
        occupiedRanges: [Range<Int64>] = []
    ) -> Bool {
        let startTimestamp = Int64(start.timeIntervalSince1970)
        let endTimestamp = Int64(end.timeIntervalSince1970)
        let overlapsExistingBlock = occupiedRanges.contains { range in
            startTimestamp < range.upperBound && endTimestamp > range.lowerBound
        }

        return !isSaving
            && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            && end > start
            && end <= now
            && earliestAllowed.map { start >= $0 } != false
            && !overlapsExistingBlock
    }
}

nonisolated struct ManualWorkBlockSuggestion: Equatable {
    let start: Int64
    let end: Int64

    static func latestAvailable(
        now: Int64,
        searchStart: Int64?,
        occupiedRanges: [Range<Int64>],
        preferredDuration: Int64 = 3_600
    ) -> Self? {
        let lowerBound = min(searchStart ?? (now - preferredDuration), now)
        guard now > lowerBound else { return nil }

        let occupied = occupiedRanges
            .compactMap { range -> Range<Int64>? in
                let start = max(range.lowerBound, lowerBound)
                let end = min(range.upperBound, now)
                return end > start ? start..<end : nil
            }
            .sorted {
                if $0.lowerBound == $1.lowerBound { return $0.upperBound < $1.upperBound }
                return $0.lowerBound < $1.lowerBound
            }

        var cursor = lowerBound
        var latestPreferredGap: Range<Int64>?
        var widestGap: Range<Int64>?

        func consider(_ gap: Range<Int64>) {
            let duration = gap.upperBound - gap.lowerBound
            if duration >= preferredDuration {
                latestPreferredGap = gap
            }
            if let currentWidest = widestGap {
                let currentDuration = currentWidest.upperBound - currentWidest.lowerBound
                if duration >= currentDuration {
                    widestGap = gap
                }
            } else {
                widestGap = gap
            }
        }

        for range in occupied {
            if range.lowerBound > cursor {
                consider(cursor..<range.lowerBound)
            }
            cursor = max(cursor, range.upperBound)
            if cursor >= now { break }
        }
        if cursor < now {
            consider(cursor..<now)
        }

        // Prefer the latest gap that can hold the normal one-hour suggestion.
        // If every gap is shorter, choose the widest one instead of a few
        // seconds of clock drift after a block that ended "now".
        guard let selectedGap = latestPreferredGap ?? widestGap else { return nil }
        return Self(
            start: max(selectedGap.lowerBound, selectedGap.upperBound - preferredDuration),
            end: selectedGap.upperBound
        )
    }

    static func reviewSearchStart(
        checkpoint: Int64?,
        rangeStart: Int64,
        hasBlocks: Bool,
        preferredDuration: Int64 = 3_600
    ) -> Int64? {
        if let checkpoint { return checkpoint }
        guard hasBlocks else { return nil }
        let (candidate, overflow) = rangeStart.subtractingReportingOverflow(preferredDuration)
        return overflow ? Int64.min : candidate
    }
}

nonisolated enum PendingReviewCompletedHandoffPresentation {
    static func showsAction(hasCompletedReviewFocus: Bool) -> Bool {
        hasCompletedReviewFocus
    }
}

nonisolated enum PendingReviewMergeGate {
    static func canMerge(
        selectedBlockCount: Int,
        blocks: [ReviewInboxBlock]
    ) -> Bool {
        guard selectedBlockCount >= 2,
              blocks.count == selectedBlockCount else {
            return false
        }

        return zip(blocks, blocks.dropFirst()).allSatisfy { current, next in
            current.endTime == next.startTime
        }
    }
}

nonisolated struct PendingReviewBoundaryOverrideIntent: Equatable {
    let startTime: Int64?
    let endTime: Int64?

    static func make(
        originalStart: Int64,
        originalEnd: Int64,
        effectiveStart: Int64,
        effectiveEnd: Int64
    ) -> Self {
        let changed = effectiveStart != originalStart || effectiveEnd != originalEnd
        return Self(
            startTime: changed ? effectiveStart : nil,
            endTime: changed ? effectiveEnd : nil
        )
    }

}

nonisolated struct PendingReviewBoundarySubmission: Equatable {
    let startTime: Int64
    let endTime: Int64

    static func make(
        block: ReviewInboxBlock,
        submittedStart: Int64,
        submittedEnd: Int64
    ) -> Self {
        Self(
            startTime: submittedStart == block.startTime
                ? block.unclippedStartTime
                : submittedStart,
            endTime: submittedEnd == block.endTime
                ? block.unclippedEndTime
                : submittedEnd
        )
    }

    static func observed(block: ReviewInboxBlock) -> Self {
        Self(
            startTime: block.unclippedOriginalStartTime,
            endTime: block.unclippedOriginalEndTime
        )
    }
}

nonisolated struct PendingReviewBoundaryWindow: Equatable {
    let minimum: Int64
    let maximum: Int64
    let suggestedStart: Int64
    let suggestedEnd: Int64
    let requiresRecovery: Bool
    let allowsObservedEndBeyondMaximum: Bool

    static func make(
        block: ReviewInboxBlock,
        blocks: [ReviewInboxBlock],
        rangeStart: Int64,
        rangeEnd: Int64,
        checkpoint: Int64? = nil
    ) -> Self {
        let ordered = blocks.sorted {
            if $0.startTime == $1.startTime { return $0.id < $1.id }
            return $0.startTime < $1.startTime
        }
        let index = ordered.firstIndex(where: { $0.id == block.id })
        let previousEnd = index.flatMap { index in
            index > 0 ? ordered[..<index].map(\.endTime).max() : nil
        }
        let nextStart = index.flatMap { $0 + 1 < ordered.count ? ordered[$0 + 1].startTime : nil }
        // With no completed-review checkpoint, the first effective block also
        // defines ReviewInbox.rangeStart. A start override can therefore hide
        // an earlier persisted original boundary. Use that observed boundary
        // as the real editing floor; a checkpoint remains a hard lower bound.
        let startFloor = checkpoint
            ?? (index == 0 ? min(rangeStart, block.unclippedOriginalStartTime) : rangeStart)
        let neighborMinimum = max(previousEnd ?? startFloor, startFloor)
        let neighborMaximum = min(nextStart ?? rangeEnd, rangeEnd)
        let hasUsableNeighborWindow = neighborMaximum > neighborMinimum

        let fallbackMinimum = checkpoint ?? min(startFloor, block.startTime)
        let fallbackMaximum = max(rangeEnd, block.endTime, fallbackMinimum + 1)
        let minimum = hasUsableNeighborWindow ? neighborMinimum : fallbackMinimum
        let maximum = hasUsableNeighborWindow ? neighborMaximum : fallbackMaximum
        let suggestedStart = min(max(block.startTime, minimum), maximum - 1)
        let suggestedEnd = max(min(block.endTime, maximum), suggestedStart + 1)
        let adjusted = suggestedStart != block.startTime || suggestedEnd != block.endTime

        return Self(
            minimum: minimum,
            maximum: maximum,
            suggestedStart: suggestedStart,
            suggestedEnd: suggestedEnd,
            requiresRecovery: !hasUsableNeighborWindow || adjusted,
            allowsObservedEndBeyondMaximum: nextStart == nil && maximum == rangeEnd
        )
    }
}

nonisolated enum PendingReviewObservedBoundaryAvailability {
    static func canUse(
        block: ReviewInboxBlock,
        window: PendingReviewBoundaryWindow
    ) -> Bool {
        guard block.hasBoundaryOverride, !window.requiresRecovery else { return false }
        let observed = PendingReviewBoundarySubmission.observed(block: block)
        let upperTailIsClipped = block.unclippedOriginalEndTime > block.originalEndTime
        let endIsAllowed = observed.endTime <= window.maximum
            || (upperTailIsClipped && window.allowsObservedEndBeyondMaximum)
        return observed.endTime > observed.startTime
            && observed.startTime >= window.minimum
            && endIsAllowed
    }
}

nonisolated enum PendingReviewOverlapRecovery {
    static func shouldLoadPersistedInbox(after error: Error) -> Bool {
        error as? ReviewDomainError == .pendingWorkBlocksOverlap
    }

    static func shouldReproject(
        wasRepairing: Bool,
        stillRepairing: Bool,
        afterSuccessfulRepairSave: Bool
    ) -> Bool {
        wasRepairing && !stillRepairing && afterSuccessfulRepairSave
    }

    static func affectedBlockIDs(in blocks: [ReviewInboxBlock]) -> Set<Int64> {
        let ordered = blocks.sorted {
            if $0.startTime == $1.startTime { return $0.id < $1.id }
            return $0.startTime < $1.startTime
        }
        var greatestEnd: Int64?
        var greatestEndBlockID: Int64?
        var affected = Set<Int64>()
        for block in ordered {
            if let currentGreatestEnd = greatestEnd,
               let greatestEndBlockID,
               block.startTime < currentGreatestEnd {
                affected.insert(greatestEndBlockID)
                affected.insert(block.id)
            }
            if greatestEnd == nil || block.endTime > (greatestEnd ?? Int64.min) {
                greatestEnd = block.endTime
                greatestEndBlockID = block.id
            }
        }
        return affected
    }
}

nonisolated enum PendingReviewStructuralEditRecovery {
    static func shouldReload(after error: Error) -> Bool {
        error as? ReviewDomainError == .workBlockChanged
    }
}

nonisolated struct PendingReviewBlockDraft: Equatable {
    let title: String
    let tagID: Int64?

    func isDirty(comparedTo block: ReviewInboxBlock) -> Bool {
        title != block.title || tagID != block.tagId
    }

    var normalizedTitle: String {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Adopts a persisted update only when this draft still matched the value
    /// that was previously rendered. Comparing against the new value would
    /// misclassify every external update as a local edit and leave stale fields
    /// ready to overwrite the refreshed review.
    func reconciling(previous: ReviewInboxBlock, updated: ReviewInboxBlock) -> Self {
        isDirty(comparedTo: previous)
            ? self
            : Self(title: updated.title, tagID: updated.tagId)
    }
}

nonisolated enum PendingReviewRecoveryState: Equatable {
    case ready
    case refreshingChangedReview
    case updatedNeedsConfirmation
    case refreshFailed

    func requiresConfirmationAfterRefresh(explicitRecovery: Bool) -> Bool {
        explicitRecovery || self != .ready
    }

    static func afterPersistedInboxLoadFailure(
        requiresConfirmation: Bool
    ) -> Self {
        requiresConfirmation ? .refreshFailed : .ready
    }
}

/// Keeps a projection that completed while the user was editing from either
/// moving the visible review boundary underneath the draft or disappearing
/// until the next manual refresh.
nonisolated struct PendingReviewProjectionUpdateState: Equatable, Sendable {
    private(set) var pendingUpdate: CompletedWorkBlockProjection? = nil
    private(set) var lastAppliedRevision: UInt64 = 0

    var pendingCutoff: Int64? {
        pendingUpdate?.cutoff
    }

    mutating func receive(
        completedProjection: CompletedWorkBlockProjection?,
        currentCutoff: Int64?,
        canApply: Bool
    ) -> CompletedWorkBlockProjection? {
        guard let completedProjection,
              completedProjection.cutoff > 0,
              completedProjection.revision > lastAppliedRevision else {
            return nil
        }
        let currentCutoff = max(0, currentCutoff ?? 0)
        let target = merged(
            pendingUpdate,
            with: CompletedWorkBlockProjection(
                cutoff: max(completedProjection.cutoff, currentCutoff),
                revision: completedProjection.revision
            )
        )
        guard canApply else {
            pendingUpdate = target
            return nil
        }
        pendingUpdate = nil
        return target
    }

    mutating func takePendingIfReady(
        currentCutoff: Int64?,
        canApply: Bool
    ) -> CompletedWorkBlockProjection? {
        guard canApply,
              let pendingUpdate,
              pendingUpdate.revision > lastAppliedRevision else {
            return nil
        }
        let currentCutoff = max(0, currentCutoff ?? 0)
        self.pendingUpdate = nil
        return CompletedWorkBlockProjection(
            cutoff: max(pendingUpdate.cutoff, currentCutoff),
            revision: pendingUpdate.revision
        )
    }

    @discardableResult
    mutating func markApplied(
        _ update: CompletedWorkBlockProjection,
        loadedCutoff: Int64
    ) -> Bool {
        guard update.cutoff <= loadedCutoff else { return false }
        lastAppliedRevision = max(lastAppliedRevision, update.revision)
        if let pendingUpdate,
           pendingUpdate.revision <= lastAppliedRevision {
            self.pendingUpdate = nil
        }
        return true
    }

    mutating func restore(_ update: CompletedWorkBlockProjection) {
        guard update.cutoff > 0, update.revision > lastAppliedRevision else { return }
        pendingUpdate = merged(pendingUpdate, with: update)
    }

    var hasPending: Bool {
        guard let pendingUpdate else { return false }
        return pendingUpdate.revision > lastAppliedRevision
    }

    private func merged(
        _ existing: CompletedWorkBlockProjection?,
        with incoming: CompletedWorkBlockProjection
    ) -> CompletedWorkBlockProjection {
        guard let existing else { return incoming }
        return CompletedWorkBlockProjection(
            cutoff: max(existing.cutoff, incoming.cutoff),
            revision: max(existing.revision, incoming.revision)
        )
    }
}

nonisolated struct PendingReviewDeferredInboxReload: Equatable, Sendable {
    let cutoff: Int64
    let reprojectAfterOverlapRepair: Bool

    func merging(
        cutoff: Int64,
        reprojectAfterOverlapRepair: Bool
    ) -> Self {
        Self(
            cutoff: max(self.cutoff, cutoff),
            reprojectAfterOverlapRepair: self.reprojectAfterOverlapRepair
                || reprojectAfterOverlapRepair
        )
    }
}

nonisolated enum PendingReviewEmptyCaptureMode: Equatable, Sendable {
    case recording
    case paused
    case captureFailed

    static func resolve(_ state: CaptureRuntimePresentationState) -> Self {
        switch state {
        case .captureSaveFailed:
            return .captureFailed
        case .paused:
            return .paused
        case .archivePreparing, .archiveUnavailable, .setupRequired, .recording:
            return .recording
        }
    }
}

private enum PendingReviewTagChoice: Hashable {
    case automatic
    case noTag
    case tag(Int64)
}

struct PendingReviewView: View {
    let onDepartureProtectionChange: (DashboardDepartureProtection) -> Void

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var languageManager: AppLanguageManager

    @State private var inbox: ReviewInbox?
    @State private var tags: [TagRow] = []
    @State private var isLoading = true
    @State private var initialLoadError: String?
    @State private var isCompletingReview = false
    @State private var reviewNote = ""
    @FocusState private var reviewNoteFocused: Bool
    @State private var statusMessage: StatusMessage?
    @State private var showsManualBlockSheet = false
    @State private var isCreatingManualBlock = false
    @State private var manualBlockSaveStatus: StatusMessage?
    @State private var manualBlockSubmissionID: UUID?
    @State private var completedReviewFocus: TimelineFocusRange?
    @State private var selectedBlockIDs = Set<Int64>()
    @State private var batchTagChoice = PendingReviewTagChoice.automatic
    @State private var splitTarget: ReviewInboxBlock?
    @State private var splitSheetStatus: StatusMessage?
    @State private var boundaryTarget: ReviewInboxBlock?
    @State private var isSavingBoundary = false
    @State private var showsMergeSheet = false
    @State private var mergeSheetStatus: StatusMessage?
    @State private var isApplyingStructuralEdit = false
    @State private var dirtyBlockIDs = Set<Int64>()
    @State private var savingBlockIDs = Set<Int64>()
    @State private var recoveryState = PendingReviewRecoveryState.ready
    @State private var isRepairingPendingOverlap = false
    @State private var overlapRecoveryRequiresConfirmation = false
    @State private var projectionUpdateState = PendingReviewProjectionUpdateState()
    @State private var deferredInboxReload: PendingReviewDeferredInboxReload?
    @State private var projectionUpdateRetryBlocked = false

    init(
        onDepartureProtectionChange: @escaping (DashboardDepartureProtection) -> Void = { _ in }
    ) {
        self.onDepartureProtectionChange = onDepartureProtectionChange
    }

    private var showsCompletedReviewHandoff: Bool {
        PendingReviewCompletedHandoffPresentation.showsAction(
            hasCompletedReviewFocus: completedReviewFocus != nil
        )
    }

    private var overlapRecoveryBlockIDs: Set<Int64> {
        PendingReviewOverlapRecovery.affectedBlockIDs(in: inbox?.blocks ?? [])
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                header
                if hasPendingProjectedActivity {
                    pendingProjectedActivityNotice
                }
                content
            }
            .padding(DesignSystem.Spacing.xl)
            .frame(maxWidth: 980, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(DesignSystem.Colors.paper)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pendingReview.page")
        .onAppear {
            onDepartureProtectionChange(departureProtection)
        }
        .onChange(of: departureProtection) { _, protection in
            onDepartureProtectionChange(protection)
        }
        .onChange(of: canReplaceInbox) { _, canApply in
            guard canApply else { return }
            applyPendingInboxUpdatesIfReady()
        }
        .onChange(of: projectionUpdateRetryBlocked) { _, isBlocked in
            guard !isBlocked else { return }
            applyPendingInboxUpdatesIfReady()
        }
        .sheet(isPresented: $showsManualBlockSheet) {
            ManualWorkBlockSheet(
                tags: tags,
                isSaving: isCreatingManualBlock,
                saveStatus: manualBlockSaveStatus,
                earliestAllowed: inbox?.checkpoint.map {
                    Date(timeIntervalSince1970: TimeInterval($0))
                },
                suggestionRangeStart: inbox.flatMap { currentInbox in
                    ManualWorkBlockSuggestion.reviewSearchStart(
                        checkpoint: currentInbox.checkpoint,
                        rangeStart: currentInbox.rangeStart,
                        hasBlocks: !currentInbox.blocks.isEmpty
                    ).map { Date(timeIntervalSince1970: TimeInterval($0)) }
                },
                occupiedRanges: inbox?.blocks.map { $0.startTime..<$0.endTime } ?? [],
                onCancel: { showsManualBlockSheet = false }
            ) { start, end, title, tagID in
                createManualBlock(start: start, end: end, title: title, tagID: tagID)
            }
            .environment(\.locale, languageManager.currentLocale)
            .interactiveDismissDisabled(isCreatingManualBlock)
        }
        .sheet(item: $splitTarget) { block in
            SplitWorkBlockSheet(
                block: block,
                isSplitting: isApplyingStructuralEdit,
                status: splitSheetStatus,
                onCancel: {
                    guard !isApplyingStructuralEdit else { return }
                    splitTarget = nil
                    splitSheetStatus = nil
                },
                onSplit: { splitDate in
                    split(block, at: splitDate)
                }
            )
            .environment(\.locale, languageManager.currentLocale)
            .interactiveDismissDisabled(isApplyingStructuralEdit)
        }
        .sheet(item: $boundaryTarget, onDismiss: {
            isSavingBoundary = false
            loadInbox(reprojectAfterOverlapRepair: true)
        }) { block in
            let window = boundaryWindow(for: block)
            WorkBlockBoundarySheet(
                block: block,
                window: window,
                onSavingChange: { isSavingBoundary = $0 },
                onSave: { start, end, usesObservedTimes, finish in
                    guard let currentBlock = inbox?.blocks.first(where: { $0.id == block.id }),
                          currentBlock == block else {
                        finish(StatusMessage(
                            text: L("pending_review.boundary.preview_changed"),
                            isError: true
                        ))
                        return
                    }
                    saveOverride(
                        for: currentBlock,
                        title: currentBlock.title,
                        tagID: currentBlock.tagId,
                        startTime: Int64(start.timeIntervalSince1970),
                        endTime: Int64(end.timeIntervalSince1970),
                        usesObservedTimes: usesObservedTimes,
                        coordinatesParentState: false,
                        onSuccess: { finish(nil) },
                        onFailure: { finish($0) }
                    )
                }
            )
            .environment(\.locale, languageManager.currentLocale)
        }
        .sheet(isPresented: $showsMergeSheet) {
            MergeWorkBlocksSheet(
                blocks: selectedBlocks,
                tags: tags,
                isMerging: isApplyingStructuralEdit,
                status: mergeSheetStatus,
                onCancel: {
                    guard !isApplyingStructuralEdit else { return }
                    showsMergeSheet = false
                    mergeSheetStatus = nil
                },
                onMerge: { title, tagChoice in
                    mergeSelectedBlocks(title: title, tagChoice: tagChoice)
                }
            )
            .environment(\.locale, languageManager.currentLocale)
            .interactiveDismissDisabled(isApplyingStructuralEdit)
        }
        .onAppear {
            refreshProjection()
            presentManualWorkBlockIfRequested()
        }
        .onReceive(NotificationCenter.default.publisher(for: WorkBlockProjectionService.didRefreshNotification)) { notification in
            receiveProjectionUpdate(notification)
        }
        .onReceive(NotificationCenter.default.publisher(for: .chronicleRequestManualWorkBlock)) { _ in
            presentManualWorkBlockIfRequested()
        }
    }

    private func presentManualWorkBlockIfRequested() {
        guard !reviewEditingDisabled,
              !isRepairingPendingOverlap,
              !hasUncommittedBlockEdits else { return }
        guard AppWindowRouter.shared.consumeManualWorkBlockRequest() else { return }
        presentManualBlockSheet()
    }

    private func presentManualBlockSheet() {
        guard !isCreatingManualBlock, !isRepairingPendingOverlap else { return }
        manualBlockSaveStatus = nil
        showsManualBlockSheet = true
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            AdaptiveRow(leadingWidth: 245, alignTop: true) {
                PageHeading(title: "pending_review.title", detail: "pending_review.subtitle")
                HStack(spacing: 9) {
                    Button {
                        refreshProjection()
                    } label: {
                        Label("actions.refresh", systemImage: "arrow.clockwise")
                            .labelStyle(.iconOnly).frame(width: 24, height: 24)
                    }
                    .buttonStyle(SubtleButtonStyle())
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .help(L("actions.refresh"))
                    .disabled(reviewEditingDisabled || hasUncommittedBlockEdits)
                    .accessibilityIdentifier("pendingReview.refresh")

                    if inbox?.isEmpty != true {
                        Button {
                            presentManualBlockSheet()
                        } label: {
                            Label("pending_review.manual.add", systemImage: "plus")
                        }
                        .buttonStyle(.bordered)
                        .disabled(
                            reviewEditingDisabled
                                || isRepairingPendingOverlap
                                || hasUncommittedBlockEdits
                        )
                        .accessibilityIdentifier("pendingReview.addManualBlock")
                    }
                }
            }

            if let inbox, !inbox.blocks.isEmpty {
                SessionFigures(seconds: inbox.pendingSeconds, count: inbox.blocks.count,
                               context: .review(days: dayGroups.count, notes: inbox.notes.count))
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("pendingReview.sessionFigures")
                if !selectedBlockIDs.isEmpty {
                    structuralEditToolbar
                } else if inbox.blocks.count > 1 {
                    Text("pending_review.structure.hint")
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            if isRepairingPendingOverlap {
                StatusBannerView(
                    status: StatusMessage(
                        text: L("pending_review.overlap_recovery.detail"),
                        isError: true
                    ),
                    accessibilityIdentifier: "pendingReview.overlapRecovery"
                )
            }

            if statusMessage != nil || showsCompletedReviewHandoff {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    if let statusMessage {
                        StatusBannerView(
                            status: statusMessage,
                            accessibilityIdentifier: "pendingReview.status"
                        )
                    }

                    if showsCompletedReviewHandoff, let completedReviewFocus {
                        Button {
                            appState.focusTimelineRange(
                                title: completedReviewFocus.title,
                                startTime: completedReviewFocus.startTime,
                                endTime: completedReviewFocus.endTime,
                                source: completedReviewFocus.source
                            )
                            AppWindowRouter.shared.openDashboard(destination: .timeline)
                        } label: {
                            Label(
                                "pending_review.complete.view_timeline",
                                systemImage: "clock.arrow.circlepath"
                            )
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("pendingReview.complete.viewTimeline")
                    }
                }
            }
        }
    }

    private var structuralEditToolbar: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            HStack(spacing: DesignSystem.Spacing.sm) {
                Label(
                    String(format: L("pending_review.selection.count"), selectedBlockIDs.count),
                    systemImage: "checkmark.circle"
                )
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)

                if (inbox?.blocks.count ?? 0) > 1 {
                    Button {
                        presentMergeSheet()
                    } label: {
                        Label("pending_review.merge.action", systemImage: "rectangle.on.rectangle")
                    }
                    .buttonStyle(.bordered)
                    .disabled(
                        !canMergeSelectedBlocks
                            || reviewEditingDisabled
                            || isRepairingPendingOverlap
                            || isApplyingStructuralEdit
                            || hasUncommittedBlockEdits
                    )
                    .accessibilityIdentifier("pendingReview.mergeSelected")
                }
                Spacer(minLength: 0)
                Button("pending_review.selection.clear") {
                    selectedBlockIDs.removeAll()
                }
                .buttonStyle(.plain)
                .disabled(
                    reviewEditingDisabled
                        || isRepairingPendingOverlap
                        || isApplyingStructuralEdit
                )
            }

            batchCategoryControls

            if mergeSelectionNeedsAttention {
                Label(
                    "pending_review.merge.selection_not_continuous",
                    systemImage: "exclamationmark.triangle"
                )
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.caution)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("pendingReview.mergeSelectionError")
            }
        }
    }

    private var batchCategoryControls: some View {
        RowSurface(tone: .info) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 260), spacing: DesignSystem.Spacing.md, alignment: .top)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                    IconWell(
                        systemImage: "tag",
                        tone: .info,
                        accessibilityLabel: nil
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        Text("pending_review.batch.title")
                            .font(.subheadline.weight(.semibold))
                        Text("pending_review.batch.detail")
                            .font(DesignSystem.Typography.caption)
                            .foregroundStyle(DesignSystem.Colors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DesignSystem.Spacing.sm) {
                        batchTagPicker
                        batchApplyButton
                    }

                    VStack(alignment: .trailing, spacing: DesignSystem.Spacing.sm) {
                        batchTagPicker
                        batchApplyButton
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pendingReview.batchControls")
    }

    private var batchTagPicker: some View {
        Picker("pending_review.batch.target", selection: $batchTagChoice) {
            Text("pending_review.batch.auto").tag(PendingReviewTagChoice.automatic)
            Text("pending_review.batch.no_tag").tag(PendingReviewTagChoice.noTag)
            ForEach(tags) { tag in
                Text(tag.name).tag(PendingReviewTagChoice.tag(tag.id))
            }
        }
        .frame(minWidth: 180, maxWidth: 240)
        .disabled(
            reviewEditingDisabled
                || isRepairingPendingOverlap
                || isApplyingStructuralEdit
                || hasUncommittedBlockEdits
        )
        .accessibilityIdentifier("pendingReview.batchTag")
    }

    private var batchApplyButton: some View {
        Button {
            applyBatchCategory()
        } label: {
            if isApplyingStructuralEdit {
                ProgressActionButtonLabel(L("pending_review.batch.applying"), fillsWidth: false)
            } else {
                ActionButtonLabel(
                    L("pending_review.batch.apply"),
                    systemImage: "tag.fill",
                    fillsWidth: false
                )
            }
        }
        .buttonStyle(.borderedProminent)
        .disabled(
            selectedBlockIDs.isEmpty
                || selectedBlocks.count != selectedBlockIDs.count
                || reviewEditingDisabled
                || isRepairingPendingOverlap
                || isApplyingStructuralEdit
                || hasUncommittedBlockEdits
        )
        .accessibilityIdentifier("pendingReview.batchApply")
    }

    @ViewBuilder
    private var content: some View {
        if isLoading, inbox == nil {
            ProgressView("pending_review.loading")
                .frame(maxWidth: .infinity, minHeight: 260)
                .accessibilityIdentifier("pendingReview.loading")
        } else if let initialLoadError, inbox == nil {
            RecoverableContentUnavailableView(
                title: "pending_review.error.title",
                message: initialLoadError,
                accessibilityIdentifier: "pendingReview.loadError",
                retryAccessibilityIdentifier: "pendingReview.loadRetry",
                onRetry: { refreshProjection() }
            )
            .frame(maxWidth: .infinity, minHeight: 320)
        } else if let inbox, inbox.isEmpty {
            VStack(spacing: 6) {
                PagePlaceholder(title: LocalizedStringKey(emptyCaptureTitleKey),
                                detail: LocalizedStringKey(emptyCaptureDetailKey),
                                icon: emptyCaptureSystemImage,
                                tone: emptyCaptureMode == .captureFailed ? .critical : emptyCaptureMode == .paused ? .warning : .info,
                                vignette: emptyCaptureMode == .captureFailed ? nil : .postcards)
                HStack(spacing: 12) {
                    if emptyCaptureMode == .captureFailed {
                        Button {
                            AppWindowRouter.shared.open(.settings(.supportHealth))
                        } label: {
                            Label("popover.tracking.open_health", systemImage: "stethoscope")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(DesignSystem.StatusTone.critical.buttonFill)
                        .accessibilityIdentifier("pendingReview.empty.openHealth")
                    } else if emptyCaptureMode == .paused {
                        Button {
                            ActivityTracker.shared.requestTrackingPausedState(false)
                        } label: {
                            Label("menu.resume_tracking", systemImage: "play.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("pendingReview.empty.resumeTracking")
                    }

                    emptyManualAction
                }
            }
            .frame(maxWidth: .infinity, minHeight: 320)
        } else if inbox != nil {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xl) {
                if let notes = inbox?.notes, !notes.isEmpty {
                    reviewNotesSection(notes)
                }
                ForEach(dayGroups) { group in
                    daySection(group)
                }
                completionSection
            }
        } else {
            ContentUnavailableView(
                "pending_review.error.title",
                systemImage: "exclamationmark.triangle",
                description: Text(statusMessage?.text ?? L("pending_review.error.detail"))
            )
            .frame(maxWidth: .infinity, minHeight: 320)
        }
    }

    @ViewBuilder
    private var emptyManualAction: some View {
        if emptyCaptureMode == .recording {
            emptyManualButton
                .buttonStyle(.borderedProminent)
        } else {
            emptyManualButton
                .buttonStyle(.bordered)
        }
    }

    private var emptyManualButton: some View {
        Button {
            presentManualBlockSheet()
        } label: {
            Label("pending_review.manual.add", systemImage: "plus.rectangle.on.rectangle")
        }
        .disabled(isRepairingPendingOverlap)
        .accessibilityIdentifier("pendingReview.empty.addManualBlock")
    }

    private var emptyCaptureMode: PendingReviewEmptyCaptureMode {
        PendingReviewEmptyCaptureMode.resolve(appState.captureRuntimePresentationState)
    }

    private var emptyCaptureTitleKey: String {
        emptyCaptureMode == .captureFailed
            ? "pending_review.empty.capture_failed.title"
            : "pending_review.empty.title"
    }

    private var emptyCaptureDetailKey: String {
        switch emptyCaptureMode {
        case .recording:
            return "pending_review.empty.detail"
        case .paused:
            return "pending_review.empty.paused_detail"
        case .captureFailed:
            return "pending_review.empty.capture_failed.detail"
        }
    }

    private var emptyCaptureSystemImage: String {
        switch emptyCaptureMode {
        case .recording:
            return "checkmark.circle"
        case .paused:
            return "pause.circle"
        case .captureFailed:
            return "externaldrive.badge.exclamationmark"
        }
    }

    private var pendingProjectedActivityNotice: some View {
        RowSurface(tone: .info) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(systemImage: "arrow.clockwise.circle", tone: .info)
                VStack(alignment: .leading, spacing: 4) {
                    Text("pending_review.activity_waiting.title")
                        .font(.subheadline.weight(.semibold))
                    Text(LocalizedStringKey(
                        projectionUpdateRetryBlocked
                            ? "pending_review.activity_waiting.retry_detail"
                            : "pending_review.activity_waiting.detail"
                    ))
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DesignSystem.Spacing.sm)
                if projectionUpdateRetryBlocked {
                    Button("actions.retry") {
                        refreshProjection()
                    }
                    .buttonStyle(.bordered)
                    .disabled(!canReplaceInbox)
                    .accessibilityIdentifier("pendingReview.activityWaiting.retry")
                } else {
                    StatusPill(
                        L("pending_review.activity_waiting.status"),
                        systemImage: "clock.arrow.circlepath",
                        tone: .info
                    )
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("pendingReview.activityWaiting")
    }

    private func daySection(_ group: PendingReviewDayGroup) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            HStack(alignment: .firstTextBaseline) {
                Text(group.title)
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                    .font(DesignSystem.Typography.panelTitle)
                    .accessibilityAddTraits(.isHeader)
                Text(String(format: L(group.blocks.count == 1
                    ? "pending_review.day.single_block"
                    : "pending_review.day.block_count"), group.blocks.count))
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                Spacer()
                DurationLabel(seconds: group.blocks.reduce(0) { $0 + $1.durationSeconds },
                              size: 17, compact: true)
                    .fixedSize()
            }

            ForEach(Array(group.blocks.enumerated()), id: \.element.id) { index, block in
                if index > 0 {
                    let previous = group.blocks[index - 1]
                    let gap = block.startTime - previous.endTime
                    if gap >= 30 * 60 {
                        PendingReviewGapRow(seconds: gap)
                    }
                }

                PendingReviewBlockRow(
                    block: block,
                    tags: tags,
                    evidenceRevision: inbox?.activityDigest ?? "",
                    isSelectedForMerge: selectedBlockIDs.contains(block.id),
                    isSaving: savingBlockIDs.contains(block.id),
                    interactionDisabled: reviewEditingDisabled,
                    isOverlapRecoveryMode: isRepairingPendingOverlap,
                    requiresBoundaryRepair: overlapRecoveryBlockIDs.contains(block.id),
                    structuralActionsDisabled: hasUncommittedBlockEdits,
                    onToggleSelection: { toggleSelection(block.id) },
                    onEditBoundary: { presentBoundarySheet(for: block) },
                    onSplit: { presentSplitSheet(for: block) },
                    onDraftStateChange: { isDirty in
                        if isDirty {
                            dirtyBlockIDs.insert(block.id)
                        } else {
                            dirtyBlockIDs.remove(block.id)
                        }
                    },
                    onSave: { title, tagID in
                        saveOverride(for: block, title: title, tagID: tagID)
                    }
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pendingReview.day.\(group.id)")
    }

    private func reviewNotesSection(_ notes: [ReviewInboxNote]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text("pending_review.notes.title")
                    .font(DesignSystem.Typography.panelTitle)
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                    .accessibilityAddTraits(.isHeader)
                Text(String(format: L(notes.count == 1 ? "pending_review.notes.one" : "pending_review.notes.count"), notes.count))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .accessibilityIdentifier("pendingReview.notes.count")
            }
            Text("pending_review.notes.detail")
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            ForEach(notes) { note in
                HStack(alignment: .top, spacing: 12) {
                    Image(systemName: note.kind == .point ? "note.text" : "timer")
                        .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
                        .font(.system(size: 16))
                        .frame(width: 22, height: 20)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(verbatim: note.text)
                            .font(.system(size: 15)).lineSpacing(4)
                            .fixedSize(horizontal: false, vertical: true)
                            .foregroundStyle(DesignSystem.Colors.primaryText)
                            .textSelection(.enabled)
                        MetadataLine {
                            Text(note.kind == .point ? "pending_review.notes.point" : "pending_review.notes.interval")
                            Text(Self.noteRangeText(note)).monospacedDigit()
                        }
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                    }
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("pendingReview.note.\(note.id)")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("pendingReview.notes")
    }

    private var completionSection: some View {
        JournalSection(title: "pending_review.complete.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                Text("pending_review.complete.detail")
                    .font(.body)
                    .fixedSize(horizontal: false, vertical: true)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)

                TextField("pending_review.complete.note_placeholder", text: $reviewNote, axis: .vertical)
                    .font(.system(size: 15)).lineSpacing(3)
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                    .lineLimit(2...5)
                    .textFieldStyle(.plain)
                    .focused($reviewNoteFocused)
                    .modifier(WritingPaper(focused: reviewNoteFocused, inset: 14))
                    .disabled(reviewEditingDisabled)
                    .accessibilityIdentifier("pendingReview.reviewNote")

                HStack {
                    Text("pending_review.complete.optional_hint")
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                    Spacer()
                    Button {
                        completeReview()
                    } label: {
                        if isCompletingReview {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("pending_review.complete.action", systemImage: "checkmark.seal")
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(!canCompleteReview)
                    .accessibilityLabel(L("pending_review.complete.action"))
                    .accessibilityIdentifier("review.complete")
                }

                if hasUncommittedBlockEdits {
                    Label("pending_review.complete.save_edits", systemImage: "square.and.arrow.down")
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.caution)
                        .accessibilityIdentifier("pendingReview.complete.saveEdits")
                }

                if recoveryState != .ready {
                    Divider()
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                        Label(
                            "pending_review.complete.changed.title",
                            systemImage: "arrow.triangle.2.circlepath"
                        )
                        .font(.headline)
                        Text(LocalizedStringKey(recoveryDetailKey))
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)

                        if recoveryState == .refreshingChangedReview {
                            ProgressView()
                                .controlSize(.small)
                        } else if recoveryState == .updatedNeedsConfirmation {
                            Button("pending_review.complete.changed.confirm") {
                                recoveryState = .ready
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(reviewEditingDisabled || hasUncommittedBlockEdits)
                            .accessibilityIdentifier("pendingReview.changed.confirm")
                        } else {
                            Button("pending_review.complete.changed.retry") {
                                recoveryState = .refreshingChangedReview
                                refreshProjection(recoveringFromChangedReview: true)
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("pendingReview.changed.retry")
                        }
                    }
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("pendingReview.changed.notice")
                }
            }
        }
    }

    private var hasUncommittedBlockEdits: Bool {
        !dirtyBlockIDs.isEmpty || !savingBlockIDs.isEmpty
    }

    private var departureProtection: DashboardDepartureProtection {
        DashboardDepartureProtection(
            hasUnsavedChanges: !dirtyBlockIDs.isEmpty || !reviewNote.isEmpty,
            hasPresentedEditor: showsManualBlockSheet
                || splitTarget != nil
                || boundaryTarget != nil
                || showsMergeSheet,
            isBusy: !savingBlockIDs.isEmpty
                || isCompletingReview
                || isApplyingStructuralEdit
                || isCreatingManualBlock
                || isSavingBoundary
                || recoveryState == .refreshingChangedReview
        )
    }

    private var reviewEditingDisabled: Bool {
        isLoading
            || isCompletingReview
            || isApplyingStructuralEdit
            || recoveryState == .refreshingChangedReview
            || recoveryState == .refreshFailed
    }

    private var canReplaceInbox: Bool {
        !reviewEditingDisabled
            && !isRepairingPendingOverlap
            && departureProtection == .clean
    }

    private var canApplyProjectionUpdate: Bool {
        canReplaceInbox && !projectionUpdateRetryBlocked
    }

    private var hasPendingProjectedActivity: Bool {
        projectionUpdateState.hasPending
    }

    private var recoveryDetailKey: String {
        switch recoveryState {
        case .ready, .updatedNeedsConfirmation:
            return "pending_review.complete.changed.detail"
        case .refreshingChangedReview:
            return "pending_review.complete.changed.refreshing"
        case .refreshFailed:
            return "pending_review.complete.changed.failed"
        }
    }

    private var canCompleteReview: Bool {
        !isRepairingPendingOverlap
            && recoveryState == .ready
            && PendingReviewCompletionGate.canComplete(
            hasPendingWork: inbox?.isEmpty == false,
            isLoading: isLoading,
            isCompleting: isCompletingReview,
            isApplyingStructuralEdit: isApplyingStructuralEdit,
            dirtyBlockCount: dirtyBlockIDs.count,
            savingBlockCount: savingBlockIDs.count
        )
    }

    private var dayGroups: [PendingReviewDayGroup] {
        guard let inbox else { return [] }
        let calendar = Calendar.current
        let grouped = Dictionary(grouping: inbox.blocks) { block in
            calendar.startOfDay(for: Date(timeIntervalSince1970: TimeInterval(block.startTime)))
        }
        return grouped.keys.sorted().map { day in
            PendingReviewDayGroup(
                day: day,
                blocks: grouped[day, default: []].sorted { $0.startTime < $1.startTime }
            )
        }
    }

    private func refreshProjection(recoveringFromChangedReview: Bool = false) {
        // Once a stale preview has been detected, every subsequent refresh must
        // preserve the confirmation latch until the user explicitly accepts the
        // updated blocks. A toolbar refresh or manual-block refresh must not
        // silently restore completion eligibility.
        let requiresConfirmation = recoveryState.requiresConfirmationAfterRefresh(
            explicitRecovery: recoveringFromChangedReview
        )
        if requiresConfirmation {
            recoveryState = .refreshingChangedReview
        }
        isLoading = true
        let cutoff = Date()
        DatabaseService.shared.fetchTags { result in
            guard case .success(let loadedTags) = result else { return }
            DispatchQueue.main.async {
                tags = loadedTags
            }
        }
        ReviewCompletionService.shared.prepareReviewInboxWithProjection(through: cutoff) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let preparedInbox):
                    let loadedInbox = preparedInbox.inbox
                    inbox = loadedInbox
                    if !projectionUpdateState.markApplied(
                        preparedInbox.completedProjection,
                        loadedCutoff: loadedInbox.rangeEnd
                    ) {
                        projectionUpdateState.restore(preparedInbox.completedProjection)
                    }
                    projectionUpdateRetryBlocked = false
                    reconcileDeferredInboxReload(loadedCutoff: loadedInbox.rangeEnd)
                    isRepairingPendingOverlap = false
                    initialLoadError = nil
                    let currentIDs = Set(loadedInbox.blocks.map(\.id))
                    selectedBlockIDs.formIntersection(currentIDs)
                    dirtyBlockIDs.formIntersection(currentIDs)
                    if statusMessage?.isError == true {
                        statusMessage = nil
                    }
                    let shouldConfirm = requiresConfirmation
                        || overlapRecoveryRequiresConfirmation
                    recoveryState = shouldConfirm
                        ? .updatedNeedsConfirmation
                        : .ready
                    overlapRecoveryRequiresConfirmation = false
                case .failure(let error):
                    if PendingReviewOverlapRecovery.shouldLoadPersistedInbox(after: error) {
                        loadPersistedInboxForOverlapRecovery(
                            through: Int64(cutoff.timeIntervalSince1970),
                            fallbackError: error,
                            requiresConfirmation: requiresConfirmation
                        )
                        return
                    }
                    if requiresConfirmation {
                        AppLogger.log(
                            "Refresh changed review failed: \(UserFacingErrorMessage.technicalDescription(for: error))",
                            category: "review"
                        )
                        statusMessage = nil
                        recoveryState = .refreshFailed
                    } else {
                        let message = UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Prepare Pending Review failed",
                            category: "review"
                        )
                        if inbox == nil {
                            initialLoadError = message
                            statusMessage = nil
                        } else {
                            statusMessage = StatusMessage(text: message, isError: true)
                        }
                    }
                }
                isLoading = false
                presentManualWorkBlockIfRequested()
            }
        }
    }

    private func loadPersistedInboxForOverlapRecovery(
        through cutoff: Int64,
        fallbackError: Error,
        requiresConfirmation: Bool
    ) {
        DatabaseService.shared.fetchReviewInbox(through: cutoff) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let loadedInbox):
                    let affectedIDs = PendingReviewOverlapRecovery.affectedBlockIDs(
                        in: loadedInbox.blocks
                    )
                    guard !affectedIDs.isEmpty else {
                        let message = UserFacingErrorMessage.loggedMessage(
                            for: fallbackError,
                            context: "Pending overlap is outside the editable review preview",
                            category: "review"
                        )
                        inbox = nil
                        isRepairingPendingOverlap = false
                        initialLoadError = message
                        statusMessage = nil
                        recoveryState = .afterPersistedInboxLoadFailure(
                            requiresConfirmation: requiresConfirmation
                        )
                        isLoading = false
                        return
                    }

                    inbox = loadedInbox
                    projectionUpdateRetryBlocked = false
                    reconcileDeferredInboxReload(loadedCutoff: loadedInbox.rangeEnd)
                    isRepairingPendingOverlap = true
                    overlapRecoveryRequiresConfirmation =
                        overlapRecoveryRequiresConfirmation || requiresConfirmation
                    initialLoadError = nil
                    selectedBlockIDs.removeAll()
                    dirtyBlockIDs.removeAll()
                    statusMessage = nil
                    recoveryState = .ready
                case .failure(let recoveryError):
                    let message = UserFacingErrorMessage.loggedMessage(
                        for: recoveryError,
                        context: "Load persisted Pending Review for overlap recovery failed",
                        category: "review"
                    )
                    inbox = nil
                    isRepairingPendingOverlap = false
                    initialLoadError = message
                    statusMessage = nil
                    recoveryState = .afterPersistedInboxLoadFailure(
                        requiresConfirmation: requiresConfirmation
                    )
                }
                isLoading = false
            }
        }
    }

    private func loadInbox(
        through cutoff: Int64? = nil,
        reprojectAfterOverlapRepair: Bool = false,
        applyingProjection: CompletedWorkBlockProjection? = nil
    ) {
        isLoading = true
        // Editing an existing preview must not silently move its review
        // boundary. A new cutoff comes either from refreshProjection() or from
        // a completed source-bound projection notification that was held until
        // the local draft became clean.
        let fixedCutoff = cutoff ?? inbox?.rangeEnd ?? Int64(Date().timeIntervalSince1970)
        DatabaseService.shared.fetchTags { tagResult in
            DatabaseService.shared.fetchReviewInbox(through: fixedCutoff) { inboxResult in
                DispatchQueue.main.async {
                    if case .success(let loadedTags) = tagResult {
                        tags = loadedTags
                    }
                    switch inboxResult {
                    case .success(let loadedInbox):
                        let wasRepairingOverlap = isRepairingPendingOverlap
                        let stillRepairingOverlap = !PendingReviewOverlapRecovery
                            .affectedBlockIDs(in: loadedInbox.blocks)
                            .isEmpty
                        inbox = loadedInbox
                        if let applyingProjection {
                            if !projectionUpdateState.markApplied(
                                applyingProjection,
                                loadedCutoff: loadedInbox.rangeEnd
                            ) {
                                projectionUpdateState.restore(applyingProjection)
                            }
                        }
                        projectionUpdateRetryBlocked = false
                        reconcileDeferredInboxReload(loadedCutoff: loadedInbox.rangeEnd)
                        isRepairingPendingOverlap = stillRepairingOverlap
                        initialLoadError = nil
                        let currentIDs = Set(loadedInbox.blocks.map(\.id))
                        selectedBlockIDs.formIntersection(currentIDs)
                        dirtyBlockIDs.formIntersection(currentIDs)
                        if statusMessage?.isError == true {
                            statusMessage = nil
                        }
                        if PendingReviewOverlapRecovery.shouldReproject(
                            wasRepairing: wasRepairingOverlap,
                            stillRepairing: stillRepairingOverlap,
                            afterSuccessfulRepairSave: reprojectAfterOverlapRepair
                        ) {
                            isLoading = false
                            refreshProjection()
                            return
                        }
                    case .failure(let error):
                        if let applyingProjection {
                            projectionUpdateState.restore(applyingProjection)
                            projectionUpdateRetryBlocked = true
                        }
                        let message = UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Load Pending Review failed",
                            category: "review"
                        )
                        if inbox == nil {
                            initialLoadError = message
                            statusMessage = nil
                        } else {
                            statusMessage = StatusMessage(text: message, isError: true)
                        }
                    }
                    isLoading = false
                    presentManualWorkBlockIfRequested()
                }
            }
        }
    }

    private func receiveProjectionUpdate(_ notification: Notification) {
        let target = projectionUpdateState.receive(
            completedProjection: WorkBlockProjectionService.completedProjection(from: notification),
            currentCutoff: inbox?.rangeEnd,
            canApply: canApplyProjectionUpdate
        )
        if let target {
            loadInbox(
                through: target.cutoff,
                applyingProjection: target
            )
        }
    }

    private func applyPendingInboxUpdatesIfReady() {
        guard canReplaceInbox else { return }
        guard let target = projectionUpdateState.takePendingIfReady(
            currentCutoff: inbox?.rangeEnd,
            canApply: canApplyProjectionUpdate
        ) else {
            if let deferredInboxReload {
                self.deferredInboxReload = nil
                loadInbox(
                    through: deferredInboxReload.cutoff,
                    reprojectAfterOverlapRepair: deferredInboxReload.reprojectAfterOverlapRepair
                )
            }
            return
        }
        loadInbox(
            through: target.cutoff,
            applyingProjection: target
        )
    }

    private func reloadInboxWhenDraftsAreSafe(
        through cutoff: Int64? = nil,
        reprojectAfterOverlapRepair: Bool = false
    ) {
        let fixedCutoff = cutoff ?? inbox?.rangeEnd ?? Int64(Date().timeIntervalSince1970)
        guard canReplaceInbox else {
            if let deferredInboxReload {
                self.deferredInboxReload = deferredInboxReload.merging(
                    cutoff: fixedCutoff,
                    reprojectAfterOverlapRepair: reprojectAfterOverlapRepair
                )
            } else {
                deferredInboxReload = PendingReviewDeferredInboxReload(
                    cutoff: fixedCutoff,
                    reprojectAfterOverlapRepair: reprojectAfterOverlapRepair
                )
            }
            return
        }
        loadInbox(
            through: fixedCutoff,
            reprojectAfterOverlapRepair: reprojectAfterOverlapRepair
        )
    }

    private func reconcileDeferredInboxReload(loadedCutoff: Int64) {
        guard let deferredInboxReload,
              deferredInboxReload.cutoff <= loadedCutoff else {
            return
        }
        self.deferredInboxReload = nil
    }

    private var selectedBlocks: [ReviewInboxBlock] {
        guard let inbox else { return [] }
        return inbox.blocks
            .filter { selectedBlockIDs.contains($0.id) }
            .sorted {
                if $0.startTime == $1.startTime { return $0.id < $1.id }
                return $0.startTime < $1.startTime
            }
    }

    private var canMergeSelectedBlocks: Bool {
        PendingReviewMergeGate.canMerge(
            selectedBlockCount: selectedBlockIDs.count,
            blocks: selectedBlocks
        )
    }

    private var mergeSelectionNeedsAttention: Bool {
        selectedBlockIDs.count >= 2 && !canMergeSelectedBlocks
    }

    private func presentMergeSheet() {
        guard canMergeSelectedBlocks,
              !reviewEditingDisabled,
              !isApplyingStructuralEdit,
              !hasUncommittedBlockEdits else {
            return
        }
        mergeSheetStatus = nil
        showsMergeSheet = true
    }

    private func presentSplitSheet(for block: ReviewInboxBlock) {
        guard !reviewEditingDisabled,
              !isApplyingStructuralEdit,
              !hasUncommittedBlockEdits else {
            return
        }
        splitSheetStatus = nil
        splitTarget = block
    }

    private func presentBoundarySheet(for block: ReviewInboxBlock) {
        guard !reviewEditingDisabled,
              !isApplyingStructuralEdit,
              !hasUncommittedBlockEdits else {
            return
        }
        boundaryTarget = block
    }

    private func boundaryWindow(for block: ReviewInboxBlock) -> PendingReviewBoundaryWindow {
        PendingReviewBoundaryWindow.make(
            block: block,
            blocks: inbox?.blocks ?? [block],
            rangeStart: inbox?.rangeStart ?? block.startTime,
            rangeEnd: inbox?.rangeEnd ?? block.endTime,
            checkpoint: inbox?.checkpoint
        )
    }

    private func toggleSelection(_ id: Int64) {
        guard !reviewEditingDisabled else { return }
        if selectedBlockIDs.contains(id) {
            selectedBlockIDs.remove(id)
        } else {
            selectedBlockIDs.insert(id)
        }
    }

    private func split(_ block: ReviewInboxBlock, at date: Date) {
        guard !reviewEditingDisabled, !isApplyingStructuralEdit else { return }
        splitSheetStatus = nil
        isApplyingStructuralEdit = true
        DatabaseService.shared.splitWorkBlock(
            workBlockID: block.id,
            at: Int64(date.timeIntervalSince1970),
            expectedBoundary: WorkBlockBoundaryExpectation(
                workBlockId: block.id,
                startTime: block.unclippedStartTime,
                endTime: block.unclippedEndTime
            )
        ) { result in
            DispatchQueue.main.async {
                isApplyingStructuralEdit = false
                switch result {
                case .success:
                    splitTarget = nil
                    splitSheetStatus = nil
                    selectedBlockIDs.remove(block.id)
                    statusMessage = StatusMessage(text: L("pending_review.split.saved"), isError: false)
                    loadInbox()
                case .failure(let error):
                    if PendingReviewStructuralEditRecovery.shouldReload(after: error) {
                        loadInbox()
                    }
                    splitSheetStatus = StatusMessage(
                        text: UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Split pending work block failed",
                            category: "review"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private func mergeSelectedBlocks(title: String, tagChoice: PendingReviewTagChoice) {
        guard !reviewEditingDisabled, !isApplyingStructuralEdit else { return }
        let blocks = selectedBlocks
        guard PendingReviewMergeGate.canMerge(
            selectedBlockCount: selectedBlockIDs.count,
            blocks: blocks
        ) else {
            mergeSheetStatus = StatusMessage(
                text: L("pending_review.merge.selection_not_continuous"),
                isError: true
            )
            return
        }
        let tagMode: WorkBlockTagOverrideMode
        let userTagID: Int64?
        switch tagChoice {
        case .automatic:
            tagMode = .inherit
            userTagID = nil
        case .noTag:
            tagMode = .cleared
            userTagID = nil
        case .tag(let tagID):
            tagMode = .set
            userTagID = tagID
        }

        mergeSheetStatus = nil
        isApplyingStructuralEdit = true
        DatabaseService.shared.mergeWorkBlocks(
            workBlockIDs: blocks.map(\.id),
            input: WorkBlockMergeInput(userTitle: title, tagMode: tagMode, userTagId: userTagID),
            expectedBoundaries: blocks.map {
                WorkBlockBoundaryExpectation(
                    workBlockId: $0.id,
                    startTime: $0.unclippedStartTime,
                    endTime: $0.unclippedEndTime
                )
            }
        ) { result in
            DispatchQueue.main.async {
                isApplyingStructuralEdit = false
                switch result {
                case .success:
                    showsMergeSheet = false
                    mergeSheetStatus = nil
                    selectedBlockIDs.removeAll()
                    statusMessage = StatusMessage(text: L("pending_review.merge.saved"), isError: false)
                    loadInbox()
                case .failure(let error):
                    if PendingReviewStructuralEditRecovery.shouldReload(after: error) {
                        loadInbox()
                    }
                    mergeSheetStatus = StatusMessage(
                        text: UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Merge pending work blocks failed",
                            category: "review"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private func applyBatchCategory() {
        guard !reviewEditingDisabled,
              !isApplyingStructuralEdit,
              !hasUncommittedBlockEdits else { return }
        let blocks = selectedBlocks
        guard !blocks.isEmpty, blocks.count == selectedBlockIDs.count else { return }

        let tagMode: WorkBlockTagOverrideMode
        let userTagID: Int64?
        switch batchTagChoice {
        case .automatic:
            tagMode = .inherit
            userTagID = nil
        case .noTag:
            tagMode = .cleared
            userTagID = nil
        case .tag(let tagID):
            tagMode = .set
            userTagID = tagID
        }

        let targetName = batchCategoryTargetName
        isApplyingStructuralEdit = true
        DatabaseService.shared.setWorkBlockTagOverrides(
            workBlockIDs: blocks.map(\.id),
            tagMode: tagMode,
            userTagId: userTagID
        ) { result in
            DispatchQueue.main.async {
                isApplyingStructuralEdit = false
                switch result {
                case .success(let updatedCount):
                    selectedBlockIDs.removeAll()
                    statusMessage = StatusMessage(
                        text: String(
                            format: L("pending_review.batch.saved"),
                            updatedCount,
                            targetName
                        ),
                        isError: false
                    )
                    loadInbox()
                case .failure(let error):
                    statusMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Batch categorize pending work blocks failed",
                            category: "review"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private var batchCategoryTargetName: String {
        switch batchTagChoice {
        case .automatic:
            return L("pending_review.batch.auto")
        case .noTag:
            return L("pending_review.batch.no_tag")
        case .tag(let tagID):
            return tags.first(where: { $0.id == tagID })?.name
                ?? L("pending_review.batch.no_tag")
        }
    }

    private func saveOverride(
        for block: ReviewInboxBlock,
        title: String,
        tagID: Int64?,
        startTime: Int64? = nil,
        endTime: Int64? = nil,
        usesObservedTimes: Bool = false,
        coordinatesParentState: Bool = true,
        onSuccess: (() -> Void)? = nil,
        onFailure: ((StatusMessage) -> Void)? = nil
    ) {
        let deliverFailure: (StatusMessage) -> Void = { failure in
            if let onFailure {
                onFailure(failure)
            } else {
                statusMessage = failure
            }
        }
        guard !reviewEditingDisabled else {
            deliverFailure(StatusMessage(
                text: L("pending_review.boundary.preview_changed"),
                isError: true
            ))
            return
        }
        let normalizedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedTitle.isEmpty else {
            deliverFailure(StatusMessage(
                text: L("pending_review.block.title_required"),
                isError: true
            ))
            return
        }

        let tagMode: WorkBlockTagOverrideMode
        let overrideTagID: Int64?
        if tagID == block.inferredTagId {
            tagMode = .inherit
            overrideTagID = nil
        } else if let tagID {
            tagMode = .set
            overrideTagID = tagID
        } else {
            tagMode = .cleared
            overrideTagID = nil
        }

        let submittedBoundary = usesObservedTimes
            ? PendingReviewBoundarySubmission.observed(block: block)
            : PendingReviewBoundarySubmission.make(
                block: block,
                submittedStart: startTime ?? block.startTime,
                submittedEnd: endTime ?? block.endTime
            )
        let preserveCurrentStart = !usesObservedTimes
            && (startTime == nil || startTime == block.startTime)
        let preserveCurrentEnd = !usesObservedTimes
            && (endTime == nil || endTime == block.endTime)
        let effectiveStart = submittedBoundary.startTime
        let effectiveEnd = submittedBoundary.endTime
        guard effectiveEnd > effectiveStart else {
            deliverFailure(StatusMessage(
                text: L("pending_review.boundary.invalid"),
                isError: true
            ))
            return
        }

        if coordinatesParentState {
            guard !savingBlockIDs.contains(block.id) else { return }
            savingBlockIDs.insert(block.id)
        }

        let boundaryIntent = PendingReviewBoundaryOverrideIntent.make(
            originalStart: block.unclippedOriginalStartTime,
            originalEnd: block.unclippedOriginalEndTime,
            effectiveStart: effectiveStart,
            effectiveEnd: effectiveEnd
        )
        let override = WorkBlockOverrideInput(
            userTitle: normalizedTitle == block.inferredTitle ? nil : normalizedTitle,
            userStartTime: boundaryIntent.startTime,
            userEndTime: boundaryIntent.endTime,
            tagMode: tagMode,
            userTagId: overrideTagID
        )
        DatabaseService.shared.setWorkBlockOverride(
            workBlockId: block.id,
            override: override,
            preserveCurrentStart: preserveCurrentStart,
            preserveCurrentEnd: preserveCurrentEnd
        ) { result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    if coordinatesParentState {
                        savingBlockIDs.remove(block.id)
                        // This exact draft is now durable. Clearing only its parent
                        // dirty marker lets another row keep ownership of its local
                        // draft until every protected edit is resolved.
                        dirtyBlockIDs.remove(block.id)
                        statusMessage = StatusMessage(
                            text: L("pending_review.block.saved"),
                            isError: false
                        )
                    }
                    if let onSuccess {
                        // Modal callers refresh from their sheet onDismiss so
                        // parent data is not replaced during the exit animation.
                        onSuccess()
                    } else {
                        reloadInboxWhenDraftsAreSafe(
                            reprojectAfterOverlapRepair: true
                        )
                    }
                case .failure(let error):
                    if coordinatesParentState {
                        savingBlockIDs.remove(block.id)
                    }
                    let failure = StatusMessage(
                        text: UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Save pending work-block override failed",
                            category: "review"
                        ),
                        isError: true
                    )
                    deliverFailure(failure)
                }
            }
        }
    }

    private func createManualBlock(start: Date, end: Date, title: String, tagID: Int64?) {
        guard !reviewEditingDisabled,
              !isRepairingPendingOverlap,
              !hasUncommittedBlockEdits else {
            manualBlockSaveStatus = StatusMessage(
                text: L("pending_review.manual.review_changed"),
                isError: true
            )
            return
        }
        guard !isCreatingManualBlock else { return }

        let submissionID = UUID()
        manualBlockSubmissionID = submissionID
        manualBlockSaveStatus = nil
        isCreatingManualBlock = true
        DatabaseService.shared.createManualWorkBlock(
            startTime: Int64(start.timeIntervalSince1970),
            endTime: Int64(end.timeIntervalSince1970),
            title: title,
            tagId: tagID
        ) { result in
            DispatchQueue.main.async {
                guard manualBlockSubmissionID == submissionID else { return }
                manualBlockSubmissionID = nil
                isCreatingManualBlock = false
                switch result {
                case .success:
                    showsManualBlockSheet = false
                    manualBlockSaveStatus = nil
                    completedReviewFocus = nil
                    statusMessage = StatusMessage(text: L("pending_review.manual.saved"), isError: false)
                    refreshProjection()
                case .failure(let error):
                    let message: String
                    if let reviewError = error as? ReviewDomainError,
                       case .reviewedRangeIsFrozen = reviewError {
                        AppLogger.log(
                            "Create manual pending work block rejected a reviewed range",
                            category: "review"
                        )
                        message = L("pending_review.manual.reviewed_range")
                    } else if error as? ReviewDomainError == .pendingWorkBlocksOverlap {
                        AppLogger.log(
                            "Create manual pending work block found a newer occupied range",
                            category: "review"
                        )
                        message = L("pending_review.manual.overlap_changed")
                        refreshProjection()
                    } else {
                        message = UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Create manual pending work block failed",
                            category: "review"
                        )
                    }
                    manualBlockSaveStatus = StatusMessage(
                        text: message,
                        isError: true
                    )
                }
            }
        }
    }

    private func completeReview() {
        guard canCompleteReview, let inbox else { return }
        isCompletingReview = true
        ReviewCompletionService.shared.completeReview(
            reviewedInbox: inbox,
            overallNote: reviewNote
        ) { result in
            DispatchQueue.main.async {
                isCompletingReview = false
                switch result {
                case .success(let completionResult):
                    reviewNote = ""
                    recoveryState = .ready
                    let snapshot = completionResult.snapshot.snapshot
                    completedReviewFocus = TimelineFocusRange(
                        title: L("pending_review.complete.focus_title"),
                        startTime: snapshot.rangeStart,
                        endTime: snapshot.rangeEnd,
                        source: .savedReview
                    )
                    statusMessage = StatusMessage(text: L("pending_review.complete.saved"), isError: false)
                    refreshProjection()
                case .failure(let error):
                    if error as? ReviewDomainError == .reviewInboxChanged {
                        statusMessage = nil
                        recoveryState = .refreshingChangedReview
                        refreshProjection(recoveringFromChangedReview: true)
                    } else {
                        statusMessage = StatusMessage(
                            text: UserFacingErrorMessage.loggedMessage(
                                for: error,
                                context: "Complete Pending Review failed",
                                category: "review"
                            ),
                            isError: true
                        )
                    }
                }
            }
        }
    }

    fileprivate static func durationText(_ seconds: Int64) -> String {
        TimeText.duration(seconds, compact: true)
    }

    private static func noteRangeText(_ note: ReviewInboxNote) -> String {
        let start = Date(timeIntervalSince1970: TimeInterval(note.startTime))
        guard let endTime = note.endTime else {
            let formatter = AppLanguageManager.shared.makeDateFormatter()
            formatter.dateStyle = .medium
            formatter.timeStyle = .short
            return TimeText.instant(start, using: formatter)
        }
        return TimeText.interval(
            from: start,
            to: Date(timeIntervalSince1970: TimeInterval(endTime)),
            using: AppLanguageManager.shared.makeDateIntervalFormatter()
        )
    }
}

private struct PendingReviewDayGroup: Identifiable {
    let day: Date
    let blocks: [ReviewInboxBlock]

    var id: String { ReportService.dayKey(for: day) }
    var title: String {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .full
        formatter.timeStyle = .none
        return formatter.string(from: day)
    }
}

private struct PendingReviewGapRow: View {
    let seconds: Int64

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "ellipsis")
                .foregroundStyle(DesignSystem.Colors.secondaryText)
            Text(String(format: L("pending_review.gap.prompt"), PendingReviewView.durationText(seconds)))
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
            Spacer()
            Text("pending_review.gap.optional")
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, DesignSystem.Spacing.md)
        .accessibilityIdentifier("pendingReview.gap")
    }
}

private struct PendingReviewBlockRow: View {
    let block: ReviewInboxBlock
    let tags: [TagRow]
    let evidenceRevision: String
    let isSelectedForMerge: Bool
    let isSaving: Bool
    let interactionDisabled: Bool
    let isOverlapRecoveryMode: Bool
    let requiresBoundaryRepair: Bool
    let structuralActionsDisabled: Bool
    let onToggleSelection: () -> Void
    let onEditBoundary: () -> Void
    let onSplit: () -> Void
    let onDraftStateChange: (Bool) -> Void
    let onSave: (String, Int64?) -> Void

    @State private var title: String
    @State private var tagID: Int64?

    init(
        block: ReviewInboxBlock,
        tags: [TagRow],
        evidenceRevision: String,
        isSelectedForMerge: Bool,
        isSaving: Bool,
        interactionDisabled: Bool,
        isOverlapRecoveryMode: Bool,
        requiresBoundaryRepair: Bool,
        structuralActionsDisabled: Bool,
        onToggleSelection: @escaping () -> Void,
        onEditBoundary: @escaping () -> Void,
        onSplit: @escaping () -> Void,
        onDraftStateChange: @escaping (Bool) -> Void,
        onSave: @escaping (String, Int64?) -> Void
    ) {
        self.block = block
        self.tags = tags
        self.evidenceRevision = evidenceRevision
        self.isSelectedForMerge = isSelectedForMerge
        self.isSaving = isSaving
        self.interactionDisabled = interactionDisabled
        self.isOverlapRecoveryMode = isOverlapRecoveryMode
        self.requiresBoundaryRepair = requiresBoundaryRepair
        self.structuralActionsDisabled = structuralActionsDisabled
        self.onToggleSelection = onToggleSelection
        self.onEditBoundary = onEditBoundary
        self.onSplit = onSplit
        self.onDraftStateChange = onDraftStateChange
        self.onSave = onSave
        _title = State(initialValue: block.title)
        _tagID = State(initialValue: block.tagId)
    }

    private var sourceLabel: String {
        guard block.source == .manual else { return L("pending_review.source.automatic") }
        return L(block.evidenceCount == 0 ? "pending_review.evidence.manual" : "pending_review.source.manual")
    }

    var body: some View {
        JournalRow(highlighted: isSelectedForMerge) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                AdaptiveRow(leadingWidth: 340, spacing: 15, alignTop: true) {
                    HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                        Button(action: onToggleSelection) {
                            Image(systemName: isSelectedForMerge ? "checkmark.circle.fill" : "circle")
                                .font(.title3)
                                .foregroundStyle(isSelectedForMerge ? DesignSystem.Colors.accentSkyBlue : DesignSystem.Colors.mutedText)
                                .frame(width: 24, height: 24)
                        }
                        .buttonStyle(SubtleButtonStyle())
                        .accessibilityAddTraits(isSelectedForMerge ? [.isSelected] : [])
                        .disabled(interactionDisabled || isOverlapRecoveryMode)
                        .help(L(isSelectedForMerge ? "pending_review.selection.remove" : "pending_review.selection.add"))
                        .accessibilityLabel(L(isSelectedForMerge ? "pending_review.selection.remove" : "pending_review.selection.add"))
                        .accessibilityIdentifier("workBlock.\(block.id).select")

                        SessionTimeLabel(
                            range: TimeText.sessionRange(from: block.startTime, to: block.endTime),
                            seconds: block.durationSeconds
                        )

                        VStack(alignment: .leading, spacing: 8) {
                            TextField("pending_review.block.title_placeholder", text: $title)
                                .textFieldStyle(.roundedBorder)
                                .disabled(isSaving || semanticEditingDisabled)
                                .onSubmit { saveDraft() }
                                .onChange(of: title) { _, _ in notifyDraftState() }
                                .accessibilityIdentifier("workBlock.\(block.id).title")

                            MetadataLine(spacing: 8) {
                                Label(
                                    sourceLabel,
                                    systemImage: block.source == .manual ? "person.fill" : "sparkles"
                                )
                                .font(DesignSystem.Typography.caption)
                                .foregroundStyle(DesignSystem.Colors.secondaryText)

                                if let app = block.primaryAppName, !app.isEmpty {
                                    Text(app)
                                        .font(DesignSystem.Typography.caption)
                                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                                }

                                if block.hasUserOverride {
                                    Label("pending_review.block.edited", systemImage: "pencil")
                                        .font(DesignSystem.Typography.caption)
                                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                                }
                            }
                        }
                    }
                    HStack(spacing: 8) {
                        Picker("pending_review.block.tag", selection: tagSelection) {
                            Text("pending_review.block.no_tag").tag(nil as Int64?)
                            ForEach(tags) { tag in
                                Text(tag.name).tag(Optional(tag.id))
                            }
                        }
                        .labelsHidden()
                        .frame(width: 156)
                        .disabled(isSaving || semanticEditingDisabled)
                        .accessibilityIdentifier("workBlock.\(block.id).tag")

                        Button {
                            saveDraft()
                        } label: {
                            if isSaving {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "checkmark")
                            }
                        }
                        .buttonStyle(.bordered)
                        .disabled(isSaving || semanticEditingDisabled)
                        .help(L("actions.save"))
                        .accessibilityLabel(L("actions.save"))
                        .accessibilityIdentifier("workBlock.\(block.id).save")

                        Button(action: onEditBoundary) {
                            Image(systemName: "clock.arrow.2.circlepath")
                        }
                        .buttonStyle(.bordered)
                        .disabled(
                            isSaving
                                || interactionDisabled
                                || structuralActionsDisabled
                                || (isOverlapRecoveryMode && !requiresBoundaryRepair)
                        )
                        .help(L("pending_review.boundary.action"))
                        .accessibilityLabel(L("pending_review.boundary.action"))
                        .accessibilityIdentifier("workBlock.\(block.id).boundary")

                        Button(action: onSplit) {
                            Image(systemName: "scissors")
                        }
                        .buttonStyle(.bordered)
                        .disabled(
                            block.durationSeconds < 2
                                || isSaving
                                || interactionDisabled
                                || isOverlapRecoveryMode
                                || structuralActionsDisabled
                        )
                        .help(L("pending_review.split.action"))
                        .accessibilityLabel(L("pending_review.split.action"))
                        .accessibilityIdentifier("workBlock.\(block.id).split")
                    }
                }

                if requiresBoundaryRepair {
                    Label(
                        "pending_review.overlap_recovery.block",
                        systemImage: "arrow.left.and.right.circle"
                    )
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.caution)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("workBlock.\(block.id).overlapRecovery")
                }

                if block.evidenceCount > 0 {
                    WorkBlockEvidenceDisclosure(
                        block: block,
                        evidenceRevision: evidenceRevision
                    )
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("workBlock.\(block.id)")
        .onAppear { notifyDraftState() }
        .onChange(of: block) { previousBlock, newBlock in
            let draft = PendingReviewBlockDraft(title: title, tagID: tagID)
            let reconciled = draft.reconciling(previous: previousBlock, updated: newBlock)
            title = reconciled.title
            tagID = reconciled.tagID
            onDraftStateChange(reconciled.isDirty(comparedTo: newBlock))
        }
    }

    private var tagSelection: Binding<Int64?> {
        Binding(
            get: { tagID },
            set: { newValue in
                guard !semanticEditingDisabled, !isSaving else { return }
                tagID = newValue
                notifyDraftState()
                saveDraft(tagID: newValue)
            }
        )
    }

    private func saveDraft() {
        saveDraft(tagID: tagID)
    }

    private func saveDraft(tagID selectedTagID: Int64?) {
        guard !semanticEditingDisabled, !isSaving else { return }
        let normalizedTitle = PendingReviewBlockDraft(title: title, tagID: tagID).normalizedTitle
        if title != normalizedTitle {
            title = normalizedTitle
        }
        onSave(normalizedTitle, selectedTagID)
    }

    private func notifyDraftState(comparedTo persistedBlock: ReviewInboxBlock? = nil) {
        let draft = PendingReviewBlockDraft(title: title, tagID: tagID)
        onDraftStateChange(draft.isDirty(comparedTo: persistedBlock ?? block))
    }

    private var semanticEditingDisabled: Bool {
        interactionDisabled || isOverlapRecoveryMode
    }
}

private final class WorkBlockBoundarySaveGate {
    // Deliberately not @Published. Mutating a reactive busy flag while the
    // macOS DatePickers are hosted in a sheet can create an AttributeGraph
    // feedback loop. The gate still prevents duplicate writes without making
    // the presentation tree depend on the in-flight database operation.
    var isSaving = false
}

private struct WorkBlockBoundarySheet: View {
    let block: ReviewInboxBlock
    let window: PendingReviewBoundaryWindow
    let onSavingChange: (Bool) -> Void
    let onSave: (Date, Date, Bool, @escaping (StatusMessage?) -> Void) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var start: Date
    @State private var end: Date
    @State private var usesObservedTimes = false
    @State private var status: StatusMessage?
    @State private var saveGate = WorkBlockBoundarySaveGate()

    init(
        block: ReviewInboxBlock,
        window: PendingReviewBoundaryWindow,
        onSavingChange: @escaping (Bool) -> Void,
        onSave: @escaping (
            Date,
            Date,
            Bool,
            @escaping (StatusMessage?) -> Void
        ) -> Void
    ) {
        self.block = block
        self.window = window
        self.onSavingChange = onSavingChange
        self.onSave = onSave
        _start = State(initialValue: Date(timeIntervalSince1970: TimeInterval(window.suggestedStart)))
        _end = State(initialValue: Date(timeIntervalSince1970: TimeInterval(window.suggestedEnd)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            Text("pending_review.boundary.title")
                .font(DesignSystem.Typography.title)
            Text(String(format: L("pending_review.boundary.detail"), block.title))
                .font(.callout)
                .foregroundStyle(DesignSystem.Colors.secondaryText)

            if block.hasClippedBoundary {
                Label(
                    "pending_review.boundary.preview_clipped",
                    systemImage: "clock.badge.exclamationmark"
                )
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }

            if window.requiresRecovery {
                Label(
                    "pending_review.boundary.overlap_recovery",
                    systemImage: "exclamationmark.triangle"
                )
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.caution)
                .fixedSize(horizontal: false, vertical: true)
            }

            DatePicker(
                "pending_review.manual.start",
                selection: editableStart,
                in: allowedDateRange,
                displayedComponents: [.date, .hourAndMinute]
            )
            DatePicker(
                "pending_review.manual.end",
                selection: editableEnd,
                in: allowedDateRange,
                displayedComponents: [.date, .hourAndMinute]
            )

            if end <= start {
                Label("pending_review.boundary.invalid", systemImage: "exclamationmark.triangle")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.danger)
            }

            if usesObservedTimes {
                Label(
                    "pending_review.boundary.observed_selected",
                    systemImage: "checkmark.circle"
                )
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            } else if block.hasBoundaryOverride,
                      !window.requiresRecovery,
                      !canUseObservedTimes {
                Label(
                    "pending_review.boundary.observed_unavailable",
                    systemImage: "exclamationmark.triangle"
                )
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            }

            ExportStatusLine(
                status: status,
                accessibilityIdentifier: "workBlock.boundary.status"
            )

            HStack {
                Button("pending_review.boundary.reset") {
                    guard !saveGate.isSaving else { return }
                    start = Date(timeIntervalSince1970: TimeInterval(block.originalStartTime))
                    end = Date(timeIntervalSince1970: TimeInterval(block.originalEndTime))
                    usesObservedTimes = true
                }
                .buttonStyle(.bordered)
                .disabled(!canUseObservedTimes)
                Spacer()
                Button("actions.cancel", role: .cancel) {
                    guard !saveGate.isSaving else { return }
                    dismiss()
                }
                    .keyboardShortcut(.cancelAction)
                Button {
                    guard !saveGate.isSaving else { return }
                    guard hasChanges else {
                        dismiss()
                        return
                    }
                    saveGate.isSaving = true
                    onSavingChange(true)
                    onSave(start, end, usesObservedTimes) { failure in
                        if let failure {
                            saveGate.isSaving = false
                            onSavingChange(false)
                            status = failure
                        } else {
                            // Keep the presentation lock stable while the sheet exits.
                            // Flipping the interactive-dismiss trait and dismissing in
                            // the same update can create an AttributeGraph feedback loop.
                            Task { @MainActor in
                                dismiss()
                            }
                        }
                    }
                } label: {
                    Text("actions.save")
                }
                    .buttonStyle(.borderedProminent)
                    .disabled(end <= start)
                    .accessibilityIdentifier("workBlock.boundary.confirm")
            }
        }
        .padding(DesignSystem.Spacing.xl)
        .frame(width: 500)
        // Keep the presentation trait stable for the lifetime of the sheet.
        // The explicit Cancel action (including Escape) remains available
        // whenever a save is not in flight.
        .interactiveDismissDisabled()
    }

    private var allowedDateRange: ClosedRange<Date> {
        let minimum = Date(timeIntervalSince1970: TimeInterval(window.minimum))
        let maximum = Date(timeIntervalSince1970: TimeInterval(window.maximum))
        return minimum...maximum
    }

    private var editableStart: Binding<Date> {
        Binding(
            get: { start },
            set: {
                start = $0
                usesObservedTimes = false
            }
        )
    }

    private var editableEnd: Binding<Date> {
        Binding(
            get: { end },
            set: {
                end = $0
                usesObservedTimes = false
            }
        )
    }

    private var canUseObservedTimes: Bool {
        PendingReviewObservedBoundaryAvailability.canUse(
            block: block,
            window: window
        )
    }

    private var hasChanges: Bool {
        usesObservedTimes
            || Int64(start.timeIntervalSince1970) != block.startTime
            || Int64(end.timeIntervalSince1970) != block.endTime
    }
}

private struct SplitWorkBlockSheet: View {
    let block: ReviewInboxBlock
    let isSplitting: Bool
    let status: StatusMessage?
    let onCancel: () -> Void
    let onSplit: (Date) -> Void

    @State private var splitDate: Date

    init(
        block: ReviewInboxBlock,
        isSplitting: Bool,
        status: StatusMessage?,
        onCancel: @escaping () -> Void,
        onSplit: @escaping (Date) -> Void
    ) {
        self.block = block
        self.isSplitting = isSplitting
        self.status = status
        self.onCancel = onCancel
        self.onSplit = onSplit
        let midpoint = block.startTime + (block.endTime - block.startTime) / 2
        _splitDate = State(initialValue: Date(timeIntervalSince1970: TimeInterval(midpoint)))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            Text("pending_review.split.title")
                .font(DesignSystem.Typography.title)
            Text(String(format: L("pending_review.split.detail"), block.title))
                .font(.callout)
                .foregroundStyle(DesignSystem.Colors.secondaryText)

            DatePicker(
                "pending_review.split.at",
                selection: $splitDate,
                in: startDate...endDate,
                displayedComponents: [.date, .hourAndMinute]
            )

            if block.durationSeconds > 2 {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                    Text(String(format: L("pending_review.split.precise"), timestampText(splitDate)))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                    Slider(
                        value: Binding(
                            get: { splitDate.timeIntervalSince1970 },
                            set: { splitDate = Date(timeIntervalSince1970: $0) }
                        ),
                        in: TimeInterval(block.startTime + 1)...TimeInterval(block.endTime - 1),
                        step: 1
                    )
                    .accessibilityLabel(L("pending_review.split.at"))
                    .accessibilityValue(timestampText(splitDate))
                    .accessibilityIdentifier("workBlock.split.preciseSlider")
                }
            }

            ExportStatusLine(
                status: status,
                accessibilityIdentifier: "workBlock.split.status"
            )

            HStack {
                Spacer()
                Button("actions.cancel", action: onCancel)
                    .disabled(isSplitting)
                    .keyboardShortcut(.cancelAction)
                Button {
                    onSplit(splitDate)
                } label: {
                    if isSplitting {
                        ProgressActionButtonLabel(L("pending_review.split.splitting"), fillsWidth: false)
                    } else {
                        Text("pending_review.split.action")
                    }
                }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        isSplitting
                            || splitTimestamp <= block.startTime
                            || splitTimestamp >= block.endTime
                    )
                    .accessibilityIdentifier("workBlock.split.confirm")
            }
        }
        .padding(DesignSystem.Spacing.xl)
        .frame(width: 480)
    }

    private var startDate: Date {
        Date(timeIntervalSince1970: TimeInterval(block.startTime))
    }

    private var endDate: Date {
        Date(timeIntervalSince1970: TimeInterval(block.endTime))
    }

    private var splitTimestamp: Int64 {
        Int64(splitDate.timeIntervalSince1970)
    }

    private func timestampText(_ date: Date) -> String {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .medium
        return formatter.string(from: date)
    }
}

private struct MergeWorkBlocksSheet: View {
    let blocks: [ReviewInboxBlock]
    let tags: [TagRow]
    let isMerging: Bool
    let status: StatusMessage?
    let onCancel: () -> Void
    let onMerge: (String, PendingReviewTagChoice) -> Void

    @State private var title: String
    @State private var tagChoice = PendingReviewTagChoice.automatic

    init(
        blocks: [ReviewInboxBlock],
        tags: [TagRow],
        isMerging: Bool,
        status: StatusMessage?,
        onCancel: @escaping () -> Void,
        onMerge: @escaping (String, PendingReviewTagChoice) -> Void
    ) {
        self.blocks = blocks
        self.tags = tags
        self.isMerging = isMerging
        self.status = status
        self.onCancel = onCancel
        self.onMerge = onMerge
        _title = State(initialValue: Self.defaultTitle(blocks))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            Text("pending_review.merge.title")
                .font(DesignSystem.Typography.title)
            Text(String(format: L("pending_review.merge.detail"), blocks.count))
                .font(.callout)
                .foregroundStyle(DesignSystem.Colors.secondaryText)

            TextField("pending_review.block.title_placeholder", text: $title)
                .textFieldStyle(.roundedBorder)
                .disabled(isMerging)
            Picker("pending_review.merge.category", selection: $tagChoice) {
                Text("pending_review.merge.category.shared").tag(PendingReviewTagChoice.automatic)
                Text("pending_review.merge.category.none").tag(PendingReviewTagChoice.noTag)
                ForEach(tags) { tag in
                    Text(tag.name).tag(PendingReviewTagChoice.tag(tag.id))
                }
            }
            .disabled(isMerging)
            .accessibilityIdentifier("workBlock.merge.category")

            if hasMixedTags {
                Label(
                    "pending_review.merge.category.mixed",
                    systemImage: "tag.slash"
                )
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
            }

            Text("pending_review.merge.safety")
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)

            ExportStatusLine(
                status: status,
                accessibilityIdentifier: "workBlock.merge.status"
            )

            HStack {
                Spacer()
                Button("actions.cancel", action: onCancel)
                    .disabled(isMerging)
                    .keyboardShortcut(.cancelAction)
                Button {
                    onMerge(title, tagChoice)
                } label: {
                    if isMerging {
                        ProgressActionButtonLabel(L("pending_review.merge.merging"), fillsWidth: false)
                    } else {
                        Text("pending_review.merge.action")
                    }
                }
                    .buttonStyle(.borderedProminent)
                    .disabled(
                        isMerging
                            || blocks.count < 2
                            || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    )
                    .accessibilityIdentifier("workBlock.merge.confirm")
            }
        }
        .padding(DesignSystem.Spacing.xl)
        .frame(width: 500)
    }

    private static func defaultTitle(_ blocks: [ReviewInboxBlock]) -> String {
        var seen = Set<String>()
        return blocks.compactMap { block in
            seen.insert(block.title).inserted ? block.title : nil
        }
        .joined(separator: " + ")
    }

    private var hasMixedTags: Bool {
        guard let first = blocks.first else { return false }
        return blocks.dropFirst().contains { $0.tagId != first.tagId }
    }
}

private struct WorkBlockEvidenceRefreshKey: Equatable {
    let block: ReviewInboxBlock
    let activityDigest: String
}

private struct WorkBlockEvidenceDisclosure: View {
    let block: ReviewInboxBlock
    let evidenceRevision: String

    @State private var isExpanded = false
    @State private var activities: [ActivityRow] = []
    @State private var isLoading = false
    @State private var errorText: String?
    @State private var loadGeneration = 0

    var body: some View {
        DisclosureGroup(isExpanded: $isExpanded) {
            VStack(alignment: .leading, spacing: 7) {
                if isLoading {
                    ProgressView()
                        .controlSize(.small)
                } else if let errorText {
                    Text(errorText)
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.danger)
                } else {
                    ForEach(activities) { activity in
                        HStack(alignment: .firstTextBaseline, spacing: 10) {
                            Text(Self.timeText(activity.startTime))
                                .font(DesignSystem.Typography.caption.monospacedDigit())
                                .foregroundStyle(DesignSystem.Colors.secondaryText)
                                .fixedSize()
                                .frame(minWidth: 58, alignment: .leading)
                            Text(activity.appName)
                                .font(.caption.weight(.medium))
                            if let title = Self.displayableTitle(activity.windowTitle) {
                                Text(title)
                                    .font(DesignSystem.Typography.caption)
                                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                                    .lineLimit(1)
                                    .help(title)
                            }
                            Spacer()
                        }
                    }
                }
            }
            .padding(.top, 6)
            .padding(.leading, 4)
        } label: {
            Label(
                String(format: L("pending_review.evidence.count"), block.evidenceCount),
                systemImage: "list.bullet.rectangle"
            )
            .font(DesignSystem.Typography.caption)
            .foregroundStyle(DesignSystem.Colors.secondaryText)
        }
        .onChange(of: isExpanded) { _, expanded in
            if expanded, activities.isEmpty, !isLoading {
                load()
            }
        }
        .onChange(of: refreshKey) { _, _ in
            invalidateAndReloadIfNeeded()
        }
        .accessibilityIdentifier("workBlock.evidence")
    }

    private var refreshKey: WorkBlockEvidenceRefreshKey {
        WorkBlockEvidenceRefreshKey(block: block, activityDigest: evidenceRevision)
    }

    private func invalidateAndReloadIfNeeded() {
        loadGeneration &+= 1
        activities = []
        errorText = nil
        isLoading = false
        if isExpanded {
            load()
        }
    }

    private func load() {
        loadGeneration &+= 1
        let generation = loadGeneration
        isLoading = true
        errorText = nil
        DatabaseService.shared.fetchActivityEvidence(
            workBlockId: block.id,
            rangeStart: block.startTime,
            rangeEnd: block.endTime
        ) { result in
            DispatchQueue.main.async {
                guard generation == loadGeneration else { return }
                isLoading = false
                switch result {
                case .success(let rows): activities = rows
                case .failure(let error):
                    errorText = UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Load pending work-block evidence failed",
                        category: "review"
                    )
                }
            }
        }
    }

    private static func timeText(_ timestamp: Int64) -> String {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("j:mm")
        return TimeText.instant(Date(timeIntervalSince1970: TimeInterval(timestamp)), using: formatter)
    }

    private static func displayableTitle(_ title: String?) -> String? {
        guard let title,
              !title.hasPrefix("sha256:"),
              !title.hasPrefix("length:") else { return nil }
        return title
    }
}

private struct ManualWorkBlockSheet: View {
    let tags: [TagRow]
    let isSaving: Bool
    let saveStatus: StatusMessage?
    let earliestAllowed: Date?
    let suggestionRangeStart: Date?
    let occupiedRanges: [Range<Int64>]
    let onCancel: () -> Void
    let onSave: (Date, Date, String, Int64?) -> Void

    @State private var start: Date
    @State private var end: Date
    @State private var title = ""
    @State private var tagID: Int64?
    @FocusState private var isTitleFocused: Bool

    init(
        tags: [TagRow],
        isSaving: Bool,
        saveStatus: StatusMessage?,
        earliestAllowed: Date?,
        suggestionRangeStart: Date?,
        occupiedRanges: [Range<Int64>],
        onCancel: @escaping () -> Void,
        onSave: @escaping (Date, Date, String, Int64?) -> Void
    ) {
        self.tags = tags
        self.isSaving = isSaving
        self.saveStatus = saveStatus
        self.earliestAllowed = earliestAllowed
        self.suggestionRangeStart = suggestionRangeStart
        self.occupiedRanges = occupiedRanges
        self.onCancel = onCancel
        self.onSave = onSave

        let now = Date()
        let defaultStart = now.addingTimeInterval(-3600)
        let pickerEarliest = earliestAllowed.map { min($0, now) }
        let suggestion = ManualWorkBlockSuggestion.latestAvailable(
            now: Int64(now.timeIntervalSince1970),
            searchStart: (pickerEarliest ?? suggestionRangeStart).map {
                Int64($0.timeIntervalSince1970)
            },
            occupiedRanges: occupiedRanges
        )
        _start = State(initialValue: suggestion.map {
            Date(timeIntervalSince1970: TimeInterval($0.start))
        } ?? max(defaultStart, pickerEarliest ?? defaultStart))
        _end = State(initialValue: suggestion.map {
            Date(timeIntervalSince1970: TimeInterval($0.end))
        } ?? now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            HStack(spacing: 13) {
                JournalVignette.watch.image(side: 58)
                VStack(alignment: .leading, spacing: 6) {
                    Text("pending_review.manual.title")
                        .font(DesignSystem.Typography.title)
                        .foregroundStyle(DesignSystem.Colors.primaryText)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityIdentifier("manualBlock.heading")
                    Text("pending_review.manual.detail")
                        .font(DesignSystem.Typography.caption)
                        .lineSpacing(2)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                }
            }

            TextField("pending_review.manual.title_placeholder", text: $title)
                .textFieldStyle(.roundedBorder)
                .controlSize(.large)
                .focused($isTitleFocused)
                .disabled(isSaving)
                .accessibilityIdentifier("manualBlock.title")

            Grid(alignment: .leading, horizontalSpacing: 20, verticalSpacing: 12) {
                GridRow {
                    Text("pending_review.manual.start").fontWeight(.medium).accessibilityHidden(true)
                    DatePicker("pending_review.manual.start", selection: $start, in: allowedDateRange)
                        .labelsHidden()
                }
                GridRow {
                    Text("pending_review.manual.end").fontWeight(.medium).accessibilityHidden(true)
                    DatePicker("pending_review.manual.end", selection: $end, in: allowedDateRange)
                        .labelsHidden()
                }
                GridRow {
                    Text("pending_review.block.tag").fontWeight(.medium).accessibilityHidden(true)
                    Picker("pending_review.block.tag", selection: $tagID) {
                        Text("pending_review.block.no_tag").tag(nil as Int64?)
                        ForEach(tags) { tag in
                            Text(tag.name).tag(Optional(tag.id))
                        }
                    }
                    .labelsHidden()
                    .frame(maxWidth: 270, alignment: .leading)
                }
            }
            .disabled(isSaving)

            if end > Date() {
                Label("pending_review.manual.future_invalid", systemImage: "exclamationmark.triangle")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.danger)
            } else if end <= start {
                Label("pending_review.manual.range_invalid", systemImage: "exclamationmark.triangle")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.danger)
            } else if overlapsExistingBlock {
                Label("pending_review.manual.overlap_invalid", systemImage: "exclamationmark.triangle")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.danger)
            }

            if earliestAllowed.map({ $0 > Date() }) == true {
                Label("pending_review.manual.clock_invalid", systemImage: "clock.badge.exclamationmark")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.danger)
            } else if earliestAllowed != nil {
                Label("pending_review.manual.after_checkpoint", systemImage: "clock.badge.checkmark")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
            }

            StatusBannerView(
                status: saveStatus,
                accessibilityIdentifier: "manualBlock.saveStatus"
            )

            Divider()
            HStack {
                Spacer()
                Button("actions.cancel", action: onCancel)
                    .disabled(isSaving)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("manualBlock.cancel")
                Button {
                    guard ManualWorkBlockSubmissionGate.canSubmit(
                        title: title,
                        start: start,
                        end: end,
                        now: Date(),
                        isSaving: isSaving,
                        earliestAllowed: earliestAllowed,
                        occupiedRanges: occupiedRanges
                    ) else { return }
                    onSave(start, end, title, tagID)
                } label: {
                    if isSaving {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("pending_review.manual.saving")
                        }
                    } else {
                        Text("actions.save")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(!ManualWorkBlockSubmissionGate.canSubmit(
                    title: title,
                    start: start,
                    end: end,
                    now: Date(),
                    isSaving: isSaving,
                    earliestAllowed: earliestAllowed,
                    occupiedRanges: occupiedRanges
                ))
                .accessibilityLabel(
                    L(isSaving ? "pending_review.manual.saving" : "actions.save")
                )
                .accessibilityIdentifier("manualBlock.save")
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DesignSystem.Spacing.xl)
        .frame(width: 480)
        .background(DesignSystem.Colors.paper)
        .onAppear { isTitleFocused = true }
    }

    private var allowedDateRange: ClosedRange<Date> {
        let now = Date()
        return min(earliestAllowed ?? .distantPast, now)...now
    }

    private var overlapsExistingBlock: Bool {
        let startTimestamp = Int64(start.timeIntervalSince1970)
        let endTimestamp = Int64(end.timeIntervalSince1970)
        return occupiedRanges.contains { range in
            startTimestamp < range.upperBound && endTimestamp > range.lowerBound
        }
    }
}
