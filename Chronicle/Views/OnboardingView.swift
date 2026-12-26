//
//  OnboardingView.swift
//  Chronicle
//
//  Created by Chronicle on 2026/02/16.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

enum OnboardingStepProgressState: Equatable {
    case current
    case viewed
    case upcoming

    static func resolve(isCurrent: Bool, hasBeenVisited: Bool) -> Self {
        if isCurrent { return .current }
        return hasBeenVisited ? .viewed : .upcoming
    }

    var accessibilityLocalizationKey: String {
        switch self {
        case .current: "onboarding.v2.accessibility.current"
        case .viewed: "onboarding.v2.accessibility.viewed"
        case .upcoming: "onboarding.v2.accessibility.upcoming"
        }
    }
}

enum OnboardingFirstUseHealthState: Equatable {
    case preparing
    case archiveBlocked
    case notRun
    case running
    case failed
    case blocked
    case attention
    case ready
}

enum OnboardingReadyPrimaryAction: Equatable {
    case waiting
    case openRecovery
    case openHealthReport
    case continueWithoutCheck
    case continueWithWarning
    case openPendingReview
}

struct OnboardingReadinessPresentation: Equatable {
    let titleLocalizationKey: String
    let summaryLocalizationKey: String
    let primaryAction: OnboardingReadyPrimaryAction

    static func resolve(_ state: OnboardingFirstUseHealthState) -> Self {
        switch state {
        case .preparing, .running:
            return Self(
                titleLocalizationKey: "onboarding.v2.ready.state.checking.title",
                summaryLocalizationKey: "onboarding.v2.ready.state.checking.summary",
                primaryAction: .waiting
            )
        case .archiveBlocked:
            return Self(
                titleLocalizationKey: "onboarding.v2.ready.state.recovery.title",
                summaryLocalizationKey: "onboarding.v2.ready.state.recovery.summary",
                primaryAction: .openRecovery
            )
        case .blocked:
            return Self(
                titleLocalizationKey: "onboarding.v2.ready.state.blocked.title",
                summaryLocalizationKey: "onboarding.v2.ready.state.blocked.summary",
                primaryAction: .openHealthReport
            )
        case .failed:
            return Self(
                titleLocalizationKey: "onboarding.v2.ready.state.failed.title",
                summaryLocalizationKey: "onboarding.v2.ready.state.failed.summary",
                primaryAction: .continueWithoutCheck
            )
        case .notRun:
            return Self(
                titleLocalizationKey: "onboarding.v2.ready.state.unverified.title",
                summaryLocalizationKey: "onboarding.v2.ready.state.unverified.summary",
                primaryAction: .continueWithoutCheck
            )
        case .attention:
            return Self(
                titleLocalizationKey: "onboarding.v2.ready.state.warning.title",
                summaryLocalizationKey: "onboarding.v2.ready.state.warning.summary",
                primaryAction: .continueWithWarning
            )
        case .ready:
            return Self(
                titleLocalizationKey: "onboarding.v2.ready.title",
                summaryLocalizationKey: "onboarding.v2.ready.summary",
                primaryAction: .openPendingReview
            )
        }
    }
}

nonisolated struct OnboardingAllowedAppSelectionTicket: Equatable, Sendable {
    let id: UUID
    fileprivate let preferenceRevision: UInt64
}

nonisolated struct OnboardingAllowedAppSelectionState: Equatable, Sendable {
    private(set) var activeTicket: OnboardingAllowedAppSelectionTicket?
    private var preferenceRevision: UInt64 = 0

    var isPresentingPanel: Bool {
        activeTicket != nil
    }

    mutating func begin(
        id: UUID = UUID()
    ) -> OnboardingAllowedAppSelectionTicket? {
        guard activeTicket == nil else { return nil }
        let ticket = OnboardingAllowedAppSelectionTicket(
            id: id,
            preferenceRevision: preferenceRevision
        )
        activeTicket = ticket
        return ticket
    }

    /// Keeps the open panel single-flight while making its eventual result stale.
    mutating func invalidatePendingResult() {
        preferenceRevision &+= 1
    }

    /// Returns nil for a callback that no longer owns the panel, false for a result
    /// superseded by a newer privacy choice, and true when the result may be applied.
    mutating func finish(
        ticket: OnboardingAllowedAppSelectionTicket
    ) -> Bool? {
        guard activeTicket?.id == ticket.id else { return nil }
        activeTicket = nil
        return ticket.preferenceRevision == preferenceRevision
    }
}

struct OnboardingView: View {
    enum Step: String, CaseIterable, Identifiable, Hashable {
        case value
        case privacy
        case ready

        var id: String { rawValue }
    }

    @Environment(\.appearsActive) private var appearsActive
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var healthCheckService = HealthCheckService.shared

