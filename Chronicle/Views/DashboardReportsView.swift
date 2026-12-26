//
//  DashboardReportsView.swift
//  Chronicle
//
//  Created by Chronicle on 2026/1/13.
//

import AppKit
import SwiftUI

private let reportsReadableContentWidth: CGFloat = 980

enum ReportsWorkspaceMode: Equatable {
    case formatsAndTemplates
    case reviewReminder

    var sections: [ReportsWorkspaceSection] {
        switch self {
        case .formatsAndTemplates:
            return [.exportReadiness, .csv, .dailyTemplate, .weeklyTemplate]
        case .reviewReminder:
            return [.reviewReminder]
        }
    }
}

enum ReportsWorkspaceSection: Hashable {
    case reviewReminder
    case exportReadiness
    case csv
    case dailyTemplate
    case weeklyTemplate
}

private enum ReportTemplateResetTarget {
    case daily
    case weekly

    var messageKey: String {
        switch self {
        case .daily:
            return "reports.template.reset_confirm.daily_message"
        case .weekly:
            return "reports.template.reset_confirm.weekly_message"
        }
    }

    var actionKey: String {
        switch self {
        case .daily:
            return "reports.template.reset_confirm.daily_action"
        case .weekly:
            return "reports.template.reset_confirm.weekly_action"
        }
    }

    var accessibilityPrefix: String {
        switch self {
        case .daily: return "reports.daily"
        case .weekly: return "reports.weekly"
        }
    }
}

private enum ReportPresetApplicationTarget {
    case daily(ReportTemplatePreset)
    case weekly(ReportTemplatePreset)

    var messageKey: String {
        switch self {
        case .daily:
            return "reports.template.apply_confirm.daily_message"
        case .weekly:
            return "reports.template.apply_confirm.weekly_message"
        }
    }

    var preset: ReportTemplatePreset {
        switch self {
        case .daily(let preset), .weekly(let preset):
            return preset
        }
    }
}

private enum CSVFieldPreset: String, CaseIterable, Identifiable {
    case review
    case full

    var id: String { rawValue }

    var titleKey: String {
        switch self {
        case .review:
            return "reports.csv.fields.preset.review"
        case .full:
            return "reports.csv.fields.preset.full"
        }
    }

    var detailKey: String {
        switch self {
        case .review:
            return "reports.csv.fields.preset.review_detail"
        case .full:
            return "reports.csv.fields.preset.full_detail"
        }
    }

    var systemImage: String {
        switch self {
        case .review:
            return "doc.text.magnifyingglass"
        case .full:
            return "tablecells"
        }
    }

    var columns: [CSVExportColumn] {
        switch self {
        case .review:
            return [.startTime, .endTime, .duration, .appName, .effectiveTagName, .isIdle]
        case .full:
            return CSVExportColumn.defaultColumns
        }
    }
}

struct ReportsWorkspaceView: View {
    var showTitle: Bool = true
    var useScrollView: Bool = true
    var mode: ReportsWorkspaceMode = .formatsAndTemplates

    @Binding private var dailyNotes: String
    @Binding private var weeklyNotes: String
    private let onDepartureProtectionChange: (DashboardDepartureProtection) -> Void

    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var languageManager: AppLanguageManager
    @ObservedObject private var settings = ReportSettings.shared
    @ObservedObject private var dailyExportState = DailyLogExportAction.state
    @ObservedObject private var reportService = ReportService.shared
    @AppStorage("reports.csv.selectedColumns") private var csvSelectedColumnsRaw = CSVExportColumn.defaultStorageValue

    @State private var dailyStatus: StatusMessage?
    @State private var weeklyStatus: StatusMessage?
    @State private var csvStatus: StatusMessage?
    @State private var timesheetStatus: StatusMessage?
    @State private var isDailyCopyRunning = false
    @State private var isWeeklyCopyRunning = false
    @State private var previewKind: ReportKind?
    @State private var previewDate = Date()
    @State private var previewTitle: String = ""
    @State private var previewContent: String = ""
    @State private var previewError: String?
    @State private var isPreviewLoading: Bool = false
    @State private var showPreviewSheet: Bool = false
    @State private var previewRequestGeneration: Int = 0
    @State private var csvRangeMode: CSVRangeMode = .day
    @State private var customStartDate = Date()
    @State private var customEndDate = Date()
    @State private var selectedDailyPreset: ReportTemplatePreset = .retrospective
    @State private var selectedWeeklyPreset: ReportTemplatePreset = .retrospective
    @State private var reviewReminderNotificationStatus: StatusMessage?
    @State private var reviewReminderAuthorizationGeneration = 0
    @State private var pendingTemplateReset: ReportTemplateResetTarget?
    @State private var pendingPresetApplication: ReportPresetApplicationTarget?

    init(
        showTitle: Bool = true,
        useScrollView: Bool = true,
        mode: ReportsWorkspaceMode = .formatsAndTemplates,
        dailyNotes: Binding<String> = .constant(""),
        weeklyNotes: Binding<String> = .constant(""),
        onDepartureProtectionChange: @escaping (DashboardDepartureProtection) -> Void = { _ in }
    ) {
        self.showTitle = showTitle
        self.useScrollView = useScrollView
        self.mode = mode
        _dailyNotes = dailyNotes
        _weeklyNotes = weeklyNotes
        self.onDepartureProtectionChange = onDepartureProtectionChange
    }

    private var dailyReportIsGenerating: Bool {
        dailyExportState.isRunning
            || isDailyCopyRunning
            || reportService.activeExportOperations.contains(.daily)
    }

    private var weeklyReportIsGenerating: Bool {
        isWeeklyCopyRunning || reportService.activeExportOperations.contains(.weekly)
    }

    private var csvExportIsRunning: Bool {
        reportService.activeExportOperations.contains(.csv)
    }

    private var timesheetExportIsRunning: Bool {
        reportService.activeExportOperations.contains(.timesheet)
    }

    private var departureProtection: DashboardDepartureProtection {
        DashboardDepartureProtection(
            hasUnsavedChanges: false,
            hasPresentedEditor: showPreviewSheet
                || pendingTemplateReset != nil
                || pendingPresetApplication != nil,
            isBusy: dailyReportIsGenerating
                || weeklyReportIsGenerating
                || csvExportIsRunning
                || timesheetExportIsRunning
                || isPreviewLoading
        )
    }

    var body: some View {
        Group {
            if useScrollView {
                ScrollView {
                    reportsContent
                        .padding(20)
                }
                .accessibilityIdentifier("reports.workspace.scroll")
            } else {
                reportsContent
            }
        }
        .onAppear {
            if mode == .formatsAndTemplates {
                syncCsvRange(with: appState.dateRangeMode)
            }
            if mode.sections.contains(.reviewReminder) {
                refreshReviewReminderNotificationAuthorization()
            }
            onDepartureProtectionChange(departureProtection)
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            if mode.sections.contains(.reviewReminder) {
                refreshReviewReminderNotificationAuthorization()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .chronicleDailyReviewNotificationFailure)) { notification in
            guard mode.sections.contains(.reviewReminder) else { return }
            guard let reason = notification.object as? DailyReviewNotificationFailureReason else { return }
            showReviewReminderNotificationFailure(reason)
        }
        .onChange(of: appState.dateRangeMode) { _, newValue in
            if mode == .formatsAndTemplates {
                syncCsvRange(with: newValue)
            }
        }
        .onChange(of: languageManager.currentLanguage) { _, _ in
            clearTransientExportStatuses()
        }
        .onChange(of: departureProtection) { _, protection in
            onDepartureProtectionChange(protection)
        }
        .sheet(isPresented: $showPreviewSheet, onDismiss: {
            invalidatePreviewRequest()
        }) {
            previewSheet
                .environmentObject(languageManager)
                .environment(\.locale, languageManager.currentLocale)
        }
        .confirmationDialog(
            L("reports.template.reset_confirm.title"),
            isPresented: templateResetConfirmationBinding,
            titleVisibility: .visible
        ) {
            templateResetConfirmationActions
        } message: {
            Text(templateResetConfirmationMessage)
        }
        .confirmationDialog(
            L("reports.template.apply_confirm.title"),
            isPresented: presetApplicationConfirmationBinding,
            titleVisibility: .visible
        ) {
            presetApplicationConfirmationActions
        } message: {
            Text(presetApplicationConfirmationMessage)
        }
    }

    private var reportsContent: some View {
        VStack(alignment: .leading, spacing: 20) {
            if showTitle {
                reportsWorkspaceHeader
            }

            ForEach(mode.sections, id: \.self) { section in
                reportWorkspaceSection(section)
            }
        }
        .frame(maxWidth: reportsReadableContentWidth, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    @ViewBuilder
    private func reportWorkspaceSection(_ section: ReportsWorkspaceSection) -> some View {
        switch section {
        case .reviewReminder:
            reviewReminderSection
        case .exportReadiness:
            exportReadinessSection
        case .csv:
            csvSection
        case .dailyTemplate:
            dailySection
        case .weeklyTemplate:
            weeklySection
        }
    }

    private var reportsWorkspaceHeader: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
                    reportsWorkspaceHeaderLead
                        .frame(maxWidth: .infinity, alignment: .leading)

                    reportsWorkspaceHeaderStatus
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    reportsWorkspaceHeaderLead
                    reportsWorkspaceHeaderStatus
                }
            }

