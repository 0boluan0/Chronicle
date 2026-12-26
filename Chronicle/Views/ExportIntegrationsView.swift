//
//  ExportIntegrationsView.swift
//  Chronicle
//

import AppKit
import SwiftUI

nonisolated enum ReviewSnapshotOperationKind: Equatable, Sendable {
    case export
    case deleteEvidence
}

nonisolated struct ReviewSnapshotOperationTicket: Equatable, Sendable {
    let id: UUID
    let snapshotID: Int64
    let kind: ReviewSnapshotOperationKind
}

/// Makes plaintext export and evidence deletion mutually exclusive and binds each completion to
/// the operation that started it.
nonisolated struct ReviewSnapshotOperationState: Equatable, Sendable {
    private(set) var activeTicket: ReviewSnapshotOperationTicket?

    var isRunning: Bool {
        activeTicket != nil
    }

    mutating func begin(
        snapshotID: Int64,
        kind: ReviewSnapshotOperationKind,
        id: UUID = UUID()
    ) -> ReviewSnapshotOperationTicket? {
        guard activeTicket == nil else { return nil }
        let ticket = ReviewSnapshotOperationTicket(id: id, snapshotID: snapshotID, kind: kind)
        activeTicket = ticket
        return ticket
    }

    mutating func finish(ticket: ReviewSnapshotOperationTicket) -> Bool {
        guard activeTicket?.id == ticket.id else { return false }
        activeTicket = nil
        return true
    }
}

