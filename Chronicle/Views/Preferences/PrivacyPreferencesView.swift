//
//  PrivacyPreferencesView.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

enum PrivacyArchiveOperationGate {
    nonisolated static func canBeginWipe(
        isWiping: Bool,
        isPortableArchiveOperationRunning: Bool
    ) -> Bool {
        !isWiping && !isPortableArchiveOperationRunning
    }

    nonisolated static func canBeginPortableArchiveOperation(
        isWiping: Bool,
        archiveWipeRequested: Bool,
        isPortableArchiveOperationRunning: Bool
    ) -> Bool {
        !isWiping && !archiveWipeRequested && !isPortableArchiveOperationRunning
    }
}

private final class PortableArchiveOperationState: ObservableObject {
    enum ActiveOperation: Equatable {
        case create
        case restore
    }

    static let shared = PortableArchiveOperationState()

    @Published var status: StatusMessage?
    @Published var isRunning = false
    @Published var activeOperation: ActiveOperation?
    @Published var requiresRestart = false
    @Published var backupFreshness: PortableArchiveBackupFreshness = .checking
    @Published var isRefreshingBackupFreshness = false
    @Published var wipeStatus: StatusMessage?
    @Published var isWiping = false
    @Published var archiveWipeRequested = false
    @Published var archiveWipeRetryRequired = false
    var backupFreshnessRequestID: UUID?

    private init() {}
}