            Rectangle()
                .fill(planExportReadinessTone.color.opacity(0.18))
                .frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reports.workspace.header")
    }

    private var reportsWorkspaceHeaderLead: some View {
        HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: "doc.text.magnifyingglass",
                tone: planExportReadinessTone,
                accessibilityLabel: L("preferences.export")
            )

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                Text("preferences.export")
                    .font(DesignSystem.Typography.title)
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(LocalizedStringKey(planExportFoldersReady ? "reports.plan.ready_detail" : "reports.plan.setup_detail"))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var reportsWorkspaceHeaderStatus: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            StatusPill(
                planExportReadinessHeadline,
                systemImage: planExportReadinessStatusIconName,
                tone: planExportReadinessTone
            )

            Text(String(format: L("reports.readiness.ready_count"), planReadyExportFolderCount, planExportFolderKinds.count))
                .font(.caption2.weight(.medium))
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityIdentifier("reports.workspace.status")
    }

    private var exportReadinessSection: some View {
        SectionCard(title: "reports.readiness.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                HStack(alignment: .center, spacing: DesignSystem.Spacing.sm) {
                    StatusPill(
                        exportReadinessHeadline,
                        systemImage: allExportFoldersReady ? "checkmark" : "exclamationmark.triangle.fill",
                        tone: exportReadinessTone
                    )

                    Text(String(format: L("reports.readiness.ready_count"), readyExportFolderCount, 3))
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)

                    Spacer()
                }

                exportReadinessNextActionButton
                    .frame(maxWidth: .infinity, alignment: .leading)

                exportCompatibilityStrip

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 220), spacing: DesignSystem.Spacing.md)],
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.md
                ) {
                    exportReadinessTile(
                        kind: .daily,
                        titleKey: "reports.daily.title",
                        systemImage: "doc.text"
                    )
                    exportReadinessTile(
                        kind: .weekly,
                        titleKey: "reports.weekly.title",
                        systemImage: "calendar.badge.clock"
                    )
                    exportReadinessTile(
                        kind: .csv,
                        titleKey: "reports.csv.title",
                        systemImage: "tablecells"
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("reports.readiness")
    }

    private var exportCompatibilityStrip: some View {
        RowSurface(tone: .info, isHovering: false) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
                    IconWell(
                        systemImage: "checkmark.shield",
                        tone: .info,
                        accessibilityLabel: L("reports.readiness.compatibility.title")
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        exportCompatibilityHeading

                        Text("reports.readiness.compatibility.detail")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 190), spacing: DesignSystem.Spacing.sm)],
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.sm
                ) {
                    exportCompatibilityItem(
                        systemImage: "externaldrive",
                        titleKey: "reports.readiness.compatibility.bookmark_title",
                        detailKey: "reports.readiness.compatibility.bookmark_detail",
                        accessibilityIdentifier: "reports.readiness.compatibility.bookmark"
                    )

                    exportCompatibilityItem(
                        systemImage: "folder.badge.questionmark",
                        titleKey: "reports.readiness.compatibility.recovery_title",
                        detailKey: "reports.readiness.compatibility.recovery_detail",
                        accessibilityIdentifier: "reports.readiness.compatibility.recovery"
                    )

                    exportCompatibilityItem(
                        systemImage: "checkmark.seal",
                        titleKey: "reports.readiness.compatibility.status_title",
                        detailKey: "reports.readiness.compatibility.status_detail",
                        accessibilityIdentifier: "reports.readiness.compatibility.statusItem"
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("reports.readiness.compatibility")
    }

    private var exportCompatibilityHeading: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.xs) {
                exportCompatibilityTitle
                exportCompatibilityStatusPill
            }

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                exportCompatibilityTitle
                exportCompatibilityStatusPill
            }
        }
    }

    private var exportCompatibilityTitle: some View {
        Text("reports.readiness.compatibility.title")
            .font(.subheadline.weight(.semibold))
            .foregroundColor(DesignSystem.Colors.primaryText)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var exportCompatibilityStatusPill: some View {
        StatusPill(
            L("reports.readiness.compatibility.status"),
            systemImage: "checkmark.shield",
            tone: .info
        )
        .fixedSize(horizontal: true, vertical: false)
    }

    private func exportCompatibilityItem(
        systemImage: String,
        titleKey: LocalizedStringKey,
        detailKey: LocalizedStringKey,
        accessibilityIdentifier: String
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundColor(DesignSystem.StatusTone.info.color)
                .frame(width: 16, height: 18)

            VStack(alignment: .leading, spacing: 3) {
                Text(titleKey)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(detailKey)
                    .font(.caption2)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 58, alignment: .topLeading)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var exportReadinessNextActionButton: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            if let nextMissingExportFolderKind {
                Button {
                    chooseFolder(for: nextMissingExportFolderKind)
                } label: {
                    reportActionButtonLabel(L("reports.choose_folder"), systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(DesignSystem.Colors.accentSkyBlue)
                .accessibilityIdentifier("reports.readiness.chooseFolder")
            } else {
                Button {
                    openFolder(for: .daily)
                } label: {
                    reportActionButtonLabel(L("reports.open_folder"), systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("reports.readiness.openDailyFolder")
            }
        }
    }

    private func exportReadinessTile(
        kind: ReportFolderKind,
        titleKey: LocalizedStringKey,
        systemImage: String
    ) -> some View {
        let folderStatus = folderStatusLine(for: kind)
        let lastRun = lastRunLine(for: kind)
        let tone: DesignSystem.StatusTone = folderStatus.isError ? .warning : .success

        return VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            HStack(alignment: .center, spacing: DesignSystem.Spacing.sm) {
                Image(systemName: systemImage)
                    .font(.headline.weight(.semibold))
                    .foregroundColor(tone.color)
                    .frame(width: 22)

                Text(titleKey)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(1)

                Spacer()
            }

            StatusPill(
                folderStatus.text,
                systemImage: folderStatus.isError ? "exclamationmark.triangle.fill" : "checkmark",
                tone: tone
            )

            VStack(alignment: .leading, spacing: 6) {
                Text(String(format: L("reports.readiness.folder_path"), folderDisplayPath(for: kind)))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)

                exportReadinessMetadataLine(
                    systemImage: exportCadenceIconName(for: kind),
                    text: exportCadenceText(for: kind),
                    tone: exportCadenceTone(for: kind)
                )

                exportReadinessMetadataLine(
                    systemImage: "clock",
                    text: lastRun.text,
                    tone: lastRun.isError ? .critical : .neutral,
                    isError: lastRun.isError
                )
            }

            exportReadinessTileActions(kind: kind, needsSetup: folderStatus.isError)
                .padding(.top, DesignSystem.Spacing.xs)
        }
        .padding(DesignSystem.Spacing.md)
        .frame(maxWidth: .infinity, minHeight: 154, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(tone.color.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .stroke(tone.color.opacity(0.18), lineWidth: 1)
        )
        .accessibilityIdentifier("reports.readiness.\(folderKindIdentifier(kind))")
    }

    private func exportReadinessMetadataLine(
        systemImage: String,
        text: String,
        tone: DesignSystem.StatusTone,
        isError: Bool = false
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.xs) {
            Image(systemName: systemImage)
                .font(.caption2.weight(.semibold))
                .foregroundColor(tone.color)
                .frame(width: 14, height: 16)

            Text(text)
                .font(DesignSystem.Typography.caption)
                .foregroundColor(isError ? Color(nsColor: .systemRed) : DesignSystem.Colors.secondaryText)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func exportReadinessTileActions(kind: ReportFolderKind, needsSetup: Bool) -> some View {
        ActionButtonGrid(minimumItemWidth: 128) {
            exportReadinessChooseButton(kind: kind, needsSetup: needsSetup)

            if !needsSetup {
                Button {
                    openFolder(for: kind)
                } label: {
                    reportActionButtonLabel(L("reports.open_folder"), systemImage: "folder")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("reports.readiness.open.\(folderKindIdentifier(kind))")
            }
        }
    }

    @ViewBuilder
    private func exportReadinessChooseButton(kind: ReportFolderKind, needsSetup: Bool) -> some View {
        if needsSetup {
            Button {
                chooseFolder(for: kind)
            } label: {
                reportActionButtonLabel(L("reports.choose_folder"), systemImage: "folder.badge.plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.Colors.accentSkyBlue)
            .accessibilityIdentifier("reports.readiness.choose.\(folderKindIdentifier(kind))")
        } else {
            Button {
                chooseFolder(for: kind)
            } label: {
                reportActionButtonLabel(L("reports.reselect_folder"), systemImage: "folder.badge.plus")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("reports.readiness.choose.\(folderKindIdentifier(kind))")
        }
    }

    private var csvSection: some View {
        SectionCard(title: "reports.csv.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                csvHeader

                csvDestinationRow

                Divider()

                csvRangeRow

                csvFieldsGroup

                csvStatusStack

                if let diagnostics = settings.csvDiagnostics, diagnostics.userFacingErrorMessage != nil {
                    diagnosticsView(
                        diagnostics,
                        reselectAction: {
                            chooseCsvFolder()
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var csvHeader: some View {
        let folderStatus = folderStatusLine(for: .csv)

        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 260), spacing: DesignSystem.Spacing.md)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            csvHeaderCopy(folderStatus: folderStatus)
            StatusPill(
                folderStatus.text,
                systemImage: folderStatus.isError ? "exclamationmark.triangle.fill" : "checkmark",
                tone: folderStatus.isError ? .warning : .success
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("reports.csvFolderStatus")
        }
        .accessibilityIdentifier("reports.csv.header")
    }

    private func csvHeaderCopy(folderStatus: StatusMessage) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: "tablecells",
                tone: folderStatus.isError ? .warning : .success,
                accessibilityLabel: L("reports.csv.title")
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("reports.csv.heading")
                    .font(.headline.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)

                Text("reports.csv.detail")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var csvDestinationRow: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 240), spacing: DesignSystem.Spacing.md)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            csvDestinationSummary
            csvDestinationControls
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reports.csv.destination")
    }

    private var csvDestinationSummary: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text("reports.csv.destination_title")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text("reports.csv.destination_detail")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(L("reports.csv.destination_detail"))

                Text(String(format: L("reports.folder.label"), settings.csvFolderDisplayPath))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .help(String(format: L("reports.folder.label"), settings.csvFolderDisplayPath))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } icon: {
            Image(systemName: "folder")
                .font(.caption.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.accentSkyBlue)
                .frame(width: 16)
        }
        .labelStyle(.titleAndIcon)
    }

    private var csvDestinationControls: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 170), spacing: DesignSystem.Spacing.sm, alignment: .leading)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                csvChooseFolderButton
                csvOpenFolderButton
            }
            csvReplaceOwnedToggle
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var csvChooseFolderButton: some View {
        Button {
            chooseCsvFolder()
        } label: {
            reportFolderActionLabel(L("reports.choose_folder"), systemImage: "folder.badge.plus")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("reports.chooseCsvFolder")
    }

    private var csvOpenFolderButton: some View {
        Button {
            csvStatus = handleOpenFolder(result: ReportService.shared.openCsvFolder())
        } label: {
            reportFolderActionLabel(L("reports.open_folder"), systemImage: "folder")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("reports.csv.openFolder")
    }

    private var csvReplaceOwnedToggle: some View {
        VStack(alignment: .leading, spacing: 3) {
            Toggle(L("reports.csv.replace_owned"), isOn: $settings.replaceOwnedCsvExports)
                .toggleStyle(.switch)
                .accessibilityLabel(Text(verbatim: L("reports.csv.replace_owned")))
                .accessibilityIdentifier("reports.csv.replaceOwnedExports")

            Text(
                L(
                    settings.replaceOwnedCsvExports
                        ? "reports.csv.replace_owned_detail"
                        : "reports.csv.keep_both_detail"
                )
            )
            .font(DesignSystem.Typography.caption)
            .foregroundColor(DesignSystem.Colors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
        .disabled(csvExportIsRunning || timesheetExportIsRunning)
        .help(
            L(
                settings.replaceOwnedCsvExports
                    ? "reports.csv.replace_owned_detail"
                    : "reports.csv.keep_both_detail"
            )
        )
    }

    private var csvRangeRow: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 240), spacing: DesignSystem.Spacing.md)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            csvRangeSummaryView
            csvRangeControls
            csvExportActions
        }
        .accessibilityIdentifier("reports.csv.range")
    }

    private var csvRangeSummaryView: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text("reports.csv.range")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)

                Text(String(format: L("reports.csv.range_detail"), csvRangeSummary))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "calendar")
                .font(.caption.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.accentSkyBlue)
                .frame(width: 16)
        }
        .labelStyle(.titleAndIcon)
    }

    private var csvRangeControls: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 180), spacing: DesignSystem.Spacing.sm)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            csvRangePicker
            csvDatePickers
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var csvRangePicker: some View {
        Picker(L("reports.csv.range_picker"), selection: $csvRangeMode) {
            ForEach(CSVRangeMode.allCases) { mode in
                Text(mode.titleKey).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: 260)
    }

    @ViewBuilder
    private var csvDatePickers: some View {
        if csvRangeMode == .custom {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 132), spacing: DesignSystem.Spacing.sm)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                DatePicker(L("reports.csv.start_date"), selection: $customStartDate, displayedComponents: .date)
                    .labelsHidden()
                DatePicker(L("reports.csv.end_date"), selection: $customEndDate, displayedComponents: .date)
                    .labelsHidden()
            }
        }
    }

    private var csvExportActions: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 142), spacing: DesignSystem.Spacing.sm)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            csvExportButton
            csvTimesheetButton
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var csvExportButton: some View {
        Button {
            exportCsv()
        } label: {
            reportExportingActionButtonLabel(
                isExporting: csvExportIsRunning,
                idleTitle: L("reports.export_now"),
                systemImage: "square.and.arrow.down"
            )
        }
        .buttonStyle(.borderedProminent)
        .disabled(csvExportIsRunning)
        .accessibilityIdentifier("reports.exportCsv")
    }

    private var csvTimesheetButton: some View {
        Button {
            exportTimesheet()
        } label: {
            reportExportingActionButtonLabel(
                isExporting: timesheetExportIsRunning,
                idleTitle: L("reports.timesheet.export"),
                systemImage: "tablecells"
            )
        }
        .buttonStyle(.bordered)
        .disabled(timesheetExportIsRunning)
        .accessibilityIdentifier("reports.exportTimesheet")
    }

    private var csvFieldsGroup: some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                csvFieldPresetGroup

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(minimum: 180), spacing: 8, alignment: .leading),
                        GridItem(.flexible(minimum: 180), spacing: 8, alignment: .leading)
                    ],
                    alignment: .leading,
                    spacing: 8
                ) {
                    ForEach(CSVExportColumn.allCases) { column in
                        Toggle(L(column.titleKey), isOn: csvColumnBinding(for: column))
                            .toggleStyle(.checkbox)
                    }
                }

                Text(String(format: L("reports.csv.fields.selected"), selectedCSVColumns.count))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
            }
            .padding(.top, 6)
        } label: {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 240), spacing: DesignSystem.Spacing.md)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.xs
            ) {
                csvFieldsLabel
                StatusPill(String(format: L("reports.csv.fields.selected"), selectedCSVColumns.count), systemImage: "checklist", tone: .info)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .accessibilityIdentifier("reports.csv.fields")
    }

    private var csvFieldPresetGroup: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            Text("reports.csv.fields.presets")
                .font(.caption2.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .lineLimit(1)

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 190), spacing: DesignSystem.Spacing.sm, alignment: .leading)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                ForEach(CSVFieldPreset.allCases) { preset in
                    csvFieldPresetButton(preset)
                }
            }
        }
        .padding(.bottom, DesignSystem.Spacing.xs)
        .accessibilityIdentifier("reports.csv.fields.presets")
    }

    private func csvFieldPresetButton(_ preset: CSVFieldPreset) -> some View {
        let isSelected = csvFieldPresetIsSelected(preset)
        let tone: DesignSystem.StatusTone = isSelected ? .success : .info

        return Button {
            applyCSVFieldPreset(preset)
        } label: {
            RowSurface(tone: tone, isSelected: isSelected) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : preset.systemImage)
                        .font(.caption.weight(.semibold))
                        .foregroundColor(tone.color)
                        .frame(width: 16)

                    VStack(alignment: .leading, spacing: 3) {
                        ViewThatFits(in: .horizontal) {
                            HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.xs) {
                                csvFieldPresetTitle(preset)

                                if isSelected {
                                    StatusPill(
                                        L("reports.csv.fields.preset.selected"),
                                        systemImage: "checkmark",
                                        tone: .success
                                    )
                                    .fixedSize(horizontal: true, vertical: false)
                                }
                            }

                            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                                csvFieldPresetTitle(preset)

                                if isSelected {
                                    StatusPill(
                                        L("reports.csv.fields.preset.selected"),
                                        systemImage: "checkmark",
                                        tone: .success
                                    )
                                }
                            }
                        }

                        Text(LocalizedStringKey(preset.detailKey))
                            .font(.caption2)
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    Spacer(minLength: 0)
                }
            }
        }
        .buttonStyle(.plain)
        .help(L(preset.detailKey))
        .accessibilityIdentifier("reports.csv.fields.preset.\(preset.rawValue)")
    }

    private func csvFieldPresetTitle(_ preset: CSVFieldPreset) -> some View {
        Text(LocalizedStringKey(preset.titleKey))
            .font(.caption.weight(.semibold))
            .foregroundColor(DesignSystem.Colors.primaryText)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var csvFieldsLabel: some View {
        Label {
            VStack(alignment: .leading, spacing: 3) {
                Text("reports.csv.fields")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)

                Text("reports.csv.fields_detail")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        } icon: {
            Image(systemName: "checklist")
                .font(.caption.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.accentSkyBlue)
                .frame(width: 16)
        }
        .labelStyle(.titleAndIcon)
    }

    private var csvStatusStack: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            ExportStatusLine(status: csvStatus, accessibilityIdentifier: "reports.csvStatus")
            ExportStatusLine(
                status: timesheetStatus ?? lastTimesheetRunLine,
                accessibilityIdentifier: "reports.timesheetStatus"
            )
            ExportStatusLine(status: lastRunLine(for: .csv), accessibilityIdentifier: "reports.csvLastRun")
        }
    }

    private var reviewReminderSection: some View {
        SectionCard(title: "reports.review_reminder.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 260), spacing: DesignSystem.Spacing.md)],
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.sm
                ) {
                    reviewReminderSummary
                    StatusPill(reviewReminderStatusText, systemImage: reviewReminderStatusIconName, tone: reviewReminderTone)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                reviewReminderScheduleStrip

                Divider()

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 240), spacing: DesignSystem.Spacing.md)],
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.sm
                ) {
                    Toggle(
                        L("reports.review_reminder.enabled"),
                        isOn: Binding(
                            get: { appState.dailyReviewReminderEnabled },
                            set: updateDailyReviewReminderEnabled
                        )
                    )
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("reports.reviewReminder.enabled")

                    Toggle(
                        L("reports.review_reminder.system_notification"),
                        isOn: Binding(
                            get: { appState.dailyReviewSystemNotificationEnabled },
                            set: updateDailyReviewSystemNotificationEnabled
                        )
                    )
                    .disabled(!appState.dailyReviewReminderEnabled)
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("reports.reviewReminder.systemNotification")

                    HStack(spacing: 12) {
                        Text(L("reports.review_reminder.time"))
                            .font(.caption)
                            .foregroundColor(.secondary)

                        DatePicker(
                            L("reports.review_reminder.time"),
                            selection: dailyReviewReminderTimeBinding,
                            displayedComponents: .hourAndMinute
                        )
                        .labelsHidden()
                        .disabled(!appState.dailyReviewReminderEnabled)
                        .accessibilityIdentifier("reports.reviewReminder.time")

                        Spacer(minLength: 0)
                    }
                }

                Text(L("reports.review_reminder.note"))
                    .font(.caption)
                    .foregroundColor(.secondary)

                Text(L("reports.review_reminder.system_notification.note"))
                    .font(.caption)
                    .foregroundColor(.secondary)

                ExportStatusLine(
                    status: reviewReminderNotificationStatus,
                    accessibilityIdentifier: "reports.reviewReminder.notificationStatus"
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("reports.reviewReminder")
    }

    private var reviewReminderSummary: some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: reviewReminderStatusIconName,
                tone: reviewReminderTone,
                accessibilityLabel: L("reports.review_reminder.title")
            )

            VStack(alignment: .leading, spacing: 4) {
                Text("reports.review_reminder.heading")
                    .font(.headline.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)

                Text("reports.review_reminder.detail")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var reviewReminderScheduleStrip: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                reviewReminderScheduleLead

                StatusPill(reviewReminderStatusText, systemImage: reviewReminderStatusIconName, tone: reviewReminderTone)
                    .fixedSize(horizontal: true, vertical: false)
            }

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                reviewReminderScheduleLead

                StatusPill(reviewReminderStatusText, systemImage: reviewReminderStatusIconName, tone: reviewReminderTone)
            }
        }
        .padding(DesignSystem.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.42))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .stroke(DesignSystem.Colors.separator.opacity(0.36), lineWidth: 1)
        )
        .accessibilityIdentifier("reports.reviewReminder.schedule")
    }

    private var reviewReminderScheduleLead: some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: reviewReminderStatusIconName,
                tone: reviewReminderTone,
                accessibilityLabel: L("reports.review_reminder.schedule.title")
            )

            VStack(alignment: .leading, spacing: 3) {
                Text("reports.review_reminder.schedule.title")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(reviewReminderScheduleDetail)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func updateDailyReviewReminderEnabled(_ enabled: Bool) {
        appState.dailyReviewReminderEnabled = enabled
        if !enabled {
            appState.dailyReviewReminderDue = false
            reviewReminderNotificationStatus = nil
        }
    }

    private func updateDailyReviewSystemNotificationEnabled(_ enabled: Bool) {
        reviewReminderAuthorizationGeneration &+= 1
        let requestGeneration = reviewReminderAuthorizationGeneration
        reviewReminderNotificationStatus = nil
        guard enabled else {
            appState.dailyReviewSystemNotificationEnabled = false
            return
        }

        appState.dailyReviewSystemNotificationEnabled = true
        DailyReviewReminderNotificationService.shared.requestAuthorization { granted, error in
            guard requestGeneration == reviewReminderAuthorizationGeneration,
                  appState.dailyReviewSystemNotificationEnabled else { return }
            if let error {
                AppLogger.log(
                    "Enable daily review notification failed: \(UserFacingErrorMessage.technicalDescription(for: error))",
                    category: "app"
                )
                appState.dailyReviewSystemNotificationEnabled = false
                reviewReminderNotificationStatus = StatusMessage(
                    text: L("reports.review_reminder.system_notification.authorization_failed"),
                    isError: true
                )
                return
            }
            if granted {
                reviewReminderNotificationStatus = StatusMessage(
                    text: L("reports.review_reminder.system_notification.ready"),
                    isError: false
                )
            } else {
                appState.dailyReviewSystemNotificationEnabled = false
                reviewReminderNotificationStatus = StatusMessage(
                    text: L("reports.review_reminder.system_notification.denied"),
                    isError: true
                )
            }
        }
    }

    private func refreshReviewReminderNotificationAuthorization() {
        guard appState.dailyReviewSystemNotificationEnabled else { return }
        let expectedGeneration = reviewReminderAuthorizationGeneration
        DailyReviewReminderNotificationService.shared.authorizationState { state in
            guard expectedGeneration == reviewReminderAuthorizationGeneration,
                  appState.dailyReviewSystemNotificationEnabled else { return }
            switch state {
            case .available:
                reviewReminderNotificationStatus = StatusMessage(
                    text: L("reports.review_reminder.system_notification.ready"),
                    isError: false
                )
            case .denied:
                appState.dailyReviewSystemNotificationEnabled = false
                reviewReminderNotificationStatus = StatusMessage(
                    text: L("reports.review_reminder.system_notification.denied"),
                    isError: true
                )
            case .notDetermined:
                appState.dailyReviewSystemNotificationEnabled = false
                reviewReminderNotificationStatus = StatusMessage(
                    text: L("reports.review_reminder.system_notification.permission_needed"),
                    isError: true
                )
            case .unavailable:
                appState.dailyReviewSystemNotificationEnabled = false
                reviewReminderNotificationStatus = StatusMessage(
                    text: L("reports.review_reminder.system_notification.authorization_failed"),
                    isError: true
                )
            }
        }
    }

    private func showReviewReminderNotificationFailure(_ reason: DailyReviewNotificationFailureReason) {
        reviewReminderAuthorizationGeneration &+= 1
        let key: String
        switch reason {
        case .permissionDenied:
            key = "reports.review_reminder.system_notification.denied"
        case .authorizationFailed:
            key = "reports.review_reminder.system_notification.authorization_failed"
        case .deliveryFailed:
            key = "reports.review_reminder.system_notification.delivery_failed"
        }
        reviewReminderNotificationStatus = StatusMessage(text: L(key), isError: true)
    }

    private var reviewReminderTone: DesignSystem.StatusTone {
        if appState.dailyReviewReminderDue {
            return .warning
        }
        return appState.dailyReviewReminderEnabled ? .success : .neutral
    }

    private var reviewReminderStatusText: String {
        if !appState.dailyReviewReminderEnabled {
            return L("reports.review_reminder.status.off")
        }
        if appState.dailyReviewReminderDue {
            return L("reports.review_reminder.status.due")
        }
        if appState.dailyReviewSystemNotificationEnabled {
            return L("reports.review_reminder.status.notification")
        }
        return L("reports.review_reminder.status.menubar")
    }

    private var reviewReminderStatusIconName: String {
        if !appState.dailyReviewReminderEnabled {
            return "bell.slash"
        }
        if appState.dailyReviewReminderDue {
            return "bell.badge.fill"
        }
        if appState.dailyReviewSystemNotificationEnabled {
            return "bell.badge"
        }
        return "menubar.rectangle"
    }

    private var reviewReminderScheduleDetail: String {
        guard appState.dailyReviewReminderEnabled else {
            return L("reports.review_reminder.schedule.off_detail")
        }

        let reminderTime = Self.reminderTimeFormatter.string(
            from: dateForMinutesOfDay(appState.dailyReviewReminderTimeMinutes)
        )
        let key = appState.dailyReviewSystemNotificationEnabled
            ? "reports.review_reminder.schedule.notification_detail"
            : "reports.review_reminder.schedule.menubar_detail"
        return String(format: L(key), reminderTime)
    }

    private var dailyTemplateBinding: Binding<String> {
        Binding(
            get: {
                settings.displayedDailyTemplate(
                    languageIdentifier: languageManager.currentLanguage
                )
            },
            set: { settings.setCustomDailyTemplate($0) }
        )
    }

    private var weeklyTemplateBinding: Binding<String> {
        Binding(
            get: {
                settings.displayedWeeklyTemplate(
                    languageIdentifier: languageManager.currentLanguage
                )
            },
            set: { settings.setCustomWeeklyTemplate($0) }
        )
    }

    private var dailySection: some View {
        SectionCard(title: "reports.daily.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                reportFolderHeader(
                    systemImage: "doc.text",
                    folderPath: settings.dailyFolderDisplayPath,
                    folderStatus: folderStatusLine(for: .daily),
                    folderStatusIdentifier: "reports.dailyFolderStatus",
                    actions: {
                        Button {
                            chooseDailyFolder()
                        } label: {
                            reportFolderActionLabel(L("reports.choose_folder"), systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("reports.chooseDailyFolder")

                        Button {
                            dailyStatus = handleOpenFolder(result: ReportService.shared.openDailyFolder())
                        } label: {
                            reportFolderActionLabel(L("reports.open_folder"), systemImage: "folder")
                        }
                        .buttonStyle(.bordered)

                        Button {
                            generateDaily(date: Date())
                        } label: {
                            reportFolderActionLabel(L("reports.daily.generate_today"), systemImage: "doc.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("reports.generateDailyToday")
                    },
                    toggles: {
                        Toggle(L("reports.overwrite_existing"), isOn: $settings.overwriteDailyExports)
                            .toggleStyle(.switch)

                        Toggle(L("reports.daily.auto"), isOn: $settings.enableAutoDailyExport)
                            .toggleStyle(.switch)
                    }
                )

                reportComposer(
                    kind: .daily,
                    templateText: dailyTemplateBinding,
                    notes: $dailyNotes,
                    selectedPreset: $selectedDailyPreset,
                    presetPreview: selectedDailyPreset.dailyTemplate(
                        languageIdentifier: languageManager.currentLanguage
                    ),
                    applyPreset: {
                        requestDailyPresetApplication(selectedDailyPreset)
                    }
                )

                dailyReportActionBar

                reportStatusStack(
                    status: dailyStatus,
                    statusIdentifier: "reports.dailyStatus",
                    lastRun: lastRunLine(for: .daily),
                    lastRunIdentifier: "reports.dailyLastRun"
                )

                if let diagnostics = settings.dailyDiagnostics, diagnostics.userFacingErrorMessage != nil {
                    diagnosticsView(
                        diagnostics,
                        reselectAction: {
                            chooseDailyFolder()
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var weeklySection: some View {
        SectionCard(title: "reports.weekly.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                reportFolderHeader(
                    systemImage: "calendar.badge.clock",
                    folderPath: settings.weeklyFolderDisplayPath,
                    folderStatus: folderStatusLine(for: .weekly),
                    folderStatusIdentifier: "reports.weeklyFolderStatus",
                    actions: {
                        Button {
                            chooseWeeklyFolder()
                        } label: {
                            reportFolderActionLabel(L("reports.choose_folder"), systemImage: "folder.badge.plus")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("reports.chooseWeeklyFolder")

                        Button {
                            weeklyStatus = handleOpenFolder(result: ReportService.shared.openWeeklyFolder())
                        } label: {
                            reportFolderActionLabel(L("reports.open_folder"), systemImage: "folder")
                        }
                        .buttonStyle(.bordered)
                    },
                    toggles: {
                        Toggle(L("reports.overwrite_existing"), isOn: $settings.overwriteWeeklyExports)
                            .toggleStyle(.switch)

                        Toggle(L("reports.weekly.auto"), isOn: $settings.enableAutoWeeklyExport)
                            .toggleStyle(.switch)
                    }
                )

                reportComposer(
                    kind: .weekly,
                    templateText: weeklyTemplateBinding,
                    notes: $weeklyNotes,
                    selectedPreset: $selectedWeeklyPreset,
                    presetPreview: selectedWeeklyPreset.weeklyTemplate(
                        languageIdentifier: languageManager.currentLanguage
                    ),
                    applyPreset: {
                        requestWeeklyPresetApplication(selectedWeeklyPreset)
                    }
                )

                weeklyReportActionBar

                reportStatusStack(
                    status: weeklyStatus,
                    statusIdentifier: "reports.weeklyStatus",
                    lastRun: lastRunLine(for: .weekly),
                    lastRunIdentifier: "reports.weeklyLastRun"
                )

                if let diagnostics = settings.weeklyDiagnostics, diagnostics.userFacingErrorMessage != nil {
                    diagnosticsView(
                        diagnostics,
                        reselectAction: {
                            chooseWeeklyFolder()
                        }
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var dailyReportActionBar: some View {
        reportActionBar(
            titleKey: "reports.daily.actions.title",
            detailKey: "reports.daily.actions.detail",
            systemImage: "doc.badge.plus",
            statusText: String(format: L("reports.daily.actions.status"), selectedReportDayText),
            statusSystemImage: "calendar",
            tone: .info
        ) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                    dailyResetTemplateButton
                    dailyPreviewButton
                    dailyCopyButton
                }
                HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                    dailyGenerateSelectedButton
                    dailyGenerateTodayButton
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reports.daily.actions")
        }
    }

    private var dailyResetTemplateButton: some View {
        Button {
            pendingTemplateReset = .daily
        } label: {
            reportActionButtonLabel(L("reports.reset_default"), systemImage: "arrow.counterclockwise")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("reports.daily.resetTemplate")
    }

    private var dailyPreviewButton: some View {
        Button {
            previewDaily(date: appState.selectedDate)
        } label: {
            reportActionButtonLabel(L("reports.preview"), systemImage: "doc.text.magnifyingglass")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("reports.daily.preview")
    }

    private var dailyCopyButton: some View {
        Button {
            copyDailyToClipboard(date: appState.selectedDate)
        } label: {
            reportGeneratingActionButtonLabel(
                isGenerating: dailyReportIsGenerating,
                idleTitle: L("reports.daily.copy_selected"),
                systemImage: "doc.on.doc"
            )
        }
        .buttonStyle(.bordered)
        .disabled(dailyReportIsGenerating)
        .accessibilityIdentifier("reports.daily.copy")
    }

    private var dailyGenerateSelectedButton: some View {
        Button {
            generateDaily(date: appState.selectedDate)
        } label: {
            reportGeneratingActionButtonLabel(
                isGenerating: dailyReportIsGenerating,
                idleTitle: L("reports.daily.generate_selected"),
                systemImage: "calendar.badge.checkmark"
            )
        }
        .buttonStyle(.borderedProminent)
        .disabled(dailyReportIsGenerating)
        .accessibilityIdentifier("reports.generateDailySelected")
    }

    private var dailyGenerateTodayButton: some View {
        Button {
            generateDaily(date: Date())
        } label: {
            reportGeneratingActionButtonLabel(
                isGenerating: dailyReportIsGenerating,
                idleTitle: L("reports.daily.generate_today"),
                systemImage: "doc.badge.plus"
            )
        }
        .buttonStyle(.borderedProminent)
        .disabled(dailyReportIsGenerating)
        .accessibilityIdentifier("reports.generateDailyTodayBottom")
    }

    private var weeklyReportActionBar: some View {
        reportActionBar(
            titleKey: "reports.weekly.actions.title",
            detailKey: "reports.weekly.actions.detail",
            systemImage: "calendar.badge.clock",
            statusText: String(format: L("reports.weekly.actions.status"), selectedWeeklyReportRangeText),
            statusSystemImage: "calendar.badge.clock",
            tone: .info
        ) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                    weeklyResetTemplateButton
                    weeklyPreviewButton
                    weeklyCopyButton
                }
                HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                    weeklyGenerateSelectedButton
                    weeklyGenerateCurrentButton
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reports.weekly.actions")
        }
    }

    private var weeklyResetTemplateButton: some View {
        Button {
            pendingTemplateReset = .weekly
        } label: {
            reportActionButtonLabel(L("reports.reset_default"), systemImage: "arrow.counterclockwise")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("reports.weekly.resetTemplate")
    }

    private var templateResetConfirmationBinding: Binding<Bool> {
        Binding(
            get: { pendingTemplateReset != nil },
            set: { isPresented in
                if !isPresented {
                    pendingTemplateReset = nil
                }
            }
        )
    }

    @ViewBuilder
    private var templateResetConfirmationActions: some View {
        if let pendingTemplateReset {
            Button(L(pendingTemplateReset.actionKey), role: .destructive) {
                resetTemplate(pendingTemplateReset)
                self.pendingTemplateReset = nil
            }
            .accessibilityIdentifier("\(pendingTemplateReset.accessibilityPrefix).resetConfirm")
        }

        Button(L("actions.cancel"), role: .cancel) {
            pendingTemplateReset = nil
        }
        .accessibilityIdentifier("reports.template.resetCancel")
    }

    private var templateResetConfirmationMessage: String {
        guard let pendingTemplateReset else { return "" }
        return L(pendingTemplateReset.messageKey)
    }

    private var presetApplicationConfirmationBinding: Binding<Bool> {
        Binding(
            get: { pendingPresetApplication != nil },
            set: { isPresented in
                if !isPresented {
                    pendingPresetApplication = nil
                }
            }
        )
    }

    @ViewBuilder
    private var presetApplicationConfirmationActions: some View {
        if let pendingPresetApplication {
            Button(L("reports.template.apply_confirm.action"), role: .destructive) {
                applyPreset(pendingPresetApplication)
                self.pendingPresetApplication = nil
            }
            .accessibilityIdentifier("reports.template.applyConfirm")
        }

        Button(L("actions.cancel"), role: .cancel) {
            pendingPresetApplication = nil
        }
        .accessibilityIdentifier("reports.template.applyCancel")
    }

    private var presetApplicationConfirmationMessage: String {
        guard let pendingPresetApplication else { return "" }
        return String(
            format: L(pendingPresetApplication.messageKey),
            L(pendingPresetApplication.preset.titleKey)
        )
    }

    private func requestDailyPresetApplication(_ preset: ReportTemplatePreset) {
        if settings.dailyTemplateIsCustom {
            pendingPresetApplication = .daily(preset)
        } else {
            applyPreset(.daily(preset))
        }
    }

    private func requestWeeklyPresetApplication(_ preset: ReportTemplatePreset) {
        if settings.weeklyTemplateIsCustom {
            pendingPresetApplication = .weekly(preset)
        } else {
            applyPreset(.weekly(preset))
        }
    }

    private func applyPreset(_ target: ReportPresetApplicationTarget) {
        let preset = target.preset
        switch target {
        case .daily:
            settings.applyDailyPreset(
                preset,
                languageIdentifier: languageManager.currentLanguage
            )
            dailyStatus = StatusMessage(
                text: String(format: L("reports.template_presets.applied"), L(preset.titleKey)),
                isError: false
            )
        case .weekly:
            settings.applyWeeklyPreset(
                preset,
                languageIdentifier: languageManager.currentLanguage
            )
            weeklyStatus = StatusMessage(
                text: String(format: L("reports.template_presets.applied"), L(preset.titleKey)),
                isError: false
            )
        }
    }

    private func resetTemplate(_ target: ReportTemplateResetTarget) {
        switch target {
        case .daily:
            settings.resetDailyTemplate(languageIdentifier: languageManager.currentLanguage)
            selectedDailyPreset = .retrospective
            dailyStatus = StatusMessage(text: L("reports.template.reset_confirm.daily_done"), isError: false)
        case .weekly:
            settings.resetWeeklyTemplate(languageIdentifier: languageManager.currentLanguage)
            selectedWeeklyPreset = .retrospective
            weeklyStatus = StatusMessage(text: L("reports.template.reset_confirm.weekly_done"), isError: false)
        }
    }

    private var weeklyPreviewButton: some View {
        Button {
            previewWeekly(date: appState.selectedDate)
        } label: {
            reportActionButtonLabel(L("reports.preview"), systemImage: "doc.text.magnifyingglass")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("reports.weekly.preview")
    }

    private var weeklyCopyButton: some View {
        Button {
            copyWeeklyToClipboard(date: appState.selectedDate)
        } label: {
            reportGeneratingActionButtonLabel(
                isGenerating: weeklyReportIsGenerating,
                idleTitle: L("reports.weekly.copy_selected"),
                systemImage: "doc.on.doc"
            )
        }
        .buttonStyle(.bordered)
        .disabled(weeklyReportIsGenerating)
        .accessibilityIdentifier("reports.weekly.copy")
    }

    private var weeklyGenerateSelectedButton: some View {
        Button {
            generateWeekly(date: appState.selectedDate)
        } label: {
            reportGeneratingActionButtonLabel(
                isGenerating: weeklyReportIsGenerating,
                idleTitle: L("reports.weekly.generate_selected"),
                systemImage: "calendar.badge.checkmark"
            )
        }
        .buttonStyle(.borderedProminent)
        .disabled(weeklyReportIsGenerating)
        .accessibilityIdentifier("reports.generateWeeklySelected")
    }

    private var weeklyGenerateCurrentButton: some View {
        Button {
            generateWeekly(date: Date())
        } label: {
            reportGeneratingActionButtonLabel(
                isGenerating: weeklyReportIsGenerating,
                idleTitle: L("reports.weekly.generate_this"),
                systemImage: "calendar.badge.plus"
            )
        }
        .buttonStyle(.borderedProminent)
        .disabled(weeklyReportIsGenerating)
        .accessibilityIdentifier("reports.generateWeeklyCurrent")
    }

    private func reportActionButtonLabel(_ title: String, systemImage: String) -> some View {
        ActionButtonLabel(title, systemImage: systemImage)
    }

    @ViewBuilder
    private func reportGeneratingActionButtonLabel(isGenerating: Bool, idleTitle: String, systemImage: String) -> some View {
        if isGenerating {
            ProgressActionButtonLabel(L("reports.status.generating"))
        } else {
            reportActionButtonLabel(idleTitle, systemImage: systemImage)
        }
    }

    @ViewBuilder
    private func reportExportingActionButtonLabel(isExporting: Bool, idleTitle: String, systemImage: String) -> some View {
        if isExporting {
            ProgressActionButtonLabel(L("reports.status.exporting"))
        } else {
            reportActionButtonLabel(idleTitle, systemImage: systemImage)
        }
    }

    private func reportCompactActionLabel(_ title: String, systemImage: String) -> some View {
        ActionButtonLabel(title, systemImage: systemImage, fillsWidth: false)
    }

    private static var previewDateFormatter: DateFormatter {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.calendar = .current
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter
    }

    private static let blockTimeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        return formatter
    }()

    private func reportFolderHeader<Actions: View, Toggles: View>(
        systemImage: String,
        folderPath: String,
        folderStatus: StatusMessage,
        folderStatusIdentifier: String,
        @ViewBuilder actions: () -> Actions,
        @ViewBuilder toggles: () -> Toggles
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                    reportFolderHeaderCopy(
                        systemImage: systemImage,
                        folderPath: folderPath,
                        folderStatus: folderStatus,
                        folderStatusIdentifier: folderStatusIdentifier
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)

                    reportFolderActions(actions)
                        .frame(width: 360, alignment: .leading)
                }

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    reportFolderHeaderCopy(
                        systemImage: systemImage,
                        folderPath: folderPath,
                        folderStatus: folderStatus,
                        folderStatusIdentifier: folderStatusIdentifier
                    )

                    reportFolderActions(actions)
                }
            }

            Divider()

            reportFolderToggles(toggles)
        }
        .padding(DesignSystem.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .stroke(DesignSystem.Colors.separator.opacity(0.42), lineWidth: 1)
        )
    }

    private func reportFolderHeaderCopy(
        systemImage: String,
        folderPath: String,
        folderStatus: StatusMessage,
        folderStatusIdentifier: String
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: systemImage,
                tone: folderStatus.isError ? .warning : .success,
                accessibilityLabel: L("reports.destination.title")
            )

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                Text(L("reports.destination.title"))
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(String(format: L("reports.folder.label"), folderPath))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                    .help(String(format: L("reports.folder.label"), folderPath))

                StatusPill(
                    folderStatus.text,
                    systemImage: folderStatus.isError ? "exclamationmark.triangle.fill" : "checkmark",
                    tone: folderStatus.isError ? .warning : .success
                )
                .accessibilityIdentifier(folderStatusIdentifier)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .layoutPriority(1)
    }

    private func reportFolderActions<Actions: View>(_ actions: () -> Actions) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 170), spacing: DesignSystem.Spacing.sm, alignment: .leading)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            actions()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reportFolderActionLabel(_ title: String, systemImage: String) -> some View {
        ActionButtonLabel(title, systemImage: systemImage)
    }

    private func reportFolderToggles<Toggles: View>(_ toggles: () -> Toggles) -> some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 190), spacing: DesignSystem.Spacing.md)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            toggles()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func reportComposer(
        kind: ReportKind,
        templateText: Binding<String>,
        notes: Binding<String>,
        selectedPreset: Binding<ReportTemplatePreset>,
        presetPreview: String,
        applyPreset: @escaping () -> Void
    ) -> some View {
        let accessibilityPrefix = kind == .daily ? "reports.daily" : "reports.weekly"

        return VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 320), spacing: DesignSystem.Spacing.md)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.md
            ) {
                ReportTemplateEditorView(
                    text: templateText,
                    accessibilityPrefix: accessibilityPrefix
                )

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    ReportPresetPanelView(
                        selectedPreset: selectedPreset,
                        previewText: presetPreview,
                        accessibilityPrefix: accessibilityPrefix,
                        applyAction: applyPreset
                    )

                    ReportVariablesPanelView(kind: kind)
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }

            ReportNotesEditorView(
                text: notes,
                accessibilityPrefix: accessibilityPrefix
            )
        }
    }

    private func reportActionBar<Content: View>(
        titleKey: LocalizedStringKey,
        detailKey: LocalizedStringKey,
        systemImage: String,
        statusText: String,
        statusSystemImage: String,
        tone: DesignSystem.StatusTone,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                    reportActionBarLead(titleKey: titleKey, detailKey: detailKey, systemImage: systemImage, tone: tone)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    StatusPill(statusText, systemImage: statusSystemImage, tone: tone)
                        .fixedSize(horizontal: true, vertical: false)
                }

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    reportActionBarLead(titleKey: titleKey, detailKey: detailKey, systemImage: systemImage, tone: tone)
                    StatusPill(statusText, systemImage: statusSystemImage, tone: tone)
                }
            }

            Divider()

            content()
        }
        .padding(.horizontal, DesignSystem.Spacing.md)
        .padding(.vertical, DesignSystem.Spacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.45))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .stroke(DesignSystem.Colors.separator.opacity(0.35), lineWidth: 1)
        )
    }

    private func reportActionBarLead(
        titleKey: LocalizedStringKey,
        detailKey: LocalizedStringKey,
        systemImage: String,
        tone: DesignSystem.StatusTone
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: systemImage,
                tone: tone,
                accessibilityLabel: L("reports.actions.title")
            )

            VStack(alignment: .leading, spacing: 3) {
                Text(titleKey)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(detailKey)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func reportStatusStack(
        status: StatusMessage?,
        statusIdentifier: String,
        lastRun: StatusMessage,
        lastRunIdentifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
            ExportStatusLine(status: status, accessibilityIdentifier: statusIdentifier)
            ExportStatusLine(status: lastRun, accessibilityIdentifier: lastRunIdentifier)
        }
    }

    private func previewDaily(date: Date) {
        let day = Self.previewDateFormatter.string(from: date)
        let requestGeneration = beginPreview(
            kind: .daily,
            date: date,
            title: String(format: L("reports.preview.title.daily"), day)
        )
        ReportService.shared.previewDailyReport(date: date, notes: dailyNotes) { result in
            DispatchQueue.main.async {
                finishPreview(result: result, requestGeneration: requestGeneration)
            }
        }
    }

    private func previewWeekly(date: Date) {
        let day = Self.previewDateFormatter.string(from: date)
        let requestGeneration = beginPreview(
            kind: .weekly,
            date: date,
            title: String(format: L("reports.preview.title.weekly"), day)
        )
        ReportService.shared.previewWeeklyReport(for: date, notes: weeklyNotes) { result in
            DispatchQueue.main.async {
                finishPreview(result: result, requestGeneration: requestGeneration)
            }
        }
    }

    @discardableResult
    private func beginPreview(kind: ReportKind, date: Date, title: String) -> Int {
        previewRequestGeneration &+= 1
        previewKind = kind
        previewDate = date
        previewTitle = title
        previewContent = ""
        previewError = nil
        isPreviewLoading = true
        showPreviewSheet = true
        return previewRequestGeneration
    }

    private func finishPreview(result: Result<String, Error>, requestGeneration: Int) {
        guard requestGeneration == previewRequestGeneration, showPreviewSheet else { return }
        isPreviewLoading = false
        switch result {
        case .success(let content):
            previewContent = content
        case .failure(let error):
            previewError = UserFacingErrorMessage.loggedMessage(
                for: error,
                context: "Generate report preview failed",
                category: "report"
            )
        }
    }

    private func invalidatePreviewRequest() {
        previewRequestGeneration &+= 1
        isPreviewLoading = false
    }

    private func copyPreviewToClipboard() -> Bool {
        let value = previewContent
        guard !value.isEmpty else { return false }
        return ClipboardService.copy(value)
    }

    private func generatePreviewReport() -> Bool {
        guard let previewKind else { return false }
        switch previewKind {
        case .daily:
            return generateDaily(date: previewDate)
        case .weekly:
            return generateWeekly(date: previewDate)
        }
    }

    private var previewExportIsRunning: Bool {
        switch previewKind {
        case .daily:
            return dailyReportIsGenerating
        case .weekly:
            return weeklyReportIsGenerating
        case nil:
            return false
        }
    }

    private var previewExportTitle: String {
        switch previewKind {
        case .daily:
            return L("reports.preview.save_daily")
        case .weekly:
            return L("reports.preview.save_weekly")
        case nil:
            return L("reports.preview.save")
        }
    }

    private var previewSheet: some View {
        ReportPreviewSheet(
            title: previewTitle,
            isLoading: isPreviewLoading,
            content: previewContent,
            error: previewError,
            exportTitle: previewExportTitle,
            isExporting: previewExportIsRunning,
            onRetry: retryPreview,
            onExport: generatePreviewReport,
            onCopy: copyPreviewToClipboard
        )
    }

    private func retryPreview() {
        guard let previewKind else { return }
        switch previewKind {
        case .daily:
            previewDaily(date: previewDate)
        case .weekly:
            previewWeekly(date: previewDate)
        }
    }

    @discardableResult
    private func generateDaily(date: Date) -> Bool {
        guard !dailyReportIsGenerating else { return false }
        TelemetryService.shared.increment("export_daily_clicked")
        dailyStatus = StatusMessage(text: L("reports.status.generating"), isError: false)
        let started = reportService.generateDailyReport(date: date, notes: dailyNotes) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let info):
                    let message = String(format: L("reports.daily.saved"), info.fileName)
                    dailyStatus = StatusMessage(text: message, isError: false)
                    settings.recordExportSuccess(kind: .daily, fileName: info.fileName)
                    TelemetryService.shared.increment("export_daily_success")
                case .failure(let error):
                    let message = errorMessageWithReselectHint(error)
                    dailyStatus = StatusMessage(text: message, isError: true)
                    settings.recordExportFailure(kind: .daily)
                    TelemetryService.shared.increment("export_daily_failure")
                }
            }
        }
        if !started {
            dailyStatus = StatusMessage(text: L("reports.status.already_running"), isError: false)
        }
        return started
    }

    private func copyDailyToClipboard(date: Date) {
        guard !dailyReportIsGenerating else { return }
        TelemetryService.shared.increment("export_daily_copy_clicked")
        isDailyCopyRunning = true
        dailyStatus = StatusMessage(text: L("reports.status.generating"), isError: false)
        ReportService.shared.previewDailyReport(date: date, notes: dailyNotes) { result in
            DispatchQueue.main.async {
                isDailyCopyRunning = false
                switch result {
                case .success(let markdown):
                    let copied = ClipboardService.copy(markdown)
                    dailyStatus = StatusMessage(
                        text: L(copied ? "reports.status.copied" : "status.clipboard_copy_failed"),
                        isError: !copied
                    )
                case .failure(let error):
                    dailyStatus = StatusMessage(text: errorMessageWithReselectHint(error), isError: true)
                }
            }
        }
    }

    @discardableResult
    private func generateWeekly(date: Date) -> Bool {
        guard !weeklyReportIsGenerating else { return false }
        TelemetryService.shared.increment("export_weekly_clicked")
        weeklyStatus = StatusMessage(text: L("reports.status.generating"), isError: false)
        let started = reportService.generateWeeklyReport(for: date, notes: weeklyNotes) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let info):
                    let message = String(format: L("reports.weekly.saved"), info.fileName)
                    weeklyStatus = StatusMessage(text: message, isError: false)
                    settings.recordExportSuccess(kind: .weekly, fileName: info.fileName)
                    TelemetryService.shared.increment("export_weekly_success")
                case .failure(let error):
                    let message = errorMessageWithReselectHint(error)
                    weeklyStatus = StatusMessage(text: message, isError: true)
                    settings.recordExportFailure(kind: .weekly)
                    TelemetryService.shared.increment("export_weekly_failure")
                }
            }
        }
        if !started {
            weeklyStatus = StatusMessage(text: L("reports.status.already_running"), isError: false)
        }
        return started
    }

    private func copyWeeklyToClipboard(date: Date) {
        guard !weeklyReportIsGenerating else { return }
        TelemetryService.shared.increment("export_weekly_copy_clicked")
        isWeeklyCopyRunning = true
        weeklyStatus = StatusMessage(text: L("reports.status.generating"), isError: false)
        ReportService.shared.previewWeeklyReport(for: date, notes: weeklyNotes) { result in
            DispatchQueue.main.async {
                isWeeklyCopyRunning = false
                switch result {
                case .success(let markdown):
                    let copied = ClipboardService.copy(markdown)
                    weeklyStatus = StatusMessage(
                        text: L(copied ? "reports.status.copied" : "status.clipboard_copy_failed"),
                        isError: !copied
                    )
                case .failure(let error):
                    weeklyStatus = StatusMessage(text: errorMessageWithReselectHint(error), isError: true)
                }
            }
        }
    }

    private struct ReportPreviewSheet: View {
        let title: String
        let isLoading: Bool
        let content: String
        let error: String?
        let exportTitle: String
        let isExporting: Bool
        let onRetry: () -> Void
        let onExport: () -> Bool
        let onCopy: () -> Bool

        @Environment(\.dismiss) private var dismiss
        @State private var copyStatus: StatusMessage?
        @State private var showIssueDetails = false

        var body: some View {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                previewHeader

                Divider()

                if previewIsReady {
                    previewCheckStrip
                }

                if let error {
                    previewIssueCard(error: error)
                } else if content.isEmpty && isLoading {
                    previewPendingState(
                        titleKey: "reports.preview.loading",
                        detailKey: "reports.preview.loading_detail",
                        systemImage: "doc.text.magnifyingglass",
                        tone: .info,
                        accessibilityIdentifier: "reports.preview.loadingState"
                    )
                } else if content.isEmpty {
                    previewPendingState(
                        titleKey: "reports.preview.empty",
                        detailKey: "reports.preview.empty_detail",
                        systemImage: "doc.text",
                        tone: .neutral,
                        accessibilityIdentifier: "reports.preview.emptyState"
                    )
                } else {
                    ScrollView {
                        ReportMarkdownPreviewView(markdown: content)
                            .padding(.bottom, 8)
                    }
                }
            }
            .padding(20)
            .frame(
                minWidth: 420,
                idealWidth: 760,
                maxWidth: .infinity,
                minHeight: 420,
                idealHeight: 560,
                maxHeight: .infinity
            )
            .onChange(of: content) { _, _ in
                copyStatus = nil
            }
        }

        private func previewPendingState(
            titleKey: String,
            detailKey: String,
            systemImage: String,
            tone: DesignSystem.StatusTone,
            accessibilityIdentifier: String
        ) -> some View {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                EmptyStateView(
                    title: L(titleKey),
                    subtitle: L(detailKey),
                    systemImage: systemImage,
                    tone: tone
                )
            }
            .padding(DesignSystem.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .fill(tone.color.opacity(0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(tone.color.opacity(0.18), lineWidth: 1)
            )
            .accessibilityIdentifier(accessibilityIdentifier)
        }

        private var previewHeader: some View {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 300), spacing: DesignSystem.Spacing.lg, alignment: .topLeading)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.md
            ) {
                previewHeaderSummary
                previewActionButtons
            }
            .padding(DesignSystem.Spacing.md)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .fill(previewTone.color.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(previewTone.color.opacity(0.20), lineWidth: 1)
            )
            .accessibilityIdentifier("reports.preview.header")
        }

        private var previewHeaderSummary: some View {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(
                    systemImage: previewIconName,
                    tone: previewTone,
                    accessibilityLabel: previewStatusText
                )

                VStack(alignment: .leading, spacing: 5) {
                    previewTitleRow

                    Text(previewHeaderDetail)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    StatusPill(previewStatusText, systemImage: previewStatusIconName, tone: previewTone)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var previewTitleRow: some View {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.sm) {
                    previewTitleText(lineLimit: 1)

                    if isLoading {
                        previewLoadingIndicator
                    }
                }

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                    previewTitleText(lineLimit: 2)

                    if isLoading {
                        previewLoadingIndicator
                    }
                }
            }
        }

        private func previewTitleText(lineLimit: Int) -> some View {
            Text(title)
                .font(.headline.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.primaryText)
                .lineLimit(lineLimit)
                .minimumScaleFactor(0.86)
                .fixedSize(horizontal: false, vertical: true)
        }

        private var previewLoadingIndicator: some View {
            ProgressView()
                .controlSize(.small)
                .accessibilityHidden(true)
        }

        private var previewActionButtons: some View {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 154), spacing: DesignSystem.Spacing.sm, alignment: .leading)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                if isExporting {
                    StatusPill(
                        L("reports.status.generating"),
                        systemImage: "arrow.triangle.2.circlepath",
                        tone: .info
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("reports.preview.exportStatus")
                }

                if let copyStatus {
                    StatusPill(
                        copyStatus.text,
                        systemImage: copyStatus.isError ? "xmark.circle.fill" : "checkmark",
                        tone: copyStatus.isError ? .critical : .success
                    )
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityIdentifier("reports.preview.copyStatus")
                }

                Button {
                    let copied = onCopy()
                    copyStatus = StatusMessage(
                        text: L(copied ? "reports.preview.copied" : "status.clipboard_copy_failed"),
                        isError: !copied
                    )
                } label: {
                    previewActionLabel(L("reports.copy"), systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .disabled(content.isEmpty)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("reports.preview.copy")

                Button {
                    if onExport() {
                        dismiss()
                    }
                } label: {
                    previewActionLabel(exportTitle, systemImage: "square.and.arrow.down")
                }
                .buttonStyle(.borderedProminent)
                .disabled(content.isEmpty || isLoading || error != nil || isExporting)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("reports.preview.save")

                Button {
                    dismiss()
                } label: {
                    previewActionLabel(L("actions.close"), systemImage: "xmark")
                }
                .buttonStyle(.bordered)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("reports.preview.close")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private func previewActionLabel(_ title: String, systemImage: String) -> some View {
            ActionButtonLabel(title, systemImage: systemImage, fillsWidth: false)
        }

        private func previewIssueCard(error: String) -> some View {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 280), spacing: DesignSystem.Spacing.md, alignment: .topLeading)],
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.md
                ) {
                    previewIssueSummary
                    previewIssueActions
                }

                previewIssueSupportDetails(error: error)
            }
            .padding(DesignSystem.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .fill(DesignSystem.StatusTone.critical.color.opacity(0.07))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(DesignSystem.StatusTone.critical.color.opacity(0.22), lineWidth: 1)
            )
            .accessibilityIdentifier("reports.preview.issueCard")
        }

        private func previewIssueSupportDetails(error: String) -> some View {
            let trimmedError = error.trimmingCharacters(in: .whitespacesAndNewlines)

            return DisclosureGroup(isExpanded: $showIssueDetails) {
                Text(trimmedError.isEmpty ? error : trimmedError)
                    .font(.caption.monospaced())
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .help(error)
                    .padding(DesignSystem.Spacing.sm)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                            .fill(DesignSystem.Colors.cardBackground.opacity(0.72))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                            .stroke(DesignSystem.Colors.separator.opacity(0.22), lineWidth: 1)
                    )
                    .padding(.top, DesignSystem.Spacing.xs)
            } label: {
                previewActionLabel(L("reports.preview.issue.support_details"), systemImage: "wrench.and.screwdriver")
                    .font(.caption.weight(.semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var previewIssueSummary: some View {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(
                    systemImage: "doc.text.magnifyingglass",
                    tone: .critical,
                    accessibilityLabel: L("reports.preview.failed")
                )

                VStack(alignment: .leading, spacing: 5) {
                    Text("reports.preview.issue.title")
                        .font(.headline.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.primaryText)

                    Text("reports.preview.issue.detail")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    StatusPill(
                        L("reports.preview.issue.status"),
                        systemImage: "exclamationmark.triangle.fill",
                        tone: .critical
                    )
                }
            }
        }

        private var previewIssueActions: some View {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 154), spacing: DesignSystem.Spacing.sm, alignment: .leading)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                previewIssueRetryButton
                previewIssueHealthButton
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        private var previewIssueRetryButton: some View {
            Button {
                onRetry()
            } label: {
                previewActionLabel(L("reports.preview.issue.retry"), systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.Colors.accentSkyBlue)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("reports.preview.issue.retry")
        }

        private var previewIssueHealthButton: some View {
            Button {
                AppWindowRouter.shared.open(.settings(.supportHealth))
            } label: {
                previewActionLabel(L("reports.preview.issue.open_health"), systemImage: "stethoscope")
            }
            .buttonStyle(.bordered)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityIdentifier("reports.preview.issue.openHealth")
        }

        private var previewIsReady: Bool {
            !content.isEmpty && !isLoading && error == nil
        }

        private var previewTone: DesignSystem.StatusTone {
            if error != nil {
                return .critical
            }
            if isLoading {
                return .info
            }
            if content.isEmpty {
                return .neutral
            }
            return .success
        }

        private var previewIconName: String {
            if error != nil {
                return "exclamationmark.triangle.fill"
            }
            if isLoading {
                return "doc.text.magnifyingglass"
            }
            if content.isEmpty {
                return "doc.text"
            }
            return "checkmark.seal.fill"
        }

        private var previewStatusIconName: String {
            if error != nil {
                return "exclamationmark.triangle.fill"
            }
            if isLoading {
                return "clock"
            }
            if content.isEmpty {
                return "doc.text"
            }
            return "checkmark"
        }

        private var previewStatusText: String {
            if error != nil {
                return L("reports.preview.status.failed")
            }
            if isLoading {
                return L("reports.preview.status.loading")
            }
            if content.isEmpty {
                return L("reports.preview.status.empty")
            }
            return L("reports.preview.status.ready")
        }

        private var previewHeaderDetail: String {
            if error != nil {
                return L("reports.preview.failed_detail")
            }
            if isLoading {
                return L("reports.preview.loading_detail")
            }
            if content.isEmpty {
                return L("reports.preview.empty_detail")
            }
            return String(format: L("reports.preview.ready_detail"), previewSectionCount, previewLineCount)
        }

        private var previewLineCount: Int {
            content.split(whereSeparator: \.isNewline).count
        }

        private var previewSectionCount: Int {
            let count = content
                .split(whereSeparator: \.isNewline)
                .map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { $0.hasPrefix("#") }
                .count
            return max(1, count)
        }

        private var previewCheckStrip: some View {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                Text("reports.preview.check.title")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)

                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 180), spacing: DesignSystem.Spacing.sm, alignment: .topLeading)],
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.sm
                ) {
                    previewCheckItem(
                        titleKey: "reports.preview.check.story_title",
                        detailKey: "reports.preview.check.story_detail",
                        systemImage: "text.alignleft",
                        accessibilityIdentifier: "reports.preview.check.story"
                    )
                    previewCheckItem(
                        titleKey: "reports.preview.check.context_title",
                        detailKey: "reports.preview.check.context_detail",
                        systemImage: "note.text",
                        accessibilityIdentifier: "reports.preview.check.context"
                    )
                    previewCheckItem(
                        titleKey: "reports.preview.check.output_title",
                        detailKey: "reports.preview.check.output_detail",
                        systemImage: "doc.text",
                        accessibilityIdentifier: "reports.preview.check.output"
                    )
                }
            }
            .accessibilityIdentifier("reports.preview.check")
        }

        private func previewCheckItem(
            titleKey: String,
            detailKey: String,
            systemImage: String,
            accessibilityIdentifier: String
        ) -> some View {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                Image(systemName: systemImage)
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.accentSkyBlue)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(titleKey))
                        .font(.caption.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(LocalizedStringKey(detailKey))
                        .font(.caption2)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 0)
            }
            .padding(DesignSystem.Spacing.sm)
            .frame(minWidth: 160, maxWidth: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .fill(DesignSystem.Colors.background.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(DesignSystem.Colors.separator.opacity(0.34), lineWidth: 1)
            )
            .accessibilityIdentifier(accessibilityIdentifier)
        }
    }

    private struct ReportMarkdownPreviewView: View {
        let markdown: String

        var body: some View {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                previewDocumentHeader

                markdownBody
                    .font(.body)
                    .lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
                    .padding(.horizontal, 28)
                    .padding(.vertical, 24)
                    .background(
                        RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                            .fill(Color(nsColor: .textBackgroundColor).opacity(0.98))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                            .stroke(DesignSystem.Colors.separator.opacity(0.35), lineWidth: 1)
                    )
            }
            .padding(DesignSystem.Spacing.md)
            .frame(maxWidth: 760, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .fill(DesignSystem.Colors.cardBackground.opacity(0.96))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(DesignSystem.Colors.separator.opacity(0.38), lineWidth: 1)
            )
            .shadow(color: Color.black.opacity(0.045), radius: 7, x: 0, y: 2)
            .frame(maxWidth: .infinity, alignment: .top)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("reports.preview.document")
        }

        private var markdownBody: some View {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(Array(markdownLines.enumerated()), id: \.offset) { _, line in
                    markdownLine(line)
                }
            }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(L("reports.preview.document.title"))
            .accessibilityValue(markdown)
            .accessibilityIdentifier("reports.preview.document.content")
        }

        private var markdownLines: [String] {
            markdown
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .components(separatedBy: "\n")
        }

        @ViewBuilder
        private func markdownLine(_ line: String) -> some View {
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            if trimmed.isEmpty {
                Color.clear
                    .frame(height: 8)
                    .accessibilityHidden(true)
            } else if trimmed.hasPrefix("### ") {
                Text(inlineMarkdown(String(trimmed.dropFirst(4))))
                    .font(.subheadline.weight(.semibold))
                    .padding(.top, 3)
            } else if trimmed.hasPrefix("## ") {
                Text(inlineMarkdown(String(trimmed.dropFirst(3))))
                    .font(.headline)
                    .padding(.top, 5)
            } else if trimmed.hasPrefix("# ") {
                Text(inlineMarkdown(String(trimmed.dropFirst(2))))
                    .font(.title3.weight(.bold))
                    .padding(.bottom, 2)
            } else if let bulletText = unorderedListText(in: trimmed) {
                HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.sm) {
                    Text("•")
                        .fontWeight(.semibold)

                    Text(inlineMarkdown(bulletText))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.leading, DesignSystem.Spacing.sm)
            } else if trimmed.hasPrefix("> ") {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                    Capsule()
                        .fill(DesignSystem.Colors.separator)
                        .frame(width: 3)

                    Text(inlineMarkdown(String(trimmed.dropFirst(2))))
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else if trimmed.contains("|") {
                Text(verbatim: trimmed)
                    .font(.system(.caption, design: .monospaced))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text(inlineMarkdown(line))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        private func unorderedListText(in line: String) -> String? {
            guard line.count >= 2 else { return nil }
            let prefix = line.prefix(2)
            guard prefix == "- " || prefix == "* " || prefix == "+ " else { return nil }
            return String(line.dropFirst(2))
        }

        private func inlineMarkdown(_ value: String) -> AttributedString {
            (try? AttributedString(
                markdown: value,
                options: AttributedString.MarkdownParsingOptions(
                    interpretedSyntax: .inlineOnlyPreservingWhitespace
                )
            )) ?? AttributedString(value)
        }

        private var previewDocumentHeader: some View {
            HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
                IconWell(
                    systemImage: "doc.richtext",
                    tone: .success,
                    accessibilityLabel: L("reports.preview.document.title")
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("reports.preview.document.title")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("reports.preview.document.detail")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: DesignSystem.Spacing.sm)

                StatusPill(L("reports.preview.document.status"), systemImage: "curlybraces", tone: .success)
                    .fixedSize(horizontal: true, vertical: false)
            }
            .accessibilityIdentifier("reports.preview.document.header")
        }

    }

    private func exportCsv() {
        guard !csvExportIsRunning else { return }

        TelemetryService.shared.increment("export_csv_clicked")
        csvStatus = StatusMessage(text: L("reports.status.exporting"), isError: false)
        let range = csvExportRange()
        let columns = selectedCSVColumns
        let started = reportService.exportCSV(range: range, columns: columns) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let info):
                    let message = localizedDelimitedExportSuccessReceipt(
                        artifactKind: .activity,
                        disposition: info.disposition,
                        preservedConflictingFiles: info.preservedConflictingFiles,
                        fileName: info.fileName
                    )
                    csvStatus = StatusMessage(text: message, isError: false)
                    settings.recordExportSuccess(
                        kind: .csv,
                        fileName: info.fileName,
                        disposition: info.disposition,
                        preservedConflictingFiles: info.preservedConflictingFiles
                    )
                    TelemetryService.shared.increment("export_csv_success")
                case .failure(let error):
                    let message = errorMessageWithReselectHint(error)
                    csvStatus = StatusMessage(text: message, isError: true)
                    settings.recordExportFailure(kind: .csv)
                    TelemetryService.shared.increment("export_csv_failure")
                }
            }
        }
        if !started {
            csvStatus = StatusMessage(text: L("reports.status.already_running"), isError: false)
        }
    }

    private func exportTimesheet() {
        guard !timesheetExportIsRunning else { return }

        TelemetryService.shared.increment("export_timesheet_clicked")
        timesheetStatus = StatusMessage(text: L("reports.status.exporting"), isError: false)
        let range = csvExportRange()
        let started = reportService.exportTimesheet(range: range) { result in
            DispatchQueue.main.async {
                switch result {
                case .success(let info):
                    let message = localizedDelimitedExportSuccessReceipt(
                        artifactKind: .timesheet,
                        disposition: info.disposition,
                        preservedConflictingFiles: info.preservedConflictingFiles,
                        fileName: info.fileName
                    )
                    timesheetStatus = StatusMessage(text: message, isError: false)
                    settings.recordTimesheetExportSuccess(
                        fileName: info.fileName,
                        disposition: info.disposition,
                        preservedConflictingFiles: info.preservedConflictingFiles
                    )
                    TelemetryService.shared.increment("export_timesheet_success")
                case .failure(let error):
                    let message = errorMessageWithReselectHint(error)
                    timesheetStatus = StatusMessage(text: message, isError: true)
                    settings.recordTimesheetExportFailure()
                    TelemetryService.shared.increment("export_timesheet_failure")
                }
            }
        }
        if !started {
            timesheetStatus = StatusMessage(text: L("reports.status.already_running"), isError: false)
        }
    }

    private var selectedCSVColumns: [CSVExportColumn] {
        CSVExportColumn.decodeStorageValue(csvSelectedColumnsRaw)
    }

    private var dailyReviewReminderTimeBinding: Binding<Date> {
        Binding(
            get: { dateForMinutesOfDay(appState.dailyReviewReminderTimeMinutes) },
            set: { newValue in
                appState.dailyReviewReminderTimeMinutes = minutesOfDay(from: newValue)
                appState.dailyReviewReminderDue = false
            }
        )
    }

    private func dateForMinutesOfDay(_ minutes: Int) -> Date {
        let clamped = Swift.min(Swift.max(0, minutes), 23 * 60 + 59)
        let hour = clamped / 60
        let minute = clamped % 60

        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = hour
        components.minute = minute
        return Calendar.current.date(from: components) ?? Date()
    }

    private func minutesOfDay(from date: Date) -> Int {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hour = components.hour ?? 0
        let minute = components.minute ?? 0
        return Swift.min(Swift.max(0, hour), 23) * 60 + Swift.min(Swift.max(0, minute), 59)
    }

    private func csvColumnBinding(for column: CSVExportColumn) -> Binding<Bool> {
        Binding(
            get: { selectedCSVColumns.contains(column) },
            set: { isEnabled in
                var selected = Set(selectedCSVColumns)
                if isEnabled {
                    selected.insert(column)
                } else if selected.count > 1 {
                    selected.remove(column)
                } else {
                    csvStatus = StatusMessage(text: L("reports.csv.fields.minimum_one"), isError: true)
                    return
                }

                let ordered = CSVExportColumn.allCases.filter { selected.contains($0) }
                csvSelectedColumnsRaw = CSVExportColumn.encodeStorageValue(ordered)
                if let status = csvStatus, status.isError {
                    csvStatus = nil
                }
            }
        )
    }

    private func csvFieldPresetIsSelected(_ preset: CSVFieldPreset) -> Bool {
        selectedCSVColumns == preset.columns
    }

    private func applyCSVFieldPreset(_ preset: CSVFieldPreset) {
        csvSelectedColumnsRaw = CSVExportColumn.encodeStorageValue(preset.columns)
        if let status = csvStatus, status.isError {
            csvStatus = nil
        }
    }

    private func csvExportRange() -> CSVExportRange {
        switch csvRangeMode {
        case .day:
            return .day(appState.selectedDate)
        case .week:
            return .week(appState.selectedDate)
        case .month:
            return .month(appState.selectedDate)
        case .custom:
            let start = min(customStartDate, customEndDate)
            let end = max(customStartDate, customEndDate)
            return .custom(start: start, end: end)
        }
    }

    private func syncCsvRange(with mode: DateRangeMode) {
        guard csvRangeMode != .custom else { return }
        switch mode {
        case .day:
            csvRangeMode = .day
        case .week:
            csvRangeMode = .week
        case .month:
            csvRangeMode = .month
        case .year:
            // CSV has its own explicit range control, including Custom. Do not
            // silently rewrite that export choice when leaving annual Insights.
            break
        }
    }

    private func chooseDailyFolder() {
        chooseFolder { url in
            do {
                try settings.updateDailyFolderBookmark(url: url)
                settings.setDiagnostics(nil, for: .daily)
                dailyStatus = StatusMessage(text: L("reports.daily.folder_updated"), isError: false)
            } catch {
                dailyStatus = StatusMessage(text: errorMessageWithReselectHint(error), isError: true)
            }
        }
    }

    private func chooseWeeklyFolder() {
        chooseFolder { url in
            do {
                try settings.updateWeeklyFolderBookmark(url: url)
                settings.setDiagnostics(nil, for: .weekly)
                weeklyStatus = StatusMessage(text: L("reports.weekly.folder_updated"), isError: false)
            } catch {
                weeklyStatus = StatusMessage(text: errorMessageWithReselectHint(error), isError: true)
            }
        }
    }

    private func chooseCsvFolder() {
        chooseFolder { url in
            do {
                try settings.updateCsvFolderBookmark(url: url)
                settings.setDiagnostics(nil, for: .csv)
                csvStatus = StatusMessage(text: L("reports.csv.folder_updated"), isError: false)
            } catch {
                csvStatus = StatusMessage(text: errorMessageWithReselectHint(error), isError: true)
            }
        }
    }

    private func chooseFolder(for kind: ReportFolderKind) {
        switch kind {
        case .daily:
            chooseDailyFolder()
        case .weekly:
            chooseWeeklyFolder()
        case .csv:
            chooseCsvFolder()
        }
    }

    private func openFolder(for kind: ReportFolderKind) {
        let status: StatusMessage
        switch kind {
        case .daily:
            status = handleOpenFolder(result: ReportService.shared.openDailyFolder())
            dailyStatus = status
        case .weekly:
            status = handleOpenFolder(result: ReportService.shared.openWeeklyFolder())
            weeklyStatus = status
        case .csv:
            status = handleOpenFolder(result: ReportService.shared.openCsvFolder())
            csvStatus = status
        }
    }

    private func folderKindIdentifier(_ kind: ReportFolderKind) -> String {
        switch kind {
        case .daily:
            return "daily"
        case .weekly:
            return "weekly"
        case .csv:
            return "csv"
        }
    }

    private func chooseFolder(onSelect: @escaping (URL) -> Void) {
        if !AppRuntime.usesSystemPanelsInUITests,
           let uiTestFolder = AppRuntime.resolvedUITestFolderURL() {
            try? FileManager.default.createDirectory(at: uiTestFolder, withIntermediateDirectories: true)
            onSelect(uiTestFolder)
            return
        }

        SystemFolderPicker.chooseFolder(prompt: L("reports.choose_folder")) { url in
            if let url {
                onSelect(url)
            }
        }
    }

    private func handleOpenFolder(result: Result<Void, Error>) -> StatusMessage {
        switch result {
        case .success:
            return StatusMessage(text: L("reports.opened_folder"), isError: false)
        case .failure(let error):
            return StatusMessage(text: errorMessageWithReselectHint(error), isError: true)
        }
    }

    private func diagnosticsView(_ diagnostics: ReportExportDiagnostics, reselectAction: @escaping () -> Void) -> some View {
        ReportToolSurface(
            title: L("reports.folder.issue_title"),
            subtitle: diagnostics.userFacingErrorMessage,
            systemImage: "folder.badge.questionmark",
            tone: .warning
        ) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220), spacing: DesignSystem.Spacing.md, alignment: .topLeading)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                if let errorDescription = diagnostics.userFacingErrorMessage {
                    diagnosticDetailCard(
                        text: errorDescription,
                        systemImage: "exclamationmark.triangle.fill",
                        tone: .warning
                    )
                }

                if let resolvedURL = diagnostics.resolvedURL {
                    diagnosticDetailCard(
                        text: String(format: L("reports.folder.label"), resolvedURL),
                        systemImage: "folder",
                        tone: .neutral
                    )
                }

                Button {
                    reselectAction()
                } label: {
                    reportActionButtonLabel(L("reports.reselect_folder"), systemImage: "folder.badge.plus")
                }
                .buttonStyle(.borderedProminent)
                .tint(DesignSystem.Colors.accentSkyBlue)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func diagnosticDetailCard(
        text: String,
        systemImage: String,
        tone: DesignSystem.StatusTone
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundColor(tone.color)
                .frame(width: 18, height: 18)

            Text(text)
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .lineLimit(3)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(DesignSystem.Spacing.sm)
        .frame(maxWidth: .infinity, minHeight: 54, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(tone.color.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .stroke(tone.color.opacity(0.16), lineWidth: 1)
        )
    }

    private func folderStatusLine(for kind: ReportFolderKind) -> StatusMessage {
        if settings.bookmarkData(for: kind) == nil {
            return StatusMessage(text: L("reports.folder.not_set"), isError: true)
        }
        if let diagnostics = diagnostics(for: kind), let error = diagnostics.userFacingErrorMessage {
            let message = String(format: L("reports.folder.issue"), error)
            return StatusMessage(text: message, isError: true)
        }
        return StatusMessage(text: L("reports.folder.selected"), isError: false)
    }

    private var readyExportFolderCount: Int {
        ReportFolderKind.allCases.filter { !folderStatusLine(for: $0).isError }.count
    }

    private var allExportFoldersReady: Bool {
        readyExportFolderCount == ReportFolderKind.allCases.count
    }

    private var nextMissingExportFolderKind: ReportFolderKind? {
        ReportFolderKind.allCases.first { folderStatusLine(for: $0).isError }
    }

    private var planExportFolderKinds: [ReportFolderKind] {
        ReportFolderKind.allCases
    }

    private var planReadyExportFolderCount: Int {
        planExportFolderKinds.filter { !folderStatusLine(for: $0).isError }.count
    }

    private var planExportFoldersReady: Bool {
        planReadyExportFolderCount == planExportFolderKinds.count
    }

    private var dailyFolderReady: Bool {
        !folderStatusLine(for: .daily).isError
    }

    private var weeklyFolderReady: Bool {
        !folderStatusLine(for: .weekly).isError
    }

    private var exportReadinessHeadline: String {
        allExportFoldersReady ? L("reports.readiness.ready") : L("reports.readiness.needs_setup")
    }

    private var exportReadinessTone: DesignSystem.StatusTone {
        allExportFoldersReady ? .success : .warning
    }

    private func folderKindTitle(for kind: ReportFolderKind) -> String {
        switch kind {
        case .daily:
            return L("reports.daily.title")
        case .weekly:
            return L("reports.weekly.title")
        case .csv:
            return L("reports.csv.title")
        }
    }

    private func exportCadenceText(for kind: ReportFolderKind) -> String {
        switch kind {
        case .daily:
            return L(settings.enableAutoDailyExport ? "reports.readiness.cadence.daily_auto_on" : "reports.readiness.cadence.daily_auto_off")
        case .weekly:
            return L(settings.enableAutoWeeklyExport ? "reports.readiness.cadence.weekly_auto_on" : "reports.readiness.cadence.weekly_auto_off")
        case .csv:
            return L("reports.readiness.cadence.csv_manual")
        }
    }

    private func exportCadenceTone(for kind: ReportFolderKind) -> DesignSystem.StatusTone {
        switch kind {
        case .daily:
            return settings.enableAutoDailyExport ? .success : .neutral
        case .weekly:
            return settings.enableAutoWeeklyExport ? .success : .neutral
        case .csv:
            return .info
        }
    }

    private func exportCadenceIconName(for kind: ReportFolderKind) -> String {
        switch kind {
        case .daily:
            return settings.enableAutoDailyExport ? "arrow.triangle.2.circlepath.circle.fill" : "hand.tap"
        case .weekly:
            return settings.enableAutoWeeklyExport ? "arrow.triangle.2.circlepath.circle.fill" : "hand.tap"
        case .csv:
            return "hand.tap"
        }
    }

    private var planExportReadinessHeadline: String {
        planExportFoldersReady ? L("reports.readiness.ready") : L("reports.readiness.needs_setup")
    }

    private var planExportReadinessTone: DesignSystem.StatusTone {
        planExportFoldersReady ? .success : .warning
    }

    private var planExportReadinessStatusIconName: String {
        planExportFoldersReady ? "checkmark.seal.fill" : "exclamationmark.triangle.fill"
    }

    private var selectedReportDayText: String {
        Self.previewDateFormatter.string(from: appState.selectedDate)
    }

    private var selectedWeeklyReportRangeText: String {
        ReportService.weekRangeText(for: appState.selectedDate)
    }

    private var csvRangeSummary: String {
        switch csvRangeMode {
        case .day:
            return L("range.day")
        case .week:
            return L("range.week")
        case .month:
            return L("range.month")
        case .custom:
            let start = Self.previewDateFormatter.string(from: min(customStartDate, customEndDate))
            let end = Self.previewDateFormatter.string(from: max(customStartDate, customEndDate))
            return String(format: L("reports.plan.custom_range"), start, end)
        }
    }

    private func folderDisplayPath(for kind: ReportFolderKind) -> String {
        switch kind {
        case .daily:
            return settings.dailyFolderDisplayPath
        case .weekly:
            return settings.weeklyFolderDisplayPath
        case .csv:
            return settings.csvFolderDisplayPath
        }
    }

    private func lastRunLine(for kind: ReportFolderKind) -> StatusMessage {
        let (timestamp, fileName, isError): (Double, String?, Bool) = {
            switch kind {
            case .daily:
                return (settings.lastDailyExportAt, settings.lastDailyExportFileName, settings.lastDailyExportIsError)
            case .weekly:
                return (settings.lastWeeklyExportAt, settings.lastWeeklyExportFileName, settings.lastWeeklyExportIsError)
            case .csv:
                return (settings.lastCsvExportAt, settings.lastCsvExportFileName, settings.lastCsvExportIsError)
            }
        }()

        guard timestamp > 0 else {
            return StatusMessage(text: L("reports.status.not_run"), isError: false)
        }
        let date = Date(timeIntervalSince1970: timestamp)
        let formatted = Self.statusDateFormatter.string(from: date)
        let resultText: String
        if isError {
            // Error payloads from older builds may contain paths or low-level
            // descriptions. Derive fresh localized recovery copy from state.
            resultText = L("reports.status.previous_failure")
        } else {
            resultText = localizedSuccessReceipt(for: kind, fileName: fileName)
        }
        let line = String(format: L("reports.status.last_run"), formatted, resultText)
        return StatusMessage(text: line, isError: isError)
    }

    private var lastTimesheetRunLine: StatusMessage {
        let timestamp = settings.lastTimesheetExportAt
        let isError = settings.lastTimesheetExportIsError
        guard timestamp > 0 else {
            return StatusMessage(text: L("reports.status.not_run"), isError: false)
        }
        let formatted = Self.statusDateFormatter.string(
            from: Date(timeIntervalSince1970: timestamp)
        )
        let resultText: String
        if isError {
            resultText = L("reports.status.previous_failure")
        } else {
            resultText = localizedDelimitedExportSuccessReceipt(
                artifactKind: .timesheet,
                disposition: settings.lastTimesheetExportDisposition,
                preservedConflictingFiles: settings.lastTimesheetExportPreservedConflictingFiles,
                fileName: settings.lastTimesheetExportFileName
            )
        }
        return StatusMessage(
            text: String(format: L("reports.status.last_run"), formatted, resultText),
            isError: isError
        )
    }

    private func localizedSuccessReceipt(for kind: ReportFolderKind, fileName: String?) -> String {
        switch kind {
        case .daily:
            return localizedSuccessReceipt(key: "reports.daily.saved", fileName: fileName)
        case .weekly:
            return localizedSuccessReceipt(key: "reports.weekly.saved", fileName: fileName)
        case .csv:
            return localizedDelimitedExportSuccessReceipt(
                artifactKind: .activity,
                disposition: settings.lastCsvExportDisposition,
                preservedConflictingFiles: settings.lastCsvExportPreservedConflictingFiles,
                fileName: fileName
            )
        }
    }

    private func localizedDelimitedExportSuccessReceipt(
        artifactKind: CSVExportArtifactKind,
        disposition: CSVExportDisposition?,
        preservedConflictingFiles: Bool,
        fileName: String?
    ) -> String {
        guard let fileName, !fileName.isEmpty else {
            return L("reports.status.success")
        }

        let key: String
        switch artifactKind {
        case .activity:
            switch disposition {
            case .createdNewFile:
                key = preservedConflictingFiles
                    ? "reports.csv.created_preserving_conflicts"
                    : "reports.csv.created"
            case .updatedOwnedFile:
                key = preservedConflictingFiles
                    ? "reports.csv.updated_owned_preserving_conflicts"
                    : "reports.csv.updated_owned"
            case .savedNumberedCopy:
                key = "reports.csv.saved_copy"
            case nil:
                key = "reports.csv.saved"
            }
        case .timesheet:
            switch disposition {
            case .createdNewFile:
                key = preservedConflictingFiles
                    ? "reports.timesheet.created_preserving_conflicts"
                    : "reports.timesheet.created"
            case .updatedOwnedFile:
                key = preservedConflictingFiles
                    ? "reports.timesheet.updated_owned_preserving_conflicts"
                    : "reports.timesheet.updated_owned"
            case .savedNumberedCopy:
                key = "reports.timesheet.saved_copy"
            case nil:
                key = "reports.timesheet.saved"
            }
        }
        return String(format: L(key), fileName)
    }

    private func localizedSuccessReceipt(key: String, fileName: String?) -> String {
        guard let fileName, !fileName.isEmpty else {
            return L("reports.status.success")
        }
        return String(format: L(key), fileName)
    }

    private func clearTransientExportStatuses() {
        dailyStatus = nil
        weeklyStatus = nil
        csvStatus = nil
        timesheetStatus = nil
    }

    private func diagnostics(for kind: ReportFolderKind) -> ReportExportDiagnostics? {
        switch kind {
        case .daily:
            return settings.dailyDiagnostics
        case .weekly:
            return settings.weeklyDiagnostics
        case .csv:
            return settings.csvDiagnostics
        }
    }

    private func errorMessageWithReselectHint(_ error: Error) -> String {
        let safeMessage = UserFacingErrorMessage.loggedMessage(
            for: error,
            context: "Access or write report destination failed",
            category: "report"
        )
        return String(format: L("reports.reselect_hint"), safeMessage)
    }

}

