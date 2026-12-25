//
//  ArchiveStartupRecoveryController.swift
//  Chronicle
//
//  The archive-startup recovery surface deliberately has no dependency on
//  AppState, AppLanguageManager, UserDefaults, telemetry, or AppLogger. It is
//  presented before Chronicle has authorized any defaults-backed local state.
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

private struct ArchiveStartupRecoveryCopy {
    let languageIdentifier: String

    var usesSimplifiedChinese: Bool {
        let normalized = languageIdentifier.replacingOccurrences(of: "_", with: "-")
            .lowercased()
        return ["zh-hans", "zh-cn", "zh-sg"].contains { language in
            normalized == language || normalized.hasPrefix("\(language)-")
        }
    }

    var windowTitle: String {
        usesSimplifiedChinese ? "Chronicle 启动恢复" : "Chronicle Startup Recovery"
    }

    var title: String {
        usesSimplifiedChinese ? "Chronicle 已暂停启动" : "Chronicle paused startup"
    }

    var explanation: String {
        usesSimplifiedChinese
            ? "加密档案未能安全启动。本地设置、活动采集和后台服务均未启动；Chronicle 没有覆盖现有档案。"
            : "The encrypted archive could not start safely. Local settings, activity capture, and background services were not started, and Chronicle did not overwrite the existing archive."
    }

    var failureHeading: String {
        usesSimplifiedChinese ? "发生了什么" : "What happened"
    }

    func failureDetail(for failure: ArchiveStartupFailure) -> String {
        switch failure.stage {
        case .criticalOperationUnavailable:
            return usesSimplifiedChinese
                ? "另一个受保护的档案操作仍在结束。请稍候后重试。"
                : "Another protected archive operation is still finishing. Wait a moment, then retry."
        case .invalidTestFixture:
            return usesSimplifiedChinese
                ? "启动环境未通过安全验证，因此 Chronicle 在读取存储前停止。"
                : "The startup environment could not be verified, so Chronicle stopped before reading storage."
        case .wipeMarkerUnavailable:
            return usesSimplifiedChinese
                ? "Chronicle 无法确认数据擦除控制状态。为避免与未完成的擦除冲突，恢复档案功能保持关闭。"
                : "Chronicle could not confirm the data-wipe control state. Archive restore remains unavailable to avoid conflicting with an unfinished wipe."
        case .archivePreparationFailed:
            return failure.portableArchiveRecoveryOffered
                ? (usesSimplifiedChinese
                    ? "本机档案未能通过启动验证。你可以重试、导出不含活动内容的诊断，或从便携式档案恢复。"
                    : "The local archive did not pass startup validation. You can retry, export diagnostics that contain no activity content, or recover from a portable archive.")
                : (usesSimplifiedChinese
                    ? "本机档案未能通过启动验证，但当前状态不允许安全替换。你仍可重试或导出诊断。"
                    : "The local archive did not pass startup validation, but its current state does not permit safe replacement. You can still retry or export diagnostics.")
        }
    }

    var privacyNote: String {
        usesSimplifiedChinese
            ? "启动诊断仅包含生成时间、应用版本/构建/标识、macOS 版本、沙盒状态、安全失败阶段、尝试次数和可用恢复选项；不会包含文件路径、用户名、密钥、档案内容、采集到的应用名称或窗口标题。"
            : "Startup diagnostics contain only the generation time, app version/build/identifier, macOS version, sandbox status, safe failure stage, attempt count, and available recovery options. They contain no filesystem paths, usernames, keys, archive content, observed app names, or window titles."
    }

