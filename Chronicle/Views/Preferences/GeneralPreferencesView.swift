//
//  GeneralPreferencesView.swift
//  Chronicle
//
//  Created by Codex on 2026/4/17.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct GeneralPreferencesView: View {
    @EnvironmentObject private var appState: AppState
    @EnvironmentObject private var languageManager: AppLanguageManager
    @ObservedObject private var shortcutSettings = QuickCaptureShortcutSettings.shared
    @AppStorage(PreferencesScrollTarget.defaultsKey) private var requestedScrollTarget = ""

    @State private var allowlistSearch = ""
    @State private var trackingQualityExpanded = false
    @State private var idleSettingsExpanded = false
    @State private var launchAtLoginStatus: LaunchAtLoginStatus = .disabled
    @State private var launchAtLoginMessage: String?
    @State private var captureProfileStatus: StatusMessage?
    @State private var shortcutStatus: StatusMessage?
    @State private var isRecordingShortcut = false

    var body: some View {
        PreferencesPageLayout(
            titleKey: "preferences.general",
            descriptionKey: "preferences.general.description"
        ) {
            startupSection
            ReviewReminderSettingsView()
            captureSection
            quickCaptureShortcutSection
            advancedSection
        }
        .onAppear {
            expandRequestedSectionIfNeeded()
            AccessibilityPermissionManager.shared.syncAppState(appState)
            syncLaunchAtLoginStatus()
        }
        .onChange(of: requestedScrollTarget) { _, _ in
            expandRequestedSectionIfNeeded()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            AccessibilityPermissionManager.shared.syncAppState(appState)
            syncLaunchAtLoginStatus()
        }
        .onDisappear {
            isRecordingShortcut = false
        }
    }

    private func generalActionLabel(_ title: String, systemImage: String) -> some View {
        ActionButtonLabel(title, systemImage: systemImage, fillsWidth: false)
    }

    private var startupSection: some View {
        SectionCard {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    PreferenceLabel(
                        icon: "power",
                        title: "preferences.setup.launch_at_login",
                        detail: launchAtLoginStatus == .requiresApproval ? nil :
                            (appState.launchAtLoginEnabled
                                ? "preferences.setup.launch.detail" : "preferences.readiness.detail.manual")
                    )
                    .accessibilityIdentifier("preferences.general.startupHeader")
                    Toggle("preferences.setup.launch_at_login", isOn: launchAtLoginBinding)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .disabled(launchAtLoginStatus == .requiresApproval)
                        .accessibilityIdentifier("preferences.general.launchAtLogin.toggle")
                }

                if let launchAtLoginMessage {
                    Text(launchAtLoginMessage)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                }

                if launchAtLoginStatus == .requiresApproval {
                    preferenceResponsiveActions {
                        Button {
                            LaunchAtLoginManager.shared.openSystemSettings()
                        } label: {
                            Label("preferences.readiness.action.login_items", systemImage: "gearshape")
                        }
                        .buttonStyle(.borderedProminent)
                        .accessibilityIdentifier("preferences.general.launchAtLogin.openSettings")

                        Button {
                            setLaunchAtLogin(false)
                        } label: {
                            Label("login_items.cancel_pending", systemImage: "xmark.circle")
                        }
                        .buttonStyle(.bordered)
                        .accessibilityIdentifier("preferences.general.launchAtLogin.cancelPending")
                    }
                }
                Divider()
                languageSection
                if appState.windowTitleCaptureRequiresAccessibility && !appState.accessibilityAuthorized {
                    Divider()
                    AdaptiveRow(leadingWidth: 192) {
                        PreferenceLabel(icon: "hand.raised", title: "preferences.readiness.headline.permission",
                                        detail: "preferences.readiness.detail.permission", tone: .warning)
                        Button("preferences.readiness.action.permission") {
                            AccessibilityPermissionManager.shared.requestPermissionAndOpenSystemSettings()
                        }
                        .accessibilityIdentifier("preferences.readiness.action.permission")
                    }
                }
                if !usesCleanTimelineDefaults {
                    Divider()
                    AdaptiveRow(leadingWidth: 192) {
                        PreferenceLabel(icon: "slider.horizontal.3", title: "preferences.readiness.headline.review",
                                        detail: "preferences.readiness.detail.review", tone: .neutral)
                        Button("preferences.readiness.action.recommended") { restoreCleanTimelineDefaults() }
                            .accessibilityIdentifier("preferences.readiness.action.recommended")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("preferences.readiness")
        }
    }

    private var captureSection: some View {
        SectionCard(title: "preferences.capture.title") {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 14) {
                    PreferenceLabel(icon: "scope", title: "preferences.capture.ignore_self",
                                    detail: "preferences.capture.ignore_self.note")
                        .accessibilityIdentifier("preferences.general.captureHeader")
                    Toggle("preferences.capture.ignore_self", isOn: $appState.ignoreChronicleSelf)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("preferences.general.ignoreSelf.toggle")
                }
                Divider()
                AdaptiveRow(leadingWidth: 182) {
                    PreferenceLabel(icon: "macwindow", title: "preferences.capture.privacy_title",
                                    detail: "preferences.capture.privacy_detail")
                        .accessibilityIdentifier("preferences.general.privacySummary")
                    HStack(spacing: 10) {
                        StatusPill(windowTitleStatusText, systemImage: windowTitleIconName, tone: windowTitleTone)
                        Button("preferences.capture.privacy_action") {
                            AppWindowRouter.shared.open(.settings(.privacy))
                        }
                        .accessibilityIdentifier("preferences.general.openPrivacy")
                    }
                }
            }
        }
    }

    private var quickCaptureShortcutSection: some View {
        SectionCard(title: "preferences.shortcut.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                HStack(spacing: 14) {
                    PreferenceLabel(icon: "keyboard", title: "preferences.shortcut.enabled",
                                    detail: "preferences.shortcut.detail")
                        .accessibilityIdentifier("preferences.quickCaptureShortcut.header")
                    Toggle("preferences.shortcut.enabled", isOn: shortcutEnabledBinding)
                        .toggleStyle(.switch)
                        .labelsHidden()
                        .accessibilityIdentifier("preferences.quickCaptureShortcut.enabled.toggle")
                }
                if shortcutSettings.runtimeStatus == .unavailable || shortcutSettings.runtimeStatus == .configured {
                    StatusPill(shortcutSummaryText, systemImage: shortcutStatusIcon, tone: shortcutTone)
                }
                Divider()

                HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("preferences.shortcut.recorder.title")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(DesignSystem.Colors.primaryText)
                        Text("preferences.shortcut.recorder.detail")
                            .font(DesignSystem.Typography.caption)
                            .foregroundColor(DesignSystem.Colors.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    GlobalShortcutRecorder(
                        shortcut: shortcutSettings.shortcut,
                        isRecording: isRecordingShortcut,
                        onBeginRecording: beginShortcutRecording,
                        onCancel: cancelShortcutRecording,
                        onInvalid: rejectInvalidShortcut,
                        onRecord: saveRecordedShortcut
                    )
                }
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("preferences.quickCaptureShortcut.recorderRow")

                HStack {
                    Text("preferences.shortcut.requirement")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    Button {
                        restoreDefaultShortcut()
                    } label: {
                        generalActionLabel(
                            L("preferences.shortcut.restore_default"),
                            systemImage: "arrow.counterclockwise"
                        )
                    }
                    .buttonStyle(.bordered)
                    .disabled(shortcutSettings.shortcut == .default || isRecordingShortcut)
                    .accessibilityIdentifier("preferences.quickCaptureShortcut.restoreDefault")
                }

                StatusBannerView(
                    status: shortcutStatus,
                    accessibilityIdentifier: "preferences.quickCaptureShortcut.status"
                )
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("preferences.quickCaptureShortcut")
    }

    private var shortcutEnabledBinding: Binding<Bool> {
        Binding(
            get: { shortcutSettings.isEnabled },
            set: { requestedValue in
                isRecordingShortcut = false
                let result = shortcutSettings.setEnabled(requestedValue)
                shortcutStatus = shortcutStatusMessage(
                    for: result,
                    successKey: requestedValue
                        ? "preferences.shortcut.status.enabled"
                        : "preferences.shortcut.status.disabled"
                )
                TelemetryService.shared.increment(
                    requestedValue
                        ? "quick_capture_shortcut_enabled"
                        : "quick_capture_shortcut_disabled"
                )
            }
        )
    }

    private func beginShortcutRecording() {
        shortcutStatus = StatusMessage(
            text: L("preferences.shortcut.recording_help"),
            isError: false
        )
        isRecordingShortcut = true
    }

    private func cancelShortcutRecording() {
        isRecordingShortcut = false
        shortcutStatus = StatusMessage(
            text: L("preferences.shortcut.recording_cancelled"),
            isError: false
        )
    }

    private func rejectInvalidShortcut() {
        shortcutStatus = StatusMessage(
            text: UserFacingErrorMessage.message(for: GlobalHotKeyRegistrationError.invalidShortcut),
            isError: true
        )
    }

    private func saveRecordedShortcut(_ shortcut: GlobalHotKeyShortcut) {
        isRecordingShortcut = false
        let result = shortcutSettings.setShortcut(shortcut)
        shortcutStatus = shortcutStatusMessage(
            for: result,
            successKey: "preferences.shortcut.status.saved",
            successArgument: shortcut.displayName
        )
        if case .success = result {
            TelemetryService.shared.increment("quick_capture_shortcut_changed")
        }
    }

    private func restoreDefaultShortcut() {
        isRecordingShortcut = false
        let result = shortcutSettings.restoreDefault()
        shortcutStatus = shortcutStatusMessage(
            for: result,
            successKey: "preferences.shortcut.status.restored",
            successArgument: GlobalHotKeyShortcut.default.displayName
        )
    }

    private func shortcutStatusMessage(
        for result: Result<Void, GlobalHotKeyRegistrationError>,
        successKey: String,
        successArgument: String? = nil
    ) -> StatusMessage {
        switch result {
        case .success:
            let message = successArgument.map { String(format: L(successKey), $0) }
                ?? L(successKey)
            return StatusMessage(text: message, isError: false)
        case .failure(let error):
            return StatusMessage(
                text: UserFacingErrorMessage.loggedMessage(
                    for: error,
                    context: "Update quick-capture global shortcut failed",
                    category: "ui"
                ),
                isError: true
            )
        }
    }

    private var shortcutSummaryText: String {
        switch shortcutSettings.runtimeStatus {
        case .disabled:
            return L("preferences.shortcut.summary.disabled")
        case .configured:
            return String(
                format: L("preferences.shortcut.summary.configured"),
                shortcutSettings.shortcut.displayName
            )
        case .registered:
            return shortcutSettings.shortcut.displayName
        case .unavailable:
            return L("preferences.shortcut.summary.unavailable")
        }
    }

    private var shortcutStatusIcon: String {
        switch shortcutSettings.runtimeStatus {
        case .disabled: return "pause.circle"
        case .configured: return "clock"
        case .registered: return "checkmark.circle.fill"
        case .unavailable: return "exclamationmark.triangle.fill"
        }
    }

    private var shortcutTone: DesignSystem.StatusTone {
        switch shortcutSettings.runtimeStatus {
        case .disabled: return .neutral
        case .configured: return .info
        case .registered: return .success
        case .unavailable: return .warning
        }
    }

    private var languageSection: some View {
        AdaptiveRow(leadingWidth: 168) {
            HStack(spacing: 10) {
                Image(systemName: "globe")
                    .font(.system(size: 15, weight: .medium))
                    .frame(width: 19)
                    .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
                    .accessibilityHidden(true)
                Text("preferences.language.label")
                    .font(.body.weight(.medium))
                    .foregroundStyle(DesignSystem.Colors.primaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("preferences.general.languageHeader")
            Picker("preferences.language.label", selection: languageSelectionBinding) {
                Text("language.english").tag("en")
                Text("language.zh_hans").tag("zh-Hans")
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            .fixedSize()
            .help(L("preferences.language.note"))
            .accessibilityIdentifier("preferences.language")
        }
    }

    private var languageSelectionBinding: Binding<String> {
        Binding(
            get: { languageManager.currentLanguage },
            set: { requestedLanguage in
                DispatchQueue.main.async {
                    guard languageManager.currentLanguage != requestedLanguage else { return }
                    languageManager.currentLanguage = requestedLanguage
                }
            }
        )
    }

    private var advancedSection: some View {
        SectionCard(title: "preferences.advanced_tracking.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                captureProfiles
                Divider()

                DisclosureGroup(
                    isExpanded: $trackingQualityExpanded
                ) {
                    trackingQualitySection
                        .padding(.top, 6)
                } label: {
                    PreferenceLabel(
                        icon: "slider.horizontal.3",
                        title: "preferences.advanced_tracking.tracking_quality",
                        detail: "preferences.advanced_tracking.tracking_quality.note",
                        tone: .info
                    )
                }

                DisclosureGroup(
                    isExpanded: $idleSettingsExpanded
                ) {
                    idleSettingsSection
                        .padding(.top, 6)
                } label: {
                    PreferenceLabel(
                        icon: "moon.zzz",
                        title: "preferences.advanced_tracking.idle_detection",
                        detail: "preferences.advanced_tracking.idle_detection.note",
                        tone: idleTone
                    )
                }
                .id(PreferencesScrollTarget.idleDetection)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("preferences.advancedTracking")
    }

    private func expandRequestedSectionIfNeeded() {
        if requestedScrollTarget == PreferencesScrollTarget.idleDetection {
            idleSettingsExpanded = true
        }
    }

    private var captureProfiles: some View {
        VStack(alignment: .leading, spacing: 14) {
            AdaptiveRow(leadingWidth: 210) {
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text("preferences.capture_profiles.title")
                            .font(.headline)
                        if appState.currentCaptureTuningProfile == nil {
                            StatusPill(L("preferences.capture_profiles.status.custom"), systemImage: "slider.horizontal.3")
                        }
                    }
                    Text("preferences.capture_profiles.detail")
                        .font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Button {
                    appState.restoreRecommendedTrackingSettings()
                    captureProfileStatus = nil
                } label: {
                    generalActionLabel(L("preferences.advanced_tracking.restore"), systemImage: "arrow.counterclockwise")
                }
                .buttonStyle(.bordered)
                .disabled(appState.usesRecommendedTrackingSettings)
                .accessibilityIdentifier("preferences.advanced.restoreDefaults")
            }

            VStack(alignment: .leading, spacing: 2) {
                ForEach(CaptureTuningProfile.allCases) { profile in
                    captureProfileButton(profile)
                }
            }
            StatusBannerView(status: captureProfileStatus, accessibilityIdentifier: "preferences.captureProfiles.status")
            captureProfileImpact
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("preferences.captureProfiles")
    }

    private func captureProfileButton(_ profile: CaptureTuningProfile) -> some View {
        let isSelected = appState.matchesCaptureTuningProfile(profile)
        let title = captureProfileTitleKey(profile)
        let detail = captureProfileDetailKey(profile)
        let state = L(isSelected ? "preferences.capture_profiles.applied" : "preferences.capture_profiles.apply")

        return Button {
            applyCaptureProfile(profile)
        } label: {
            HStack(spacing: 12) {
                PreferenceLabel(icon: captureProfileIconName(profile), title: LocalizedStringKey(title),
                                detail: LocalizedStringKey(detail), tone: isSelected ? .info : .neutral)
                if isSelected {
                    Label(state, systemImage: "checkmark.circle.fill")
                        .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
                        .font(DesignSystem.Typography.smallLabel)
                        .fixedSize()
                } else {
                    Text(state)
                        .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
                        .font(.body.weight(.medium))
                        .fixedSize()
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 10)
            .background(isSelected ? DesignSystem.Colors.accentWash : Color.clear,
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(SubtleButtonStyle())
        .accessibilityLabel(L(title))
        .accessibilityValue(state)
        .accessibilityHint(L(detail))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("preferences.captureProfiles.\(profile.rawValue)")
    }

    private func applyCaptureProfile(_ profile: CaptureTuningProfile) {
        appState.applyCaptureTuningProfile(profile)
        captureProfileStatus = StatusMessage(
            text: String(
                format: L("preferences.capture_profiles.status.applied_message"),
                L(captureProfileShortTitleKey(profile))
            ),
            isError: false
        )
    }

    private var captureProfileImpact: some View {
        VStack(alignment: .leading, spacing: 12) {
            SummaryGrid(minimum: 130, spacing: 12) {
                MetricValueView(title: "preferences.capture_profiles.impact.sampling_title",
                                value: captureProfileSamplingValue, systemImage: "timer", tone: .info)
                    .accessibilityIdentifier("preferences.captureProfiles.impact.sampling")
                MetricValueView(title: "preferences.capture_profiles.impact.away_title",
                                value: captureProfileAwayValue, systemImage: "moon.zzz", tone: idleTone)
                    .accessibilityIdentifier("preferences.captureProfiles.impact.away")
                MetricValueView(title: "preferences.capture_profiles.impact.cleanup_title",
                                value: captureProfileCleanupValue, systemImage: "arrow.left.and.right", tone: .info)
                    .accessibilityIdentifier("preferences.captureProfiles.impact.cleanup")
            }
            Divider()
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("preferences.capture_profiles.impact.titles_title")
                    .font(DesignSystem.Typography.smallLabel)
                Text(captureProfileTitleDetailKey)
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("preferences.captureProfiles.impact.titles")
            if appState.currentCaptureTuningProfile == .batterySaver, appState.windowTitleCaptureRequiresAccessibility {
                Button {
                    AppWindowRouter.shared.open(.settings(.privacy))
                } label: {
                    generalActionLabel(L("preferences.capture_profiles.impact.titles_action"), systemImage: "hand.raised")
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("preferences.captureProfiles.openPrivacy")
            }
        }
        .padding(12)
        .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("preferences.captureProfiles.impact")
    }

    private func preferenceResponsiveActions<Content: View>(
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

    private func compactAppRow(
        item: AllowlistItem,
        detailKey: LocalizedStringKey,
        removeLabelKey: String = "Remove",
        removeSystemImage: String = "trash",
        onRemove: @escaping () -> Void
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
            Image(nsImage: item.icon)
                .resizable()
                .frame(width: 20, height: 20)
                .cornerRadius(4)

            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.subheadline.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                Text(detailKey)
                    .font(.caption2)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: DesignSystem.Spacing.sm)

            Button {
                onRemove()
            } label: {
                Label {
                    Text(L(removeLabelKey))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: removeSystemImage)
                }
            }
            .buttonStyle(.bordered)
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

    private var windowTitleStatusText: String {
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

    private var windowTitleTone: DesignSystem.StatusTone {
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

    private var windowTitleIconName: String {
        if !appState.windowTitleCaptureEnabled {
            return "pause.circle"
        }
        if appState.windowTitleAllowedBundleIDs.isEmpty {
            return "app.badge"
        }
        if !appState.accessibilityAuthorized {
            return "exclamationmark.triangle.fill"
        }
        return "checkmark.circle.fill"
    }

    private var usesCleanTimelineDefaults: Bool {
        appState.ignoreChronicleSelf &&
        appState.usesRecommendedTrackingSettings &&
        appState.idleDetectionEnabled
    }

    private var idleTone: DesignSystem.StatusTone {
        appState.idleDetectionEnabled ? .success : .neutral
    }

    private var captureProfileSamplingValue: String {
        appState.idleDetectionEnabled
            ? formatSeconds(appState.idleCheckIntervalSeconds)
            : L("privacy.status.off")
    }

    private var captureProfileCleanupValue: String {
        guard appState.trackingAggregationEnabled else {
            return L("privacy.status.off")
        }
        return String(
            format: L("preferences.capture_profiles.impact.cleanup_value"),
            formatSeconds(appState.minSessionDurationSeconds),
            formatSeconds(appState.mergeGapSeconds)
        )
    }

    private var captureProfileAwayValue: String {
        appState.idleDetectionEnabled
            ? idleDuration(seconds: appState.idleThresholdSeconds)
            : L("privacy.status.off")
    }

    private var captureProfileTitleDetailKey: LocalizedStringKey {
        if !appState.windowTitleCaptureEnabled {
            return "preferences.capture_profiles.impact.titles_detail.off"
        }
        if appState.windowTitleAllowedBundleIDs.isEmpty {
            return "preferences.capture_profiles.impact.titles_detail.no_apps"
        }
        if !appState.accessibilityAuthorized {
            return "preferences.capture_profiles.impact.titles_detail.permission"
        }
        if appState.currentCaptureTuningProfile == .batterySaver {
            return "preferences.capture_profiles.impact.titles_detail.battery"
        }
        return "preferences.capture_profiles.impact.titles_detail.on"
    }

    private func captureProfileTitleKey(_ profile: CaptureTuningProfile) -> String {
        switch profile {
        case .balanced:
            return "preferences.capture_profiles.balanced.title"
        case .batterySaver:
            return "preferences.capture_profiles.battery.title"
        case .detailedReview:
            return "preferences.capture_profiles.detailed.title"
        }
    }

    private func captureProfileShortTitleKey(_ profile: CaptureTuningProfile) -> String {
        switch profile {
        case .balanced:
            return "preferences.capture_profiles.balanced.short"
        case .batterySaver:
            return "preferences.capture_profiles.battery.short"
        case .detailedReview:
            return "preferences.capture_profiles.detailed.short"
        }
    }

    private func captureProfileDetailKey(_ profile: CaptureTuningProfile) -> String {
        switch profile {
        case .balanced:
            return "preferences.capture_profiles.balanced.detail"
        case .batterySaver:
            return "preferences.capture_profiles.battery.detail"
        case .detailedReview:
            return "preferences.capture_profiles.detailed.detail"
        }
    }

    private func captureProfileIconName(_ profile: CaptureTuningProfile) -> String {
        switch profile {
        case .balanced:
            return "checkmark.seal.fill"
        case .batterySaver:
            return "leaf.fill"
        case .detailedReview:
            return "text.magnifyingglass"
        }
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { appState.launchAtLoginEnabled },
            set: { newValue in setLaunchAtLogin(newValue) }
        )
    }

    private func setLaunchAtLogin(_ isEnabled: Bool) {
        do {
            applyLaunchAtLoginStatus(try LaunchAtLoginManager.shared.setEnabled(isEnabled))
        } catch {
            launchAtLoginStatus = LaunchAtLoginManager.shared.syncAppState(appState)
            AppLogger.log(
                "Update Launch at Login from Settings failed: \(UserFacingErrorMessage.technicalDescription(for: error))",
                category: "app"
            )
            launchAtLoginMessage = L("login_items.update_failed")
        }
    }

    private func applyLaunchAtLoginStatus(_ status: LaunchAtLoginStatus) {
        launchAtLoginStatus = status
        appState.launchAtLoginEnabled = status.isEffectivelyEnabled
        launchAtLoginMessage = status == .requiresApproval
            ? L("login_items.needs_approval")
            : nil
    }

    private func syncLaunchAtLoginStatus() {
        let status = LaunchAtLoginManager.shared.syncAppState(appState)
        applyLaunchAtLoginStatus(status)
    }

    private func restoreCleanTimelineDefaults() {
        appState.ignoreChronicleSelf = true
        appState.restoreRecommendedTrackingSettings()
    }

    private var trackingQualitySection: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            advancedToggleRow(
                systemImage: "wand.and.stars",
                title: "preferences.advanced_tracking.clean_timeline.toggle",
                detail: "preferences.advanced_tracking.clean_timeline.note",
                isOn: $appState.trackingAggregationEnabled,
                onTone: .success,
                identifier: "preferences.advancedTracking.cleanTimeline"
            )

            advancedControlGroup(
                systemImage: "arrow.left.arrow.right",
                title: "preferences.advanced_tracking.timeline_noise.title",
                detail: "preferences.advanced_tracking.timeline_noise.detail",
                tone: .info,
                identifier: "preferences.advancedTracking.timelineNoise"
            ) {
                advancedStepperRow(
                    title: "preferences.advanced_tracking.min_session",
                    detail: "preferences.advanced_tracking.min_session.detail",
                    valueText: formatSeconds(appState.minSessionDurationSeconds),
                    valueWidth: 84,
                    binding: minSessionDurationBinding,
                    range: 1...60,
                    identifier: "preferences.advancedTracking.minSession"
                )
                advancedStepperRow(
                    title: "preferences.advanced_tracking.merge_gap",
                    detail: "preferences.advanced_tracking.merge_gap.detail",
                    valueText: formatSeconds(appState.mergeGapSeconds),
                    valueWidth: 84,
                    binding: mergeGapBinding,
                    range: 0...10,
                    identifier: "preferences.advancedTracking.mergeGap"
                )
                advancedStepperRow(
                    title: "preferences.advanced_tracking.switch_debounce",
                    detail: "preferences.advanced_tracking.switch_debounce.detail",
                    valueText: formatSeconds(appState.switchDebounceSeconds),
                    valueWidth: 84,
                    binding: switchDebounceBinding,
                    range: 0...5,
                    identifier: "preferences.advancedTracking.switchDebounce"
                )
            }

            advancedToggleRow(
                systemImage: "square.stack.3d.up",
                title: "preferences.overlays.toggle",
                detail: "preferences.overlays.note",
                isOn: $appState.countOverlaysInTotals,
                onTone: .warning,
                identifier: "preferences.advancedTracking.overlays"
            )

            advancedControlGroup(
                systemImage: "arrow.triangle.2.circlepath",
                title: "preferences.advanced_tracking.rapid_switch.title",
                detail: "preferences.advanced_tracking.rapid_switch.detail",
                tone: .info,
                identifier: "preferences.advancedTracking.rapidSwitch"
            ) {
                advancedStepperRow(
                    title: "preferences.advanced_tracking.rapid_window",
                    detail: "preferences.advanced_tracking.rapid_window.detail",
                    valueText: formatSeconds(appState.rapidSwitchWindowSeconds),
                    valueWidth: 84,
                    binding: rapidSwitchWindowBinding,
                    range: 2...10,
                    identifier: "preferences.advancedTracking.rapidWindow"
                )
                advancedStepperRow(
                    title: "preferences.advanced_tracking.rapid_hops",
                    detail: "preferences.advanced_tracking.rapid_hops.detail",
                    valueText: String(format: L("preferences.advanced_tracking.rapid_hops.value"), appState.rapidSwitchMinHops),
                    valueWidth: 96,
                    binding: rapidSwitchHopsBinding,
                    range: 2...6,
                    identifier: "preferences.advancedTracking.rapidHops"
                )
            }

            Divider()
            advancedToggleRow(
                systemImage: "archivebox",
                title: "preferences.advanced_tracking.compaction.toggle",
                detail: "preferences.advanced_tracking.compaction.detail",
                isOn: $appState.compactionEnabled,
                onTone: .success,
                identifier: "preferences.advancedTracking.compaction"
            )
            if appState.compactionEnabled {
                advancedStepperRow(
                    title: "preferences.advanced_tracking.compaction_days",
                    detail: "preferences.advanced_tracking.compaction_days.detail",
                    valueText: formatDays(appState.compactionLookbackDays),
                    valueWidth: 118,
                    binding: compactionDaysBinding,
                    range: 1...30,
                    identifier: "preferences.advancedTracking.compactionDays"
                )
                .padding(.leading, 29)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var idleSettingsSection: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            idleDecisionCard

            advancedToggleRow(
                systemImage: "moon.zzz",
                title: "preferences.advanced_tracking.idle.toggle",
                detail: "preferences.advanced_tracking.idle.note",
                isOn: $appState.idleDetectionEnabled,
                onTone: .success,
                identifier: "preferences.advancedTracking.idle"
            )

            if appState.idleDetectionEnabled {
                advancedControlGroup(
                    systemImage: "timer",
                    title: "preferences.advanced_tracking.idle_basics.title",
                    detail: "preferences.advanced_tracking.idle_basics.detail",
                    tone: .info,
                    identifier: "preferences.advancedTracking.idleBasics"
                ) {
                    idleThresholdRow
                    advancedStepperRow(
                        title: "preferences.advanced_tracking.idle_check_interval",
                        detail: "preferences.advanced_tracking.idle_check_interval.detail",
                        valueText: formatSeconds(appState.idleCheckIntervalSeconds),
                        valueWidth: 84,
                        binding: idleCheckIntervalBinding,
                        range: 1...10,
                        identifier: "preferences.advancedTracking.idleCheckInterval"
                    )
                }

                advancedControlGroup(
                    systemImage: "checkmark.seal",
                    title: "preferences.advanced_tracking.idle_grace.title",
                    detail: "preferences.advanced_tracking.idle_grace.detail",
                    tone: .info,
                    identifier: "preferences.advancedTracking.idleGrace"
                ) {
                    advancedStepperRow(
                        title: "preferences.advanced_tracking.idle_confirm",
                        detail: "preferences.advanced_tracking.idle_confirm.detail",
                        valueText: String(format: L(appState.idleHysteresisCount == 1
                            ? "preferences.advanced_tracking.idle_confirm.single"
                            : "preferences.advanced_tracking.idle_confirm.value"), appState.idleHysteresisCount),
                        valueWidth: 104,
                        binding: idleHysteresisBinding,
                        range: 1...6,
                        identifier: "preferences.advancedTracking.idleConfirm"
                    )
                    advancedStepperRow(
                        title: "preferences.advanced_tracking.idle_resume_grace",
                        detail: "preferences.advanced_tracking.idle_resume_grace.detail",
                        valueText: formatSeconds(appState.idleResumeGraceSeconds),
                        valueWidth: 84,
                        binding: idleResumeGraceBinding,
                        range: 0...10,
                        identifier: "preferences.advancedTracking.idleResumeGrace"
                    )
                }

                advancedToggleRow(
                    systemImage: "play.rectangle",
                    title: "preferences.advanced_tracking.media.toggle",
                    detail: "preferences.advanced_tracking.media.note",
                    isOn: $appState.suppressIdleWhileMediaPlaying,
                    onTone: .info,
                    identifier: "preferences.advancedTracking.media"
                )

                idleAllowlistPanel
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var idleThresholdRow: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            advancedControlCopy(
                title: "preferences.advanced_tracking.idle_threshold",
                detail: "preferences.advanced_tracking.idle_threshold.detail"
            )

            AdaptiveRow(leadingWidth: 220) {
                Slider(
                    value: idleThresholdSliderBinding,
                    in: 30...3600,
                    step: 10
                )
                .frame(minWidth: 220)
                .accessibilityLabel(L("preferences.advanced_tracking.idle_threshold"))
                .accessibilityValue(idleDuration(seconds: appState.idleThresholdSeconds))

                Stepper(value: idleThresholdBinding, in: 30...3600, step: 10) {
                    Text(idleDuration(seconds: appState.idleThresholdSeconds))
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .frame(width: 140, alignment: .trailing)
                }
                .accessibilityLabel(L("preferences.advanced_tracking.idle_threshold"))
                .accessibilityValue(idleDuration(seconds: appState.idleThresholdSeconds))
            }
        }
        .padding(.vertical, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("preferences.advancedTracking.idleThreshold")
    }

    private var idleAllowlistPanel: some View {
        advancedControlGroup(
            systemImage: "app.badge",
            title: "preferences.advanced_tracking.keep_active.title",
            detail: "preferences.advanced_tracking.keep_active.detail",
            tone: .info,
            identifier: "preferences.advancedTracking.keepActive"
        ) {
            if allowlistItems.isEmpty {
                AdaptiveRow(leadingWidth: 180) {
                    Text("preferences.advanced_tracking.allowlist.empty")
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .accessibilityIdentifier("preferences.advancedTracking.allowlistEmpty")
                    addAllowlistButton
                }
            } else {
                AdaptiveRow(leadingWidth: 160) {
                    PageSearchField(title: "preferences.advanced_tracking.allowlist.search", query: $allowlistSearch,
                                    fieldID: "preferences.advancedTracking.allowlistSearch",
                                    clearID: "preferences.advancedTracking.clearAllowlistSearch")
                    addAllowlistButton
                }
                if filteredAllowlistItems.isEmpty {
                    PreferenceLabel(icon: "magnifyingglass", title: "preferences.advanced_tracking.allowlist.no_results",
                                    detail: "preferences.advanced_tracking.allowlist.no_results_detail", tone: .neutral)
                        .accessibilityIdentifier("preferences.advancedTracking.allowlistNoResults")
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(filteredAllowlistItems) { item in
                                compactAppRow(item: item, detailKey: "preferences.advanced_tracking.allowlist.row_detail") {
                                    removeAllowlist(bundleId: item.bundleId)
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 2)
                    }
                    .frame(maxHeight: 220)
                }
            }
        }
    }

    private var addAllowlistButton: some View {
        Button {
            addAllowlistApp()
        } label: {
            generalActionLabel(L("preferences.advanced_tracking.allowlist.add"), systemImage: "plus")
        }
        .buttonStyle(.bordered)
    }

    private func advancedControlGroup<Content: View>(
        systemImage: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        tone: DesignSystem.StatusTone,
        identifier: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Divider()
            PreferenceLabel(icon: systemImage, title: title, detail: detail, tone: tone)
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(.leading, 29)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func advancedToggleRow(
        systemImage: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        isOn: Binding<Bool>,
        onTone: DesignSystem.StatusTone,
        identifier: String
    ) -> some View {
        HStack(spacing: 12) {
            PreferenceLabel(icon: systemImage, title: title, detail: detail, tone: isOn.wrappedValue ? onTone : .neutral)
            Toggle(title, isOn: isOn)
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityHint(Text(detail))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func advancedStepperRow(
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        valueText: String,
        valueWidth: CGFloat,
        binding: Binding<Int>,
        range: ClosedRange<Int>,
        step: Int = 1,
        identifier: String
    ) -> some View {
        AdaptiveRow(leadingWidth: 195) {
            advancedControlCopy(title: title, detail: detail)
            Stepper(value: binding, in: range, step: step) {
                Text(valueText)
                    .font(.body.monospacedDigit())
                    .frame(minWidth: valueWidth, alignment: .trailing)
            }
            .fixedSize()
            .accessibilityLabel(Text(title))
            .accessibilityValue(valueText)
            .accessibilityHint(Text(detail))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(identifier)
    }

    private func advancedControlCopy(
        title: LocalizedStringKey,
        detail: LocalizedStringKey
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.subheadline.weight(.medium))
                .foregroundColor(DesignSystem.Colors.primaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail)
                .font(DesignSystem.Typography.caption)
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var idleDecisionCard: some View {
        IdleDecisionCard(
            detectionEnabled: appState.idleDetectionEnabled,
            thresholdSeconds: appState.idleThresholdSeconds,
            frontmostAppName: frontmostIdleAppName
        )
    }

    private var idleThresholdBinding: Binding<Int> {
        Binding(
            get: { clamp(appState.idleThresholdSeconds, min: 30, max: 3600) },
            set: { newValue in
                appState.idleThresholdSeconds = clamp(newValue, min: 30, max: 3600)
            }
        )
    }

    private var idleThresholdSliderBinding: Binding<Double> {
        Binding(
            get: { Double(clamp(appState.idleThresholdSeconds, min: 30, max: 3600)) },
            set: { newValue in
                appState.idleThresholdSeconds = clamp(Int(newValue.rounded()), min: 30, max: 3600)
            }
        )
    }

    private var idleCheckIntervalBinding: Binding<Int> {
        Binding(
            get: { clamp(appState.idleCheckIntervalSeconds, min: 1, max: 10) },
            set: { newValue in
                appState.idleCheckIntervalSeconds = clamp(newValue, min: 1, max: 10)
            }
        )
    }

    private var idleHysteresisBinding: Binding<Int> {
        Binding(
            get: { clamp(appState.idleHysteresisCount, min: 1, max: 6) },
            set: { newValue in
                appState.idleHysteresisCount = clamp(newValue, min: 1, max: 6)
            }
        )
    }

    private var idleResumeGraceBinding: Binding<Int> {
        Binding(
            get: { clamp(appState.idleResumeGraceSeconds, min: 0, max: 10) },
            set: { newValue in
                appState.idleResumeGraceSeconds = clamp(newValue, min: 0, max: 10)
            }
        )
    }

    private var minSessionDurationBinding: Binding<Int> {
        Binding(
            get: { clamp(appState.minSessionDurationSeconds, min: 1, max: 60) },
            set: { newValue in
                appState.minSessionDurationSeconds = clamp(newValue, min: 1, max: 60)
            }
        )
    }

    private var mergeGapBinding: Binding<Int> {
        Binding(
            get: { clamp(appState.mergeGapSeconds, min: 0, max: 10) },
            set: { newValue in
                appState.mergeGapSeconds = clamp(newValue, min: 0, max: 10)
            }
        )
    }

    private var switchDebounceBinding: Binding<Int> {
        Binding(
            get: { clamp(appState.switchDebounceSeconds, min: 0, max: 5) },
            set: { newValue in
                appState.switchDebounceSeconds = clamp(newValue, min: 0, max: 5)
            }
        )
    }

    private var compactionDaysBinding: Binding<Int> {
        Binding(
            get: { clamp(appState.compactionLookbackDays, min: 1, max: 30) },
            set: { newValue in
                appState.compactionLookbackDays = clamp(newValue, min: 1, max: 30)
            }
        )
    }

    private var rapidSwitchWindowBinding: Binding<Int> {
        Binding(
            get: { clamp(appState.rapidSwitchWindowSeconds, min: 2, max: 10) },
            set: { newValue in
                appState.rapidSwitchWindowSeconds = clamp(newValue, min: 2, max: 10)
            }
        )
    }

    private var rapidSwitchHopsBinding: Binding<Int> {
        Binding(
            get: { clamp(appState.rapidSwitchMinHops, min: 2, max: 6) },
            set: { newValue in
                appState.rapidSwitchMinHops = clamp(newValue, min: 2, max: 6)
            }
        )
    }

    private var allowlistItems: [AllowlistItem] {
        appState.idleSuppressedBundleIDs.compactMap { bundleId in
            let info = resolveAppInfo(bundleId: bundleId)
            return AllowlistItem(bundleId: bundleId, name: info.name, icon: info.icon)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var filteredAllowlistItems: [AllowlistItem] {
        let search = allowlistSearch.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !search.isEmpty else { return allowlistItems }
        return allowlistItems.filter {
            $0.name.lowercased().contains(search) || $0.bundleId.lowercased().contains(search)
        }
    }

    private var frontmostIdleAppName: String {
        let currentName = appState.currentActiveAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !currentName.isEmpty && currentName != "Unknown" {
            return currentName
        }
        if let bundleId = appState.currentActiveAppBundleId {
            return resolveAppInfo(bundleId: bundleId).name
        }
        return L("preferences.advanced_tracking.live_status.current_app_unknown")
    }

    private func clamp(_ value: Int, min minValue: Int, max maxValue: Int) -> Int {
        Swift.min(Swift.max(value, minValue), maxValue)
    }

    private func formatSeconds(_ seconds: Int) -> String {
        String(format: L("preferences.duration.seconds"), seconds)
    }

    private func formatDays(_ days: Int) -> String {
        String(format: L(days == 1 ? "preferences.duration.day" : "preferences.duration.days"), days)
    }

    private func addAllowlistApp() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            guard let bundle = Bundle(url: url), let bundleId = bundle.bundleIdentifier else { return }
            DispatchQueue.main.async {
                if !appState.idleSuppressedBundleIDs.contains(bundleId) {
                    appState.idleSuppressedBundleIDs.append(bundleId)
                }
            }
        }
    }

    private func removeAllowlist(bundleId: String) {
        appState.idleSuppressedBundleIDs.removeAll { $0 == bundleId }
    }

    private func resolveAppInfo(bundleId: String) -> (name: String, icon: NSImage) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId),
           let bundle = Bundle(url: url) {
            let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            let icon = NSWorkspace.shared.icon(forFile: url.path)
            return (name: name, icon: icon)
        }
        return (name: bundleId, icon: DesignSystem.Images.genericAppIcon)
    }

}

@MainActor
private func idleDuration(seconds: Int) -> String {
    let value = max(0, seconds)
    let (minutes, remainder) = value.quotientAndRemainder(dividingBy: 60)
    if minutes == 0 {
        return String(format: L("preferences.duration.seconds"), remainder)
    }
    if remainder == 0 {
        return String(format: L("preferences.duration.minutes"), minutes)
    }
    return String(format: L("preferences.duration.minutes_seconds"), minutes, remainder)
}

private struct IdleDecisionCard: View {
    @ObservedObject private var runtime = AppState.shared.idleRuntime
    @ObservedObject private var samples = AppState.shared.idleRuntime.samples

    let detectionEnabled: Bool
    let thresholdSeconds: Int
    let frontmostAppName: String

    var body: some View {
        AdaptiveRow(leadingWidth: 200) {
            VStack(alignment: .leading, spacing: 4) {
                Text("preferences.advanced_tracking.live_status.title")
                    .font(.body.weight(.medium))
                Text(detailText)
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            StatusPill(statusText, systemImage: iconName, tone: tone)
        }
        .padding(12)
        .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 10))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("preferences.advancedTracking.idleLiveStatus")
    }

    private var statusText: String {
        if !detectionEnabled {
            return L("preferences.advanced_tracking.live_status.off")
        }
        if runtime.isIdle {
            return L("preferences.advanced_tracking.live_status.away")
        }
        if runtime.suppressionMediaPlaying {
            return L("preferences.advanced_tracking.live_status.media")
        }
        if runtime.suppressionFrontmostAllowed {
            return L("preferences.advanced_tracking.live_status.allowed_app")
        }
        if runtime.suppressionResumeGrace {
            return L("preferences.advanced_tracking.live_status.returning")
        }
        return L("preferences.advanced_tracking.live_status.active")
    }

    private var detailText: String {
        if !detectionEnabled {
            return L("preferences.advanced_tracking.live_status.detail.off")
        }
        if runtime.isIdle {
            return String(
                format: L("preferences.advanced_tracking.live_status.detail.away"),
                idleDuration(seconds: samples.idleSeconds)
            )
        }
        if runtime.suppressionMediaPlaying {
            return L("preferences.advanced_tracking.live_status.detail.media")
        }
        if runtime.suppressionFrontmostAllowed {
            return String(
                format: L("preferences.advanced_tracking.live_status.detail.allowed_app"),
                frontmostAppName
            )
        }
        if runtime.suppressionResumeGrace {
            return L("preferences.advanced_tracking.live_status.detail.returning")
        }
        let remainingSeconds = max(0, thresholdSeconds - samples.idleSeconds)
        if remainingSeconds == 0 {
            return L("preferences.advanced_tracking.live_status.detail.reached")
        }
        return String(
            format: L("preferences.advanced_tracking.live_status.detail.active"),
            idleDuration(seconds: remainingSeconds)
        )
    }

    private var tone: DesignSystem.StatusTone {
        if !detectionEnabled {
            return .neutral
        }
        if runtime.isIdle {
            return .warning
        }
        if runtime.suppressionMediaPlaying || runtime.suppressionFrontmostAllowed || runtime.suppressionResumeGrace {
            return .info
        }
        return .success
    }

    private var iconName: String {
        if !detectionEnabled {
            return "pause.circle"
        }
        if runtime.isIdle {
            return "moon.zzz.fill"
        }
        if runtime.suppressionMediaPlaying {
            return "play.rectangle"
        }
        if runtime.suppressionFrontmostAllowed {
            return "app.badge"
        }
        if runtime.suppressionResumeGrace {
            return "arrow.uturn.backward.circle"
        }
        return "keyboard"
    }
}

private struct AllowlistItem: Identifiable {
    let id = UUID()
    let bundleId: String
    let name: String
    let icon: NSImage
}