nonisolated enum ReportNotesDraftProtection {
    static func resolve(
        dailyNotes: String,
        weeklyNotes: String,
        workspaceProtection: DashboardDepartureProtection = .clean,
        snapshotOperationIsRunning: Bool = false,
        evidenceDeletionConfirmationIsPresented: Bool = false
    ) -> DashboardDepartureProtection {
        let hasUnsavedNotes = [dailyNotes, weeklyNotes].contains { notes in
            !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return DashboardDepartureProtection(
            hasUnsavedChanges: hasUnsavedNotes || workspaceProtection.hasUnsavedChanges,
            hasPresentedEditor: workspaceProtection.hasPresentedEditor
                || evidenceDeletionConfirmationIsPresented,
            isBusy: workspaceProtection.isBusy || snapshotOperationIsRunning
        )
    }
}

struct ExportIntegrationsView: View {
    private enum Mode: String, CaseIterable, Identifiable {
        case reviewedMarkdown
        case formatsAndTemplates
        var id: String { rawValue }
    }

    @ObservedObject private var settings = ReportSettings.shared
    private let focusRequestGeneration: Int
    private let onDepartureProtectionChange: (DashboardDepartureProtection) -> Void
    @State private var mode: Mode = .reviewedMarkdown
    @State private var snapshots: [ReviewSnapshotRow] = []
    @State private var isLoading = true
    @State private var snapshotLoadError: String?
    @State private var snapshotOperationState = ReviewSnapshotOperationState()
    @State private var evidenceDeletionCandidate: ReviewSnapshotRow?
    @State private var showsEvidenceDeletionConfirmation = false
    @State private var acknowledgesPlaintext = false
    @State private var statusMessage: StatusMessage?
    @State private var folderStatus: StatusMessage?
    @State private var exportRecords: [ExportRecord] = []
    @State private var isLoadingExportHistory = true
    @State private var exportHistoryLoadError: String?
    @State private var exportHistorySearchText = ""
    @State private var historyActionStatus: StatusMessage?
    @State private var managedBlockStatus: StatusMessage?
    @State private var dailyReportNotes = ""
    @State private var weeklyReportNotes = ""
    @State private var reportWorkspaceProtection = DashboardDepartureProtection.clean

    init(
        focusRequestGeneration: Int = 0,
        onDepartureProtectionChange: @escaping (DashboardDepartureProtection) -> Void = { _ in }
    ) {
        self.focusRequestGeneration = focusRequestGeneration
        self.onDepartureProtectionChange = onDepartureProtectionChange
    }

    private var exportingSnapshotID: Int64? {
        guard snapshotOperationState.activeTicket?.kind == .export else { return nil }
        return snapshotOperationState.activeTicket?.snapshotID
    }

    private var deletingEvidenceSnapshotID: Int64? {
        guard snapshotOperationState.activeTicket?.kind == .deleteEvidence else { return nil }
        return snapshotOperationState.activeTicket?.snapshotID
    }

    private var departureProtection: DashboardDepartureProtection {
        ReportNotesDraftProtection.resolve(
            dailyNotes: dailyReportNotes,
            weeklyNotes: weeklyReportNotes,
            workspaceProtection: reportWorkspaceProtection,
            snapshotOperationIsRunning: snapshotOperationState.isRunning,
            evidenceDeletionConfirmationIsPresented: showsEvidenceDeletionConfirmation
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, DesignSystem.Spacing.xl)
                .padding(.top, DesignSystem.Spacing.xl)
                .padding(.bottom, DesignSystem.Spacing.md)

            Divider()

            switch mode {
            case .reviewedMarkdown:
                markdownWorkspace
            case .formatsAndTemplates:
                ExportFormatsAndTemplatesView(
                    dailyNotes: $dailyReportNotes,
                    weeklyNotes: $weeklyReportNotes
                ) { protection in
                    reportWorkspaceProtection = protection
                }
            }
        }
        .background(DesignSystem.Colors.paper)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("integrations.page")
        .onAppear {
            DispatchQueue.main.async {
                load()
            }
            onDepartureProtectionChange(departureProtection)
        }
        .onChange(of: departureProtection) { _, protection in
            onDepartureProtectionChange(protection)
        }
        .onChange(of: focusRequestGeneration) { _, _ in
            mode = .formatsAndTemplates
        }
        .alert(
            "integrations.evidence.delete.title",
            isPresented: $showsEvidenceDeletionConfirmation,
            presenting: evidenceDeletionCandidate
        ) { snapshot in
            Button("actions.cancel", role: .cancel) {}
            Button("integrations.evidence.delete.confirm", role: .destructive) {
                deleteEvidence(snapshot)
            }
        } message: { snapshot in
            Text(String(format: L("integrations.evidence.delete.detail"), Self.rangeText(snapshot)))
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: DesignSystem.Spacing.lg) {
                headerLead
                Spacer(minLength: DesignSystem.Spacing.md)
                headerControls
            }

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                headerLead
                headerControls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var headerLead: some View {
        PageHeading(title: "integrations.title", detail: "integrations.subtitle")
    }

    private var headerControls: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Picker("integrations.mode", selection: $mode) {
                Text("integrations.mode.reviewed_markdown")
                    .tag(Mode.reviewedMarkdown)
                    .accessibilityIdentifier("integrations.mode.reviewedMarkdown")
                Text("integrations.mode.formats_templates")
                    .tag(Mode.formatsAndTemplates)
                    .accessibilityIdentifier("integrations.mode.formatsTemplates")
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .accessibilityIdentifier("integrations.mode")
            .disabled(departureProtection.isBusy || departureProtection.hasPresentedEditor)

            if isLoading || isLoadingExportHistory {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityLabel(L("integrations.loading"))
            }

            Button {
                load()
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.bordered)
            .disabled(isLoading || isLoadingExportHistory)
            .help(L("actions.refresh"))
            .accessibilityLabel(L("actions.refresh"))
            .accessibilityIdentifier("integrations.refresh")
        }
    }

    private var markdownWorkspace: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                folderSection
                plaintextSection
                snapshotsSection
                managedBlockSection
                exportHistorySection
            }
            .padding(DesignSystem.Spacing.xl)
            .frame(maxWidth: 940, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .accessibilityIdentifier("integrations.markdown.scroll")
    }

    private var folderSection: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            AdaptiveRow(leadingWidth: 244) {
                HStack(spacing: 12) {
                    IconWell(systemImage: "folder", tone: .info)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("integrations.folder.title")
                            .font(.headline)
                            .foregroundStyle(DesignSystem.Colors.primaryText)
                            .accessibilityAddTraits(.isHeader)
                        Text(settings.dailyFolderDisplayPath)
                            .font(.body)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .foregroundStyle(DesignSystem.Colors.secondaryText)
                            .textSelection(.enabled)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                HStack(spacing: 8) {
                    Button("integrations.folder.choose") { chooseFolder() }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("integrations.chooseFolder")
                    Button {
                        openDailyFolder()
                    } label: {
                        Image(systemName: "arrow.up.forward.app")
                    }
                    .buttonStyle(.bordered)
                    .disabled(settings.dailyFolderBookmark == nil)
                    .help(L("integrations.history.open"))
                    .accessibilityLabel(L("integrations.history.open"))
                    .accessibilityIdentifier("integrations.openFolder")
                }

            }
            Text("integrations.folder.detail")
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            StatusBannerView(
                status: folderStatus,
                accessibilityIdentifier: "integrations.folder.status"
            )
        }
    }

    private var plaintextSection: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "lock.open")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(DesignSystem.Colors.caution)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 7) {
                Text("integrations.plaintext.title")
                    .font(.headline)
                    .accessibilityAddTraits(.isHeader)
                Text("integrations.plaintext.warning")
                    .font(.body)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
                Toggle("integrations.plaintext.confirm", isOn: $acknowledgesPlaintext)
                    .accessibilityIdentifier("integrations.plaintext.confirm")
                    .padding(.top, 3)
            }
            .foregroundStyle(DesignSystem.Colors.primaryText)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(DesignSystem.Colors.caution.opacity(0.07),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var snapshotsSection: some View {
        SectionCard(title: "integrations.snapshots.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                Text("integrations.snapshots.detail")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)

                if isLoading, snapshots.isEmpty {
                    ProgressView()
                } else if let snapshotLoadError, snapshots.isEmpty {
                    RecoverableContentUnavailableView(
                        title: "integrations.snapshots.load_error",
                        message: snapshotLoadError,
                        accessibilityIdentifier: "integrations.snapshots.loadError",
                        retryAccessibilityIdentifier: "integrations.snapshots.retry",
                        onRetry: loadSnapshots
                    )
                    .frame(minHeight: 160)
                } else if snapshots.isEmpty {
                    PagePlaceholder(title: "integrations.snapshots.empty",
                                    detail: "integrations.snapshots.empty_detail", icon: "checkmark.seal",
                                    vignette: .postcards, compact: true)
                        .frame(minHeight: 142)
                } else {
                    StatusBannerView(
                        status: snapshotStaleStatus,
                        accessibilityIdentifier: "integrations.snapshots.staleStatus"
                    )
                    ForEach(snapshots) { snapshot in
                        AdaptiveRow(leadingWidth: 200) {
                            HStack(spacing: 10) {
                                Image(systemName: "checkmark.seal.fill")
                                    .foregroundStyle(DesignSystem.Colors.positive)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(Self.rangeText(snapshot))
                                        .font(.headline)
                                    Text(String(format: L("integrations.snapshots.completed"), Self.dateTimeText(snapshot.completedAt)))
                                        .font(DesignSystem.Typography.caption)
                                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            HStack(spacing: 10) {
                                if snapshot.evidenceDeletedAt != nil {
                                    Label("integrations.evidence.deleted", systemImage: "trash.slash")
                                        .font(DesignSystem.Typography.caption)
                                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                                } else {
                                    Button {
                                        evidenceDeletionCandidate = snapshot
                                        showsEvidenceDeletionConfirmation = true
                                    } label: {
                                        if deletingEvidenceSnapshotID == snapshot.id {
                                            ProgressView().controlSize(.small)
                                        } else {
                                            Label("integrations.evidence.delete", systemImage: "trash")
                                        }
                                    }
                                    .buttonStyle(.bordered)
                                    .disabled(deletingEvidenceSnapshotID != nil || exportingSnapshotID != nil)
                                    .accessibilityLabel(L("integrations.evidence.delete"))
                                    .accessibilityIdentifier("integrations.snapshot.\(snapshot.id).deleteEvidence")
                                }
                                Button {
                                    export(snapshot)
                                } label: {
                                    if exportingSnapshotID == snapshot.id {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Label("integrations.snapshots.export", systemImage: "square.and.arrow.up")
                                    }
                                }
                                .buttonStyle(.borderedProminent)
                                .disabled(
                                    snapshotOperationState.isRunning
                                        || !acknowledgesPlaintext
                                        || settings.dailyFolderBookmark == nil
                                )
                                .accessibilityLabel(L("integrations.snapshots.export"))
                                .accessibilityIdentifier("integrations.snapshot.\(snapshot.id).export")
                            }
                        }
                        if snapshot.id != snapshots.last?.id { Divider() }
                    }
                }

                if let statusMessage {
                    Text(statusMessage.text)
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(statusMessage.isError ? Color.red : Color.secondary)
                        .textSelection(.enabled)
                }
            }
        }
    }

    private var managedBlockSection: some View {
        SectionCard(title: "integrations.managed.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                Text("integrations.managed.detail")
                    .font(.callout)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                Text("<!-- chronicle:managed:start id=\"daily-YYYY-MM-DD\" -->\n…\n<!-- chronicle:managed:end id=\"daily-YYYY-MM-DD\" -->")
                    .font(DesignSystem.Typography.caption.monospaced())
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 8))
                    .textSelection(.enabled)
                HStack {
                    Text("integrations.managed.safety")
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                    Spacer()
                    Button("integrations.managed.copy") {
                        let copied = ClipboardService.copy(
                            "<!-- chronicle:managed:start id=\"daily-YYYY-MM-DD\" -->\n<!-- chronicle:managed:end id=\"daily-YYYY-MM-DD\" -->"
                        )
                        managedBlockStatus = StatusMessage(
                            text: L(copied ? "reports.status.copied" : "status.clipboard_copy_failed"),
                            isError: !copied
                        )
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("integrations.managed.copy")
                }

                StatusBannerView(
                    status: managedBlockStatus,
                    accessibilityIdentifier: "integrations.managed.copyStatus"
                )
            }
        }
    }

    @ViewBuilder
    private var exportHistorySection: some View {
        let visibleRecords = filteredExportRecords
        SectionCard(title: "integrations.history.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                Text("integrations.history.detail")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)

                PageSearchField(title: "integrations.history.search", query: $exportHistorySearchText,
                                fieldID: "integrations.history.search", clearID: "integrations.history.clearSearch")

                StatusBannerView(
                    status: exportHistoryStaleStatus,
                    accessibilityIdentifier: "integrations.history.staleStatus"
                )
                StatusBannerView(
                    status: historyActionStatus,
                    accessibilityIdentifier: "integrations.history.actionStatus"
                )

                if isLoadingExportHistory, exportRecords.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 70)
                } else if let exportHistoryLoadError, exportRecords.isEmpty {
                    RecoverableContentUnavailableView(
                        title: "integrations.history.load_error",
                        message: exportHistoryLoadError,
                        accessibilityIdentifier: "integrations.history.loadError",
                        retryAccessibilityIdentifier: "integrations.history.retry",
                        onRetry: loadExportHistory
                    )
                    .frame(minHeight: 120)
                } else if exportRecords.isEmpty {
                    Text("integrations.history.empty")
                        .font(.callout)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 70, alignment: .center)
                } else if visibleRecords.isEmpty {
                    Text("integrations.history.no_results")
                        .font(.callout)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .frame(maxWidth: .infinity, minHeight: 70, alignment: .center)
                } else {
                    ForEach(visibleRecords) { record in
                        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                            Image(systemName: record.status == .succeeded ? "checkmark.circle.fill" : "xmark.circle.fill")
                                .foregroundStyle(record.status == .succeeded ? Color.green : Color.red)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 8) {
                                    Text(record.status == .succeeded
                                         ? L("integrations.history.succeeded")
                                         : L("integrations.history.failed"))
                                        .font(.callout.weight(.medium))
                                    Text(Self.dateTimeText(record.exportedAt))
                                        .font(DesignSystem.Typography.caption)
                                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                                    if let snapshotID = record.snapshotId {
                                        Text(String(format: L("integrations.history.snapshot"), snapshotID))
                                            .font(DesignSystem.Typography.caption.monospaced())
                                            .foregroundStyle(DesignSystem.Colors.secondaryText)
                                    }
                                }
                                if !record.destinationPath.isEmpty {
                                    Text(record.destinationPath)
                                        .font(DesignSystem.Typography.caption.monospaced())
                                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                                        .lineLimit(2)
                                        .textSelection(.enabled)
                                }
                                if record.status == .succeeded {
                                    Text(String(format: L("integrations.history.file_count"), record.fileCount))
                                        .font(DesignSystem.Typography.caption)
                                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                                } else {
                                    if record.fileCount > 0 {
                                        Text(String(
                                            format: L("integrations.history.partial_file_count"),
                                            record.fileCount
                                        ))
                                        .font(DesignSystem.Typography.caption)
                                        .foregroundStyle(.orange)
                                    }
                                    Text("integrations.history.failure_detail")
                                        .font(DesignSystem.Typography.caption)
                                        .foregroundStyle(.red)
                                }
                            }

                            Spacer()

                            if !record.destinationPath.isEmpty {
                                Button {
                                    openHistoryDestination(record)
                                } label: {
                                    Image(systemName: "folder")
                                }
                                .buttonStyle(.bordered)
                                .help(L("integrations.history.open"))
                                .accessibilityLabel(L("integrations.history.open"))
                                .accessibilityIdentifier("integrations.history.\(record.id).openFolder")
                            }
                        }

                        if record.id != visibleRecords.last?.id { Divider() }
                    }
                }
            }
        }
    }

    private var filteredExportRecords: [ExportRecord] {
        let query = exportHistorySearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return exportRecords }

        return exportRecords.filter { record in
            let statusText = record.status == .succeeded
                ? L("integrations.history.succeeded")
                : L("integrations.history.failed")
            let searchableValues = [
                record.destinationPath,
                record.format.rawValue,
                record.status.rawValue,
                statusText,
                record.snapshotId.map { String($0) } ?? "",
                String(record.fileCount),
                Self.dateTimeText(record.exportedAt)
            ]
            return searchableValues.contains {
                $0.localizedCaseInsensitiveContains(query)
            }
        }
    }

    private var snapshotStaleStatus: StatusMessage? {
        guard !snapshots.isEmpty, let snapshotLoadError else { return nil }
        return StatusMessage(
            text: String(format: L("integrations.snapshots.stale"), snapshotLoadError),
            isError: true
        )
    }

    private var exportHistoryStaleStatus: StatusMessage? {
        guard !exportRecords.isEmpty, let exportHistoryLoadError else { return nil }
        return StatusMessage(
            text: String(format: L("integrations.history.stale"), exportHistoryLoadError),
            isError: true
        )
    }

    private func chooseFolder() {
        SystemFolderPicker.chooseFolder(prompt: L("integrations.folder.choose")) { url in
            guard let url else { return }
            do {
                try settings.updateDailyFolderBookmark(url: url)
                folderStatus = StatusMessage(text: L("integrations.folder.saved"), isError: false)
            } catch {
                folderStatus = StatusMessage(
                    text: UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Save reviewed Markdown folder failed",
                        category: "report"
                    ),
                    isError: true
                )
            }
        }
    }

    private func openDailyFolder() {
        switch ReportService.shared.openDailyFolder() {
        case .success:
            folderStatus = StatusMessage(text: L("reports.opened_folder"), isError: false)
        case .failure(let error):
            folderStatus = StatusMessage(
                text: UserFacingErrorMessage.loggedMessage(
                    for: error,
                    context: "Open reviewed Markdown folder failed",
                    category: "report"
                ),
                isError: true
            )
        }
    }

    private func openHistoryDestination(_ record: ExportRecord) {
        let destinationURL = URL(fileURLWithPath: record.destinationPath, isDirectory: true)
        if NSWorkspace.shared.open(destinationURL) {
            historyActionStatus = StatusMessage(
                text: L("integrations.history.opened"),
                isError: false
            )
        } else {
            AppLogger.log(
                "Open export history destination failed path=\(record.destinationPath)",
                category: "report"
            )
            historyActionStatus = StatusMessage(
                text: L("integrations.history.open_failed"),
                isError: true
            )
        }
    }

    private func load() {
        loadSnapshots()
        loadExportHistory()
    }

    private func loadSnapshots() {
        isLoading = true
        DatabaseService.shared.fetchReviewSnapshots { result in
            DispatchQueue.main.async {
                isLoading = false
                switch result {
                case .success(let loaded):
                    snapshots = loaded
                    snapshotLoadError = nil
                case .failure(let error):
                    snapshotLoadError = UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Load completed review snapshots failed",
                        category: "db"
                    )
                }
            }
        }
    }

    private func loadExportHistory() {
        isLoadingExportHistory = true
        DatabaseService.shared.fetchExportRecords { result in
            DispatchQueue.main.async {
                isLoadingExportHistory = false
                switch result {
                case .success(let loaded):
                    exportRecords = loaded
                    exportHistoryLoadError = nil
                case .failure(let error):
                    exportHistoryLoadError = UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Load reviewed Markdown export history failed",
                        category: "db"
                    )
                }
            }
        }
    }

    private func export(_ snapshot: ReviewSnapshotRow) {
        guard let ticket = snapshotOperationState.begin(
            snapshotID: snapshot.id,
            kind: .export
        ) else { return }
        ReviewMarkdownExportService.shared.exportSnapshot(id: snapshot.id) { result in
            DispatchQueue.main.async {
                guard snapshotOperationState.finish(ticket: ticket) else { return }
                switch result {
                case .success(let export):
                    if let historyWarning = export.historyWarning {
                        statusMessage = StatusMessage(
                            text: String(
                                format: L("integrations.export.history_warning"),
                                export.files.count,
                                historyWarning
                            ),
                            isError: true
                        )
                    } else {
                        statusMessage = StatusMessage(
                            text: String(format: L("integrations.export.success"), export.files.count),
                            isError: false
                        )
                    }
                    loadExportHistory()
                case .failure(let error):
                    statusMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Export reviewed Markdown failed",
                            category: "report"
                        ),
                        isError: true
                    )
                    loadExportHistory()
                }
            }
        }
    }

    private func deleteEvidence(_ snapshot: ReviewSnapshotRow) {
        guard let ticket = snapshotOperationState.begin(
            snapshotID: snapshot.id,
            kind: .deleteEvidence
        ) else { return }
        statusMessage = nil
        DatabaseService.shared.deleteReviewedEvidence(snapshotID: snapshot.id) { result in
            DispatchQueue.main.async {
                guard snapshotOperationState.finish(ticket: ticket) else { return }
                evidenceDeletionCandidate = nil
                switch result {
                case .success:
                    statusMessage = StatusMessage(
                        text: L("integrations.evidence.delete.success"),
                        isError: false
                    )
                    loadSnapshots()
                case .failure(let error):
                    statusMessage = StatusMessage(
                        text: UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Delete reviewed activity evidence failed",
                            category: "db"
                        ),
                        isError: true
                    )
                }
            }
        }
    }

    private static func rangeText(_ snapshot: ReviewSnapshotRow) -> String {
        let start = Date(timeIntervalSince1970: TimeInterval(snapshot.rangeStart))
        let end = Date(timeIntervalSince1970: TimeInterval(max(snapshot.rangeStart, snapshot.rangeEnd - 1)))
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .medium
        if Calendar.current.isDate(start, inSameDayAs: end) { return formatter.string(from: start) }
        return "\(formatter.string(from: start)) – \(formatter.string(from: end))"
    }

    private static func dateTimeText(_ timestamp: Int64) -> String {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(timestamp)))
    }
}