    var retry: String { usesSimplifiedChinese ? "重试" : "Retry" }
    var retrying: String { usesSimplifiedChinese ? "正在重试安全启动…" : "Retrying safe startup…" }
    var exportDiagnostics: String {
        usesSimplifiedChinese ? "导出启动诊断…" : "Export Startup Diagnostics…"
    }
    var restore: String {
        usesSimplifiedChinese ? "从便携式档案恢复…" : "Restore from Portable Archive…"
    }
    var quit: String { usesSimplifiedChinese ? "退出" : "Quit" }
    var cancel: String { usesSimplifiedChinese ? "取消" : "Cancel" }
    var chooseArchive: String {
        usesSimplifiedChinese ? "选择便携式档案" : "Choose a Portable Archive"
    }
    var passphraseHeading: String {
        usesSimplifiedChinese ? "验证便携式档案" : "Verify the Portable Archive"
    }
    var passphrasePrompt: String {
        usesSimplifiedChinese
            ? "输入创建此便携式档案时使用的密码。密码只在内存中用于验证和恢复。"
            : "Enter the passphrase used when this portable archive was created. It is kept only in memory for verification and recovery."
    }
    var passphrase: String { usesSimplifiedChinese ? "密码" : "Passphrase" }
    var inspectArchive: String { usesSimplifiedChinese ? "验证档案" : "Verify Archive" }
    var inspecting: String { usesSimplifiedChinese ? "正在验证便携式档案…" : "Verifying the portable archive…" }
    var reviewHeading: String { usesSimplifiedChinese ? "确认恢复内容" : "Review the Recovery"
    }
    var reviewExplanation: String {
        usesSimplifiedChinese
            ? "验证已完成。恢复会安装这份便携式档案，然后退出 Chronicle。当前无法打开的本机档案会保留，供支持人员恢复。"
            : "Verification completed. Recovery will install this portable archive, then quit Chronicle. The unavailable local archive is preserved for support-led recovery."
    }
    var activities: String { usesSimplifiedChinese ? "活动记录" : "Activity records" }
    var workBlocks: String { usesSimplifiedChinese ? "工作块" : "Work blocks" }
    var reviews: String { usesSimplifiedChinese ? "已完成回顾" : "Completed reviews" }
    var notes: String { usesSimplifiedChinese ? "笔记" : "Notes" }
    var created: String { usesSimplifiedChinese ? "创建时间" : "Created" }
    var history: String { usesSimplifiedChinese ? "历史范围" : "History range" }
    var emptyHistory: String { usesSimplifiedChinese ? "无历史记录" : "No history records" }
    var acknowledgement: String {
        usesSimplifiedChinese
            ? "我了解恢复将安装所选档案并退出 Chronicle。"
            : "I understand that recovery will install the selected archive and quit Chronicle."
    }
    var restoreAndQuit: String { usesSimplifiedChinese ? "恢复并退出" : "Restore and Quit" }
    var verifyingSource: String { usesSimplifiedChinese ? "正在重新验证所选档案…" : "Re-verifying the selected archive…" }
    var preparingCandidate: String { usesSimplifiedChinese ? "正在准备安全恢复副本…" : "Preparing a safe recovery candidate…" }
    var awaitingCommit: String { usesSimplifiedChinese ? "正在确认恢复边界…" : "Confirming the recovery boundary…" }
    var stoppingRuntime: String { usesSimplifiedChinese ? "正在确认后台服务已停止…" : "Confirming background services are stopped…" }
    var committing: String { usesSimplifiedChinese ? "正在安装已验证档案…" : "Installing the verified archive…" }
    var restored: String { usesSimplifiedChinese ? "恢复完成。Chronicle 现在将退出。" : "Recovery completed. Chronicle will now quit." }
    var retryFailed: String {
        usesSimplifiedChinese ? "档案仍无法安全启动。你可以再次重试或选择其他恢复方式。" : "The archive still could not start safely. You can retry again or choose another recovery option."
    }
    var exportSaved: String {
        usesSimplifiedChinese ? "启动诊断已安全导出。" : "Startup diagnostics were exported safely."
    }
    var exportFailed: String {
        usesSimplifiedChinese ? "无法安全写入启动诊断。请选择一个新的文件名后重试。" : "Startup diagnostics could not be written safely. Choose a new filename and try again."
    }
    var selectionCancelled: String {
        usesSimplifiedChinese ? "未选择便携式档案。" : "No portable archive was selected."
    }
    var invalidPassphrase: String {
        usesSimplifiedChinese ? "密码不正确，或所选文件不是有效的 Chronicle 便携式档案。" : "The passphrase is incorrect, or the selected file is not a valid Chronicle portable archive."
    }
    var shortPassphrase: String {
        usesSimplifiedChinese ? "密码长度不足。请输入创建便携式档案时使用的完整密码。" : "The passphrase is too short. Enter the complete passphrase used to create the portable archive."
    }
    var longPassphrase: String {
        usesSimplifiedChinese ? "密码过长。请检查后重试。" : "The passphrase is too long. Check it and try again."
    }
    var archiveChanged: String {
        usesSimplifiedChinese ? "所选档案在验证后发生了变化。请重新选择并验证。" : "The selected archive changed after verification. Select and verify it again."
    }
    var unsafeSource: String {
        usesSimplifiedChinese ? "所选项目不是可安全读取的普通文件。请选择另一份便携式档案。" : "The selected item is not a regular file that can be read safely. Choose another portable archive."
    }
    var inspectionFailed: String {
        usesSimplifiedChinese ? "无法验证所选便携式档案。文件未被安装。" : "The selected portable archive could not be verified. Nothing was installed."
    }
    var recoveryFailed: String {
        usesSimplifiedChinese ? "恢复未能安全完成。当前本机档案保持不变。" : "Recovery could not complete safely. The current local archive remains unchanged."
    }
    var restartRequired: String {
        usesSimplifiedChinese ? "恢复准备无法安全回滚。请导出诊断并退出 Chronicle，然后再寻求支持。" : "Recovery preparation could not be rolled back safely. Export diagnostics and quit Chronicle before seeking support."
    }

