import SwiftUI

struct ReviewRevisionHistorySheet: View {
    let snapshotID: Int64

    @Environment(\.dismiss) private var dismiss
    @State private var history: [ReviewSnapshotDetail] = []
    @State private var isLoading = true
    @State private var errorText: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("review_history.title")
                        .font(DesignSystem.Typography.title)
                        .accessibilityAddTraits(.isHeader)
                    Text("review_history.subtitle")
                        .font(.body)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                }
                Spacer()
                Button("actions.close") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("reviewHistory.close")
            }
            .padding(DesignSystem.Spacing.xl)

            Divider()

            Group {
                if isLoading {
                    ProgressView("review_history.loading")
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .accessibilityIdentifier("reviewHistory.loading")
                } else if let errorText {
                    RecoverableContentUnavailableView(
                        title: "review_history.error",
                        message: errorText,
                        accessibilityIdentifier: "reviewHistory.error",
                        retryAccessibilityIdentifier: "reviewHistory.retry",
                        onRetry: load
                    )
                } else if history.isEmpty {
                    ContentUnavailableView(
                        "review_history.empty.title",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("review_history.empty.detail")
                    )
                    .accessibilityIdentifier("reviewHistory.empty")
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                            ForEach(Array(history.enumerated()), id: \.element.snapshot.id) { index, detail in
                                revisionCard(
                                    detail,
                                    ordinal: index + 1,
                                    isCurrent: index == history.count - 1
                                )
                            }
                        }
                        .padding(DesignSystem.Spacing.xl)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(minWidth: 720, idealWidth: 820, minHeight: 520, idealHeight: 640)
        .background(DesignSystem.Colors.paper)
        .onAppear { load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reviewHistory.sheet")
    }

    private func revisionCard(
        _ detail: ReviewSnapshotDetail,
        ordinal: Int,
        isCurrent: Bool
    ) -> some View {
        SectionCard {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(String(format: L("review_history.revision"), ordinal))
                            .font(.headline)
                        Text(completedText(detail.snapshot.completedAt))
                            .font(DesignSystem.Typography.caption)
                            .foregroundStyle(DesignSystem.Colors.secondaryText)
                    }
                    Spacer()
                    Label(
                        isCurrent ? L("review_history.current") : L("review_history.superseded"),
                        systemImage: isCurrent ? "checkmark.seal.fill" : "clock.arrow.circlepath"
                    )
                    .font(DesignSystem.Typography.caption.weight(.medium))
                    .foregroundStyle(isCurrent ? Color.green : Color.secondary)
                }

                if let note = detail.snapshot.overallNote, !note.isEmpty {
                    Text(note)
                        .font(.body)
                        .textSelection(.enabled)
                }

                Divider()

                ForEach(detail.blocks) { block in
                    HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.md) {
                        Text(timeRange(block.startTime, block.endTime))
                            .font(DesignSystem.Typography.caption.monospacedDigit())
                            .frame(width: 92, alignment: .leading)
                        Text(block.title)
                            .font(.callout.weight(.medium))
                            .textSelection(.enabled)
                        if let tagName = block.tagName {
                            Label(tagName, systemImage: "tag")
                                .font(DesignSystem.Typography.caption)
                                .foregroundStyle(DesignSystem.Colors.secondaryText)
                        }
                        Spacer()
                    }
                }

                if detail.snapshot.notesCaptureVersion == nil {
                    Label(
                        "review_history.notes.legacy_unavailable",
                        systemImage: "note.text"
                    )
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                } else if !detail.notes.isEmpty {
                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                        Text("review_history.notes")
                            .font(.subheadline.weight(.semibold))
                        ForEach(detail.notes) { note in
                            HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.md) {
                                Text(noteTimeRange(note))
                                    .font(DesignSystem.Typography.caption.monospacedDigit())
                                    .frame(width: 92, alignment: .leading)
                                Text(note.text)
                                    .font(.body)
                                    .textSelection(.enabled)
                                Label(
                                    note.kind == .point
                                        ? L("timeline.review_notes.point")
                                        : L("timeline.review_notes.interval"),
                                    systemImage: note.kind == .point ? "note.text" : "timer"
                                )
                                .font(DesignSystem.Typography.caption)
                                .foregroundStyle(DesignSystem.Colors.secondaryText)
                                Spacer()
                            }
                            .accessibilityIdentifier(
                                "reviewHistory.snapshot.\(detail.snapshot.id).note.\(note.ordinal)"
                            )
                        }
                    }
                }

                if detail.snapshot.evidenceDeletedAt != nil {
                    Label("timeline.work_blocks.evidence_deleted", systemImage: "trash")
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reviewHistory.snapshot.\(detail.snapshot.id)")
    }

    private func load() {
        isLoading = true
        errorText = nil
        DatabaseService.shared.fetchReviewRevisionHistory(snapshotID: snapshotID) { result in
            DispatchQueue.main.async {
                isLoading = false
                switch result {
                case .success(let loaded):
                    history = loaded
                case .failure(let error):
                    errorText = UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Load review revision history failed",
                        category: "review"
                    )
                }
            }
        }
    }

    private func completedText(_ timestamp: Int64) -> String {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return String(
            format: L("review_history.completed"),
            formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
        )
    }

    private func timeRange(_ start: Int64, _ end: Int64) -> String {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("j:mm")
        return "\(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(start))))–\(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(end))))"
    }

    private func noteTimeRange(_ note: ReviewSnapshotNoteRow) -> String {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("j:mm")
        let start = formatter.string(
            from: Date(timeIntervalSince1970: TimeInterval(note.startTime))
        )
        guard let endTime = note.endTime else { return start }
        return "\(start)–\(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(endTime))))"
    }
}