private struct ReportToolSurface<Content: View>: View {
    let title: String
    let subtitle: String?
    let systemImage: String
    let tone: DesignSystem.StatusTone
    let accessibilityIdentifier: String?
    let content: Content

    init(
        title: String,
        subtitle: String? = nil,
        systemImage: String,
        tone: DesignSystem.StatusTone = .neutral,
        accessibilityIdentifier: String? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.systemImage = systemImage
        self.tone = tone
        self.accessibilityIdentifier = accessibilityIdentifier
        self.content = content()
    }

    var body: some View {
        if let accessibilityIdentifier {
            surface
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier(accessibilityIdentifier)
        } else {
            surface
        }
    }

    private var surface: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                IconWell(systemImage: systemImage, tone: tone, accessibilityLabel: title)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.primaryText)
                        .lineLimit(1)

                    if let subtitle {
                        Text(subtitle)
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                Spacer(minLength: 0)
            }

            content
        }
        .padding(DesignSystem.Spacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(Color(nsColor: .textBackgroundColor).opacity(0.55))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .stroke(DesignSystem.Colors.separator.opacity(0.38), lineWidth: 1)
        )
    }
}

private struct ReportTemplateEditorView: View {
    @Binding var text: String
    let accessibilityPrefix: String

    var body: some View {
        ReportToolSurface(
            title: L("reports.template.editor"),
            subtitle: String(format: L("reports.template.characters"), text.count),
            systemImage: "curlybraces",
            tone: .info,
            accessibilityIdentifier: "\(accessibilityPrefix).template.editor"
        ) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.system(size: 12, design: .monospaced))
                    .scrollContentBackground(.hidden)
                    .padding(DesignSystem.Spacing.sm)
                    .frame(minHeight: 250, idealHeight: 280, maxHeight: 340)
                    .accessibilityLabel(L("reports.template.editor"))
                    .accessibilityIdentifier("\(accessibilityPrefix).template.text")