    static func current() -> ArchiveStartupRecoveryCopy {
        #if DEBUG
        if let language = AppRuntime.uiTestLanguage,
           language == "en" || language == "zh-Hans" {
            return ArchiveStartupRecoveryCopy(languageIdentifier: language)
        }
        #endif
        return ArchiveStartupRecoveryCopy(
            languageIdentifier: Locale.preferredLanguages.first ?? "en"
        )
    }
}

@MainActor
private final class ArchiveStartupRecoveryModel: ObservableObject {
    enum RestoreStep: Equatable {
        case none
        case passphrase(fileName: String)
        case review(fileName: String, inspection: PortableArchiveInspection)
    }

    struct Status: Equatable {
        let message: String
        let isError: Bool
        let showsProgress: Bool
    }

    @Published var failure: ArchiveStartupFailure
    @Published var restoreStep: RestoreStep = .none
    @Published var passphrase = ""
    @Published var restoreAcknowledged = false
    @Published var status: Status?
    @Published var isBusy = false
    @Published var requiresRestart = false

    init(failure: ArchiveStartupFailure) {
        self.failure = failure
    }
}

private struct ArchiveStartupRecoveryView: View {
    @ObservedObject var model: ArchiveStartupRecoveryModel
    let copy: ArchiveStartupRecoveryCopy
    let retry: () -> Void
    let exportDiagnostics: () -> Void
    let choosePortableArchive: () -> Void
    let inspectPortableArchive: () -> Void
    let cancelPortableArchive: () -> Void
    let restorePortableArchive: () -> Void
    let quit: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                failureSummary

                if let status = model.status {
                    statusView(status)
                }

                switch model.restoreStep {
                case .none:
                    primaryActions
                    privacyNote
                case .passphrase(let fileName):
                    passphraseStep(fileName: fileName)
                case .review(let fileName, let inspection):
                    reviewStep(fileName: fileName, inspection: inspection)
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(minWidth: 580, idealWidth: 620, minHeight: 520, idealHeight: 650)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("startupRecovery.root")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 16) {
            Image(systemName: "exclamationmark.shield.fill")
                .font(.system(size: 38, weight: .semibold))
                .foregroundStyle(.orange)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: copy.title)
                    .font(.title2.weight(.semibold))
                    .accessibilityIdentifier("startupRecovery.title")
                Text(verbatim: copy.explanation)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var failureSummary: some View {
        GroupBox {
            Text(verbatim: copy.failureDetail(for: model.failure))
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("startupRecovery.failureDetail")
        } label: {
            Text(verbatim: copy.failureHeading)
                .font(.headline)
        }
    }