    @State private var step: Step = .value
    @State private var visitedSteps: Set<Step> = [.value]
    @State private var hoveredRailStep: Step?
    @State private var launchAtLoginStatus: LaunchAtLoginStatus = .disabled
    @State private var launchAtLoginMessage: String?
    @State private var allowedAppSelectionError: String?
    @State private var allowedAppSelectionState = OnboardingAllowedAppSelectionState()
    @AccessibilityFocusState private var isHeaderAccessibilityFocused: Bool

    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 0) {
            setupRail

            Divider()

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                header

                ScrollView {
                    content
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                .scrollIndicators(.automatic)

                footer
            }
            .padding(DesignSystem.Spacing.xl)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignSystem.Colors.background)
        .onAppear {
            refreshReadinessInputs()
            focusCurrentStepHeader()
        }
        .onChange(of: step) { _, newStep in
            visitedSteps.insert(newStep)
            focusCurrentStepHeader()
            if newStep != .privacy {
                allowedAppSelectionState.invalidatePendingResult()
            }
            if newStep == .ready {
                runFirstUseHealthCheck(force: true)
            }
        }
        .onChange(of: appState.windowTitleCaptureEnabled) { _, _ in
            allowedAppSelectionState.invalidatePendingResult()
        }
        .onChange(of: appState.windowTitleAllowedBundleIDs) { _, _ in
            allowedAppSelectionState.invalidatePendingResult()
        }
        .onChange(of: appState.archiveReady) { _, isReady in
            if isReady, step == .ready {
                runFirstUseHealthCheck(force: true)
            }
        }
        .onChange(of: firstUseHealthState) { oldState, newState in
            announceFirstUseHealthStateChange(from: oldState, to: newState)
        }
        .onChange(of: appearsActive) { _, isActive in
            if isActive {
                refreshReadinessInputs()
            }
        }
        .onDisappear {
            allowedAppSelectionState.invalidatePendingResult()
        }
        .onExitCommand(perform: onClose)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
            IconWell(systemImage: stepIconName, tone: stepTone)

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                Text(LocalizedStringKey(stepTitleKey))
                    .font(DesignSystem.Typography.title)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                Text(LocalizedStringKey(stepSummaryKey))
                    .font(DesignSystem.Typography.body)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(L(stepTitleKey)). \(L(stepSummaryKey))")
        .accessibilityAddTraits(.isHeader)
        .accessibilityFocused($isHeaderAccessibilityFocused)
        .accessibilityIdentifier("onboarding.header")
    }

    private var setupRail: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                Text("app.name")
                    .font(.title3.weight(.semibold))
                Text("onboarding.v2.rail.subtitle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel("\(L("app.name")). \(L("onboarding.v2.rail.subtitle"))")
            .accessibilityIdentifier("onboarding.rail.header")

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                ForEach(Step.allCases) { flowStep in
                    railStep(flowStep)
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("onboarding.rail.steps")

            RowSurface(tone: .info) {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.xs) {
                    Text(LocalizedStringKey(stepFocusTitleKey))
                        .font(.caption.weight(.semibold))
                    Text(LocalizedStringKey(stepFocusDetailKey))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityIdentifier("onboarding.rail.focus")

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                trustRow("onboarding.v2.trust.local", systemImage: "internaldrive")
                trustRow("onboarding.v2.trust.no_account", systemImage: "person.crop.circle.badge.xmark")
                trustRow("onboarding.v2.trust.no_network", systemImage: "network.slash")
            }
            .padding(DesignSystem.Spacing.sm)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .fill(DesignSystem.Colors.background.opacity(0.55))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.md)
                    .stroke(DesignSystem.Colors.separator.opacity(0.30), lineWidth: 1)
            )
            .accessibilityIdentifier("onboarding.rail.trust")
        }
        .padding(DesignSystem.Spacing.lg)
        .frame(width: 220, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(DesignSystem.Colors.cardBackground.opacity(0.55))
    }

    private func railStep(_ flowStep: Step) -> some View {
        let progressState = OnboardingStepProgressState.resolve(
            isCurrent: flowStep == step,
            hasBeenVisited: visitedSteps.contains(flowStep)
        )
        let isCurrent = progressState == .current
        let isViewed = progressState == .viewed
        let isHovering = hoveredRailStep == flowStep

        return Button {
            step = flowStep
        } label: {
            HStack(spacing: DesignSystem.Spacing.sm) {
                Image(systemName: isViewed ? "eye.circle.fill" : railIcon(for: flowStep))
                    .font(.body.weight(.semibold))
                    .foregroundStyle(isCurrent || isViewed ? DesignSystem.Colors.accentSkyBlue : DesignSystem.Colors.secondaryText)
                    .frame(width: 20)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 2) {
                    Text(LocalizedStringKey(railTitleKey(for: flowStep)))
                        .font(.caption.weight(isCurrent ? .semibold : .regular))
                        .foregroundStyle(.primary)
                    Text(String(format: L("onboarding.v2.rail.step"), stepIndex(flowStep) + 1, Step.allCases.count))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                    .fill(isCurrent ? DesignSystem.Colors.accentSkyBlue.opacity(0.10) : (isHovering ? DesignSystem.Colors.separator.opacity(0.12) : .clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: DesignSystem.Radius.sm)
                    .stroke(isCurrent ? DesignSystem.Colors.accentSkyBlue.opacity(0.28) : .clear, lineWidth: 1)
            )
        }
        .buttonStyle(.plain)
        .onHover { hoveredRailStep = $0 ? flowStep : nil }
        .accessibilityValue(L(progressState.accessibilityLocalizationKey))
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
        .accessibilityRemoveTraits(isCurrent ? [] : .isSelected)
        .accessibilityIdentifier("onboarding.step.\(flowStep.rawValue)")
    }

    private func trustRow(_ titleKey: LocalizedStringKey, systemImage: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: systemImage)
                .font(.caption.weight(.semibold))
                .foregroundStyle(DesignSystem.StatusTone.success.color)
                .frame(width: 15)
            Text(titleKey)
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder
    private var content: some View {
        switch step {
        case .value:
            valueContent
        case .privacy:
            privacyContent
        case .ready:
            readyContent
        }
    }

    private var valueContent: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            SectionCard {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                        IconWell(systemImage: "lock.doc", tone: .success)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("onboarding.v2.value.truth.title")
                                .font(.title3.weight(.semibold))
                            Text("onboarding.v2.value.truth.detail")
                                .font(.body)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Divider()

                    valueFlow
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("onboarding.value.truth")

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 190), spacing: DesignSystem.Spacing.md)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.md
            ) {
                valueCard(
                    titleKey: "onboarding.v2.value.local.title",
                    detailKey: "onboarding.v2.value.local.detail",
                    systemImage: "internaldrive",
                    id: "onboarding.value.local"
                )
                valueCard(
                    titleKey: "onboarding.v2.value.blocks.title",
                    detailKey: "onboarding.v2.value.blocks.detail",
                    systemImage: "rectangle.stack.badge.plus",
                    id: "onboarding.value.blocks"
                )
                valueCard(
                    titleKey: "onboarding.v2.value.review.title",
                    detailKey: "onboarding.v2.value.review.detail",
                    systemImage: "checkmark.seal",
                    id: "onboarding.value.review"
                )
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("onboarding.value.cards")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.page.value")
    }

    private var valueFlow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: DesignSystem.Spacing.sm) {
                flowStage("onboarding.v2.flow.capture", systemImage: "record.circle")
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                flowStage("onboarding.v2.flow.blocks", systemImage: "rectangle.stack")
                Image(systemName: "chevron.right")
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
                flowStage("onboarding.v2.flow.review", systemImage: "tray.full")
            }

            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                flowStage("onboarding.v2.flow.capture", systemImage: "record.circle")
                flowStage("onboarding.v2.flow.blocks", systemImage: "rectangle.stack")
                flowStage("onboarding.v2.flow.review", systemImage: "tray.full")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.value.flow")
    }

    private func flowStage(_ titleKey: LocalizedStringKey, systemImage: String) -> some View {
        Label(titleKey, systemImage: systemImage)
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
            .padding(.horizontal, DesignSystem.Spacing.sm)
            .padding(.vertical, 7)
            .background(
                Capsule().fill(DesignSystem.Colors.accentSkyBlue.opacity(0.08))
            )
    }

    private func valueCard(titleKey: String, detailKey: String, systemImage: String, id: String) -> some View {
        RowSurface(tone: .info) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                Image(systemName: systemImage)
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
                Text(LocalizedStringKey(titleKey))
                    .font(.headline)
                Text(LocalizedStringKey(detailKey))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(L(titleKey)). \(L(detailKey))")
        .accessibilityIdentifier(id)
    }

    private var privacyContent: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            SectionCard(title: "onboarding.v2.privacy.default.title") {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                    Button {
                        allowedAppSelectionState.invalidatePendingResult()
                        appState.windowTitleCaptureEnabled = false
                        AccessibilityPermissionManager.shared.syncAppState(appState)
                    } label: {
                        HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                            IconWell(systemImage: "app.badge.checkmark", tone: .success)
                            VStack(alignment: .leading, spacing: 4) {
                                Text("onboarding.v2.privacy.app_only.title")
                                    .font(.headline)
                                Text("onboarding.v2.privacy.app_only.detail")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: DesignSystem.Spacing.sm)
                            StatusPill(
                                L("onboarding.v2.recommended"),
                                systemImage: usesWindowTitles ? nil : "checkmark",
                                tone: usesWindowTitles ? .neutral : .success
                            )
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityValue(
                        L(
                            usesWindowTitles
                                ? "onboarding.v2.accessibility.not_selected"
                                : "onboarding.v2.accessibility.selected"
                        )
                    )
                    .accessibilityAddTraits(usesWindowTitles ? [] : .isSelected)
                    .accessibilityRemoveTraits(usesWindowTitles ? .isSelected : [])
                    .accessibilityIdentifier("onboarding.privacy.appLevel")

                    Divider()

                    windowTitleAllowlist
                }
            }

            privacySafetyGrid

            if appState.windowTitleCaptureRequiresAccessibility {
                permissionRow
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.page.privacy")
    }

    private var windowTitleAllowlist: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(systemImage: "text.viewfinder", tone: .info)
                VStack(alignment: .leading, spacing: 4) {
                    Text("onboarding.v2.privacy.titles.title")
                        .font(.headline)
                    Text("onboarding.v2.privacy.titles.detail")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DesignSystem.Spacing.sm)
                Button {
                    addWindowTitleAllowedApp()
                } label: {
                    Label("onboarding.v2.privacy.titles.add", systemImage: "plus")
                }
                .buttonStyle(.bordered)
                .disabled(allowedAppSelectionState.isPresentingPanel)
                .accessibilityIdentifier("onboarding.addWindowTitleApp")
            }

            if let allowedAppSelectionError {
                Text(allowedAppSelectionError)
                    .font(.caption)
                    .foregroundStyle(DesignSystem.StatusTone.warning.color)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("onboarding.addWindowTitleApp.error")
            }

            windowTitleStorageSummary

            if allowedWindowTitleApps.isEmpty {
                Text("onboarding.v2.privacy.titles.empty")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 50)
            } else {
                Toggle("onboarding.v2.privacy.titles.enable", isOn: windowTitleCaptureBinding)
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("onboarding.windowTitleToggle")

                VStack(spacing: DesignSystem.Spacing.xs) {
                    ForEach(allowedWindowTitleApps) { item in
                        HStack(spacing: DesignSystem.Spacing.sm) {
                            Image(nsImage: item.icon)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 24, height: 24)
                                .cornerRadius(5)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(item.name)
                                    .font(.subheadline.weight(.semibold))
                                Text(item.bundleId)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer(minLength: DesignSystem.Spacing.sm)
                            Button {
                                removeWindowTitleAllowedApp(bundleId: item.bundleId)
                            } label: {
                                Image(systemName: "minus.circle")
                                    .frame(width: 28, height: 28)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(String(format: L("onboarding.v2.privacy.titles.remove"), item.name))
                        }
                        .padding(.vertical, 4)
                    }
                }
                .padding(.leading, 50)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.privacy.allowlist")
    }

    private var windowTitleStorageSummary: some View {
        RowSurface(tone: windowTitleStorageTone) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
                Image(systemName: windowTitleStorageIconName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(windowTitleStorageTone.color)
                    .frame(width: 18, height: 18)

                VStack(alignment: .leading, spacing: 3) {
                    Text("onboarding.v2.privacy.titles.storage.title")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DesignSystem.Colors.primaryText)

                    Text("onboarding.v2.privacy.titles.storage.detail")
                        .font(.caption2)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                Picker("preferences.window_titles.privacy_mode", selection: $appState.windowTitlePrivacyMode) {
                    ForEach(WindowTitlePrivacyMode.allCases) { mode in
                        Text(LocalizedStringKey(mode.titleKey)).tag(mode)
                    }
                }
                .labelsHidden().fixedSize()
                .accessibilityIdentifier("onboarding.windowTitleMode")
            }
        }
        .accessibilityIdentifier("onboarding.privacy.storageMode")
    }

    private var windowTitleStorageTone: DesignSystem.StatusTone {
        switch appState.windowTitlePrivacyMode {
        case .raw:
            return .warning
        case .lengthOnly:
            return .info
        case .hashed:
            return .success
        }
    }

    private var windowTitleStorageIconName: String {
        switch appState.windowTitlePrivacyMode {
        case .raw:
            return "text.viewfinder"
        case .lengthOnly:
            return "ruler"
        case .hashed:
            return "eye.slash"
        }
    }

    private var privacySafetyGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 180), spacing: DesignSystem.Spacing.md)],
            alignment: .leading,
            spacing: DesignSystem.Spacing.md
        ) {
            safetyCard("onboarding.v2.privacy.no_screenshots", systemImage: "camera.badge.ellipsis", id: "onboarding.privacy.noScreenshots")
            safetyCard("onboarding.v2.privacy.no_indexing", systemImage: "doc.text.magnifyingglass", id: "onboarding.privacy.noIndexing")
            safetyCard("onboarding.v2.privacy.no_network", systemImage: "network.slash", id: "onboarding.privacy.noNetwork")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.privacy.safety")
    }

    private func safetyCard(_ titleKey: String, systemImage: String, id: String) -> some View {
        RowSurface(tone: .success) {
            Label(LocalizedStringKey(titleKey), systemImage: systemImage)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(DesignSystem.StatusTone.success.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L(titleKey))
        .accessibilityIdentifier(id)
    }

    private var permissionRow: some View {
        RowSurface(tone: appState.accessibilityAuthorized ? .success : .warning) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(
                    systemImage: appState.accessibilityAuthorized ? "checkmark.shield.fill" : "hand.raised",
                    tone: appState.accessibilityAuthorized ? .success : .warning
                )
                VStack(alignment: .leading, spacing: 4) {
                    Text("onboarding.v2.privacy.permission.title")
                        .font(.headline)
                    Text(appState.accessibilityAuthorized
                         ? LocalizedStringKey("onboarding.v2.privacy.permission.granted")
                         : LocalizedStringKey("onboarding.v2.privacy.permission.detail"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: DesignSystem.Spacing.sm)
                if !appState.accessibilityAuthorized {
                    Button {
                        AccessibilityPermissionManager.shared.requestPermissionAndOpenSystemSettings()
                    } label: {
                        Label("onboarding.v2.privacy.permission.action", systemImage: "gearshape")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("onboarding.openAccessibility")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.permissions.row")
    }

    private var readyContent: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 220), spacing: DesignSystem.Spacing.md)],
                alignment: .leading,
                spacing: DesignSystem.Spacing.md
            ) {
                readyCard(
                    titleKey: "onboarding.v2.ready.menu_bar.title",
                    detailKey: "onboarding.v2.ready.menu_bar.detail",
                    systemImage: "menubar.rectangle",
                    id: "onboarding.ready.menuBar"
                )
                readyCard(
                    titleKey: "onboarding.v2.ready.review.title",
                    detailKey: "onboarding.v2.ready.review.detail",
                    systemImage: "chart.bar",
                    id: "onboarding.ready.time"
                )
                readyCard(
                    titleKey: "onboarding.v2.ready.capture.title",
                    detailKey: "onboarding.v2.ready.capture.detail",
                    systemImage: "square.and.pencil",
                    id: "onboarding.ready.capture"
                )
                readyCard(
                    titleKey: "onboarding.v2.ready.reminders.title",
                    detailKey: "onboarding.v2.ready.reminders.detail",
                    systemImage: "bell.slash",
                    id: "onboarding.ready.reminders"
                )
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("onboarding.ready.capabilities")

            firstUseHealthCard

            SectionCard(title: "onboarding.v2.ready.startup.title") {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    Toggle(isOn: launchAtLoginBinding) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("preferences.setup.launch_at_login")
                                .font(.headline)
                            Text("preferences.setup.launch.detail")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .toggleStyle(.switch)
                    .disabled(launchAtLoginStatus == .requiresApproval)
                    .accessibilityIdentifier("onboarding.launchAtLogin")

                    if let launchAtLoginMessage {
                        Text(launchAtLoginMessage)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }

                    if launchAtLoginStatus == .requiresApproval {
                        HStack(spacing: DesignSystem.Spacing.sm) {
                            Button {
                                LaunchAtLoginManager.shared.openSystemSettings()
                            } label: {
                                Label("login_items.open_settings", systemImage: "gearshape")
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("onboarding.launchAtLogin.openSettings")

                            Button {
                                updateLaunchAtLogin(false)
                            } label: {
                                Label("login_items.cancel_pending", systemImage: "xmark.circle")
                            }
                            .buttonStyle(.bordered)
                            .accessibilityIdentifier("onboarding.launchAtLogin.cancelPending")
                        }
                    }
                }
            }

            RowSurface(tone: .neutral) {
                Label("onboarding.v2.ready.exports_later", systemImage: "square.and.arrow.up")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .accessibilityIdentifier("onboarding.ready.exportsLater")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.page.ready")
    }

    private func readyCard(
        titleKey: String,
        detailKey: String,
        systemImage: String,
        id: String
    ) -> some View {
        RowSurface(tone: firstUseHealthTone) {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(systemImage: systemImage, tone: firstUseHealthTone)
                VStack(alignment: .leading, spacing: 4) {
                    Text(LocalizedStringKey(titleKey))
                        .font(.headline)
                    Text(LocalizedStringKey(detailKey))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(L(titleKey)). \(L(detailKey))")
        .accessibilityIdentifier(id)
    }

    private var footer: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            if step == .value {
                // An unfocused Welcome window has no responder for onExitCommand.
                // A real cancel action closes it without completing first-run setup.
                Button("actions.close", role: .cancel, action: onClose)
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("onboarding.close")
            } else {
                Button {
                    goBack()
                } label: {
                    ActionButtonLabel(L("actions.back"), systemImage: "chevron.left", fillsWidth: false)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("onboarding.back")
            }

            Spacer(minLength: DesignSystem.Spacing.md)

            if step == .value, !appState.onboardingCompleted {
                Button {
                    useRecommendedDefaultsAndReviewReadiness()
                } label: {
                    ActionButtonLabel(L("onboarding.v2.skip"), systemImage: "forward.end", fillsWidth: false)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("onboarding.skipSetup")
            }

            switch step {
            case .value:
                nextButton(
                    titleKey: "onboarding.v2.next.privacy",
                    systemImage: "hand.raised",
                    id: "onboarding.next.value"
                )
            case .privacy:
                nextButton(
                    titleKey: "onboarding.v2.next.ready",
                    systemImage: "checkmark.seal",
                    id: "onboarding.next.privacy"
                )
            case .ready:
                readyPrimaryAction
            }
        }
        .padding(.top, DesignSystem.Spacing.sm)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.footer")
    }

    private func nextButton(titleKey: String, systemImage: String, id: String) -> some View {
        Button {
            goNext()
        } label: {
            ActionButtonLabel(L(titleKey), systemImage: systemImage, fillsWidth: false)
        }
        .buttonStyle(.borderedProminent)
        .tint(DesignSystem.Colors.accentSkyBlue)
        .keyboardShortcut(.defaultAction)
        .accessibilityIdentifier(id)
    }

    @ViewBuilder
    private var readyPrimaryAction: some View {
        switch readinessPresentation.primaryAction {
        case .waiting:
            Button {} label: {
                ActionButtonLabel(
                    L("onboarding.v2.finish.waiting"),
                    systemImage: "hourglass",
                    fillsWidth: false
                )
            }
            .buttonStyle(.bordered)
            .disabled(true)
            .accessibilityIdentifier("onboarding.ready.waiting")
        case .openRecovery:
            Button {
                AppWindowRouter.shared.open(.settings(.portableArchiveRestore))
            } label: {
                ActionButtonLabel(
                    L("onboarding.v2.finish.open_recovery"),
                    systemImage: "externaldrive.badge.timemachine",
                    fillsWidth: false
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.critical.color)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.ready.openRecovery")
        case .openHealthReport:
            Button {
                AppWindowRouter.shared.open(.settings(.supportHealth))
            } label: {
                ActionButtonLabel(
                    L("onboarding.v2.finish.open_health_report"),
                    systemImage: "stethoscope",
                    fillsWidth: false
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.critical.color)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.ready.openHealthReport")
        case .continueWithoutCheck:
            Button {
                completeOnboarding()
            } label: {
                ActionButtonLabel(
                    L("onboarding.v2.finish.continue_unverified"),
                    systemImage: "arrow.right",
                    fillsWidth: false
                )
            }
            .buttonStyle(.bordered)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.finish")
        case .continueWithWarning:
            Button {
                completeOnboarding()
            } label: {
                ActionButtonLabel(
                    L("onboarding.v2.finish.continue_warning"),
                    systemImage: "exclamationmark.circle",
                    fillsWidth: false
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.warning.color)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.finish")
        case .openPendingReview:
            Button {
                completeOnboarding()
            } label: {
                ActionButtonLabel(
                    L("onboarding.v2.finish"),
                    systemImage: "tray.full",
                    fillsWidth: false
                )
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.Colors.accentSkyBlue)
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.finish")
        }
    }

    private var usesWindowTitles: Bool {
        appState.windowTitleCaptureEnabled && !appState.windowTitleAllowedBundleIDs.isEmpty
    }

    private var windowTitleCaptureBinding: Binding<Bool> {
        Binding(
            get: { appState.windowTitleCaptureEnabled },
            set: { enabled in
                allowedAppSelectionState.invalidatePendingResult()
                appState.windowTitleCaptureEnabled = enabled
                AccessibilityPermissionManager.shared.syncAppState(appState)
            }
        )
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { appState.launchAtLoginEnabled },
            set: updateLaunchAtLogin
        )
    }

    private func updateLaunchAtLogin(_ enabled: Bool) {
        do {
            applyLaunchAtLoginStatus(try LaunchAtLoginManager.shared.setEnabled(enabled))
        } catch {
            let status = LaunchAtLoginManager.shared.syncAppState(appState)
            launchAtLoginStatus = status
            AppLogger.log(
                "Update Launch at Login from onboarding failed: \(UserFacingErrorMessage.technicalDescription(for: error))",
                category: "app"
            )
            launchAtLoginMessage = L("login_items.update_failed")
        }
    }

    private func applyLaunchAtLoginStatus(_ status: LaunchAtLoginStatus) {
        launchAtLoginStatus = status
        appState.launchAtLoginEnabled = status.isEffectivelyEnabled
        launchAtLoginMessage = status == .requiresApproval ? L("login_items.needs_approval") : nil
    }

    private func syncLaunchAtLoginStatus() {
        let status = LaunchAtLoginManager.shared.syncAppState(appState)
        applyLaunchAtLoginStatus(status)
    }

    private func refreshReadinessInputs() {
        AccessibilityPermissionManager.shared.syncAppState(appState)
        syncLaunchAtLoginStatus()
        if step == .ready {
            runFirstUseHealthCheck(force: true)
        }
    }

    private var allowedWindowTitleApps: [OnboardingAllowedApp] {
        appState.windowTitleAllowedBundleIDs.map { bundleId in
            let info = resolveAppInfo(bundleId: bundleId)
            return OnboardingAllowedApp(bundleId: bundleId, name: info.name, icon: info.icon)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func addWindowTitleAllowedApp() {
        guard let ticket = allowedAppSelectionState.begin() else { return }
        allowedAppSelectionError = nil

        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.application]
        panel.begin { response in
            let selectedURL = panel.url
            DispatchQueue.main.async {
                guard allowedAppSelectionState.finish(ticket: ticket) == true else { return }
                guard response == .OK else { return }
                guard let selectedURL,
                      let bundle = Bundle(url: selectedURL),
                      let bundleId = bundle.bundleIdentifier else {
                    allowedAppSelectionError = L("onboarding.v2.privacy.titles.invalid_app")
                    return
                }
                allowedAppSelectionError = nil
                if !appState.windowTitleAllowedBundleIDs.contains(bundleId) {
                    appState.windowTitleAllowedBundleIDs.append(bundleId)
                }
                appState.windowTitleCaptureEnabled = true
                AccessibilityPermissionManager.shared.syncAppState(appState)
            }
        }
    }

    private func removeWindowTitleAllowedApp(bundleId: String) {
        allowedAppSelectionState.invalidatePendingResult()
        appState.windowTitleAllowedBundleIDs.removeAll { $0 == bundleId }
        if appState.windowTitleAllowedBundleIDs.isEmpty {
            appState.windowTitleCaptureEnabled = false
        }
        AccessibilityPermissionManager.shared.syncAppState(appState)
    }

    private func resolveAppInfo(bundleId: String) -> (name: String, icon: NSImage) {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleId),
           let bundle = Bundle(url: url) {
            let name = bundle.object(forInfoDictionaryKey: "CFBundleName") as? String
                ?? bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String
                ?? url.deletingPathExtension().lastPathComponent
            return (name, NSWorkspace.shared.icon(forFile: url.path))
        }
        return (
            bundleId,
            NSImage(systemSymbolName: "app", accessibilityDescription: nil)
                ?? NSImage(size: NSSize(width: 24, height: 24))
        )
    }

    private func goNext() {
        guard let index = Step.allCases.firstIndex(of: step), index + 1 < Step.allCases.count else { return }
        step = Step.allCases[index + 1]
    }

    private func goBack() {
        guard let index = Step.allCases.firstIndex(of: step), index > 0 else { return }
        step = Step.allCases[index - 1]
    }

    private func focusCurrentStepHeader() {
        isHeaderAccessibilityFocused = false
        DispatchQueue.main.async {
            isHeaderAccessibilityFocused = true
        }
    }

    private func completeOnboarding() {
        guard step == .ready else {
            step = .ready
            return
        }
        guard appState.archiveReady else {
            return
        }
        let wasAlreadyCompleted = appState.onboardingCompleted
        appState.onboardingCompleted = true
        step = .value
        visitedSteps = [.value]
        if !wasAlreadyCompleted {
            TelemetryService.shared.increment("onboarding_completed")
        }
        onClose()
        AppWindowRouter.shared.openDashboard(destination: .time)
    }

    private func useRecommendedDefaultsAndReviewReadiness() {
        allowedAppSelectionState.invalidatePendingResult()
        appState.ignoreChronicleSelf = true
        appState.restoreRecommendedTrackingSettings()
        appState.windowTitleCaptureEnabled = false
        step = .ready
    }

    private func announceFirstUseHealthStateChange(
        from oldState: OnboardingFirstUseHealthState,
        to newState: OnboardingFirstUseHealthState
    ) {
        guard step == .ready,
              oldState != newState,
              newState != .preparing,
              newState != .running else { return }
        postAccessibilityAnnouncement(
            "\(L(firstUseHealthStatusKey)). \(L(firstUseHealthDetailKey))",
            priority: newState == .ready ? .low : .high
        )
    }

    private var firstUseHealthCard: some View {
        SectionCard(title: "onboarding.v2.ready.health.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                    IconWell(
                        systemImage: firstUseHealthIconName,
                        tone: firstUseHealthTone,
                        accessibilityLabel: L("onboarding.v2.ready.health.title")
                    )

                    VStack(alignment: .leading, spacing: 4) {
                        Text(LocalizedStringKey(firstUseHealthDetailKey))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)

                        if firstUseHealthState == .archiveBlocked,
                           let message = appState.archiveStartupErrorMessage,
                           !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text(message)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(DesignSystem.StatusTone.critical.color)
                                .fixedSize(horizontal: false, vertical: true)
                                .accessibilityIdentifier("onboarding.ready.health.archiveError")
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    StatusPill(
                        L(firstUseHealthStatusKey),
                        systemImage: firstUseHealthIconName,
                        tone: firstUseHealthTone
                    )
                }

                HStack(spacing: DesignSystem.Spacing.sm) {
                    firstUseHealthPrimaryAction

                    Button {
                        AppWindowRouter.shared.open(.settings(.supportHealth))
                    } label: {
                        Label("onboarding.v2.ready.health.action.details", systemImage: "stethoscope")
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("onboarding.ready.health.details")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("onboarding.ready.health")
    }

    @ViewBuilder
    private var firstUseHealthPrimaryAction: some View {
        switch firstUseHealthState {
        case .preparing:
            HStack(spacing: DesignSystem.Spacing.xs) {
                ProgressView()
                    .controlSize(.small)
                Text("onboarding.v2.ready.health.status.preparing")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("onboarding.ready.health.preparing")
        case .archiveBlocked:
            Button {
                NotificationCenter.default.post(name: .chronicleRetryArchiveStartup, object: nil)
            } label: {
                Label("onboarding.v2.ready.health.action.retry_archive", systemImage: "arrow.clockwise")
            }
            .buttonStyle(.borderedProminent)
            .tint(DesignSystem.StatusTone.critical.color)
            .accessibilityIdentifier("onboarding.ready.health.retryArchive")
        case .running:
            HStack(spacing: DesignSystem.Spacing.xs) {
                ProgressView()
                    .controlSize(.small)
                Text("onboarding.v2.ready.health.status.running")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("onboarding.ready.health.running")
        case .notRun, .failed, .blocked, .attention, .ready:
            Button {
                runFirstUseHealthCheck(force: true)
            } label: {
                Label {
                    Text(
                        LocalizedStringKey(
                            firstUseHealthState == .notRun
                                ? "onboarding.v2.ready.health.action.run"
                                : "onboarding.v2.ready.health.action.run_again"
                        )
                    )
                } icon: {
                    Image(systemName: "waveform.path.ecg")
                }
            }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("onboarding.ready.health.run")
        }
    }

    private var firstUseHealthState: OnboardingFirstUseHealthState {
        if let message = appState.archiveStartupErrorMessage,
           !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .archiveBlocked
        }
        guard appState.archiveReady else {
            return .preparing
        }
        #if DEBUG
        if let fixture = AppRuntime.uiTestOnboardingHealthState {
            switch fixture {
            case .failed: return .failed
            case .attention: return .attention
            case .ready: return .ready
            }
        }
        #endif
        if healthCheckService.isRunning {
            return .running
        }
        if let error = healthCheckService.lastError,
           !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return .failed
        }
        guard let report = healthCheckService.lastReport else {
            return .notRun
        }
        if report.hasErrors {
            return .blocked
        }
        if !report.issues.isEmpty {
            return .attention
        }
        return .ready
    }

    private var firstUseHealthTone: DesignSystem.StatusTone {
        switch firstUseHealthState {
        case .preparing, .notRun, .running:
            return .info
        case .archiveBlocked, .blocked:
            return .critical
        case .failed, .attention:
            return .warning
        case .ready:
            return .success
        }
    }

    private var firstUseHealthIconName: String {
        switch firstUseHealthState {
        case .preparing:
            return "externaldrive.badge.timemachine"
        case .archiveBlocked:
            return "externaldrive.badge.exclamationmark"
        case .notRun:
            return "stethoscope"
        case .running:
            return "waveform.path.ecg"
        case .failed, .blocked:
            return "exclamationmark.triangle.fill"
        case .attention:
            return "exclamationmark.circle.fill"
        case .ready:
            return "checkmark.seal.fill"
        }
    }

    private var firstUseHealthStatusKey: String {
        switch firstUseHealthState {
        case .preparing: return "onboarding.v2.ready.health.status.preparing"
        case .archiveBlocked: return "onboarding.v2.ready.health.status.archive_blocked"
        case .notRun: return "onboarding.v2.ready.health.status.not_run"
        case .running: return "onboarding.v2.ready.health.status.running"
        case .failed: return "onboarding.v2.ready.health.status.failed"
        case .blocked: return "onboarding.v2.ready.health.status.blocked"
        case .attention: return "onboarding.v2.ready.health.status.attention"
        case .ready: return "onboarding.v2.ready.health.status.ready"
        }
    }

    private var firstUseHealthDetailKey: String {
        switch firstUseHealthState {
        case .preparing: return "onboarding.v2.ready.health.detail.preparing"
        case .archiveBlocked: return "onboarding.v2.ready.health.detail.archive_blocked"
        case .notRun: return "onboarding.v2.ready.health.detail.not_run"
        case .running: return "onboarding.v2.ready.health.detail.running"
        case .failed: return "onboarding.v2.ready.health.detail.failed"
        case .blocked: return "onboarding.v2.ready.health.detail.blocked"
        case .attention: return "onboarding.v2.ready.health.detail.attention"
        case .ready: return "onboarding.v2.ready.health.detail.ready"
        }
    }

    private var readinessPresentation: OnboardingReadinessPresentation {
        OnboardingReadinessPresentation.resolve(firstUseHealthState)
    }

    private func runFirstUseHealthCheck(force: Bool = false) {
        guard appState.archiveReady, !AppRuntime.disablesRuntimeServices else { return }
        if force {
            healthCheckService.runQuickChecks()
        } else {
            healthCheckService.runQuickChecksIfNeeded()
        }
    }

    private func stepIndex(_ flowStep: Step) -> Int {
        Step.allCases.firstIndex(of: flowStep) ?? 0
    }

    private func railTitleKey(for flowStep: Step) -> String {
        switch flowStep {
        case .value: return "onboarding.v2.rail.value"
        case .privacy: return "onboarding.v2.rail.privacy"
        case .ready: return "onboarding.v2.rail.ready"
        }
    }

    private func railIcon(for flowStep: Step) -> String {
        switch flowStep {
        case .value: return "lock.doc"
        case .privacy: return "hand.raised"
        case .ready: return "checkmark.seal"
        }
    }

    private var stepIconName: String {
        guard step == .ready else { return railIcon(for: step) }
        switch firstUseHealthState {
        case .preparing, .running: return "waveform.path.ecg"
        case .archiveBlocked, .failed, .blocked: return "exclamationmark.triangle.fill"
        case .notRun: return "stethoscope"
        case .attention: return "exclamationmark.circle.fill"
        case .ready: return "checkmark.seal"
        }
    }

    private var stepTone: DesignSystem.StatusTone {
        step == .ready ? firstUseHealthTone : .info
    }

    private var stepTitleKey: String {
        switch step {
        case .value: return "onboarding.v2.value.title"
        case .privacy: return "onboarding.v2.privacy.title"
        case .ready: return readinessPresentation.titleLocalizationKey
        }
    }

    private var stepSummaryKey: String {
        switch step {
        case .value: return "onboarding.v2.value.summary"
        case .privacy: return "onboarding.v2.privacy.summary"
        case .ready: return readinessPresentation.summaryLocalizationKey
        }
    }

    private var stepFocusTitleKey: String {
        switch step {
        case .value: return "onboarding.v2.focus.value.title"
        case .privacy: return "onboarding.v2.focus.privacy.title"
        case .ready:
            switch firstUseHealthState {
            case .ready: return "onboarding.v2.focus.ready.title"
            case .archiveBlocked, .blocked: return "onboarding.v2.focus.ready.recovery.title"
            case .attention: return "onboarding.v2.focus.ready.warning.title"
            case .preparing, .notRun, .running, .failed: return "onboarding.v2.focus.ready.check.title"
            }
        }
    }

    private var stepFocusDetailKey: String {
        switch step {
        case .value: return "onboarding.v2.focus.value.detail"
        case .privacy: return "onboarding.v2.focus.privacy.detail"
        case .ready:
            switch firstUseHealthState {
            case .ready: return "onboarding.v2.focus.ready.detail"
            case .archiveBlocked, .blocked: return "onboarding.v2.focus.ready.recovery.detail"
            case .attention: return "onboarding.v2.focus.ready.warning.detail"
            case .preparing, .notRun, .running, .failed: return "onboarding.v2.focus.ready.check.detail"
            }
        }
    }
}

private struct OnboardingAllowedApp: Identifiable {
    let bundleId: String
    let name: String
    let icon: NSImage

    var id: String { bundleId }
}

#Preview {
    OnboardingView(onClose: {})
        .environmentObject(AppState.shared)
        .environmentObject(AppLanguageManager.shared)
}
