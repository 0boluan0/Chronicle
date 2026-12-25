//
//  StatusMessageViews.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum StatusMessagePresentation: Equatable {
    case success
    case progress
    case error
}

struct StatusMessage: Equatable {
    let text: String
    let presentation: StatusMessagePresentation

    init(text: String, isError: Bool) {
        self.text = text
        presentation = isError ? .error : .success
    }

    init(text: String, presentation: StatusMessagePresentation) {
        self.text = text
        self.presentation = presentation
    }

    var isError: Bool { presentation == .error }
}

struct RecoverableContentUnavailableView: View {
    let title: LocalizedStringKey
    let message: String
    let accessibilityIdentifier: String
    let retryAccessibilityIdentifier: String
    let onRetry: () -> Void

    var body: some View {
        ContentUnavailableView {
            Label(title, systemImage: "exclamationmark.triangle")
        } description: {
            Text(message)
                .textSelection(.enabled)
        } actions: {
            Button(action: onRetry) {
                Label("actions.retry", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier(retryAccessibilityIdentifier)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityIdentifier)
    }
}

struct StatusBannerView: View {
    let status: StatusMessage?
    let accessibilityIdentifier: String?

    init(status: StatusMessage?, accessibilityIdentifier: String? = nil) {
        self.status = status
        self.accessibilityIdentifier = accessibilityIdentifier
    }

    var body: some View {
        Group {
            if let status {
                RowSurface(tone: tone(for: status), isHovering: false) {
                    HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                        IconWell(
                            systemImage: iconName(for: status),
                            tone: tone(for: status),
                            accessibilityLabel: L(titleKey(for: status))
                        )
                        .frame(width: 34, height: 34)

                        VStack(alignment: .leading, spacing: 3) {
                            StatusPill(
                                L(titleKey(for: status)),
                                systemImage: iconName(for: status),
                                tone: tone(for: status)
                            )

                            Text(status.text)
                                .font(DesignSystem.Typography.caption)
                                .foregroundColor(DesignSystem.Colors.secondaryText)
                                .lineLimit(messageLineLimit(for: status))
                                .fixedSize(horizontal: false, vertical: true)
                                .textSelection(.enabled)
                                .help(status.text)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(L(titleKey(for: status))). \(status.text)")
                .accessibilityIdentifier(accessibilityIdentifier ?? "")
            }
        }
        .onAppear { announce(status) }
        .onChange(of: status) { _, newStatus in announce(newStatus) }
    }

    private func titleKey(for status: StatusMessage) -> String {
        switch status.presentation {
        case .success: "status.action_completed"
        case .progress: "status.in_progress"
        case .error: "status.needs_attention"
        }
    }

    private func iconName(for status: StatusMessage) -> String {
        switch status.presentation {
        case .success: "checkmark.circle.fill"
        case .progress: "arrow.triangle.2.circlepath"
        case .error: "exclamationmark.triangle.fill"
        }
    }

    private func tone(for status: StatusMessage) -> DesignSystem.StatusTone {
        switch status.presentation {
        case .success: .success
        case .progress: .info
        case .error: .critical
        }
    }

    private func messageLineLimit(for status: StatusMessage) -> Int {
        status.isError ? 5 : 3
    }

    private func announce(_ status: StatusMessage?) {
        guard let status else { return }
        postAccessibilityAnnouncement(
            "\(L(titleKey(for: status))). \(status.text)",
            priority: status.isError ? .high : .medium
        )
    }
}

struct ArchiveRecoveryNoticeView: View {
    @EnvironmentObject private var appState: AppState

    let notice: ArchiveRecoveryNotice
    let isPresentationVisible: Bool
    let onReviewHistory: () -> Void
    let onOpenHealth: () -> Void

    var body: some View {
        RowSurface(tone: .warning, isSelected: true) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                    IconWell(
                        systemImage: "arrow.uturn.backward.circle.fill",
                        tone: .warning
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text("archive.recovery_notice.title")
                            .font(.body.weight(.semibold))
                            .foregroundColor(DesignSystem.Colors.primaryText)

                        Text("archive.recovery_notice.detail")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)

                        Text("archive.recovery_notice.retained")
                            .font(.caption2)
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: DesignSystem.Spacing.sm) {
                        recoveryActions
                    }

                    VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                        recoveryActions
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("archive.recoveryNotice")
        .onAppear(perform: announceIfNeeded)
        .onChange(of: isPresentationVisible) { _, visible in
            if visible {
                announceIfNeeded()
            }
        }
    }

    @ViewBuilder
    private var recoveryActions: some View {
        Button {
            acknowledgeAndPerform(onOpenHealth)
        } label: {
            Label("archive.recovery_notice.open_health", systemImage: "stethoscope")
        }
        .buttonStyle(.borderedProminent)
        .tint(DesignSystem.StatusTone.warning.color)
        .accessibilityIdentifier("archive.recoveryNotice.openHealth")

        Button {
            acknowledgeAndPerform(onReviewHistory)
        } label: {
            Label("archive.recovery_notice.review_history", systemImage: "clock.arrow.circlepath")
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("archive.recoveryNotice.reviewHistory")

        Button {
            appState.dismissArchiveRecoveryNotice(id: notice.id)
        } label: {
            Text("archive.recovery_notice.dismiss")
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("archive.recoveryNotice.dismiss")
    }

    private func announceIfNeeded() {
        guard isPresentationVisible else { return }
        // Allow the hosting window or popover to become visible before VoiceOver
        // receives the announcement. Multiple scheduled attempts remain safe
        // because AppState consumes each notice ID only once per process.
        DispatchQueue.main.async {
            guard appState.shouldAnnounceArchiveRecoveryNotice(id: notice.id) else { return }
            postAccessibilityAnnouncement(
                "\(L("archive.recovery_notice.title")). \(L("archive.recovery_notice.detail"))",
                priority: .high
            )
        }
    }

    private func acknowledgeAndPerform(_ action: () -> Void) {
        appState.dismissArchiveRecoveryNotice(id: notice.id)
        action()
    }
}

struct ExportStatusLine: View {
    let status: StatusMessage?
    let accessibilityIdentifier: String?

    init(status: StatusMessage?, accessibilityIdentifier: String? = nil) {
        self.status = status
        self.accessibilityIdentifier = accessibilityIdentifier
    }

    var body: some View {
        Group {
            if let status {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                    Image(systemName: status.isError ? "exclamationmark.triangle.fill" : "info.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(tone(for: status).color)
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)

                    Text(status.text)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .lineLimit(status.isError ? 5 : 3)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .help(status.text)
                        .accessibilityIdentifier(accessibilityIdentifier ?? "")

                    Spacer(minLength: 0)
                }
                .padding(.horizontal, DesignSystem.Spacing.sm)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                        .fill(tone(for: status).color.opacity(0.06))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                        .stroke(tone(for: status).color.opacity(0.16), lineWidth: 1)
                )
                .accessibilityElement(children: .combine)
            }
        }
        .onAppear { announce(status) }
        .onChange(of: status) { _, newStatus in announce(newStatus) }
    }

    private func tone(for status: StatusMessage) -> DesignSystem.StatusTone {
        status.isError ? .warning : .info
    }

    private func announce(_ status: StatusMessage?) {
        guard let status else { return }
        postAccessibilityAnnouncement(
            status.text,
            priority: status.isError ? .high : .low
        )
    }
}

@MainActor
func postAccessibilityAnnouncement(
    _ text: String,
    priority: NSAccessibilityPriorityLevel
) {
    guard NSWorkspace.shared.isVoiceOverEnabled else { return }
    NSAccessibility.post(
        element: NSApplication.shared,
        notification: .announcementRequested,
        userInfo: [
            .announcement: text,
            .priority: NSNumber(value: priority.rawValue)
        ]
    )
}

private struct WindowTitleAllowlistItem: Identifiable {
    var id: String { bundleId }

    let bundleId: String
    let name: String
    let icon: NSImage
}

private struct WindowTitleAllowlistRemoval {
    let bundleId: String
    let name: String
}

struct WindowTitleAllowlistEditorView: View {
    @EnvironmentObject private var appState: AppState

    let accessibilityIdentifier: String

    @State private var search = ""
    @State private var status: StatusMessage?
    @State private var pendingRemoval: WindowTitleAllowlistRemoval?

    var body: some View {
        RowSurface(tone: allowedItems.isEmpty ? .neutral : .success) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                editorHeader
                searchField
                allowedAppsList
                editorFooter
                StatusBannerView(
                    status: status,
                    accessibilityIdentifier: "privacy.windowTitles.status"
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(accessibilityIdentifier)
        .confirmationDialog(
            L("preferences.window_titles.allowlist.remove_confirm.title"),
            isPresented: removalConfirmationBinding,
            titleVisibility: .visible
        ) {
            removalConfirmationActions
        } message: {
            Text(removalConfirmationMessage)
        }
    }

    private var editorHeader: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 220), spacing: DesignSystem.Spacing.md, alignment: .top)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(
                    systemImage: "checkmark.shield",
                    tone: allowedItems.isEmpty ? .neutral : .success,
                    accessibilityLabel: L("preferences.window_titles.allowlist")
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("preferences.window_titles.allowlist")
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("preferences.window_titles.allowlist.note")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            StatusPill(
                allowedCountText,
                systemImage: allowedItems.isEmpty ? "eye.slash" : "checkmark.shield.fill",
                tone: allowedItems.isEmpty ? .neutral : .success
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var searchField: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.caption.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .frame(width: 18)

            TextField("preferences.window_titles.allowlist.search", text: $search)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("privacy.windowTitles.search")

            if !normalizedSearch.isEmpty {
                Button {
                    search = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                }
                .buttonStyle(.plain)
                .help(L("actions.clear_search"))
                .accessibilityLabel(L("actions.clear_search"))
                .accessibilityIdentifier("privacy.windowTitles.clearSearch")
            }
        }
        .padding(.horizontal, DesignSystem.Spacing.md)
        .padding(.vertical, 7)
        .frame(minWidth: 220)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(Color(nsColor: .textBackgroundColor))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .stroke(DesignSystem.Colors.separator.opacity(0.45), lineWidth: 1)
        )
    }

    private var allowedAppsList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                if allowedItems.isEmpty {
                    emptyState(
                        titleKey: "preferences.window_titles.allowlist.empty",
                        detailKey: "preferences.window_titles.allowlist.empty_detail",
                        systemImage: "app.badge",
                        tone: .info,
                        accessibilityIdentifier: "privacy.windowTitles.empty"
                    )
                } else if filteredItems.isEmpty {
                    emptyState(
                        titleKey: "preferences.window_titles.allowlist.no_results",
                        detailKey: "preferences.window_titles.allowlist.no_results_detail",
                        systemImage: "magnifyingglass",
                        tone: .neutral,
                        accessibilityIdentifier: "privacy.windowTitles.noResults"
                    )
                } else {
                    ForEach(filteredItems) { item in
                        allowedAppRow(item)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 2)
        }
        .frame(maxHeight: 180)
    }