    @ViewBuilder
    private func statusView(_ status: ArchiveStartupRecoveryModel.Status) -> some View {
        HStack(alignment: .top, spacing: 10) {
            if status.showsProgress {
                ProgressView()
                    .controlSize(.small)
                    .accessibilityHidden(true)
            } else {
                Image(systemName: status.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(status.isError ? .orange : .green)
                    .accessibilityHidden(true)
            }
            Text(verbatim: status.message)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (status.isError ? Color.orange : Color.accentColor)
                .opacity(0.10),
            in: RoundedRectangle(cornerRadius: 10)
        )
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("startupRecovery.status")
    }

    private var primaryActions: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button(action: retry) {
                    Label(copy.retry, systemImage: "arrow.clockwise")
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(model.isBusy || model.requiresRestart)
                .accessibilityIdentifier("startupRecovery.retry")

                Button(action: exportDiagnostics) {
                    Label(copy.exportDiagnostics, systemImage: "doc.badge.arrow.up")
                }
                .buttonStyle(.bordered)
                .disabled(model.isBusy)
                .accessibilityIdentifier("startupRecovery.exportDiagnostics")
            }

            HStack(spacing: 12) {
                Button(action: choosePortableArchive) {
                    Label(copy.restore, systemImage: "externaldrive.badge.timemachine")
                }
                .buttonStyle(.bordered)
                .disabled(
                    model.isBusy
                        || model.requiresRestart
                        || !model.failure.portableArchiveRecoveryOffered
                )
                .accessibilityIdentifier("startupRecovery.restorePortableArchive")

                Spacer()

                Button(copy.quit, action: quit)
                    .buttonStyle(.bordered)
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("startupRecovery.quit")
            }
        }
    }

    private var privacyNote: some View {
        Label {
            Text(verbatim: copy.privacyNote)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        } icon: {
            Image(systemName: "hand.raised.fill")
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("startupRecovery.diagnosticsPrivacy")
    }

    private func passphraseStep(fileName: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: copy.passphraseHeading)
                .font(.headline)
            Text(verbatim: fileName)
                .font(.callout.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
                .accessibilityIdentifier("startupRecovery.archiveName")
            Text(verbatim: copy.passphrasePrompt)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            SecureField(copy.passphrase, text: $model.passphrase)
                .textFieldStyle(.roundedBorder)
                .disabled(model.isBusy)
                .accessibilityIdentifier("startupRecovery.passphrase")
            HStack {
                Button(copy.cancel, action: cancelPortableArchive)
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("startupRecovery.cancelRestore")
                Spacer()
                Button(copy.inspectArchive, action: inspectPortableArchive)
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy || model.passphrase.isEmpty)
                    .accessibilityIdentifier("startupRecovery.inspectPortableArchive")
            }
        }
    }

    private func reviewStep(
        fileName: String,
        inspection: PortableArchiveInspection
    ) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: copy.reviewHeading)
                .font(.headline)
            Text(verbatim: fileName)
                .font(.callout.monospaced())
                .lineLimit(1)
                .truncationMode(.middle)
            Text(verbatim: copy.reviewExplanation)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Grid(alignment: .leading, horizontalSpacing: 24, verticalSpacing: 8) {
                summaryRow(copy.activities, value: inspection.content.activityRecordCount)
                summaryRow(copy.workBlocks, value: inspection.content.workBlockCount)
                summaryRow(copy.reviews, value: inspection.content.completedReviewCount)
                summaryRow(copy.notes, value: inspection.content.noteCount)
                GridRow {
                    Text(verbatim: copy.created).foregroundStyle(.secondary)
                    Text(verbatim: formattedDate(inspection.createdAt))
                }
                GridRow {
                    Text(verbatim: copy.history).foregroundStyle(.secondary)
                    Text(verbatim: formattedHistory(inspection.content))
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("startupRecovery.archiveSummary")

            Toggle(copy.acknowledgement, isOn: $model.restoreAcknowledged)
                .toggleStyle(.checkbox)
                .disabled(model.isBusy)
                .accessibilityIdentifier("startupRecovery.restoreAcknowledgement")

            HStack {
                Button(copy.cancel, action: cancelPortableArchive)
                    .disabled(model.isBusy)
                    .accessibilityIdentifier("startupRecovery.cancelRestore")
                Spacer()
                Button(copy.restoreAndQuit, action: restorePortableArchive)
                    .buttonStyle(.borderedProminent)
                    .disabled(model.isBusy || !model.restoreAcknowledged)
                    .accessibilityIdentifier("startupRecovery.commitRestore")
            }
        }
    }

    private func summaryRow(_ label: String, value: Int64) -> some View {
        GridRow {
            Text(verbatim: label).foregroundStyle(.secondary)
            Text(verbatim: value.formatted())
        }
    }

    private func formattedDate(_ epoch: Int64) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: copy.languageIdentifier)
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: Date(timeIntervalSince1970: TimeInterval(epoch)))
    }

    private func formattedHistory(_ content: PortableArchiveContentSummary) -> String {
        guard let earliest = content.earliestContentAt,
              let latest = content.latestContentAt else {
            return copy.emptyHistory
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: copy.languageIdentifier)
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return "\(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(earliest)))) – \(formatter.string(from: Date(timeIntervalSince1970: TimeInterval(latest))))"
    }
}