                if text.isEmpty {
                    Text(L("reports.template.empty_placeholder"))
                        .font(.system(size: 12, design: .monospaced))
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .padding(.horizontal, DesignSystem.Spacing.lg)
                        .padding(.vertical, DesignSystem.Spacing.md)
                        .allowsHitTesting(false)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(DesignSystem.Colors.separator.opacity(0.45), lineWidth: 1)
            )
        }
    }
}

private struct ReportPresetPanelView: View {
    @Binding var selectedPreset: ReportTemplatePreset
    let previewText: String
    let accessibilityPrefix: String
    let applyAction: () -> Void

    var body: some View {
        ReportToolSurface(
            title: L("reports.template_presets.title"),
            subtitle: L("reports.template_presets.subtitle"),
            systemImage: "sparkles",
            tone: .success,
            accessibilityIdentifier: "\(accessibilityPrefix).templatePresets"
        ) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 132), spacing: DesignSystem.Spacing.sm)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                presetPicker
                applyPresetButton
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                Text(L("reports.template_presets.preview"))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)

                ScrollView {
                    Text(previewText)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundColor(DesignSystem.Colors.primaryText)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .padding(DesignSystem.Spacing.sm)
                        .accessibilityLabel(L("reports.template_presets.preview"))
                        .accessibilityIdentifier("\(accessibilityPrefix).templatePresets.preview")
                }
                .frame(minHeight: 130, maxHeight: 170)
                .background(
                    RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                        .fill(Color(nsColor: .textBackgroundColor).opacity(0.86))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                        .stroke(DesignSystem.Colors.separator.opacity(0.4), lineWidth: 1)
                )
            }
        }
    }

    private var presetPicker: some View {
        Picker(L("reports.template_presets.picker"), selection: $selectedPreset) {
            ForEach(ReportTemplatePreset.allCases) { preset in
                Text(L(preset.titleKey))
                    .tag(preset)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityIdentifier("\(accessibilityPrefix).templatePresets.picker")
    }

    private var applyPresetButton: some View {
        Button {
            applyAction()
        } label: {
            presetActionLabel(L("reports.template_presets.apply"), systemImage: "checkmark.circle")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("\(accessibilityPrefix).templatePresets.apply")
    }

    private func presetActionLabel(_ title: String, systemImage: String) -> some View {
        ActionButtonLabel(title, systemImage: systemImage, fillsWidth: false)
    }
}

private struct ReportVariablesPanelView: View {
    let kind: ReportKind

    var body: some View {
        ReportToolSurface(
            title: L("reports.template_variables.title"),
            subtitle: L("reports.template_variables.subtitle"),
            systemImage: "number",
            tone: .neutral,
            accessibilityIdentifier: "reports.templateVariables"
        ) {
            Label {
                Text("reports.template_variables.helper")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "curlybraces")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.accentSkyBlue)
                    .frame(width: 16)
            }
            .labelStyle(.titleAndIcon)
            .accessibilityIdentifier("reports.templateVariables.helper")

            ScrollView {
                Text(variablesTextKey)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DesignSystem.Spacing.sm)
            }
            .frame(minHeight: 130, maxHeight: 190)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.86))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(DesignSystem.Colors.separator.opacity(0.4), lineWidth: 1)
            )
        }
    }

    private var variablesTextKey: LocalizedStringKey {
        switch kind {
        case .daily:
            return "reports.template_variables.daily"
        case .weekly:
            return "reports.template_variables.weekly"
        }
    }
}