    private func allowedAppRow(_ item: WindowTitleAllowlistItem) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
            Image(nsImage: item.icon)
                .resizable()
                .frame(width: 20, height: 20)
                .cornerRadius(4)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text("preferences.window_titles.allowlist.row_detail")
                    .font(.caption2)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: DesignSystem.Spacing.sm)

            Button {
                pendingRemoval = WindowTitleAllowlistRemoval(bundleId: item.bundleId, name: item.name)
            } label: {
                Label(
                    L("preferences.window_titles.allowlist.stop_title_capture"),
                    systemImage: "minus.circle"
                )
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("privacy.windowTitles.remove.\(item.bundleId)")
        }
        .padding(.horizontal, DesignSystem.Spacing.sm)
        .padding(.vertical, 7)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                .fill(DesignSystem.Colors.cardBackground)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                .stroke(DesignSystem.Colors.separator.opacity(0.35), lineWidth: 1)
        )
        .help(item.bundleId)
    }

    private var editorFooter: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 220), spacing: DesignSystem.Spacing.sm, alignment: .top)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            Button {
                addAllowedApp()
            } label: {
                ActionButtonLabel(
                    L("preferences.window_titles.allowlist.add"),
                    systemImage: "plus",
                    fillsWidth: false
                )
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("privacy.windowTitles.add")

            Text("privacy.window_titles.allowlist.add_detail")
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func emptyState(
        titleKey: String,
        detailKey: String,
        systemImage: String,
        tone: DesignSystem.StatusTone,
        accessibilityIdentifier: String
    ) -> some View {
        RowSurface(tone: tone) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                IconWell(systemImage: systemImage, tone: tone, accessibilityLabel: L(titleKey))

                VStack(alignment: .leading, spacing: 3) {
                    Text(LocalizedStringKey(titleKey))
                        .font(.subheadline.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text(LocalizedStringKey(detailKey))
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Spacer(minLength: 0)
            }
        }
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var normalizedSearch: String {
        search.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private var allowedItems: [WindowTitleAllowlistItem] {
        appState.windowTitleAllowedBundleIDs.map { bundleId in
            let info = resolveAppInfo(bundleId: bundleId)
            return WindowTitleAllowlistItem(bundleId: bundleId, name: info.name, icon: info.icon)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var filteredItems: [WindowTitleAllowlistItem] {
        guard !normalizedSearch.isEmpty else { return allowedItems }
        return allowedItems.filter {
            $0.name.lowercased().contains(normalizedSearch) ||
            $0.bundleId.lowercased().contains(normalizedSearch)
        }
    }

    private var allowedCountText: String {
        guard !allowedItems.isEmpty else {
            return L("privacy.status.no_apps_allowed")
        }
        let key = allowedItems.count == 1
            ? "privacy.window_titles.allowed_count.one"
            : "privacy.window_titles.allowed_count.many"
        return String(format: L(key), allowedItems.count)
    }

    private func addAllowedApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            guard let bundle = Bundle(url: url), let bundleId = bundle.bundleIdentifier else {
                DispatchQueue.main.async {
                    status = StatusMessage(
                        text: L("privacy.window_titles.allowlist.invalid_app"),
                        isError: true
                    )
                }
                return
            }
            let appName = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            DispatchQueue.main.async {
                if appState.windowTitleAllowedBundleIDs.contains(bundleId) {
                    status = StatusMessage(
                        text: String(
                            format: L("privacy.window_titles.allowlist.already_allowed"),
                            appName
                        ),
                        isError: false
                    )
                } else {
                    appState.windowTitleAllowedBundleIDs.append(bundleId)
                    status = StatusMessage(
                        text: String(
                            format: L("privacy.window_titles.allowlist.added"),
                            appName
                        ),
                        isError: false
                    )
                }
            }
        }
    }

    private var removalConfirmationBinding: Binding<Bool> {
        Binding(
            get: { pendingRemoval != nil },
            set: { isPresented in
                if !isPresented {
                    pendingRemoval = nil
                }
            }
        )
    }

    @ViewBuilder
    private var removalConfirmationActions: some View {
        if let pendingRemoval {
            Button(L("preferences.window_titles.allowlist.remove_confirm.action"), role: .destructive) {
                appState.windowTitleAllowedBundleIDs.removeAll { $0 == pendingRemoval.bundleId }
                status = StatusMessage(
                    text: String(
                        format: L("preferences.window_titles.allowlist.remove_confirm.removed"),
                        pendingRemoval.name
                    ),
                    isError: false
                )
                self.pendingRemoval = nil
            }
        }

        Button(L("actions.cancel"), role: .cancel) {
            pendingRemoval = nil
        }
    }

    private var removalConfirmationMessage: String {
        guard let pendingRemoval else { return "" }
        return String(
            format: L("preferences.window_titles.allowlist.remove_confirm.message"),
            pendingRemoval.name
        )
    }

    private func resolveAppInfo(bundleId: String) -> (name: String, icon: NSImage) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId),
           let bundle = Bundle(url: url) {
            let name = bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            return (name, NSWorkspace.shared.icon(forFile: url.path))
        }
        return (bundleId, DesignSystem.Images.genericAppIcon)
    }
}