@MainActor
final class ArchiveStartupRecoveryWindowController: NSWindowController, NSWindowDelegate {
    typealias DiagnosticsExportHandler = @Sendable (URL, ArchiveStartupFailure) throws -> Void

    private let model: ArchiveStartupRecoveryModel
    private let copy: ArchiveStartupRecoveryCopy
    private let diagnosticsExportHandler: DiagnosticsExportHandler
    private let retryHandler: () -> Void
    private let quitHandler: () -> Void
    private var panelInFlight = false
    private var selectedArchiveURL: URL?
    private var selectedArchiveSecurityScopeActive = false
    private var selectedPassphrase: String?
    private var inspectionCancellation: PortableArchiveInspectionCancellation?

    init(
        failure: ArchiveStartupFailure,
        diagnosticsExportHandler: @escaping DiagnosticsExportHandler,
        retryHandler: @escaping () -> Void,
        quitHandler: @escaping () -> Void
    ) {
        let copy = ArchiveStartupRecoveryCopy.current()
        let model = ArchiveStartupRecoveryModel(failure: failure)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 620, height: 650),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = copy.windowTitle
        window.minSize = NSSize(width: 580, height: 520)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.moveToActiveSpace]

        self.copy = copy
        self.model = model
        self.diagnosticsExportHandler = diagnosticsExportHandler
        self.retryHandler = retryHandler
        self.quitHandler = quitHandler
        super.init(window: window)

        window.delegate = self
        window.contentViewController = NSHostingController(
            rootView: ArchiveStartupRecoveryView(
                model: model,
                copy: copy,
                retry: { [weak self] in self?.retryArchiveStartup() },
                exportDiagnostics: { [weak self] in self?.presentDiagnosticsSavePanel() },
                choosePortableArchive: { [weak self] in self?.presentPortableArchiveOpenPanel() },
                inspectPortableArchive: { [weak self] in self?.inspectSelectedPortableArchive() },
                cancelPortableArchive: { [weak self] in self?.cancelPortableArchiveFlow() },
                restorePortableArchive: { [weak self] in self?.restoreSelectedPortableArchive() },
                quit: { [weak self] in self?.requestQuit() }
            )
        )
    }

    @available(*, unavailable, message: "Use the designated startup-recovery initializer.")
    required init?(coder: NSCoder) {
        nil
    }

    func present() {
        guard let window else { return }
        window.center()
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func updateAfterBlockedRetry(_ failure: ArchiveStartupFailure) {
        model.failure = failure
        model.isBusy = false
        model.restoreStep = .none
        model.passphrase = ""
        model.restoreAcknowledged = false
        model.status = .init(
            message: copy.retryFailed,
            isError: true,
            showsProgress: false
        )
        releaseSelectedArchive()
        present()
    }

    func dismissForCompletedStartup() {
        inspectionCancellation?.cancel()
        inspectionCancellation = nil
        releaseSelectedArchive()
        window?.delegate = nil
        window?.close()
    }

    func windowShouldClose(_ sender: NSWindow) -> Bool {
        guard !model.isBusy, !panelInFlight else { return false }
        requestQuit()
        return false
    }

    private func retryArchiveStartup() {
        guard !model.isBusy, !model.requiresRestart else { return }
        cancelPortableArchiveFlow(clearStatus: false)
        model.isBusy = true
        model.status = .init(
            message: copy.retrying,
            isError: false,
            showsProgress: true
        )
        retryHandler()
    }

    private func requestQuit() {
        guard !model.isBusy, !panelInFlight else { return }
        quitHandler()
    }

    private func presentDiagnosticsSavePanel() {
        guard !model.isBusy, !panelInFlight, let window else { return }
        #if DEBUG
        if AppRuntime.isUITestMode,
           !AppRuntime.usesSystemPanelsInUITests,
           let directURL = AppRuntime.uiTestPreDefaultsDiagnosticsURL {
            // REC-001 direct diagnostics action: exercise the production encoder and safe writer.
            exportDiagnostics(to: directURL)
            return
        }
        #endif
        panelInFlight = true
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.nameFieldStringValue = Self.diagnosticsFileName()
        panel.beginSheetModal(for: window) { [weak self, weak panel] response in
            guard let self else { return }
            self.panelInFlight = false
            guard response == .OK, let url = panel?.url else { return }
            self.exportDiagnostics(to: url)
        }
    }

    private func exportDiagnostics(to url: URL) {
        guard !model.isBusy else { return }
        guard let criticalOperation = ArchiveCriticalOperationCoordinator.shared.begin(
            .startupDiagnosticsExport
        ) else {
            model.status = .init(
                message: copy.exportFailed,
                isError: true,
                showsProgress: false
            )
            return
        }
        model.isBusy = true
        model.status = nil
        let failure = model.failure
        let handler = diagnosticsExportHandler
        let accessed = url.startAccessingSecurityScopedResource()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let succeeded: Bool
            do {
                try handler(url, failure)
                succeeded = true
            } catch {
                succeeded = false
            }
            if accessed {
                url.stopAccessingSecurityScopedResource()
            }
            criticalOperation.finish()
            DispatchQueue.main.async {
                guard let self else { return }
                self.model.isBusy = false
                self.model.status = .init(
                    message: succeeded ? self.copy.exportSaved : self.copy.exportFailed,
                    isError: !succeeded,
                    showsProgress: false
                )
            }
        }
    }

    private func presentPortableArchiveOpenPanel() {
        guard !model.isBusy,
              !model.requiresRestart,
              model.failure.portableArchiveRecoveryOffered,
              !panelInFlight else { return }
        #if DEBUG
        if AppRuntime.isUITestMode,
           !AppRuntime.usesSystemPanelsInUITests,
           let directURL = AppRuntime.uiTestPreDefaultsPortableArchiveURL {
            // REC-001 direct restore action: enter the real passphrase/inspection flow.
            beginPortableArchiveFlow(url: directURL)
            return
        }
        #endif
        guard let window else { return }
        panelInFlight = true
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [Self.portableArchiveContentType]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.beginSheetModal(for: window) { [weak self, weak panel] response in
            guard let self else { return }
            self.panelInFlight = false
            guard response == .OK, let url = panel?.url else {
                self.model.status = .init(
                    message: self.copy.selectionCancelled,
                    isError: false,
                    showsProgress: false
                )
                return
            }
            self.beginPortableArchiveFlow(url: url)
        }
    }

    private func beginPortableArchiveFlow(url: URL) {
        releaseSelectedArchive()
        selectedArchiveURL = url
        selectedArchiveSecurityScopeActive = url.startAccessingSecurityScopedResource()
        model.restoreStep = .passphrase(fileName: url.lastPathComponent)
        model.passphrase = ""
        model.restoreAcknowledged = false
        model.status = nil
    }

    private func inspectSelectedPortableArchive() {
        guard !model.isBusy,
              let url = selectedArchiveURL,
              !model.passphrase.isEmpty else { return }
        let passphrase = model.passphrase
        model.isBusy = true
        model.status = .init(
            message: copy.inspecting,
            isError: false,
            showsProgress: true
        )
        inspectionCancellation = DatabaseService.shared.inspectPortableArchive(
            at: url,
            passphrase: passphrase
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                self.inspectionCancellation = nil
                self.model.isBusy = false
                switch result {
                case .success(let inspection):
                    self.selectedPassphrase = passphrase
                    self.model.passphrase = ""
                    self.model.restoreAcknowledged = false
                    self.model.restoreStep = .review(
                        fileName: url.lastPathComponent,
                        inspection: inspection
                    )
                    self.model.status = nil
                case .failure(let error):
                    self.selectedPassphrase = nil
                    self.model.status = .init(
                        message: self.safeInspectionMessage(for: error),
                        isError: true,
                        showsProgress: false
                    )
                }
            }
        }
    }

    private func restoreSelectedPortableArchive() {
        guard !model.isBusy,
              model.restoreAcknowledged,
              let url = selectedArchiveURL,
              let passphrase = selectedPassphrase,
              case .review(_, let inspection) = model.restoreStep else { return }

        model.isBusy = true
        model.status = .init(
            message: copy.verifyingSource,
            isError: false,
            showsProgress: true
        )
        DatabaseService.shared.restorePortableArchive(
            from: url,
            passphrase: passphrase,
            intent: .recoverUnavailableArchive,
            expectedInspection: inspection,
            terminateOnSuccess: true,
            authorizeCommit: { completion in
                completion(.success(()))
            },
            progress: { [weak self] progress in
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.model.status = .init(
                        message: self.progressMessage(progress),
                        isError: false,
                        showsProgress: true
                    )
                }
            }
        ) { [weak self] result in
            DispatchQueue.main.async {
                guard let self else { return }
                switch result {
                case .success:
                    self.model.status = .init(
                        message: self.copy.restored,
                        isError: false,
                        showsProgress: true
                    )
                    self.releaseSelectedArchive()
                    ArchiveCriticalOperationCoordinator.shared
                        .requireUnconditionalTermination()
                    self.quitHandler()
                case .failure(let error):
                    self.model.isBusy = false
                    self.selectedPassphrase = nil
                    self.model.restoreAcknowledged = false
                    let requiresRestart = (error as? PortableArchiveError) == .restoreRequiresRestart
                    self.model.requiresRestart = requiresRestart
                    self.model.restoreStep = .none
                    self.model.status = .init(
                        message: requiresRestart
                            ? self.copy.restartRequired
                            : self.safeRecoveryMessage(for: error),
                        isError: true,
                        showsProgress: false
                    )
                    self.releaseSelectedArchive()
                }
            }
        }
    }

    private func cancelPortableArchiveFlow(clearStatus: Bool = true) {
        guard !model.isBusy else { return }
        inspectionCancellation?.cancel()
        inspectionCancellation = nil
        releaseSelectedArchive()
        model.restoreStep = .none
        model.passphrase = ""
        model.restoreAcknowledged = false
        if clearStatus {
            model.status = nil
        }
    }

    private func releaseSelectedArchive() {
        selectedPassphrase = nil
        if selectedArchiveSecurityScopeActive, let selectedArchiveURL {
            selectedArchiveURL.stopAccessingSecurityScopedResource()
        }
        selectedArchiveSecurityScopeActive = false
        selectedArchiveURL = nil
    }

    private func safeInspectionMessage(for error: Error) -> String {
        switch error {
        case PortableArchiveError.passphraseTooShort:
            return copy.shortPassphrase
        case PortableArchiveError.passphraseTooLong:
            return copy.longPassphrase
        case PortableArchiveError.invalidPassphrase:
            return copy.invalidPassphrase
        case PortableArchiveError.sourceChangedAfterInspection:
            return copy.archiveChanged
        case PortableArchiveError.sourceIsNotRegularFile:
            return copy.unsafeSource
        default:
            return copy.inspectionFailed
        }
    }

    private func safeRecoveryMessage(for error: Error) -> String {
        switch error {
        case PortableArchiveError.invalidPassphrase:
            return copy.invalidPassphrase
        case PortableArchiveError.sourceChangedAfterInspection:
            return copy.archiveChanged
        case PortableArchiveError.sourceIsNotRegularFile:
            return copy.unsafeSource
        default:
            return copy.recoveryFailed
        }
    }

    private func progressMessage(_ progress: PortableRestoreProgress) -> String {
        switch progress {
        case .verifyingSource:
            return copy.verifyingSource
        case .preparingCandidate:
            return copy.preparingCandidate
        case .awaitingDashboardDismissal:
            return copy.awaitingCommit
        case .stoppingRuntime:
            return copy.stoppingRuntime
        case .committingArchive:
            return copy.committing
        }
    }

    private static let portableArchiveContentType = UTType(
        filenameExtension: "chroniclearchive",
        conformingTo: .data
    ) ?? .data

    private static func diagnosticsFileName(date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = .current
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return "chronicle-startup-diagnostics-\(formatter.string(from: date)).json"
    }
}