private struct ReportNotesEditorView: View {
    @Binding var text: String
    let accessibilityPrefix: String

    var body: some View {
        ReportToolSurface(
            title: L("reports.notes.label"),
            subtitle: L("reports.notes.hint"),
            systemImage: "note.text",
            tone: .neutral,
            accessibilityIdentifier: "\(accessibilityPrefix).notes.editor"
        ) {
            Label {
                Text("reports.notes.helper")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "text.append")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.accentSkyBlue)
                    .frame(width: 16)
            }
            .labelStyle(.titleAndIcon)

            ZStack(alignment: .topLeading) {
                TextEditor(text: $text)
                    .font(.body)
                    .scrollContentBackground(.hidden)
                    .padding(DesignSystem.Spacing.sm)
                    .frame(minHeight: 96, maxHeight: 140)
                    .accessibilityLabel(L("reports.notes.label"))
                    .accessibilityIdentifier("\(accessibilityPrefix).notes.text")

                if text.isEmpty {
                    Text(L("reports.notes_placeholder"))
                        .font(.body)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .padding(.horizontal, DesignSystem.Spacing.lg)
                        .padding(.vertical, DesignSystem.Spacing.md)
                        .allowsHitTesting(false)
                }
            }
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .fill(Color(nsColor: .textBackgroundColor).opacity(0.92))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(DesignSystem.Colors.separator.opacity(0.45), lineWidth: 1)
            )
        }
    }
}

private enum CSVRangeMode: String, CaseIterable, Identifiable {
    case day
    case week
    case month
    case custom

    var id: String { rawValue }

    var titleKey: LocalizedStringKey {
        switch self {
        case .day:
            return "range.day"
        case .week:
            return "range.week"
        case .month:
            return "range.month"
        case .custom:
            return "range.custom"
        }
    }
}

private extension ReportsWorkspaceView {
    static var reminderTimeFormatter: DateFormatter {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        formatter.timeZone = TimeZone.current
        return formatter
    }

    static var statusDateFormatter: DateFormatter {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .short
        formatter.timeStyle = .short
        formatter.timeZone = TimeZone.current
        return formatter
    }
}
