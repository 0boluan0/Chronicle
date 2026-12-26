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
            descriptionKey: "preferences.general.description",
            systemImage: readinessIconName,
            statusText: readinessStatusText,
            statusSystemImage: readinessIconName,
            tone: readinessTone
        ) {
            readinessSection
            startupSection
            ReviewReminderSettingsView()
            captureSection
            quickCaptureShortcutSection
            languageSection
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

    private var readinessSection: some View {
        SectionCard(title: "preferences.readiness.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                LazyVGrid(
                    columns: adaptiveColumns(minimum: 260, spacing: DesignSystem.Spacing.md),
                    alignment: .leading,
                    spacing: DesignSystem.Spacing.sm
                ) {
                    readinessLead
                    readinessAction
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }

            }
        }
        .accessibilityIdentifier("preferences.readiness")
    }

    private var readinessLead: some View {
        HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: readinessIconName,
                tone: readinessTone,
                accessibilityLabel: L(readinessHeadlineKey)
            )

            VStack(alignment: .leading, spacing: 4) {
                readinessTitleStatus

                Text(LocalizedStringKey(readinessDetailKey))
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var readinessTitleStatus: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.xs) {
                readinessHeadlineText
                StatusPill(readinessStatusText, systemImage: readinessIconName, tone: readinessTone)
            }

            VStack(alignment: .leading, spacing: 5) {
                readinessHeadlineText
                StatusPill(readinessStatusText, systemImage: readinessIconName, tone: readinessTone)
            }
        }
    }

    private var readinessHeadlineText: some View {
        Text(LocalizedStringKey(readinessHeadlineKey))
            .font(.subheadline.weight(.semibold))
            .foregroundColor(DesignSystem.Colors.primaryText)
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func generalActionLabel(_ title: String, systemImage: String) -> some View {
        ActionButtonLabel(title, systemImage: systemImage, fillsWidth: false)
    }

    @ViewBuilder
    private var readinessAction: some View {
        if launchAtLoginStatus == .requiresApproval {
            Button {
                LaunchAtLoginManager.shared.openSystemSettings()
            } label: {
                generalActionLabel(L("preferences.readiness.action.login_items"), systemImage: "gearshape")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.warning.color)
            .accessibilityIdentifier("preferences.readiness.action.loginItems")
        } else if !appState.launchAtLoginEnabled {
            Button {
                setLaunchAtLogin(true)
            } label: {
                generalActionLabel(L("preferences.readiness.action.startup"), systemImage: "power")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("preferences.readiness.action.startup")
        } else if !usesCleanTimelineDefaults {
            Button {
                restoreCleanTimelineDefaults()
            } label: {
                generalActionLabel(L("preferences.readiness.action.recommended"), systemImage: "wand.and.stars")
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("preferences.readiness.action.recommended")
        } else if appState.windowTitleCaptureRequiresAccessibility && !appState.accessibilityAuthorized {
            Button {
                AccessibilityPermissionManager.shared.requestPermissionAndOpenSystemSettings()
            } label: {
                generalActionLabel(L("preferences.readiness.action.permission"), systemImage: "gearshape")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.warning.color)
            .accessibilityIdentifier("preferences.readiness.action.permission")
        } else {
            StatusPill(L("preferences.readiness.action.done"), systemImage: "checkmark.circle.fill", tone: .success)
        }
    }

    private var startupSection: some View {
        SectionCard(title: "preferences.setup.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                preferenceStatusHeader(
                    systemImage: "power",
                    title: "preferences.setup.heading",
                    detail: "preferences.setup.detail",
                    status: startupSummaryText,
                    statusIcon: startupIconName,
                    tone: startupTone,
                    identifier: "preferences.general.startupHeader"
                )

                Divider()

                preferenceToggleSetting(
                    systemImage: "power",
                    title: "preferences.setup.launch_at_login",
                    detail: "preferences.setup.launch.detail",
                    isOn: launchAtLoginBinding,
                    onTone: .success,
                    identifier: "preferences.general.launchAtLogin"
                )
                .disabled(launchAtLoginStatus == .requiresApproval)

                if let launchAtLoginMessage {
                    Text(launchAtLoginMessage)
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                }

                if launchAtLoginStatus == .requiresApproval {
                    HStack(spacing: DesignSystem.Spacing.sm) {
                        Button {
                            LaunchAtLoginManager.shared.openSystemSettings()
                        } label: {
                            Label("login_items.open_settings", systemImage: "gearshape")
                        }
                        .buttonStyle(.bordered)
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
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var captureSection: some View {
        SectionCard(title: "preferences.capture.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                preferenceStatusHeader(
                    systemImage: "scope",
                    title: "preferences.capture.heading",
                    detail: "preferences.capture.detail",
                    status: selfTrackingSummaryText,
                    statusIcon: selfTrackingIconName,
                    tone: selfTrackingTone,
                    identifier: "preferences.general.captureHeader"
                )

                Divider()

                preferenceToggleSetting(
                    systemImage: "scope",
                    title: "preferences.capture.ignore_self",
                    detail: "preferences.capture.ignore_self.note",
                    isOn: $appState.ignoreChronicleSelf,
                    onTone: .success,
                    identifier: "preferences.general.ignoreSelf"
                )

                Divider()

                preferenceStatusHeader(
                    systemImage: "hand.raised",
                    title: "preferences.capture.privacy_title",
                    detail: "preferences.capture.privacy_detail",
                    status: windowTitleStatusText,
                    statusIcon: windowTitleIconName,
                    tone: windowTitleTone,
                    identifier: "preferences.general.privacySummary"
                ) {
                    Button {
                        AppWindowRouter.shared.open(.settings(.privacy))
                    } label: {
                        generalActionLabel(L("preferences.capture.privacy_action"), systemImage: "arrow.right")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("preferences.general.openPrivacy")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var quickCaptureShortcutSection: some View {
        SectionCard(title: "preferences.shortcut.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                preferenceStatusHeader(
                    systemImage: "keyboard",
                    title: "preferences.shortcut.heading",
                    detail: "preferences.shortcut.detail",
                    status: shortcutSummaryText,
                    statusIcon: shortcutStatusIcon,
                    tone: shortcutTone,
                    identifier: "preferences.quickCaptureShortcut.header"
                )

                Divider()

                preferenceToggleSetting(
                    systemImage: "command",
                    title: "preferences.shortcut.enabled",
                    detail: "preferences.shortcut.enabled.detail",
                    isOn: shortcutEnabledBinding,
                    onTone: .success,
                    identifier: "preferences.quickCaptureShortcut.enabled"
                )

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
        SectionCard(title: "preferences.language.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                preferenceStatusHeader(
                    systemImage: "globe",
                    title: "preferences.language.heading",
                    detail: "preferences.language.note",
                    status: currentLanguageText,
                    statusIcon: "textformat",
                    tone: .info,
                    identifier: "preferences.general.languageHeader"
                )

                Picker("preferences.language.label", selection: languageSelectionBinding) {
                    Text("language.english").tag("en")
                    Text("language.zh_hans").tag("zh-Hans")
                }
                .pickerStyle(.segmented)
                .accessibilityIdentifier("preferences.language")
            }
            .frame(maxWidth: .infinity, alignment: .leading)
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
                Text("preferences.advanced_tracking.description")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)

                captureProfilesDeck

                advancedRecommendationCard

                DisclosureGroup(
                    isExpanded: $trackingQualityExpanded
                ) {
                    trackingQualitySection
                        .padding(.top, 6)
                } label: {
                    advancedDisclosureLabel(
                        systemImage: "slider.horizontal.3",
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
                    advancedDisclosureLabel(
                        systemImage: "moon.zzz",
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

    private var captureProfilesDeck: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(
                    systemImage: "dial.high",
                    tone: activeCaptureProfileTone,
                    accessibilityLabel: L("preferences.capture_profiles.title")
                )

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: DesignSystem.Spacing.sm) {
                        Text("preferences.capture_profiles.title")
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(DesignSystem.Colors.primaryText)

                        StatusPill(
                            activeCaptureProfileStatusText,
                            systemImage: activeCaptureProfileIconName,
                            tone: activeCaptureProfileTone
                        )
                    }

                    Text("preferences.capture_profiles.detail")
                        .font(DesignSystem.Typography.caption)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            LazyVGrid(
                columns: adaptiveColumns(minimum: 210, spacing: DesignSystem.Spacing.sm),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                ForEach(CaptureTuningProfile.allCases) { profile in
                    captureProfileButton(profile)
                }
            }

            StatusBannerView(
                status: captureProfileStatus,
                accessibilityIdentifier: "preferences.captureProfiles.status"
            )

            Divider()

            captureProfileImpactStrip
        }
        .padding(DesignSystem.Spacing.md)
        .background(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .fill(activeCaptureProfileTone.color.opacity(0.06))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                .stroke(activeCaptureProfileTone.color.opacity(0.18), lineWidth: 1)
        )
        .accessibilityIdentifier("preferences.captureProfiles")
    }

    private func captureProfileButton(_ profile: CaptureTuningProfile) -> some View {
        let isSelected = appState.matchesCaptureTuningProfile(profile)
        let tone = captureProfileTone(profile, isSelected: isSelected)

        return Button {
            applyCaptureProfile(profile)
        } label: {
            RowSurface(tone: tone, isSelected: isSelected) {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                        Image(systemName: captureProfileIconName(profile))
                            .font(.subheadline.weight(.semibold))
                            .foregroundColor(tone.color)
                            .frame(width: 18)

                        VStack(alignment: .leading, spacing: 3) {
                            Text(LocalizedStringKey(captureProfileTitleKey(profile)))
                                .font(.caption.weight(.semibold))
                                .foregroundColor(DesignSystem.Colors.primaryText)
                                .lineLimit(2)
                                .fixedSize(horizontal: false, vertical: true)

                            Text(LocalizedStringKey(captureProfileDetailKey(profile)))
                                .font(.caption2)
                                .foregroundColor(DesignSystem.Colors.secondaryText)
                                .lineLimit(3)
                                .fixedSize(horizontal: false, vertical: true)
                        }

                        Spacer(minLength: 0)
                    }

                    Divider()

                    HStack(spacing: DesignSystem.Spacing.sm) {
                        StatusPill(
                            isSelected ? L("preferences.capture_profiles.applied") : L("preferences.capture_profiles.apply"),
                            systemImage: isSelected ? "checkmark.circle.fill" : "arrow.right.circle",
                            tone: tone
                        )

                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(L(captureProfileTitleKey(profile))) \(isSelected ? L("preferences.capture_profiles.applied") : L("preferences.capture_profiles.apply"))")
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

    private var captureProfileImpactStrip: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                Image(systemName: "gauge.with.dots.needle.50percent")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(activeCaptureProfileTone.color)
                    .frame(width: 16)

                VStack(alignment: .leading, spacing: 2) {
                    Text("preferences.capture_profiles.impact.title")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.primaryText)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Text("preferences.capture_profiles.impact.detail")
                        .font(.caption2)
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            LazyVGrid(
                columns: adaptiveColumns(minimum: 160, spacing: DesignSystem.Spacing.sm),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                captureProfileImpactItem(
                    titleKey: "preferences.capture_profiles.impact.sampling_title",
                    value: captureProfileSamplingValue,
                    detailKey: captureProfileSamplingDetailKey,
                    systemImage: "timer",
                    tone: captureProfileSamplingTone,
                    accessibilityIdentifier: "preferences.captureProfiles.impact.sampling"
                )

                captureProfileImpactItem(
                    titleKey: "preferences.capture_profiles.impact.cleanup_title",
                    value: captureProfileCleanupValue,
                    detailKey: "preferences.capture_profiles.impact.cleanup_detail",
                    systemImage: "line.3.horizontal.decrease.circle",
                    tone: appState.trackingAggregationEnabled ? .success : .neutral,
                    accessibilityIdentifier: "preferences.captureProfiles.impact.cleanup"
                )

                captureProfileImpactItem(
                    titleKey: "preferences.capture_profiles.impact.away_title",
                    value: captureProfileAwayValue,
                    detailKey: captureProfileAwayDetailKey,
                    systemImage: "moon.zzz",
                    tone: idleTone,
                    accessibilityIdentifier: "preferences.captureProfiles.impact.away"
                )

                captureProfileImpactItem(
                    titleKey: "preferences.capture_profiles.impact.shape_title",
                    value: captureProfileShapeValue,
                    detailKey: captureProfileShapeDetailKey,
                    systemImage: activeCaptureProfileIconName,
                    tone: activeCaptureProfileTone,
                    accessibilityIdentifier: "preferences.captureProfiles.impact.shape"
                )

                captureProfileImpactItem(
                    titleKey: "preferences.capture_profiles.impact.titles_title",
                    value: windowTitleStatusText,
                    detailKey: captureProfileTitleDetailKey,
                    systemImage: "text.viewfinder",
                    tone: windowTitleTone,
                    accessibilityIdentifier: "preferences.captureProfiles.impact.titles"
                )
            }

            if appState.currentCaptureTuningProfile == .batterySaver,
               appState.windowTitleCaptureRequiresAccessibility {
                Button {
                    AppWindowRouter.shared.open(.settings(.privacy))
                } label: {
                    generalActionLabel(
                        L("preferences.capture_profiles.impact.titles_action"),
                        systemImage: "hand.raised"
                    )
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("preferences.captureProfiles.openPrivacy")
            }
        }
        .accessibilityIdentifier("preferences.captureProfiles.impact")
    }

    private func captureProfileImpactItem(
        titleKey: LocalizedStringKey,
        value: String,
        detailKey: LocalizedStringKey,
        systemImage: String,
        tone: DesignSystem.StatusTone,
        accessibilityIdentifier: String
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.xs) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundColor(tone.color)
                .frame(width: 16)

            VStack(alignment: .leading, spacing: 2) {
                Text(titleKey)
                    .font(.caption2.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)

                Text(value)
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

            Spacer(minLength: 0)
        }
        .frame(minWidth: 148, maxWidth: .infinity, minHeight: 74, alignment: .topLeading)
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private var advancedRecommendationCard: some View {
        RowSurface(tone: advancedRecommendationTone) {
            LazyVGrid(
                columns: adaptiveColumns(minimum: 240, spacing: DesignSystem.Spacing.md),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                advancedRecommendationLead
                advancedRecommendationActions
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var advancedRecommendationLead: some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: appState.usesRecommendedTrackingSettings ? "checkmark.seal.fill" : "slider.horizontal.3",
                tone: advancedRecommendationTone,
                accessibilityLabel: L("preferences.advanced_tracking.recommended.title")
            )

            VStack(alignment: .leading, spacing: 3) {
                Text("preferences.advanced_tracking.recommended.title")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text("preferences.advanced_tracking.recommended.detail")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var advancedRecommendationActions: some View {
        preferenceResponsiveActions {
            StatusPill(
                advancedRecommendationStatusText,
                systemImage: appState.usesRecommendedTrackingSettings ? "checkmark" : "slider.horizontal.3",
                tone: advancedRecommendationTone
            )

            Button {
                appState.restoreRecommendedTrackingSettings()
            } label: {
                generalActionLabel(L("preferences.advanced_tracking.restore"), systemImage: "arrow.counterclockwise")
            }
            .buttonStyle(.bordered)
            .disabled(appState.usesRecommendedTrackingSettings)
            .accessibilityIdentifier("preferences.advanced.restoreDefaults")
        }
    }

    private func preferenceToggleSetting(
        systemImage: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        isOn: Binding<Bool>,
        onTone: DesignSystem.StatusTone,
        identifier: String
    ) -> some View {
        RowSurface(tone: isOn.wrappedValue ? onTone : .neutral) {
            LazyVGrid(
                columns: adaptiveColumns(minimum: 230, spacing: DesignSystem.Spacing.md),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                preferenceRecommendationLead(
                    systemImage: systemImage,
                    title: title,
                    detail: detail,
                    tone: isOn.wrappedValue ? onTone : .neutral
                )

                preferenceResponsiveActions {
                    StatusPill(
                        isOn.wrappedValue ? L("privacy.status.enabled") : L("privacy.status.off"),
                        systemImage: isOn.wrappedValue ? "checkmark.circle.fill" : "circle",
                        tone: isOn.wrappedValue ? onTone : .neutral
                    )

                    Toggle(title, isOn: isOn)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("\(identifier).toggle")
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private func preferenceStatusHeader(
        systemImage: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        status: String,
        statusIcon: String,
        tone: DesignSystem.StatusTone,
        identifier: String
    ) -> some View {
        preferenceStatusHeader(
            systemImage: systemImage,
            title: title,
            detail: detail,
            status: status,
            statusIcon: statusIcon,
            tone: tone,
            identifier: identifier
        ) {
            EmptyView()
        }
    }

    private func preferenceStatusHeader<Trailing: View>(
        systemImage: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        status: String,
        statusIcon: String,
        tone: DesignSystem.StatusTone,
        identifier: String,
        @ViewBuilder trailing: () -> Trailing
    ) -> some View {
        LazyVGrid(
            columns: adaptiveColumns(minimum: 240, spacing: DesignSystem.Spacing.md),
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            preferenceRecommendationLead(
                systemImage: systemImage,
                title: title,
                detail: detail,
                tone: tone
            )

            preferenceResponsiveActions {
                StatusPill(status, systemImage: statusIcon, tone: tone)
                trailing()
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .accessibilityIdentifier(identifier)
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

    private func preferenceRecommendationLead(
        systemImage: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        tone: DesignSystem.StatusTone
    ) -> some View {
        HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
            IconWell(systemImage: systemImage, tone: tone)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)

                Text(detail)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func advancedDisclosureLabel(
        systemImage: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        tone: DesignSystem.StatusTone
    ) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
            IconWell(systemImage: systemImage, tone: tone)

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline.weight(.semibold))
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
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detailKey)
                    .font(.caption2)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: DesignSystem.Spacing.sm)

            Button {
                onRemove()
            } label: {
                Label {
                    Text(L(removeLabelKey))
                        .lineLimit(2)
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

    private var readinessHeadlineKey: String {
        if isDailyUseReady {
            return "preferences.readiness.headline.ready"
        }
        if launchAtLoginStatus == .requiresApproval {
            return "preferences.readiness.headline.login_items"
        }
        if appState.windowTitleCaptureRequiresAccessibility && !appState.accessibilityAuthorized {
            return "preferences.readiness.headline.permission"
        }
        if !usesCleanTimelineDefaults {
            return "preferences.readiness.headline.review"
        }
        return "preferences.readiness.headline.manual"
    }

    private var readinessDetailKey: String {
        if isDailyUseReady {
            return "preferences.readiness.detail.ready"
        }
        if launchAtLoginStatus == .requiresApproval {
            return "preferences.readiness.detail.login_items"
        }
        if appState.windowTitleCaptureRequiresAccessibility && !appState.accessibilityAuthorized {
            return "preferences.readiness.detail.permission"
        }
        if !usesCleanTimelineDefaults {
            return "preferences.readiness.detail.review"
        }
        return "preferences.readiness.detail.manual"
    }

    private var readinessStatusText: String {
        if isDailyUseReady {
            return L("preferences.readiness.status.ready")
        }
        if launchAtLoginStatus == .requiresApproval {
            return L("preferences.readiness.status.login_items")
        }
        if appState.windowTitleCaptureRequiresAccessibility && !appState.accessibilityAuthorized {
            return L("preferences.readiness.status.permission")
        }
        if !usesCleanTimelineDefaults {
            return L("preferences.readiness.status.review")
        }
        return L("preferences.readiness.status.manual")
    }

    private var readinessTone: DesignSystem.StatusTone {
        if isDailyUseReady {
            return .success
        }
        if launchAtLoginStatus == .requiresApproval {
            return .warning
        }
        if appState.windowTitleCaptureRequiresAccessibility && !appState.accessibilityAuthorized {
            return .warning
        }
        if !usesCleanTimelineDefaults {
            return .warning
        }
        return .info
    }

    private var readinessIconName: String {
        if isDailyUseReady {
            return "checkmark.seal.fill"
        }
        if launchAtLoginStatus == .requiresApproval {
            return "exclamationmark.circle.fill"
        }
        if appState.windowTitleCaptureRequiresAccessibility && !appState.accessibilityAuthorized {
            return "exclamationmark.triangle.fill"
        }
        if !usesCleanTimelineDefaults {
            return "wand.and.stars"
        }
        return "power"
    }

    private var isDailyUseReady: Bool {
        appState.launchAtLoginEnabled &&
        usesCleanTimelineDefaults &&
        (!appState.windowTitleCaptureRequiresAccessibility || appState.accessibilityAuthorized)
    }

    private var startupSummaryText: String {
        switch launchAtLoginStatus {
        case .enabled:
            return L("preferences.status.automatic")
        case .requiresApproval:
            return L("preferences.status.login_items")
        case .disabled:
            return L("preferences.status.manual")
        }
    }

    private var startupTone: DesignSystem.StatusTone {
        switch launchAtLoginStatus {
        case .enabled: .success
        case .requiresApproval: .warning
        case .disabled: .neutral
        }
    }

    private var startupIconName: String {
        switch launchAtLoginStatus {
        case .enabled: "checkmark.circle.fill"
        case .requiresApproval: "exclamationmark.circle.fill"
        case .disabled: "power"
        }
    }

    private var selfTrackingSummaryText: String {
        appState.ignoreChronicleSelf
            ? L("preferences.status.ignored")
            : L("preferences.status.recorded")
    }

    private var selfTrackingTone: DesignSystem.StatusTone {
        appState.ignoreChronicleSelf ? .success : .warning
    }

    private var selfTrackingIconName: String {
        appState.ignoreChronicleSelf ? "checkmark.circle.fill" : "record.circle"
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

    private var advancedRecommendationTone: DesignSystem.StatusTone {
        appState.usesRecommendedTrackingSettings ? .success : .warning
    }

    private var advancedRecommendationStatusText: String {
        appState.usesRecommendedTrackingSettings
            ? L("preferences.advanced_tracking.status.recommended")
            : L("preferences.advanced_tracking.status.custom")
    }

    private var activeCaptureProfileStatusText: String {
        guard let profile = appState.currentCaptureTuningProfile else {
            return L("preferences.capture_profiles.status.custom")
        }
        return L(captureProfileShortTitleKey(profile))
    }

    private var activeCaptureProfileIconName: String {
        guard let profile = appState.currentCaptureTuningProfile else {
            return "slider.horizontal.3"
        }
        return captureProfileIconName(profile)
    }

    private var activeCaptureProfileTone: DesignSystem.StatusTone {
        guard let profile = appState.currentCaptureTuningProfile else {
            return .warning
        }
        return captureProfileTone(profile, isSelected: true)
    }

    private var captureProfileSamplingValue: String {
        appState.idleDetectionEnabled
            ? formatSeconds(appState.idleCheckIntervalSeconds)
            : L("privacy.status.off")
    }

    private var captureProfileSamplingDetailKey: LocalizedStringKey {
        appState.idleDetectionEnabled
            ? "preferences.capture_profiles.impact.sampling_detail"
            : "preferences.capture_profiles.impact.sampling_off_detail"
    }

    private var captureProfileSamplingTone: DesignSystem.StatusTone {
        if !appState.idleDetectionEnabled {
            return .neutral
        }
        if appState.idleCheckIntervalSeconds <= 2 {
            return .warning
        }
        if appState.idleCheckIntervalSeconds >= 8 {
            return .info
        }
        return .success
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
            ? formatDuration(seconds: appState.idleThresholdSeconds)
            : L("privacy.status.off")
    }

    private var captureProfileAwayDetailKey: LocalizedStringKey {
        appState.idleDetectionEnabled
            ? "preferences.capture_profiles.impact.away_detail"
            : "preferences.capture_profiles.impact.away_off_detail"
    }

    private var captureProfileShapeValue: String {
        guard let profile = appState.currentCaptureTuningProfile else {
            return L("preferences.capture_profiles.impact.shape.custom")
        }
        switch profile {
        case .balanced:
            return L("preferences.capture_profiles.impact.shape.balanced")
        case .batterySaver:
            return L("preferences.capture_profiles.impact.shape.battery")
        case .detailedReview:
            return L("preferences.capture_profiles.impact.shape.detailed")
        }
    }

    private var captureProfileShapeDetailKey: LocalizedStringKey {
        guard let profile = appState.currentCaptureTuningProfile else {
            return "preferences.capture_profiles.impact.shape_detail.custom"
        }
        switch profile {
        case .balanced:
            return "preferences.capture_profiles.impact.shape_detail.balanced"
        case .batterySaver:
            return "preferences.capture_profiles.impact.shape_detail.battery"
        case .detailedReview:
            return "preferences.capture_profiles.impact.shape_detail.detailed"
        }
    }

    private var captureProfileTitleDetailKey: LocalizedStringKey {
        if !appState.windowTitleCaptureEnabled {
            return "preferences.capture_profiles.impact.titles_detail.off"
        }
        if appState.windowTitleAllowedBundleIDs.isEmpty {
            return "preferences.capture_profiles.impact.titles_detail.no_apps"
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

    private func captureProfileTone(_ profile: CaptureTuningProfile, isSelected: Bool) -> DesignSystem.StatusTone {
        guard isSelected else {
            return .neutral
        }
        switch profile {
        case .balanced:
            return .success
        case .batterySaver:
            return .info
        case .detailedReview:
            return .warning
        }
    }

    private var currentLanguageText: String {
        languageManager.currentLanguage == "zh-Hans"
            ? L("language.zh_hans")
            : L("language.english")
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

            advancedControlGroup(
                systemImage: "archivebox",
                title: "preferences.advanced_tracking.compaction.toggle",
                detail: "preferences.advanced_tracking.compaction.detail",
                tone: appState.compactionEnabled ? .success : .neutral,
                identifier: "preferences.advancedTracking.compaction"
            ) {
                advancedToggleControl(
                    title: "preferences.advanced_tracking.compaction.toggle",
                    isOn: $appState.compactionEnabled,
                    onTone: .success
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
                }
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
                        valueText: String(format: L("preferences.advanced_tracking.idle_confirm.value"), appState.idleHysteresisCount),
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

            LazyVGrid(
                columns: adaptiveColumns(minimum: 240, spacing: DesignSystem.Spacing.md),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                Slider(
                    value: idleThresholdSliderBinding,
                    in: 30...3600,
                    step: 10
                )
                .frame(minWidth: 220)
                .accessibilityLabel(L("preferences.advanced_tracking.idle_threshold"))
                .accessibilityValue(formatDuration(seconds: appState.idleThresholdSeconds))

                Stepper(value: idleThresholdBinding, in: 30...3600, step: 10) {
                    Text(formatDuration(seconds: appState.idleThresholdSeconds))
                        .font(.subheadline.weight(.medium))
                        .monospacedDigit()
                        .frame(width: 140, alignment: .trailing)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel(L("preferences.advanced_tracking.idle_threshold"))
                .accessibilityValue(formatDuration(seconds: appState.idleThresholdSeconds))
            }
        }
        .padding(.vertical, 4)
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
            preferencesSearchField(
                "preferences.advanced_tracking.allowlist.search",
                text: $allowlistSearch,
                accessibilityIdentifier: "preferences.advancedTracking.allowlistSearch",
                clearAccessibilityIdentifier: "preferences.advancedTracking.clearAllowlistSearch"
            )

            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    if allowlistItems.isEmpty {
                        idleAllowlistEmptyGuidance
                    } else if filteredAllowlistItems.isEmpty {
                        preferencesInlineEmptyState(
                            titleKey: "preferences.advanced_tracking.allowlist.no_results",
                            detailKey: "preferences.advanced_tracking.allowlist.no_results_detail",
                            systemImage: "magnifyingglass",
                            tone: .neutral,
                            accessibilityIdentifier: "preferences.advancedTracking.allowlistNoResults"
                        )
                    } else {
                        ForEach(filteredAllowlistItems) { item in
                            compactAppRow(item: item, detailKey: "preferences.advanced_tracking.allowlist.row_detail") {
                                removeAllowlist(bundleId: item.bundleId)
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 2)
            }
            .frame(maxHeight: 220)

            LazyVGrid(
                columns: adaptiveColumns(minimum: 220, spacing: DesignSystem.Spacing.sm),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                addAllowlistButton

                Text("preferences.advanced_tracking.allowlist.note")
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var idleAllowlistEmptyGuidance: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            preferencesInlineEmptyState(
                titleKey: "preferences.advanced_tracking.allowlist.empty",
                detailKey: "preferences.advanced_tracking.allowlist.empty_detail",
                systemImage: "app.badge",
                tone: .info,
                accessibilityIdentifier: "preferences.advancedTracking.allowlistEmpty"
            )
        }
    }

    private func preferencesInlineEmptyState(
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

    private var addAllowlistButton: some View {
        Button {
            addAllowlistApp()
        } label: {
            generalActionLabel(L("preferences.advanced_tracking.allowlist.add"), systemImage: "plus")
        }
        .buttonStyle(.bordered)
    }

    private func preferencesSearchField(
        _ titleKey: LocalizedStringKey,
        text: Binding<String>,
        accessibilityIdentifier: String,
        clearAccessibilityIdentifier: String
    ) -> some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Image(systemName: "magnifyingglass")
                .font(.caption.weight(.semibold))
                .foregroundColor(DesignSystem.Colors.secondaryText)
                .frame(width: 18)

            TextField(titleKey, text: text)
                .textFieldStyle(.plain)
                .accessibilityIdentifier(accessibilityIdentifier)

            if !text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    text.wrappedValue = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundColor(DesignSystem.Colors.secondaryText)
                }
                .buttonStyle(.plain)
                .help(L("actions.clear_search"))
                .accessibilityLabel(L("actions.clear_search"))
                .accessibilityIdentifier(clearAccessibilityIdentifier)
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

    private func advancedControlGroup<Content: View>(
        systemImage: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        tone: DesignSystem.StatusTone,
        identifier: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        RowSurface(tone: tone) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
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

                Divider()

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    content()
                }
            }
        }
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
        RowSurface(tone: isOn.wrappedValue ? onTone : .neutral) {
            LazyVGrid(
                columns: adaptiveColumns(minimum: 240, spacing: DesignSystem.Spacing.md),
                alignment: .leading,
                spacing: DesignSystem.Spacing.sm
            ) {
                advancedToggleLead(
                    systemImage: systemImage,
                    title: title,
                    detail: detail,
                    tone: isOn.wrappedValue ? onTone : .neutral
                )
                advancedToggleControl(title: title, isOn: isOn, onTone: onTone)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .accessibilityIdentifier(identifier)
    }

    private func advancedToggleLead(
        systemImage: String,
        title: LocalizedStringKey,
        detail: LocalizedStringKey,
        tone: DesignSystem.StatusTone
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

    private func advancedToggleControl(
        title: LocalizedStringKey,
        isOn: Binding<Bool>,
        onTone: DesignSystem.StatusTone
    ) -> some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            StatusPill(
                isOn.wrappedValue ? L("privacy.status.enabled") : L("privacy.status.off"),
                systemImage: isOn.wrappedValue ? "checkmark" : "circle",
                tone: isOn.wrappedValue ? onTone : .neutral
            )

            Toggle(title, isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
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
        LazyVGrid(
            columns: adaptiveColumns(minimum: 240, spacing: DesignSystem.Spacing.md),
            alignment: .leading,
            spacing: DesignSystem.Spacing.sm
        ) {
            advancedControlCopy(title: title, detail: detail)
            advancedStepperControl(
                valueText: valueText,
                valueWidth: valueWidth,
                binding: binding,
                range: range,
                step: step
            )
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.vertical, 2)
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

    private func advancedStepperControl(
        valueText: String,
        valueWidth: CGFloat,
        binding: Binding<Int>,
        range: ClosedRange<Int>,
        step: Int
    ) -> some View {
        Stepper(value: binding, in: range, step: step) {
            Text(valueText)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .frame(width: valueWidth, alignment: .trailing)
        }
        .frame(minWidth: valueWidth + 54, alignment: .trailing)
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

    private func formatDuration(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let minutes = clamped / 60
        let remaining = clamped % 60
        if minutes > 0 {
            return String(format: L("preferences.duration.minutes_seconds"), minutes, remaining)
        }
        return formatSeconds(remaining)
    }

    private func formatSeconds(_ seconds: Int) -> String {
        String(format: L("preferences.duration.seconds"), seconds)
    }

    private func formatDays(_ days: Int) -> String {
        String(format: L("preferences.duration.days"), days)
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

    private func adaptiveColumns(minimum: CGFloat, spacing: CGFloat) -> [GridItem] {
        [GridItem(.adaptive(minimum: minimum), spacing: spacing, alignment: .top)]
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

private struct IdleDecisionCard: View {
    @ObservedObject private var runtime = AppState.shared.idleRuntime
    @ObservedObject private var samples = AppState.shared.idleRuntime.samples

    let detectionEnabled: Bool
    let thresholdSeconds: Int
    let frontmostAppName: String

    var body: some View {
        RowSurface(tone: tone) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                    lead

                    Spacer(minLength: DesignSystem.Spacing.md)

                    StatusPill(statusText, systemImage: iconName, tone: tone)
                }

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    lead
                    StatusPill(statusText, systemImage: iconName, tone: tone)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("preferences.advancedTracking.idleLiveStatus")
    }

    private var lead: some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(
                systemImage: iconName,
                tone: tone,
                accessibilityLabel: L("preferences.advanced_tracking.live_status.title")
            )

            VStack(alignment: .leading, spacing: 3) {
                Text("preferences.advanced_tracking.live_status.title")
                    .font(.subheadline.weight(.semibold))
                    .foregroundColor(DesignSystem.Colors.primaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(detailText)
                    .font(DesignSystem.Typography.caption)
                    .foregroundColor(DesignSystem.Colors.secondaryText)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
                formatDuration(seconds: samples.idleSeconds)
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
        return String(
            format: L("preferences.advanced_tracking.live_status.detail.active"),
            formatDuration(seconds: remainingSeconds)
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

    private func formatDuration(seconds: Int) -> String {
        let clamped = max(0, seconds)
        let minutes = clamped / 60
        let remaining = clamped % 60
        if minutes > 0 {
            return String(format: L("preferences.duration.minutes_seconds"), minutes, remaining)
        }
        return String(format: L("preferences.duration.seconds"), remaining)
    }
}

private struct AllowlistItem: Identifiable {
    let id = UUID()
    let bundleId: String
    let name: String
    let icon: NSImage
}