struct PrivacyPreferencesView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var languageManager: AppLanguageManager

    @State private var showWipePreparation = false
    @State private var showWipeConfirm = false
    @State private var localDataStatus: StatusMessage?
    @State private var diagnosticsStatus: StatusMessage?
    @State private var telemetryStatus: StatusMessage?
    @State private var docsStatus: StatusMessage?
    @State private var isExportingDiagnostics = false
    @State private var isExportingTelemetry = false
    @State private var portableArchiveSheet: PortableArchiveSheetMode?
    @State private var shouldReopenPortableArchivePicker = false
    @State private var isPortableArchivePickerPresented = false
    @AppStorage(PreferencesPortableArchiveRestoreRequest.defaultsKey)
    private var portableArchiveRestoreRequest = ""
    @ObservedObject private var portableArchiveOperation = PortableArchiveOperationState.shared

    private static let portableArchiveFreshnessTimer = Timer.publish(
        every: 30,
        on: .main,
        in: .common
    ).autoconnect()

    private let dataSafetyGuideURL = URL(string: "https://github.com/0boluan0/Chronicle/blob/main/docs/data-safety.md")!
    private let privacyPermissionsGuideURL = URL(string: "https://github.com/0boluan0/Chronicle/blob/main/docs/privacy-and-permissions.md")!

    var body: some View {
        PreferencesPageLayout(
            titleKey: "preferences.privacy",
            descriptionKey: "privacy.page.description",
            systemImage: "hand.raised",
            statusText: permissionSummaryText,
            statusSystemImage: titleCaptureIconName,
            tone: permissionTone
        ) {
            overviewSection
            captureSection
            localDataSection
            sharingSection
            telemetrySection
            docsSection
        }
        .confirmationDialog(
            L("privacy.wipe_prepare.title"),
            isPresented: $showWipePreparation,
            titleVisibility: .visible
        ) {
            Button("privacy.wipe_prepare.create_archive") {
                DispatchQueue.main.async {
                    guard requirePortableArchiveOperationAvailability() else { return }
                    portableArchiveSheet = .create
                }
            }
            .accessibilityIdentifier("privacy.wipePreparation.createArchive")

            Button("privacy.wipe_prepare.continue", role: .destructive) {
                DispatchQueue.main.async {
                    showWipeConfirm = true
                }
            }
            .accessibilityIdentifier("privacy.wipePreparation.continue")

            Button("privacy.cancel", role: .cancel) {}
                .accessibilityIdentifier("privacy.wipePreparation.cancel")
        } message: {
            Text("privacy.wipe_prepare.message")
        }
        .alert("privacy.wipe_confirm.title", isPresented: $showWipeConfirm) {
            Button("privacy.cancel", role: .cancel) {}
                .accessibilityIdentifier("privacy.wipeConfirmation.cancel")
            Button("privacy.wipe_confirm.action", role: .destructive) {
                wipeDatabase()
            }
            .accessibilityIdentifier("privacy.wipeConfirmation.delete")
        } message: {
            Text("privacy.wipe_confirm.message")
        }
        .sheet(item: $portableArchiveSheet, onDismiss: {
            guard shouldReopenPortableArchivePicker else { return }
            shouldReopenPortableArchivePicker = false
            DispatchQueue.main.async {
                presentPortableArchiveOpenPanel()
            }
        }) { mode in
            Group {
                switch mode {
                case .create:
                    PortableArchiveCreateSheet { passphrase in
                        portableArchiveSheet = nil
                        presentPortableArchiveSavePanel(passphrase: passphrase)
                    }
                case .restore(let sourceURL, let intent):
                    PortableArchiveRestoreSheet(
                        sourceURL: sourceURL,
                        intent: intent,
                        onInspect: { passphrase, completion in
                            inspectPortableArchive(
                                at: sourceURL,
                                passphrase: passphrase,
                                completion: completion
                            )
                        },
                        onRestore: { passphrase, inspection in
                            portableArchiveSheet = nil
                            restorePortableArchive(
                                from: sourceURL,
                                passphrase: passphrase,
                                intent: intent,
                                expectedInspection: inspection
                            )
                        },
                        onChooseOther: {
                            shouldReopenPortableArchivePicker = true
                            portableArchiveSheet = nil
                        }
                    )
                }
            }
            .environmentObject(languageManager)
            .environment(\.locale, languageManager.currentLocale)
        }
        .onAppear {
            AccessibilityPermissionManager.shared.syncAppState(appState)
            fulfillPortableArchiveRestoreRequest()
            refreshPortableArchiveFreshness()
        }
        .onChange(of: portableArchiveRestoreRequest) { _, _ in
            fulfillPortableArchiveRestoreRequest()
        }
        .onChange(of: appState.archiveReady) { _, _ in
            refreshPortableArchiveFreshness()
        }
        .onReceive(Self.portableArchiveFreshnessTimer) { _ in
            refreshPortableArchiveFreshness()
        }
    }

    private func privacyActionLabel(_ title: String, systemImage: String) -> some View {
        ActionButtonLabel(title, systemImage: systemImage, fillsWidth: false)
    }

    @ViewBuilder
    private func privacyBusyActionLabel(
        isBusy: Bool,
        busyTitle: String,
        idleTitle: String,
        systemImage: String
    ) -> some View {
        if isBusy {
            ProgressActionButtonLabel(busyTitle, fillsWidth: false)
        } else {
            privacyActionLabel(idleTitle, systemImage: systemImage)
        }
    }

    private var overviewSection: some View {
        SectionCard(title: "privacy.overview.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                Text("privacy.overview.body")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(4)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)

                LazyVGrid(
                    columns: adaptiveColumns(minimum: 150, spacing: DesignSystem.Spacing.md),
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.md
                ) {
                    MetricValueView(
                        title: "privacy.summary.storage",
                        value: L("privacy.summary.local"),
                        systemImage: "externaldrive",
                        tone: .success
                    )
                    MetricValueView(
                        title: "privacy.summary.title_capture",
                        value: titleCaptureSummaryText,
                        systemImage: "text.viewfinder",
                        tone: titleCaptureTone
                    )
                    MetricValueView(
                        title: "privacy.summary.permission",
                        value: permissionSummaryText,
                        systemImage: "hand.raised",
                        tone: permissionTone
                    )
                    MetricValueView(
                        title: "privacy.summary.telemetry",
                        value: telemetrySummaryText,
                        systemImage: "waveform.path.ecg",
                        tone: telemetryTone
                    )
                }

                privacyReleaseGuardrails
            }
        }
    }

    private var privacyReleaseGuardrails: some View {
        RowSurface(tone: .info) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                LazyVGrid(
                    columns: adaptiveColumns(minimum: 230, spacing: DesignSystem.Spacing.md),
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.sm
                ) {
                    HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                        IconWell(
                            systemImage: "checkmark.shield",
                            tone: .info,
                            accessibilityLabel: L("privacy.guardrails.title")
                        )

                        VStack(alignment: .leading, spacing: 4) {
                            Text("privacy.guardrails.title")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(DesignSystem.Colors.primaryText)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)

                            Text("privacy.guardrails.detail")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.Colors.secondaryText)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }

                    StatusPill(
                        titleCaptureSummaryText,
                        systemImage: titleCaptureIconName,
                        tone: titleCaptureTone
                    )
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                LazyVGrid(
                    columns: adaptiveColumns(minimum: 180, spacing: DesignSystem.Spacing.sm),
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.sm
                ) {
                    privacyGuardrailItem(
                        systemImage: "text.viewfinder",
                        titleKey: "privacy.guardrails.mode_title",
                        detailKey: "privacy.guardrails.mode_detail",
                        tone: titleCaptureTone,
                        accessibilityIdentifier: "privacy.guardrails.mode"
                    )
                    privacyGuardrailItem(
                        systemImage: "square.and.arrow.down",
                        titleKey: "privacy.guardrails.export_title",
                        detailKey: "privacy.guardrails.export_detail",
                        tone: .success,
                        accessibilityIdentifier: "privacy.guardrails.export"
                    )
                    privacyGuardrailItem(
                        systemImage: "shippingbox",
                        titleKey: "privacy.guardrails.support_title",
                        detailKey: "privacy.guardrails.support_detail",
                        tone: .info,
                        accessibilityIdentifier: "privacy.guardrails.support"
                    )
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityIdentifier("privacy.guardrails")
    }

    private func privacyGuardrailItem(
        systemImage: String,
        titleKey: LocalizedStringKey,
        detailKey: LocalizedStringKey,
        tone: DesignSystem.StatusTone,
        accessibilityIdentifier: String
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundColor(tone.color)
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
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, minHeight: 62, alignment: .topLeading)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func privacyStatusHeader(
        systemImage: String,
        tone: DesignSystem.StatusTone,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        status: String,
        statusIcon: String,
        accessibilityIdentifier: String
    ) -> some View {
        privacyStatusHeader(
            systemImage: systemImage,
            tone: tone,
            title: title,
            detail: detail,
            status: status,
            statusIcon: statusIcon,
            accessibilityIdentifier: accessibilityIdentifier
        ) {
            EmptyView()
        }
    }

    private func privacyStatusHeader<Trailing: View>(
        systemImage: String,
        tone: DesignSystem.StatusTone,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        status: String,
        statusIcon: String,
        accessibilityIdentifier: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        LazyVGrid(
            columns: adaptiveColumns(minimum: 240, spacing: DesignSystem.Spacing.md),
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            privacyStatusLead(systemImage: systemImage, tone: tone, title: title, detail: detail)

            privacyResponsiveActions {
                StatusPill(status, systemImage: statusIcon, tone: tone)
                trailing()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func privacyStatusLead(
        systemImage: String,
        tone: DesignSystem.StatusTone,
        title: LocalizedStringKey,
        detail: LocalizedStringKey
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(systemImage: systemImage, tone: tone)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(detail)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func privacyActionRow<Action: View>(
        systemImage: String,
        tone: DesignSystem.StatusTone,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        accessibilityIdentifier: String,
        @ViewBuilder action: () -> Action
    ) -> some View {
        RowSurface(tone: tone) {
            LazyVGrid(
                columns: adaptiveColumns(minimum: 240, spacing: DesignSystem.Spacing.md),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                privacyStatusLead(systemImage: systemImage, tone: tone, title: title, detail: detail)
                action()
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var captureSection: some View {
        SectionCard(title: "privacy.capture.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                privacyStatusHeader(
                    systemImage: "text.viewfinder",
                    tone: titleCaptureTone,
                    title: "privacy.capture.heading",
                    detail: "privacy.capture.detail",
                    status: titleCaptureStatusText,
                    statusIcon: titleCaptureIconName,
                    accessibilityIdentifier: "privacy.capture.header"
                ) {
                    Toggle("preferences.window_titles.capture", isOn: windowTitleCaptureBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("privacy.windowTitleToggle")
                }

                Divider()

                Picker("preferences.window_titles.privacy_mode", selection: $appState.windowTitlePrivacyMode) {
                    ForEach(WindowTitlePrivacyMode.allCases) { mode in
                        Text(LocalizedStringKey(mode.titleKey)).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .disabled(!appState.windowTitleCaptureEnabled)
                .accessibilityIdentifier("privacy.windowTitleMode")

                Text("preferences.window_titles.privacy_mode.note")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)

                WindowTitleAllowlistEditorView(
                    accessibilityIdentifier: "privacy.windowTitles.editor"
                )

                if appState.windowTitleCaptureRequiresAccessibility && !appState.accessibilityAuthorized {
                    capturePermissionWarningRow
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var capturePermissionWarningRow: some View {
        LazyVGrid(
            columns: adaptiveColumns(minimum: 220, spacing: DesignSystem.Spacing.sm),
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            capturePermissionWarningText
            openAccessibilitySettingsButton
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityIdentifier("privacy.capture.permissionWarning")
    }

    private var capturePermissionWarningText: some View {
        Label("privacy.capture.permission_warning", systemImage: "hand.raised")
            .font(DesignSystem.Typography.caption)
            .foregroundColor(DesignSystem.Colors.secondaryText)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var openAccessibilitySettingsButton: some View {
        Button {
            AccessibilityPermissionManager.shared.requestPermissionAndOpenSystemSettings()
        } label: {
            privacyActionLabel(L("preferences.window_titles.open_settings"), systemImage: "gearshape")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("privacy.openAccessibilitySettings")
    }

    private var localDataSection: some View {
        SectionCard(title: "privacy.storage.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                privacyStatusHeader(
                    systemImage: "externaldrive",
                    tone: .success,
                    title: "privacy.storage.heading",
                    detail: "privacy.storage.detail",
                    status: L("privacy.status.local_only"),
                    statusIcon: "checkmark.seal.fill",
                    accessibilityIdentifier: "privacy.storage.header"
                )

                Divider()

                portableArchiveRow

                StatusBannerView(
                    status: portableArchiveOperation.status,
                    accessibilityIdentifier: "privacy.portableArchiveStatus"
                )

                if portableArchiveOperation.requiresRestart {
                    HStack {
                        Spacer()
                        Button("privacy.portable_archive.restart.quit", role: .destructive) {
                            NSApp.terminate(nil)
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("privacy.portableArchive.restartQuit")
                    }
                }

                Divider()

                localDataFolderRow

                StatusBannerView(
                    status: localDataStatus,
                    accessibilityIdentifier: "privacy.storage.folderStatus"
                )

                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("privacy.database_path")
                            .font(DesignSystem.Typography.caption.weight(.semibold))
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                        Text(DatabaseService.shared.databasePath)
                            .font(.caption.monospaced())
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                            .textSelection(.enabled)
                            .lineLimit(2)
                    }
                    .padding(.top, DesignSystem.Spacing.xs)
                } label: {
                    privacyActionLabel(L("privacy.storage.technical_details"), systemImage: "wrench.and.screwdriver")
                        .font(.caption.weight(.medium))
                }

                Divider()

                localDataDangerRow

                StatusBannerView(
                    status: portableArchiveOperation.wipeStatus,
                    accessibilityIdentifier: "privacy.wipeStatus"
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var localDataFolderRow: some View {
        privacyActionRow(
            systemImage: "folder",
            tone: .info,
            title: "privacy.storage.folder.heading",
            detail: "privacy.storage.folder.detail",
            accessibilityIdentifier: "privacy.storage.folderRow"
        ) {
            Button {
                openAppSupportFolder()
            } label: {
                privacyActionLabel(L("privacy.open_app_support"), systemImage: "folder")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("privacy.openAppSupport")
        }
    }

    private var portableArchiveRow: some View {
        RowSurface(tone: portableArchiveFreshnessTone) {
            LazyVGrid(
                columns: adaptiveColumns(minimum: 240, spacing: DesignSystem.Spacing.md),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                    IconWell(
                        systemImage: "externaldrive.badge.timemachine",
                        tone: portableArchiveFreshnessTone
                    )

                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("privacy.portable_archive.heading")
                                .font(.subheadline.weight(.semibold))
                                .foregroundColor(DesignSystem.Colors.primaryText)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)

                            Text("privacy.portable_archive.detail")
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.Colors.secondaryText)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        portableArchiveFreshnessStatus
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DesignSystem.Spacing.sm) {
                        portableArchiveButtons
                    }
                    VStack(alignment: .trailing, spacing: DesignSystem.Spacing.sm) {
                        portableArchiveButtons
                    }
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .accessibilityIdentifier("privacy.portableArchive.row")
        .id(PreferencesScrollTarget.portableArchive)
    }

    private var portableArchiveFreshnessStatus: some View {
        VStack(alignment: .leading, spacing: 4) {
            StatusPill(
                portableArchiveFreshnessTitle,
                systemImage: portableArchiveFreshnessIcon,
                tone: portableArchiveFreshnessTone
            )
            .accessibilityIdentifier("privacy.portableArchive.freshness.state")

            Text(portableArchiveFreshnessDetail)
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .lineLimit(3)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("privacy.portableArchive.freshness.detail")
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            String(
                format: L("privacy.portable_archive.freshness.accessibility"),
                portableArchiveFreshnessTitle,
                portableArchiveFreshnessDetail
            )
        )
        .accessibilityIdentifier("privacy.portableArchive.freshness")
    }

    @ViewBuilder
    private var portableArchiveButtons: some View {
        Button {
            guard requirePortableArchiveOperationAvailability() else { return }
            portableArchiveSheet = .create
        } label: {
            privacyBusyActionLabel(
                isBusy: portableArchiveOperation.activeOperation == .create,
                busyTitle: L("privacy.portable_archive.working"),
                idleTitle: portableArchiveCreateButtonTitle,
                systemImage: "lock.doc"
            )
        }
        .buttonStyle(.borderedProminent)
        .tint(DesignSystem.Colors.accentSkyBlue)
        .disabled(
            !canBeginPortableArchiveOperation
                || portableArchiveOperation.requiresRestart
                || !appState.archiveReady
        )
        .accessibilityIdentifier("privacy.portableArchive.create")

        Button {
            presentPortableArchiveOpenPanel()
        } label: {
            privacyBusyActionLabel(
                isBusy: portableArchiveOperation.activeOperation == .restore,
                busyTitle: L("privacy.portable_archive.restoring"),
                idleTitle: L("privacy.portable_archive.restore"),
                systemImage: "arrow.clockwise"
            )
        }
        .buttonStyle(.bordered)
        .disabled(
            !canBeginPortableArchiveOperation
                || portableArchiveOperation.requiresRestart
                || isPortableArchivePickerPresented
        )
        .accessibilityIdentifier("privacy.portableArchive.restore")
    }

    private var portableArchiveCreateButtonTitle: String {
        switch portableArchiveOperation.backupFreshness {
        case .changed, .overdue:
            return L("privacy.portable_archive.create_updated")
        default:
            return L("privacy.portable_archive.create")
        }
    }

    private var portableArchiveFreshnessTitle: String {
        switch portableArchiveOperation.backupFreshness {
        case .checking:
            return L("privacy.portable_archive.freshness.checking.title")
        case .unavailable:
            return L("privacy.portable_archive.freshness.unavailable.title")
        case .unrecorded:
            return L("privacy.portable_archive.freshness.unrecorded.title")
        case .current:
            return L("privacy.portable_archive.freshness.current.title")
        case .changed:
            return L("privacy.portable_archive.freshness.changed.title")
        case .overdue:
            return L("privacy.portable_archive.freshness.overdue.title")
        }
    }

    private var portableArchiveFreshnessDetail: String {
        switch portableArchiveOperation.backupFreshness {
        case .checking:
            return L("privacy.portable_archive.freshness.checking.detail")
        case .unavailable:
            return L("privacy.portable_archive.freshness.unavailable.detail")
        case .unrecorded:
            return L("privacy.portable_archive.freshness.unrecorded.detail")
        case .current(let verifiedAt):
            return String(
                format: L("privacy.portable_archive.freshness.current.detail"),
                portableArchiveRelativeDate(verifiedAt)
            )
        case .changed(let verifiedAt):
            return String(
                format: L("privacy.portable_archive.freshness.changed.detail"),
                portableArchiveRelativeDate(verifiedAt)
            )
        case .overdue(let verifiedAt):
            return String(
                format: L("privacy.portable_archive.freshness.overdue.detail"),
                portableArchiveRelativeDate(verifiedAt)
            )
        }
    }

    private var portableArchiveFreshnessIcon: String {
        switch portableArchiveOperation.backupFreshness {
        case .checking:
            return "ellipsis.circle"
        case .unavailable:
            return "questionmark.circle"
        case .unrecorded:
            return "archivebox"
        case .current:
            return "checkmark.circle.fill"
        case .changed:
            return "clock.badge.exclamationmark"
        case .overdue:
            return "exclamationmark.triangle.fill"
        }
    }

    private var portableArchiveFreshnessTone: DesignSystem.StatusTone {
        switch portableArchiveOperation.backupFreshness {
        case .checking, .unavailable:
            return .neutral
        case .unrecorded:
            return .info
        case .current:
            return .success
        case .changed, .overdue:
            return .warning
        }
    }

    private func portableArchiveRelativeDate(_ epochSeconds: Int64) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = languageManager.currentLocale
        formatter.unitsStyle = .full
        return formatter.localizedString(
            for: Date(timeIntervalSince1970: TimeInterval(epochSeconds)),
            relativeTo: Date()
        )
    }

    private func refreshPortableArchiveFreshness() {
        #if DEBUG
        if let fixture = AppRuntime.uiTestPortableArchiveFreshnessFixture {
            portableArchiveOperation.backupFreshnessRequestID = nil
            portableArchiveOperation.isRefreshingBackupFreshness = false
            portableArchiveOperation.backupFreshness = fixture
            return
        }
        #endif
        guard appState.archiveReady else {
            portableArchiveOperation.backupFreshnessRequestID = nil
            portableArchiveOperation.isRefreshingBackupFreshness = false
            portableArchiveOperation.backupFreshness = .unavailable
            return
        }
        guard !portableArchiveOperation.isRefreshingBackupFreshness else { return }
        let requestID = UUID()
        portableArchiveOperation.backupFreshnessRequestID = requestID
        portableArchiveOperation.isRefreshingBackupFreshness = true
        DatabaseService.shared.portableArchiveBackupFreshness { result in
            DispatchQueue.main.async {
                guard portableArchiveOperation.backupFreshnessRequestID == requestID,
                      appState.archiveReady else {
                    return
                }
                portableArchiveOperation.backupFreshnessRequestID = nil
                portableArchiveOperation.isRefreshingBackupFreshness = false
                switch result {
                case .success(let freshness):
                    portableArchiveOperation.backupFreshness = freshness
                case .failure(let error):
                    AppLogger.log(
                        "Portable archive freshness check failed: \(UserFacingErrorMessage.technicalDescription(for: error))",
                        category: "db"
                    )
                    portableArchiveOperation.backupFreshness = .unavailable
                }
            }
        }
    }

    private func fulfillPortableArchiveRestoreRequest() {
        guard !portableArchiveRestoreRequest.isEmpty else { return }
        portableArchiveRestoreRequest = ""
        DispatchQueue.main.async {
            presentPortableArchiveOpenPanel()
        }
    }

    private var localDataDangerRow: some View {
        privacyActionRow(
            systemImage: "exclamationmark.triangle.fill",
            tone: .critical,
            title: "privacy.storage.danger.heading",
            detail: "privacy.storage.danger.detail",
            accessibilityIdentifier: "privacy.storage.dangerRow"
        ) {
            Button {
                showWipePreparation = true
            } label: {
                privacyActionLabel(L("privacy.wipe_data"), systemImage: "trash")
            }
            .buttonStyle(.bordered)
            .tint(.red)
            .disabled(!canBeginWipe)
            .accessibilityIdentifier("privacy.wipeData")
        }
    }

    private var canBeginWipe: Bool {
        PrivacyArchiveOperationGate.canBeginWipe(
            isWiping: portableArchiveOperation.isWiping,
            isPortableArchiveOperationRunning: portableArchiveOperation.isRunning
        )
    }

    private var canBeginPortableArchiveOperation: Bool {
        PrivacyArchiveOperationGate.canBeginPortableArchiveOperation(
            isWiping: portableArchiveOperation.isWiping,
            archiveWipeRequested: portableArchiveOperation.archiveWipeRequested
                || portableArchiveOperation.archiveWipeRetryRequired,
            isPortableArchiveOperationRunning: portableArchiveOperation.isRunning
        )
    }

    private var sharingSection: some View {
        SectionCard(title: "privacy.sharing.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                privacyStatusHeader(
                    systemImage: "shippingbox",
                    tone: .success,
                    title: "privacy.sharing.heading",
                    detail: "privacy.sharing.detail",
                    status: L("privacy.status.no_upload"),
                    statusIcon: "arrow.up.circle",
                    accessibilityIdentifier: "privacy.sharing.header"
                )

                sharingActionsGroup

                StatusBannerView(status: diagnosticsStatus, accessibilityIdentifier: "privacy.diagnosticsStatus")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var sharingActionsGroup: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            LazyVGrid(
                columns: adaptiveColumns(minimum: 260, spacing: DesignSystem.Spacing.md),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                diagnosticsActionRow
                supportDestinationRow
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("privacy.sharing.actions")
    }

    private var diagnosticsActionRow: some View {
        privacyActionRow(
            systemImage: "doc.text.magnifyingglass",
            tone: .info,
            title: "privacy.export_diagnostics",
            detail: "privacy.sharing.detail",
            accessibilityIdentifier: "privacy.sharing.diagnosticsRow"
        ) {
            Button {
                exportDiagnostics()
            } label: {
                privacyBusyActionLabel(
                    isBusy: isExportingDiagnostics,
                    busyTitle: L("privacy.diagnostics_generating"),
                    idleTitle: L("privacy.export_diagnostics"),
                    systemImage: "doc.text.magnifyingglass"
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.Colors.accentSkyBlue)
            .disabled(isExportingDiagnostics)
            .accessibilityIdentifier("privacy.exportDiagnostics")
        }
    }

    private var supportDestinationRow: some View {
        privacyActionRow(
            systemImage: "shippingbox",
            tone: .info,
            title: "privacy.sharing.support_heading",
            detail: "privacy.sharing.support_detail",
            accessibilityIdentifier: "privacy.sharing.supportDestination"
        ) {
            Button {
                AppWindowRouter.shared.open(.settings(.support))
            } label: {
                privacyActionLabel(L("privacy.sharing.open_support"), systemImage: "arrow.right")
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("privacy.openSupport")
        }
    }

    private var telemetrySection: some View {
        SectionCard(title: "privacy.telemetry_title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                privacyStatusHeader(
                    systemImage: "waveform.path.ecg",
                    tone: telemetryTone,
                    title: "privacy.telemetry.heading",
                    detail: "privacy.telemetry_note",
                    status: telemetryStatusText,
                    statusIcon: telemetryIconName,
                    accessibilityIdentifier: "privacy.telemetry.header"
                )

                Divider()

                telemetryPromiseRow

                telemetryToggleRow

                telemetryExportActionRow

                StatusBannerView(status: telemetryStatus, accessibilityIdentifier: "privacy.telemetryStatus")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var telemetryToggleRow: some View {
        RowSurface(tone: telemetryTone) {
            LazyVGrid(
                columns: adaptiveColumns(minimum: 220, spacing: DesignSystem.Spacing.md),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                privacyStatusLead(
                    systemImage: "switch.2",
                    tone: telemetryTone,
                    title: "privacy.telemetry_enabled",
                    detail: "privacy.telemetry_note"
                )

                privacyResponsiveActions {
                    StatusPill(telemetryStatusText, systemImage: telemetryIconName, tone: telemetryTone)
                    Toggle("privacy.telemetry_enabled", isOn: $appState.telemetryEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .accessibilityIdentifier("privacy.telemetry.toggleRow")
    }

    private func privacyResponsiveActions<Content: View>(
        @ViewBuilder content: () -> Content
    ) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: DesignSystem.Spacing.sm) {
                content()
            }

            VStack(alignment: .trailing, spacing: DesignSystem.Spacing.sm) {
                content()
            }
        }
    }

    private var telemetryExportActionRow: some View {
        privacyActionRow(
            systemImage: "square.and.arrow.down",
            tone: .info,
            title: "privacy.export_telemetry",
            detail: "privacy.telemetry.local_detail",
            accessibilityIdentifier: "privacy.telemetry.exportRow"
        ) {
            Button {
                exportTelemetry()
            } label: {
                privacyBusyActionLabel(
                    isBusy: isExportingTelemetry,
                    busyTitle: L("privacy.telemetry_exporting"),
                    idleTitle: L("privacy.export_telemetry"),
                    systemImage: "square.and.arrow.down"
                )
            }
            .buttonStyle(.bordered)
            .disabled(isExportingTelemetry)
            .accessibilityIdentifier("privacy.exportTelemetry")
        }
    }

    private var telemetryPromiseRow: some View {
        RowSurface(tone: .success) {
            privacyStatusHeader(
                systemImage: "lock.doc",
                tone: .success,
                title: "privacy.telemetry.local_title",
                detail: "privacy.telemetry.local_detail",
                status: L("privacy.status.no_upload"),
                statusIcon: "arrow.up.circle",
                accessibilityIdentifier: "privacy.telemetry.promise"
            )
        }
    }

    private var docsSection: some View {
        SectionCard(title: "privacy.docs_title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                Text("privacy.docs.subtitle")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)

                LazyVGrid(
                    columns: adaptiveColumns(minimum: 190, spacing: DesignSystem.Spacing.sm),
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.sm
                ) {
                    docsButtons
                }
                .accessibilityIdentifier("privacy.docs.buttonGroup")

                StatusBannerView(status: docsStatus, accessibilityIdentifier: "privacy.docsStatus")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var docsButtons: some View {
        Button {
            openGuide(url: dataSafetyGuideURL)
        } label: {
            privacyActionLabel(L("privacy.open_data_safety_guide"), systemImage: "lock.shield")
        }
        .buttonStyle(.bordered)

        Button {
            openGuide(url: privacyPermissionsGuideURL)
        } label: {
            privacyActionLabel(L("privacy.open_privacy_permissions_guide"), systemImage: "hand.raised")
        }
        .buttonStyle(.bordered)
    }

    private func adaptiveColumns(minimum: CGFloat, spacing: CGFloat) -> [GridItem] {
        [GridItem(.adaptive(minimum: minimum), spacing: spacing, alignment: .leading)]
    }

    private var windowTitleCaptureBinding: Binding<Bool> {
        Binding(
            get: { appState.windowTitleCaptureEnabled },
            set: { newValue in
                appState.windowTitleCaptureEnabled = newValue
                if newValue && !appState.windowTitleAllowedBundleIDs.isEmpty {
                    _ = AccessibilityPermissionManager.shared.requestPermission(prompt: true)
                }
                AccessibilityPermissionManager.shared.syncAppState(appState)
            }
        )
    }

    private var titleCaptureSummaryText: String {
        if !appState.windowTitleCaptureEnabled {
            return L("privacy.status.off")
        }
        if appState.windowTitleAllowedBundleIDs.isEmpty {
            return L("privacy.status.no_apps_allowed")
        }
        if !appState.accessibilityAuthorized {
            return L("privacy.status.needs_permission")
        }
        return L("privacy.status.enabled")
    }

    private var titleCaptureStatusText: String {
        titleCaptureSummaryText
    }

    private var titleCaptureIconName: String {
        if !appState.windowTitleCaptureEnabled {
            return "pause.circle"
        }
        if appState.windowTitleAllowedBundleIDs.isEmpty {
            return "app.badge"
        }
        if !appState.accessibilityAuthorized {
            return "exclamationmark.triangle.fill"
        }
        return "checkmark.seal.fill"
    }

    private var titleCaptureTone: DesignSystem.StatusTone {
        if !appState.windowTitleCaptureEnabled {
            return .neutral
        }
        if appState.windowTitleAllowedBundleIDs.isEmpty {
            return .neutral
        }
        if !appState.accessibilityAuthorized {
            return .warning
        }
        return .success
    }

    private var permissionSummaryText: String {
        if !appState.windowTitleCaptureRequiresAccessibility {
            return L("privacy.status.not_needed")
        }
        return appState.accessibilityAuthorized
            ? L("privacy.status.authorized")
            : L("privacy.status.needs_permission")
    }

    private var permissionTone: DesignSystem.StatusTone {
        if !appState.windowTitleCaptureRequiresAccessibility {
            return .neutral
        }
        return appState.accessibilityAuthorized ? .success : .warning
    }

    private var telemetrySummaryText: String {
        appState.telemetryEnabled ? L("privacy.status.enabled") : L("privacy.status.off")
    }

    private var telemetryStatusText: String {
        telemetrySummaryText
    }

    private var telemetryIconName: String {
        appState.telemetryEnabled ? "checkmark.circle.fill" : "pause.circle"
    }

    private var telemetryTone: DesignSystem.StatusTone {
        appState.telemetryEnabled ? .info : .neutral
    }

    private func openAppSupportFolder() {
        let dbURL = URL(fileURLWithPath: DatabaseService.shared.databasePath)
        let folderURL = dbURL.deletingLastPathComponent()
        let opened = NSWorkspace.shared.open(folderURL)
        localDataStatus = StatusMessage(
            text: opened
                ? L("support.status.opened_data_folder")
                : String(format: L("support.status.open_failed_path"), folderURL.path),
            isError: !opened
        )
    }

    private func presentPortableArchiveSavePanel(passphrase: String) {
        guard requirePortableArchiveOperationAvailability() else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [Self.portableArchiveContentType]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = Self.portableArchiveFileName()
        panel.begin { response in
            DispatchQueue.main.async {
                guard response == .OK, let url = panel.url else {
                    portableArchiveOperation.status = StatusMessage(
                        text: L("privacy.portable_archive.cancelled"),
                        isError: false
                    )
                    return
                }
                createPortableArchive(at: url, passphrase: passphrase)
            }
        }
    }

    private func createPortableArchive(at url: URL, passphrase: String) {
        guard requirePortableArchiveOperationAvailability() else { return }
        portableArchiveOperation.isRunning = true
        portableArchiveOperation.activeOperation = .create
        portableArchiveOperation.requiresRestart = false
        portableArchiveOperation.status = StatusMessage(
            text: L("privacy.portable_archive.creating"),
            presentation: .progress
        )
        let accessed = url.startAccessingSecurityScopedResource()
        DatabaseService.shared.createPortableArchive(at: url, passphrase: passphrase) { result in
            if accessed { url.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async {
                portableArchiveOperation.isRunning = false
                portableArchiveOperation.activeOperation = nil
                switch result {
                case .success(let savedURL):
                    portableArchiveOperation.status = StatusMessage(
                        text: String(
                            format: L("privacy.portable_archive.saved"),
                            savedURL.lastPathComponent
                        ),
                        isError: false
                    )
                    TelemetryService.shared.increment("portable_archive_create_success")
                    refreshPortableArchiveFreshness()
                case .failure(let error):
                    portableArchiveOperation.status = StatusMessage(
                        text: UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Create portable archive failed",
                            category: "db"
                        ),
                        isError: true
                    )
                    TelemetryService.shared.increment("portable_archive_create_failure")
                }
            }
        }
    }

    private func presentPortableArchiveOpenPanel() {
        guard requirePortableArchiveOperationAvailability(),
              !isPortableArchivePickerPresented else { return }

        #if DEBUG
        if let fixtureURL = AppRuntime.uiTestPortableArchiveSelectionURL,
           !AppRuntime.usesSystemPanelsInUITests {
            let intent: PortableRestoreIntent = appState.archiveReady
                ? .replaceAvailableArchive
                : .recoverUnavailableArchive
            portableArchiveSheet = .restore(fixtureURL, intent)
            return
        }
        #endif

        isPortableArchivePickerPresented = true

        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.portableArchiveContentType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true

        let handleResponse: (NSApplication.ModalResponse) -> Void = { response in
            isPortableArchivePickerPresented = false
            guard response == .OK, let url = panel.url else {
                portableArchiveOperation.status = nil
                return
            }
            guard requirePortableArchiveOperationAvailability() else { return }
            let intent: PortableRestoreIntent = appState.archiveReady
                ? .replaceAvailableArchive
                : .recoverUnavailableArchive
            // Let AppKit fully detach the open panel before SwiftUI attaches
            // the restore flow to the same preferences window.
            DispatchQueue.main.async {
                portableArchiveSheet = .restore(url, intent)
            }
        }

        NSApp.activate(ignoringOtherApps: true)
        DispatchQueue.main.async {
            if let window = NSApp.keyWindow,
               window.isVisible,
               !(window is NSPanel),
               window.attachedSheet == nil {
                panel.beginSheetModal(for: window, completionHandler: handleResponse)
            } else {
                panel.begin(completionHandler: handleResponse)
            }
        }
    }

    private func inspectPortableArchive(
        at url: URL,
        passphrase: String,
        completion: @escaping (Result<PortableArchiveInspection, Error>) -> Void
    ) -> PortableArchiveInspectionCancellation {
        #if DEBUG
        if AppRuntime.uiTestUsesPortableArchiveInspectionFixture {
            let cancellation = PortableArchiveInspectionCancellation()
            DispatchQueue.main.async {
                if cancellation.isCancelled {
                    completion(.failure(CancellationError()))
                } else {
                    completion(.success(AppRuntime.portableArchiveInspectionFixture))
                }
            }
            return cancellation
        }
        #endif

        let accessed = url.startAccessingSecurityScopedResource()
        return DatabaseService.shared.inspectPortableArchive(
            at: url,
            passphrase: passphrase
        ) { result in
            if accessed { url.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async {
                completion(result)
            }
        }
    }

    private func restorePortableArchive(
        from url: URL,
        passphrase: String,
        intent: PortableRestoreIntent,
        expectedInspection: PortableArchiveInspection
    ) {
        guard requirePortableArchiveOperationAvailability() else { return }
        portableArchiveOperation.isRunning = true
        portableArchiveOperation.activeOperation = .restore
        portableArchiveOperation.requiresRestart = false
        beginPortableArchiveRestore(
            from: url,
            passphrase: passphrase,
            intent: intent,
            expectedInspection: expectedInspection
        )
    }

    private func beginPortableArchiveRestore(
        from url: URL,
        passphrase: String,
        intent: PortableRestoreIntent,
        expectedInspection: PortableArchiveInspection
    ) {
        portableArchiveOperation.status = StatusMessage(
            text: L("privacy.portable_archive.verifying"),
            presentation: .progress
        )
        let accessed = url.startAccessingSecurityScopedResource()
        DatabaseService.shared.restorePortableArchive(
            from: url,
            passphrase: passphrase,
            intent: intent,
            expectedInspection: expectedInspection,
            terminateOnSuccess: true,
            authorizeCommit: { completion in
                authorizePortableRestoreCommit(completion)
            },
            progress: { progress in
                DispatchQueue.main.async {
                    guard portableArchiveOperation.activeOperation == .restore else { return }
                    portableArchiveOperation.status = StatusMessage(
                        text: portableRestoreProgressText(progress),
                        presentation: .progress
                    )
                }
            }
        ) { result in
            if accessed { url.stopAccessingSecurityScopedResource() }
            DispatchQueue.main.async {
                switch result {
                case .success:
                    appState.archiveReady = false
                    portableArchiveOperation.status = StatusMessage(
                        text: L("privacy.portable_archive.restored"),
                        isError: false
                    )
                    TelemetryService.shared.increment("portable_archive_restore_success")
                    ArchiveCriticalOperationCoordinator.shared
                        .requireUnconditionalTermination()
                    NSApp.terminate(nil)
                case .failure(let error):
                    portableArchiveOperation.isRunning = false
                    portableArchiveOperation.activeOperation = nil
                    let portableError = error as? PortableArchiveError
                    let requiresRestart = portableError == .restoreRequiresRestart
                    let wasCancelled = portableError == .dashboardDismissalCancelled
                    let wasBlocked = portableError == .dashboardDismissalBlocked
                    portableArchiveOperation.status = StatusMessage(
                        text: wasCancelled
                            ? L("privacy.portable_archive.cancelled")
                            : wasBlocked
                                ? L("privacy.archive_operation.dashboard_blocked")
                                : UserFacingErrorMessage.loggedMessage(
                                    for: error,
                                    context: "Restore portable archive failed",
                                    category: "db"
                                ),
                        isError: !wasCancelled
                    )
                    TelemetryService.shared.increment("portable_archive_restore_failure")
                    if requiresRestart {
                        appState.archiveReady = false
                        portableArchiveOperation.requiresRestart = true
                    }
                }
            }
        }
    }

    private func authorizePortableRestoreCommit(
        _ completion: @escaping (Result<Void, PortableArchiveError>) -> Void
    ) {
        let approve = {
            AppWindowRouter.shared.closeDashboardAfterApprovedDismissal()
            completion(.success(()))
        }
        let result = ApplicationProtectedDepartureCoordinator.shared.requestDismissal(
            ApplicationProtectedDepartureContinuation(
                approve: approve,
                cancel: {
                    completion(.failure(.dashboardDismissalCancelled))
                },
                block: {
                    completion(.failure(.dashboardDismissalBlocked))
                }
            )
        )
        switch result {
        case .allow:
            approve()
        case .deny:
            completion(.failure(.dashboardDismissalBlocked))
        case .awaitingConfirmation:
            break
        }
    }

    private func portableRestoreProgressText(_ progress: PortableRestoreProgress) -> String {
        switch progress {
        case .verifyingSource:
            return L("privacy.portable_archive.verifying")
        case .preparingCandidate:
            return L("privacy.portable_archive.preparing_candidate")
        case .awaitingDashboardDismissal:
            return L("privacy.archive_operation.waiting_for_dashboard")
        case .stoppingRuntime:
            return L("privacy.portable_archive.stopping_runtime")
        case .committingArchive:
            return L("privacy.portable_archive.committing")
        }
    }

    private static let portableArchiveContentType = UTType(
        filenameExtension: "chroniclearchive",
        conformingTo: .data
    ) ?? .data

    private static func portableArchiveFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "Chronicle-\(formatter.string(from: date)).chroniclearchive"
    }

    private func wipeDatabase() {
        guard canBeginWipe else {
            if portableArchiveOperation.isRunning {
                portableArchiveOperation.wipeStatus = StatusMessage(
                    text: L("privacy.wipe_wait_for_archive_operation"),
                    isError: true
                )
            }
            return
        }
        portableArchiveOperation.isWiping = true
        portableArchiveOperation.wipeStatus = StatusMessage(
            text: L("privacy.archive_operation.waiting_for_dashboard"),
            presentation: .progress
        )

        let proceed = {
            guard portableArchiveOperation.isWiping,
                  !portableArchiveOperation.archiveWipeRequested else { return }
            AppWindowRouter.shared.closeDashboardAfterApprovedDismissal()
            beginDatabaseWipe()
        }
        let cancel = { (blocked: Bool) in
            guard portableArchiveOperation.isWiping,
                  !portableArchiveOperation.archiveWipeRequested else { return }
            portableArchiveOperation.isWiping = false
            portableArchiveOperation.wipeStatus = blocked
                ? StatusMessage(
                    text: L("privacy.archive_operation.dashboard_blocked"),
                    isError: true
                )
                : nil
        }
        let result = ApplicationProtectedDepartureCoordinator.shared.requestDismissal(
            ApplicationProtectedDepartureContinuation(
                approve: proceed,
                cancel: { cancel(false) },
                block: { cancel(true) }
            )
        )
        switch result {
        case .allow:
            proceed()
        case .deny:
            cancel(true)
        case .awaitingConfirmation:
            break
        }
    }

    private func beginDatabaseWipe() {
        portableArchiveOperation.archiveWipeRetryRequired = false
        portableArchiveOperation.archiveWipeRequested = true
        portableArchiveOperation.wipeStatus = StatusMessage(
            text: L("privacy.wipe_draining_outputs"),
            presentation: .progress
        )
        // Clear the generic startup-error affordance before wiping: its global "Retry archive"
        // button would be unsafe after a partial destructive operation.
        appState.archiveReady = false
        appState.archiveStartupErrorMessage = nil
        NotificationCenter.default.post(name: .chroniclePrepareForArchiveWipe, object: nil)
        DatabaseService.shared.wipeDatabase(terminateOnSuccess: true) { result in
            DispatchQueue.main.async {
                switch result {
                case .success:
                    portableArchiveOperation.wipeStatus = StatusMessage(
                        text: L("privacy.wipe_done"),
                        isError: false
                    )
                    ArchiveCriticalOperationCoordinator.shared
                        .requireUnconditionalTermination()
                    NSApp.terminate(nil)
                case .failure(let error):
                    portableArchiveOperation.isWiping = false
                    portableArchiveOperation.archiveWipeRequested = false
                    portableArchiveOperation.archiveWipeRetryRequired = true
                    portableArchiveOperation.wipeStatus = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "privacy.wipe_failed",
                            context: "Delete local Chronicle data failed",
                            category: "db"
                        ),
                        isError: true
                    )
                    // A partial wipe must never restart capture: doing so could recreate the
                    // archive or re-import legacy history. The user may retry wipe or quit.
                    appState.archiveReady = false
                    appState.archiveStartupErrorMessage = nil
                }
            }
        }
    }

    @discardableResult
    private func requirePortableArchiveOperationAvailability() -> Bool {
        guard canBeginPortableArchiveOperation else {
            if portableArchiveOperation.archiveWipeRequested
                || portableArchiveOperation.archiveWipeRetryRequired
                || portableArchiveOperation.isWiping {
                portableArchiveOperation.status = StatusMessage(
                    text: L("privacy.portable_archive.blocked_by_wipe"),
                    isError: true
                )
            }
            return false
        }
        return true
    }

    private func exportDiagnostics() {
        guard !isExportingDiagnostics else { return }
        guard let outputLease = ArchiveCriticalOperationCoordinator.shared.begin(
            .diagnosticsExport
        ) else {
            diagnosticsStatus = StatusMessage(
                text: L("privacy.export_blocked_by_archive_transition"),
                isError: true
            )
            return
        }
        diagnosticsStatus = StatusMessage(text: L("privacy.diagnostics_generating"), isError: false)
        isExportingDiagnostics = true

        DiagnosticsPackageService.shared.buildDiagnosticsJSON { result in
            switch result {
            case .success(let data):
                let panel = NSSavePanel()
                panel.allowedContentTypes = [.json]
                panel.canCreateDirectories = true
                panel.nameFieldStringValue = DiagnosticsPackageService.defaultFileName()
                panel.begin { response in
                    DispatchQueue.main.async {
                        defer { outputLease.finish() }
                        self.isExportingDiagnostics = false
                        guard response == .OK, let url = panel.url else {
                            self.diagnosticsStatus = StatusMessage(text: L("privacy.diagnostics_cancelled"), isError: false)
                            return
                        }
                        do {
                            try data.write(to: url, options: .atomic)
                            self.diagnosticsStatus = StatusMessage(text: String(format: L("privacy.diagnostics_saved"), url.path), isError: false)
                            TelemetryService.shared.increment("diagnostics_export_success")
                        } catch {
                            self.diagnosticsStatus = StatusMessage(
                                text: UserFacingErrorMessage.loggedFormattedMessage(
                                    for: error,
                                    formatKey: "privacy.diagnostics_failed",
                                    context: "Write diagnostics export failed",
                                    category: "support"
                                ),
                                isError: true
                            )
                            TelemetryService.shared.increment("diagnostics_export_failure")
                        }
                    }
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    defer { outputLease.finish() }
                    self.isExportingDiagnostics = false
                    self.diagnosticsStatus = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "privacy.diagnostics_failed",
                            context: "Build diagnostics export failed",
                            category: "support"
                        ),
                        isError: true
                    )
                    TelemetryService.shared.increment("diagnostics_export_failure")
                }
            }
        }
    }

    private func openGuide(url: URL) {
        let opened = NSWorkspace.shared.open(url)
        docsStatus = StatusMessage(
            text: opened
                ? String(format: L("privacy.docs_opened"), url.absoluteString)
                : String(format: L("privacy.docs_open_failed"), url.absoluteString),
            isError: !opened
        )
    }

    private func exportTelemetry() {
        guard !isExportingTelemetry else { return }
        guard let outputLease = ArchiveCriticalOperationCoordinator.shared.begin(
            .telemetryExport
        ) else {
            telemetryStatus = StatusMessage(
                text: L("privacy.export_blocked_by_archive_transition"),
                isError: true
            )
            return
        }
        telemetryStatus = StatusMessage(text: L("privacy.telemetry_exporting"), isError: false)
        isExportingTelemetry = true

        TelemetryService.shared.exportJSON { result in
            switch result {
            case .success(let data):
                DispatchQueue.main.async {
                    let panel = NSSavePanel()
                    panel.allowedContentTypes = [.json]
                    panel.canCreateDirectories = true
                    panel.nameFieldStringValue = TelemetryService.defaultFileName()
                    panel.begin { response in
                        DispatchQueue.main.async {
                            defer { outputLease.finish() }
                            self.isExportingTelemetry = false
                            guard response == .OK, let url = panel.url else {
                                self.telemetryStatus = StatusMessage(text: L("privacy.telemetry_cancelled"), isError: false)
                                return
                            }
                            do {
                                try data.write(to: url, options: .atomic)
                                self.telemetryStatus = StatusMessage(text: String(format: L("privacy.telemetry_saved"), url.path), isError: false)
                                TelemetryService.shared.increment("telemetry_export_success")
                            } catch {
                                self.telemetryStatus = StatusMessage(
                                    text: UserFacingErrorMessage.loggedFormattedMessage(
                                        for: error,
                                        formatKey: "privacy.telemetry_failed",
                                        context: "Write local telemetry export failed",
                                        category: "telemetry"
                                    ),
                                    isError: true
                                )
                                TelemetryService.shared.increment("telemetry_export_failure")
                            }
                        }
                    }
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    defer { outputLease.finish() }
                    self.isExportingTelemetry = false
                    self.telemetryStatus = StatusMessage(
                        text: UserFacingErrorMessage.loggedFormattedMessage(
                            for: error,
                            formatKey: "privacy.telemetry_failed",
                            context: "Build local telemetry export failed",
                            category: "telemetry"
                        ),
                        isError: true
                    )
                    TelemetryService.shared.increment("telemetry_export_failure")
                }
            }
        }
    }
}

private enum PortableArchiveSheetMode: Identifiable {
    case create
    case restore(URL, PortableRestoreIntent)

    var id: String {
        switch self {
        case .create:
            return "create"
        case .restore(let url, let intent):
            let intentID = intent == .replaceAvailableArchive ? "replace" : "recover"
            return "restore:\(intentID):\(url.lastPathComponent)"
        }
    }
}

private struct PortableArchiveCreateSheet: View {
    @Environment(\.dismiss) private var dismiss
    let onSubmit: (String) -> Void

    @State private var passphrase = ""
    @State private var confirmation = ""

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(
                    systemImage: "lock.doc",
                    tone: .info,
                    accessibilityLabel: nil
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text("privacy.portable_archive.create_sheet.title")
                        .font(DesignSystem.Typography.title)
                        .accessibilityIdentifier("privacy.portableArchive.heading")
                    Text("privacy.portable_archive.create_sheet.detail")
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            SecureField("privacy.portable_archive.passphrase", text: $passphrase)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("privacy.portableArchive.passphrase")

            SecureField("privacy.portable_archive.passphrase_confirm", text: $confirmation)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier("privacy.portableArchive.passphraseConfirm")

            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(DesignSystem.StatusTone.warning.color)
                    .accessibilityIdentifier("privacy.portableArchive.validation")
            } else {
                Label("privacy.portable_archive.passphrase_help", systemImage: "key")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            HStack {
                Spacer()
                Button("actions.cancel") {
                    clearSecrets()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("privacy.portableArchive.cancel")

                Button("privacy.portable_archive.choose_location") {
                    submit()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(!canSubmit)
                .accessibilityIdentifier("privacy.portableArchive.confirmCreate")
            }
        }
        .padding(DesignSystem.Spacing.xl)
        .frame(width: 500)
        .onDisappear(perform: clearSecrets)
    }

    private var normalizedPassphrase: String? {
        try? PortableArchivePolicy.validatedPassphrase(passphrase)
    }

    private var validationMessage: String? {
        portableArchivePassphraseValidationMessage(
            passphrase: passphrase,
            confirmation: confirmation
        )
    }

    private var canSubmit: Bool {
        guard normalizedPassphrase != nil else { return false }
        return passphrase.precomposedStringWithCanonicalMapping
            == confirmation.precomposedStringWithCanonicalMapping
    }

    private func submit() {
        guard canSubmit, let normalizedPassphrase else { return }
        onSubmit(normalizedPassphrase)
        clearSecrets()
    }

    private func clearSecrets() {
        passphrase = ""
        confirmation = ""
    }
}

private struct PortableArchiveRestoreSheet: View {
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var languageManager: AppLanguageManager

    let sourceURL: URL
    let intent: PortableRestoreIntent
    let onInspect: (
        String,
        @escaping (Result<PortableArchiveInspection, Error>) -> Void
    ) -> PortableArchiveInspectionCancellation
    let onRestore: (String, PortableArchiveInspection) -> Void
    let onChooseOther: () -> Void

    @State private var passphrase = ""
    @State private var inspection: PortableArchiveInspection?
    @State private var inspectionStatus: StatusMessage?
    @State private var isInspecting = false
    @State private var activeAttemptID: UUID?
    @State private var inspectionCancellation: PortableArchiveInspectionCancellation?
    @State private var acceptsReplacement = false
    @FocusState private var passphraseIsFocused: Bool
    @AccessibilityFocusState private var accessibilityFocus: PortableRestoreAccessibilityTarget?

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                    header
                    selectedArchive

                    if let inspection {
                        verifiedSummary(inspection)
                        replacementImpact
                    } else {
                        credentials
                    }

                    StatusBannerView(
                        status: inspectionStatus,
                        accessibilityIdentifier: "privacy.portableArchive.restoreFlow.validation"
                    )
                    .accessibilityFocused($accessibilityFocus, equals: .validation)
                }
                .padding(DesignSystem.Spacing.xl)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 620)
            .accessibilityIdentifier("privacy.portableArchive.restoreFlow.scroll")

            Divider()

            actionBar
                .padding(DesignSystem.Spacing.lg)
        }
        .frame(width: 620)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("privacy.portableArchive.restoreFlow")
        .interactiveDismissDisabled(isInspecting)
        .onAppear {
            DispatchQueue.main.async { passphraseIsFocused = true }
        }
        .onDisappear {
            inspectionCancellation?.cancel()
            inspectionCancellation = nil
            activeAttemptID = nil
            clearSecrets()
        }
        .onChange(of: passphrase) { _, _ in
            guard inspection == nil, !isInspecting else { return }
            inspectionStatus = nil
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: inspection == nil ? "lock.open" : "checkmark.shield",
                tone: inspection == nil ? .info : .success,
                accessibilityLabel: nil
            )

            VStack(alignment: .leading, spacing: 5) {
                Text(
                    inspection == nil
                        ? "privacy.portable_archive.restore_flow.unlock.title"
                        : "privacy.portable_archive.restore_flow.review.title"
                )
                .font(DesignSystem.Typography.title)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.header")

                Text(
                    inspection == nil
                        ? "privacy.portable_archive.restore_flow.unlock.detail"
                        : "privacy.portable_archive.restore_flow.review.detail"
                )
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.detail")
                .fixedSize(horizontal: false, vertical: true)

                StatusPill(
                    progressText,
                    systemImage: inspection == nil ? "lock.open" : "checkmark.circle.fill",
                    tone: inspection == nil ? .info : .success
                )
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.progress")
            }
        }
    }

    private var selectedArchive: some View {
        RowSurface(tone: .info, isHovering: false) {
            HStack(spacing: DesignSystem.Spacing.md) {
                Image(systemName: "doc.badge.lock")
                    .foregroundStyle(DesignSystem.StatusTone.info.color)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text("privacy.portable_archive.restore_flow.source.label")
                        .font(DesignSystem.Typography.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(sourceDescription)
                        .font(.body.weight(.medium))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("privacy.portableArchive.restoreFlow.source.fileName")
                    Text(sourceParentDescription)
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("privacy.portableArchive.restoreFlow.source.parent")
                }
                Spacer(minLength: 0)
                Button("privacy.portable_archive.restore_flow.source.choose_other") {
                    chooseOtherArchive()
                }
                .buttonStyle(.bordered)
                .disabled(isInspecting)
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.source.chooseOther")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("privacy.portableArchive.restoreFlow.source")
    }

    private var credentials: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            SecureField("privacy.portable_archive.passphrase", text: $passphrase)
                .textFieldStyle(.roundedBorder)
                .disabled(isInspecting)
                .focused($passphraseIsFocused)
                .accessibilityHint(validationMessage ?? L("privacy.portable_archive.passphrase_help"))
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.passphrase")

            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(DesignSystem.StatusTone.warning.color)
                    .accessibilityIdentifier("privacy.portableArchive.restoreFlow.passphraseValidation")
            } else {
                Label("privacy.portable_archive.passphrase_help", systemImage: "key")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if isInspecting {
                HStack(spacing: DesignSystem.Spacing.sm) {
                    ProgressView()
                        .controlSize(.small)
                    Text("privacy.portable_archive.restore_flow.verifying.detail")
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.verifying")
            }
        }
    }

    private func verifiedSummary(_ inspection: PortableArchiveInspection) -> some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            HStack {
                StatusPill(
                    L("privacy.portable_archive.restore_flow.verified"),
                    systemImage: "checkmark.seal.fill",
                    tone: .success
                )
                Spacer()
                Text(
                    String(
                        format: L("privacy.portable_archive.restore_flow.summary.format"),
                        inspection.archiveFormatVersion
                    )
                )
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.summary.format")
            }

            summaryLine(
                titleKey: "privacy.portable_archive.restore_flow.summary.created",
                value: createdAtText(inspection.createdAt),
                identifier: "privacy.portableArchive.restoreFlow.summary.created"
            )
            summaryLine(
                titleKey: "privacy.portable_archive.restore_flow.summary.history",
                value: historyRangeText(inspection.content),
                identifier: "privacy.portableArchive.restoreFlow.summary.history"
            )

            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: DesignSystem.Spacing.md),
                    GridItem(.flexible(), spacing: DesignSystem.Spacing.md),
                ],
                spacing: DesignSystem.Spacing.md
            ) {
                MetricValueView(
                    title: "privacy.portable_archive.restore_flow.summary.activities",
                    value: formattedCount(inspection.content.activityRecordCount),
                    systemImage: "rectangle.stack",
                    tone: .info
                )
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.summary.activities")

                MetricValueView(
                    title: "privacy.portable_archive.restore_flow.summary.work_blocks",
                    value: formattedCount(inspection.content.workBlockCount),
                    systemImage: "rectangle.3.group",
                    tone: .info
                )
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.summary.workBlocks")

                MetricValueView(
                    title: "privacy.portable_archive.restore_flow.summary.reviews",
                    value: formattedCount(inspection.content.completedReviewCount),
                    systemImage: "checkmark.circle",
                    tone: .success
                )
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.summary.reviews")

                MetricValueView(
                    title: "privacy.portable_archive.restore_flow.summary.notes",
                    value: formattedCount(inspection.content.noteCount),
                    systemImage: "note.text",
                    tone: .warning
                )
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.summary.notes")
            }
        }
        .padding(DesignSystem.Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.lg)
                .fill(DesignSystem.StatusTone.success.color.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.lg)
                .stroke(DesignSystem.StatusTone.success.color.opacity(0.18), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("privacy.portableArchive.restoreFlow.summary")
        .accessibilityFocused($accessibilityFocus, equals: .summary)
    }

    private var replacementImpact: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            Label(
                "privacy.portable_archive.restore_flow.impact.title",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.body.weight(.semibold))
            .foregroundStyle(DesignSystem.StatusTone.warning.color)

            Text(LocalizedStringKey(replacementImpactKey))
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Text("privacy.portable_archive.restore_flow.impact.quit")
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Toggle(LocalizedStringKey(replacementAcknowledgementKey), isOn: $acceptsReplacement)
                .toggleStyle(.checkbox)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(
                    "privacy.portableArchive.restoreFlow.acknowledgement"
                )
        }
        .padding(DesignSystem.Spacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.lg)
                .fill(DesignSystem.StatusTone.warning.color.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.lg)
                .stroke(DesignSystem.StatusTone.warning.color.opacity(0.18), lineWidth: 1)
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("privacy.portableArchive.restoreFlow.impact")
    }

    @ViewBuilder
    private var actionBar: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            if inspection != nil {
                Button("privacy.portable_archive.restore_flow.back") {
                    resetInspection()
                }
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.back")
            }

            Spacer()

            Button("actions.cancel") {
                cancel()
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("privacy.portableArchive.restoreFlow.cancel")

            if let inspection {
                Button(role: .destructive) {
                    submitRestore(inspection)
                } label: {
                    Text(LocalizedStringKey(replacementActionKey))
                }
                .disabled(!acceptsReplacement)
                .accessibilityHint(L("privacy.portable_archive.restore_flow.commit.hint"))
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.commit")
            } else {
                Button {
                    beginInspection()
                } label: {
                    if isInspecting {
                        ProgressActionButtonLabel(
                            L("privacy.portable_archive.restore_flow.verifying.title"),
                            fillsWidth: false
                        )
                    } else {
                        ActionButtonLabel(
                            L("privacy.portable_archive.restore_flow.verify.action"),
                            systemImage: "checkmark.shield",
                            fillsWidth: false
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(normalizedPassphrase == nil || isInspecting)
                .accessibilityIdentifier("privacy.portableArchive.restoreFlow.verify")
            }
        }
    }

    private func summaryLine(
        titleKey: String,
        value: String,
        identifier: String
    ) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.md) {
            Text(LocalizedStringKey(titleKey))
                .font(DesignSystem.Typography.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: DesignSystem.Spacing.md)
            Text(value)
                .font(DesignSystem.Typography.caption)
                .multilineTextAlignment(.trailing)
                .textSelection(.enabled)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(identifier)
    }

    private var normalizedPassphrase: String? {
        try? PortableArchivePolicy.validatedPassphrase(passphrase)
    }

    private var validationMessage: String? {
        portableArchivePassphraseValidationMessage(passphrase: passphrase)
    }

    private var progressText: String {
        String(
            format: L("privacy.portable_archive.restore_flow.progress"),
            inspection == nil ? 2 : 3,
            3
        )
    }

    private var sourceDescription: String {
        guard let inspection else { return sourceURL.lastPathComponent }
        let size = ByteCountFormatter.string(
            fromByteCount: inspection.sourceToken.byteCount,
            countStyle: .file
        )
        return "\(sourceURL.lastPathComponent) · \(size)"
    }

    private var sourceParentDescription: String {
        (sourceURL.deletingLastPathComponent().path as NSString).abbreviatingWithTildeInPath
    }

    private var replacementImpactKey: String {
        intent == .replaceAvailableArchive
            ? "privacy.portable_archive.restore_flow.impact.available"
            : "privacy.portable_archive.restore_flow.impact.unavailable"
    }

    private var replacementAcknowledgementKey: String {
        intent == .replaceAvailableArchive
            ? "privacy.portable_archive.restore_flow.ack.available"
            : "privacy.portable_archive.restore_flow.ack.unavailable"
    }

    private var replacementActionKey: String {
        intent == .replaceAvailableArchive
            ? "privacy.portable_archive.restore_flow.commit.available"
            : "privacy.portable_archive.restore_flow.commit.unavailable"
    }

    private func createdAtText(_ timestamp: Int64) -> String {
        guard timestamp > 0 else {
            return L("privacy.portable_archive.restore_flow.summary.unknown")
        }
        return dateTimeFormatter.string(
            from: Date(timeIntervalSince1970: TimeInterval(timestamp))
        )
    }

    private func historyRangeText(_ content: PortableArchiveContentSummary) -> String {
        guard let earliest = content.earliestContentAt,
              let latest = content.latestContentAt else {
            return L("privacy.portable_archive.restore_flow.summary.history_empty")
        }
        return String(
            format: L("privacy.portable_archive.restore_flow.summary.history_range"),
            dateTimeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(earliest))),
            dateTimeFormatter.string(from: Date(timeIntervalSince1970: TimeInterval(latest)))
        )
    }

    private var dateTimeFormatter: DateFormatter {
        let formatter = languageManager.makeDateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }

    private func formattedCount(_ count: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.locale = languageManager.currentLocale
        formatter.numberStyle = .decimal
        return formatter.string(from: NSNumber(value: count)) ?? "\(count)"
    }

    private func beginInspection() {
        guard !isInspecting, let normalizedPassphrase else { return }
        let attemptID = UUID()
        activeAttemptID = attemptID
        isInspecting = true
        inspectionStatus = nil
        acceptsReplacement = false
        passphraseIsFocused = false

        inspectionCancellation = onInspect(normalizedPassphrase) { result in
            DispatchQueue.main.async {
                guard activeAttemptID == attemptID else { return }
                inspectionCancellation = nil
                activeAttemptID = nil
                isInspecting = false
                switch result {
                case .success(let inspection):
                    self.inspection = inspection
                    acceptsReplacement = false
                    inspectionStatus = nil
                    postAccessibilityAnnouncement(
                        L("privacy.portable_archive.restore_flow.verified"),
                        priority: .medium
                    )
                    DispatchQueue.main.async {
                        accessibilityFocus = .summary
                    }
                case .failure(let error):
                    inspectionStatus = StatusMessage(
                        text: UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Inspect portable archive failed",
                            category: "db"
                        ),
                        isError: true
                    )
                    passphraseIsFocused = false
                    DispatchQueue.main.async {
                        accessibilityFocus = .validation
                    }
                }
            }
        }
    }

    private func resetInspection() {
        inspectionCancellation?.cancel()
        inspectionCancellation = nil
        activeAttemptID = nil
        inspection = nil
        inspectionStatus = nil
        acceptsReplacement = false
        accessibilityFocus = nil
        clearSecrets()
        DispatchQueue.main.async { passphraseIsFocused = true }
    }

    private func submitRestore(_ inspection: PortableArchiveInspection) {
        guard acceptsReplacement, let normalizedPassphrase else { return }
        onRestore(normalizedPassphrase, inspection)
        clearSecrets()
    }

    private func cancel() {
        inspectionCancellation?.cancel()
        inspectionCancellation = nil
        activeAttemptID = nil
        clearSecrets()
        dismiss()
    }

    private func chooseOtherArchive() {
        guard !isInspecting else { return }
        inspectionCancellation?.cancel()
        inspectionCancellation = nil
        activeAttemptID = nil
        accessibilityFocus = nil
        clearSecrets()
        onChooseOther()
    }

    private func clearSecrets() {
        passphrase = ""
    }
}

private enum PortableRestoreAccessibilityTarget: Hashable {
    case summary
    case validation
}

private func portableArchivePassphraseValidationMessage(
    passphrase: String,
    confirmation: String? = nil
) -> String? {
    guard !passphrase.isEmpty else { return nil }
    do {
        _ = try PortableArchivePolicy.validatedPassphrase(passphrase)
    } catch PortableArchiveError.passphraseTooShort(let minimum) {
        return String(format: L("privacy.portable_archive.passphrase_too_short"), minimum)
    } catch PortableArchiveError.passphraseTooLong(let maximum) {
        return String(format: L("privacy.portable_archive.passphrase_too_long"), maximum)
    } catch {
        return L("privacy.portable_archive.passphrase_invalid")
    }
    if let confirmation,
       passphrase.precomposedStringWithCanonicalMapping
            != confirmation.precomposedStringWithCanonicalMapping,
       !confirmation.isEmpty {
        return L("privacy.portable_archive.passphrase_mismatch")
    }
    return nil
}
