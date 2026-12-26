//
//  ContentView.swift
//  Chronicle
//
//  Created by 冯一航 on 2026/1/13.
//

import SwiftUI

nonisolated enum PopoverTodayComparison: Equatable {
    case unavailable
    case firstBaseline
    case steady
    case up(Int64)
    case down(Int64)

    static func resolve(
        activeSeconds: Int64,
        previousActiveSeconds: Int64?,
        steadyThresholdSeconds: Int64 = 300
    ) -> PopoverTodayComparison {
        guard let previousActiveSeconds else { return .unavailable }
        guard previousActiveSeconds > 0 else { return .firstBaseline }

        let delta = activeSeconds - previousActiveSeconds
        if abs(delta) < max(0, steadyThresholdSeconds) {
            return .steady
        }
        return delta > 0 ? .up(delta) : .down(abs(delta))
    }
}

nonisolated enum PopoverDurationPresentation: Equatable {
    case zero
    case lessThanMinute
    case minutes(Int64)
    case hoursMinutes(hours: Int64, minutes: Int64)

    static func resolve(_ rawSeconds: Int64) -> Self {
        let seconds = max(0, rawSeconds)
        guard seconds > 0 else { return .zero }
        guard seconds >= 60 else { return .lessThanMinute }

        let hours = seconds / 3_600
        let minutes = (seconds % 3_600) / 60
        if hours > 0 {
            return .hoursMinutes(hours: hours, minutes: minutes)
        }
        return .minutes(minutes)
    }
}

nonisolated enum PopoverPendingReviewPresentation {
    static func showsOpenAction(pendingCount: Int) -> Bool {
        pendingCount > 0
    }
}

nonisolated enum PopoverDailyLogReceiptPresentation: Equatable {
    case error
    case success
    case base

    static func resolve(
        hasFolderActionStatus: Bool,
        folderActionStatusIsError: Bool,
        fallbackStatusIsError: Bool
    ) -> Self {
        if folderActionStatusIsError || (!hasFolderActionStatus && fallbackStatusIsError) {
            return .error
        }
        return hasFolderActionStatus ? .success : .base
    }
}

nonisolated struct PopoverTodaySnapshot: Equatable {
    nonisolated enum ContextKind: Equatable {
        case tag
        case app
    }

    nonisolated struct TopContext: Equatable {
        let kind: ContextKind
        let name: String
    }

    let summary: AggregationSummary
    let previousActiveSeconds: Int64?
    let topContext: TopContext?

    var comparison: PopoverTodayComparison {
        PopoverTodayComparison.resolve(
            activeSeconds: summary.activeSeconds,
            previousActiveSeconds: previousActiveSeconds
        )
    }
}

struct ContentView: View {
    @EnvironmentObject private var appState: AppState
    @ObservedObject private var idleRuntime = AppState.shared.idleRuntime
    @ObservedObject private var reportSettings = ReportSettings.shared
    @ObservedObject private var dailyExportState = DailyLogExportAction.state

    @StateObject private var timeLoader = TimeOverviewLoader()
    @AppStorage("time.includeLikelyReading") private var includeReading = true
    @State private var reviewInbox: ReviewInbox?
    @State private var isLoadingReviewInbox = false
    @State private var reviewInboxError: String?
    @State private var reviewRefreshSequence = 0
    @State private var isPreparingReviewInbox = false
    @State private var todaySnapshot: PopoverTodaySnapshot?
    @State private var isLoadingTodaySnapshot = false
    @State private var todaySnapshotError: String?
    @State private var todayRefreshSequence = 0
    @State private var folderActionStatus: StatusMessage?
    @State private var folderFeedbackSequence = 0
    @State private var showPauseTrackingConfirmation = false
    @State private var hasLoadedCurrentPopoverPresentation = false

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                header
                if let archiveUnavailableMessage {
                    archiveUnavailableCard(message: archiveUnavailableMessage)
                }
                if appState.archiveReady,
                   let notice = appState.archiveRecoveryNotice {
                    ArchiveRecoveryNoticeView(
                        notice: notice,
                        isPresentationVisible: appState.isPopoverShown,
                        onReviewHistory: {
                            AppWindowRouter.shared.openDashboard(destination: .timeline)
                        },
                        onOpenHealth: {
                            AppWindowRouter.shared.open(.settings(.supportHealth))
                        }
                    )
                }
                timeOverviewButton
                trackingCard
                // Keep capture and review reachable even when media or a
                // keep-active rule adds an explanation to the popover.
                quickActions
                pendingReviewCard
                idleSuppressionCard
                todaySummaryCard
            }
            .padding(DesignSystem.Spacing.lg)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .frame(
            minWidth: AppWindowMetrics.popoverMinimum.width,
            idealWidth: AppWindowMetrics.popoverDefault.width,
            maxWidth: .infinity,
            minHeight: AppWindowMetrics.popoverMinimum.height,
            idealHeight: AppWindowMetrics.popoverDefault.height,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .background(DesignSystem.Colors.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("popover.controller")
        .confirmationDialog(
            L("popover.tracking.pause_confirm.title"),
            isPresented: $showPauseTrackingConfirmation,
            titleVisibility: .visible
        ) {
            Button(L("popover.tracking.pause_confirm.action"), role: .destructive) {
                ActivityTracker.shared.requestTrackingPausedState(true)
            }
            Button(L("actions.cancel"), role: .cancel) {}
        } message: {
            Text("popover.tracking.pause_confirm.message")
        }
        .onAppear {
            refreshForPresentationIfNeeded()
        }
        .onChange(of: appState.isPopoverShown) { _, isShown in
            if isShown {
                refreshForPresentationIfNeeded()
            } else {
                hasLoadedCurrentPopoverPresentation = false
                timeLoader.clear()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: ActivityTracker.didRecordSessionNotification)) { _ in
            guard hasLoadedCurrentPopoverPresentation else { return }
            refreshTodaySnapshot()
            refreshTime()
        }
        .onReceive(NotificationCenter.default.publisher(for: WorkBlockProjectionService.didRefreshNotification)) { notification in
            guard hasLoadedCurrentPopoverPresentation, !isPreparingReviewInbox else { return }
            loadPersistedReviewInbox(
                through: WorkBlockProjectionService.completedCutoff(from: notification)
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: .chronicleTaggingSetupDidChange)) { _ in
            guard hasLoadedCurrentPopoverPresentation else { return }
            refreshTodaySnapshot()
            refreshTime()
        }
        .onChange(of: includeReading) { _, _ in refreshTime() }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            guard hasLoadedCurrentPopoverPresentation else { return }
            refreshPopoverData()
        }
        .onChange(of: appState.archiveReady) { _, _ in
            refreshPopoverData()
        }
        .onChange(of: appState.archiveStartupErrorMessage) { _, _ in
            refreshPopoverData()
        }
    }

    private var header: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Image(systemName: "clock.badge.checkmark")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(DesignSystem.Colors.accentSkyBlue)

            Text("app.name")
                .font(.headline.weight(.semibold))

            Spacer(minLength: DesignSystem.Spacing.sm)

            if captureRuntimeState == .captureSaveFailed {
                Button(action: openCaptureHealth) {
                    StatusPill(
                        trackingStatusText,
                        systemImage: trackingStatusIconName,
                        tone: trackingStatusTone
                    )
                }
                .buttonStyle(.plain)
                .help(L("popover.tracking.open_health"))
                .accessibilityLabel(
                    "\(trackingStatusText). \(L("popover.tracking.open_health"))"
                )
                .accessibilityIdentifier("popover.captureSaveFailure")
            } else {
                StatusPill(
                    trackingStatusText,
                    systemImage: trackingStatusIconName,
                    tone: trackingStatusTone
                )
            }

            Button {
                AppWindowRouter.shared.open(.settings())
            } label: {
                Image(systemName: "gearshape")
                    .frame(width: 18, height: 18)
            }
            .buttonStyle(.plain)
            .help(L("menu.preferences"))
            .accessibilityLabel(L("menu.preferences"))
            .accessibilityIdentifier("popover.openSettings")
        }
    }

    private func archiveUnavailableCard(message: String) -> some View {
        RowSurface(tone: .critical, isSelected: true) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                    IconWell(
                        systemImage: "exclamationmark.triangle.fill",
                        tone: .critical,
                        accessibilityLabel: L("archive.unavailable.title")
                    )
                    VStack(alignment: .leading, spacing: 3) {
                        Text("archive.unavailable.title")
                            .font(.body.weight(.semibold))
                        Text("archive.unavailable.detail")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(message)
                            .font(.caption.monospaced())
                            .foregroundStyle(DesignSystem.StatusTone.critical.color)
                            .lineLimit(3)
                            .textSelection(.enabled)
                    }
                }
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    Button {
                        NotificationCenter.default.post(name: .chronicleRetryArchiveStartup, object: nil)
                    } label: {
                        Label("archive.unavailable.retry", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .accessibilityIdentifier("popover.retryArchive")

                    Button {
                        AppWindowRouter.shared.open(.settings(.portableArchiveRestore))
                    } label: {
                        Label(
                            "archive.unavailable.restore_portable_archive",
                            systemImage: "externaldrive.badge.timemachine"
                        )
                    }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("popover.restorePortableArchive")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("popover.archiveUnavailable")
    }

    private var timeOverviewButton: some View {
        Button {
            AppWindowRouter.shared.openDashboard(destination: .time)
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "chart.bar.fill").font(.title3).foregroundStyle(.indigo)
                VStack(alignment: .leading, spacing: 3) {
                    Text("time.popover").font(.callout).foregroundStyle(.secondary)
                    if let value = timeLoader.value {
                        Text(TimeText.duration(value.learning)).font(.title3.bold()).monospacedDigit()
                    } else {
                        Text("time.open").fontWeight(.medium)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
            .padding(12)
            .background(Color.indigo.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("time.open")
        .accessibilityLabel(Text(verbatim: timeLoader.value.map {
            "\(L("time.popover")), \(TimeText.duration($0.learning))"
        } ?? L("time.open")))
        .accessibilityIdentifier("popover.time")
    }

    private var trackingCard: some View {
        RowSurface(tone: trackingStatusTone) {
            HStack(spacing: DesignSystem.Spacing.md) {
                IconWell(
                    systemImage: trackingStatusIconName,
                    tone: trackingStatusTone,
                    accessibilityLabel: trackingStatusText
                )

                VStack(alignment: .leading, spacing: 3) {
                    Text("popover.controller.current_app")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Text(currentAppName)
                        .font(.body.weight(.semibold))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .accessibilityIdentifier("popover.currentApp")

                    if captureRuntimeState == .captureSaveFailed {
                        Text("popover.tracking.capture_failed_detail")
                            .font(.caption)
                            .foregroundStyle(DesignSystem.StatusTone.critical.color)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("popover.captureSaveFailure.detail")
                    }
                }
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                if captureRuntimeState == .captureSaveFailed {
                    Button(action: openCaptureHealth) {
                        Label("popover.tracking.open_health", systemImage: "stethoscope")
                            .labelStyle(.iconOnly)
                            .frame(width: 18, height: 18)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(DesignSystem.StatusTone.critical.color)
                    .help(L("popover.tracking.open_health"))
                    .accessibilityLabel(L("popover.tracking.open_health"))
                    .accessibilityIdentifier("popover.captureHealth")
                }

                Button {
                    toggleTracking()
                } label: {
                    Label(
                        appState.trackingPaused ? L("menu.resume_tracking") : L("menu.pause_tracking"),
                        systemImage: appState.trackingPaused ? "play.fill" : "pause.fill"
                    )
                    .labelStyle(.iconOnly)
                    .frame(width: 18, height: 18)
                }
                .buttonStyle(.bordered)
                .help(appState.trackingPaused ? L("menu.resume_tracking") : L("menu.pause_tracking"))
                .accessibilityLabel(appState.trackingPaused ? L("menu.resume_tracking") : L("menu.pause_tracking"))
                .accessibilityIdentifier("popover.toggleTracking")
                .disabled(!runtimeCaptureAvailable)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("popover.tracking")
    }

    private var todaySummaryCard: some View {
        RowSurface(tone: todaySnapshotError == nil ? .neutral : .warning) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                HStack(spacing: DesignSystem.Spacing.sm) {
                    Label("popover.daily_snapshot.title", systemImage: "chart.bar.xaxis")
                        .font(.body.weight(.semibold))

                    Spacer(minLength: DesignSystem.Spacing.sm)

                    if isLoadingTodaySnapshot {
                        ProgressView()
                            .controlSize(.mini)
                            .accessibilityLabel(L("popover.daily_snapshot.refreshing.title"))
                    } else if todaySnapshotError != nil {
                        Button {
                            refreshTodaySnapshot()
                        } label: {
                            Image(systemName: "arrow.clockwise")
                        }
                        .buttonStyle(.plain)
                        .help(L("actions.retry"))
                        .accessibilityLabel(L("actions.retry"))
                        .accessibilityIdentifier("popover.todaySummary.retry")
                        .disabled(!appState.archiveReady)
                    }

                    Button {
                        AppWindowRouter.shared.openDashboard(destination: .timeline)
                    } label: {
                        Image(systemName: "arrow.right.circle")
                    }
                    .buttonStyle(.plain)
                    .help(L("popover.action.review_timeline"))
                    .accessibilityLabel(L("popover.action.review_timeline"))
                    .accessibilityIdentifier("popover.todaySummary.openTimeline")
                }

                if let snapshot = todaySnapshot {
                    snapshotMetrics(snapshot)
                    snapshotComparison(snapshot.comparison)

                    if let todaySnapshotError {
                        Label(todaySnapshotError, systemImage: "exclamationmark.triangle")
                            .font(.caption)
                            .foregroundStyle(DesignSystem.StatusTone.warning.color)
                            .lineLimit(2)
                    }
                } else if isLoadingTodaySnapshot {
                    Text("popover.daily_snapshot.refreshing.detail")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if let todaySnapshotError {
                    Text(todaySnapshotError)
                        .font(.caption)
                        .foregroundStyle(DesignSystem.StatusTone.warning.color)
                        .lineLimit(2)
                }

                Divider()

                dailyLogStatusRow
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("popover.todaySummary")
    }

    @ViewBuilder
    private var idleSuppressionCard: some View {
        if shouldShowIdleSuppressionCard {
            RowSurface(tone: .info, isSelected: true) {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                        IconWell(
                            systemImage: "moon.stars",
                            tone: .info,
                            accessibilityLabel: idleSuppressionTitle
                        )
                        VStack(alignment: .leading, spacing: 5) {
                            Text(idleSuppressionTitle)
                                .font(.body.weight(.semibold))
                            ForEach(todayIdleSuppressionReasons, id: \.self) { reason in
                                HStack(alignment: .firstTextBaseline, spacing: DesignSystem.Spacing.sm) {
                                    Label(
                                        idleSuppressionReasonText(reason),
                                        systemImage: idleSuppressionReasonIcon(reason)
                                    )
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(
                                        activeIdleSuppressionReasons.contains(reason)
                                            ? DesignSystem.StatusTone.info.color
                                            : Color.secondary
                                    )
                                    .fixedSize(horizontal: false, vertical: true)
                                    Spacer(minLength: DesignSystem.Spacing.sm)
                                    StatusPill(
                                        activeIdleSuppressionReasons.contains(reason)
                                            ? L("popover.idle_suppression.status.now")
                                            : L("popover.idle_suppression.status.today"),
                                        systemImage: activeIdleSuppressionReasons.contains(reason)
                                            ? "waveform.path.ecg"
                                            : "clock",
                                        tone: activeIdleSuppressionReasons.contains(reason)
                                            ? .info
                                            : .neutral
                                    )
                                    .fixedSize()
                                }
                                .accessibilityElement(children: .combine)
                                .accessibilityIdentifier(
                                    "popover.idleSuppression.reason.\(reason.rawValue)"
                                )
                            }
                        }
                    }

                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            AppWindowRouter.shared.open(.settings(.idleDetection))
                        } label: {
                            ActionButtonLabel(
                                LocalizedStringKey("popover.idle_suppression.review"),
                                systemImage: "slider.horizontal.3",
                                fillsWidth: false
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .help(idleSuppressionCaveat)
                        .accessibilityHint(idleSuppressionDetail)
                        .accessibilityIdentifier("popover.idleSuppression.review")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("popover.idleSuppression")
        }
    }

    private var activeIdleSuppressionReasons: [IdleSuppressionReason] {
        idleRuntime.status.activeSuppressionReasons
    }

    private var todayIdleSuppressionReasons: [IdleSuppressionReason] {
        let seen = appState.idleSuppressionReasonsSeenToday
            .union(activeIdleSuppressionReasons)
        return IdleSuppressionReason.allCases.filter { seen.contains($0) }
    }

    private var idleSuppressionTitle: String {
        activeIdleSuppressionReasons.isEmpty
            ? L("popover.idle_suppression.title.today")
            : L("popover.idle_suppression.title")
    }

    private var idleSuppressionDetail: String {
        activeIdleSuppressionReasons.isEmpty
            ? L("popover.idle_suppression.detail.today")
            : L("popover.idle_suppression.detail")
    }

    private var idleSuppressionCaveat: String {
        activeIdleSuppressionReasons.isEmpty
            ? L("popover.idle_suppression.caveat.today")
            : L("popover.idle_suppression.caveat")
    }

    private var shouldShowIdleSuppressionCard: Bool {
        appState.archiveReady
            && appState.idleDetectionEnabled
            && !todayIdleSuppressionReasons.isEmpty
    }

    private func idleSuppressionReasonText(_ reason: IdleSuppressionReason) -> String {
        let isActive = activeIdleSuppressionReasons.contains(reason)
        switch reason {
        case .mediaPlaying:
            return L(
                isActive
                    ? "popover.idle_suppression.reason.media"
                    : "popover.idle_suppression.reason.media_today"
            )
        case .frontmostAllowed:
            guard isActive else {
                return L("popover.idle_suppression.reason.allowed_app_today")
            }
            return String(
                format: L("popover.idle_suppression.reason.allowed_app"),
                currentAppName
            )
        case .resumeGrace:
            return L(
                isActive
                    ? "popover.idle_suppression.reason.resume_grace"
                    : "popover.idle_suppression.reason.resume_grace_today"
            )
        }
    }

    private func idleSuppressionReasonIcon(_ reason: IdleSuppressionReason) -> String {
        switch reason {
        case .mediaPlaying: return "play.rectangle"
        case .frontmostAllowed: return "app.badge"
        case .resumeGrace: return "arrow.uturn.backward.circle"
        }
    }

    private func snapshotMetrics(_ snapshot: PopoverTodaySnapshot) -> some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
            snapshotMetric(
                title: "popover.daily_snapshot.active",
                value: formattedDuration(snapshot.summary.activeSeconds),
                identifier: "popover.todaySummary.active"
            )

            Divider()
                .frame(height: 34)

            snapshotMetric(
                title: "popover.daily_snapshot.idle",
                value: formattedDuration(snapshot.summary.idleSeconds),
                identifier: "popover.todaySummary.idle"
            )

            Divider()
                .frame(height: 34)

            snapshotMetric(
                title: snapshot.topContext?.kind == .tag
                    ? "popover.daily_snapshot.top_tag"
                    : "popover.daily_snapshot.top_app",
                value: snapshot.topContext?.name ?? L("popover.daily_snapshot.no_data"),
                identifier: "popover.todaySummary.topContext"
            )
        }
        .accessibilityElement(children: .contain)
    }

    private func snapshotMetric(
        title: String,
        value: String,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(LocalizedStringKey(title))
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(value)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        // VoiceOver can drop AXValue on a group of static text. Keep the
        // duration and its metric together in a single announcement.
        .accessibilityLabel(Text(verbatim: "\(L(title)), \(value)"))
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder
    private func snapshotComparison(_ comparison: PopoverTodayComparison) -> some View {
        switch comparison {
        case .unavailable:
            EmptyView()
        case .firstBaseline:
            Label("popover.daily_snapshot.comparison.first_day_detail", systemImage: "flag.checkered")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        case .steady:
            Label("popover.daily_snapshot.comparison.steady_detail", systemImage: "equal.circle")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        case .up(let seconds):
            Label(
                String(format: L("popover.daily_snapshot.comparison.up_detail"), formattedDuration(seconds)),
                systemImage: "arrow.up.right.circle"
            )
            .font(.caption)
            .foregroundStyle(DesignSystem.StatusTone.info.color)
            .lineLimit(2)
        case .down(let seconds):
            Label(
                String(format: L("popover.daily_snapshot.comparison.down_detail"), formattedDuration(seconds)),
                systemImage: "arrow.down.right.circle"
            )
            .font(.caption)
            .foregroundStyle(.secondary)
            .lineLimit(2)
        }
    }

    private var dailyLogStatusRow: some View {
        HStack(alignment: .top, spacing: DesignSystem.Spacing.sm) {
            Image(systemName: dailyLogDisplayedStatusIconName)
                .frame(width: 16, height: 16)
                .foregroundStyle(dailyLogDisplayedStatusTone.color)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text("popover.daily_log.title")
                    .font(.caption.weight(.semibold))

                Text(dailyLogDisplayedStatusText)
                    .font(.caption2)
                    .foregroundStyle(dailyLogDisplayedStatusIsError ? DesignSystem.StatusTone.critical.color : .secondary)
                    .lineLimit(2)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

            Button {
                performDailyLogAction()
            } label: {
                if dailyExportState.isRunning {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Label(dailyLogActionTitle, systemImage: dailyLogActionIconName)
                        .labelStyle(.titleAndIcon)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(dailyLogActionDisabled)
            .accessibilityLabel(dailyLogActionTitle)
            .accessibilityIdentifier("popover.dailyLog.action")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("popover.dailyLog")
    }

    private var pendingReviewCard: some View {
        RowSurface(tone: pendingReviewTone, isSelected: pendingReviewCount > 0) {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
                    IconWell(
                        systemImage: pendingReviewCount > 0 ? "tray.full.fill" : "checkmark.circle",
                        tone: pendingReviewTone
                    )

                    VStack(alignment: .leading, spacing: 2) {
                        Text("pending_review.title")
                            .font(.body.weight(.semibold))

                        pendingReviewSummary
                    }
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: DesignSystem.Spacing.xs) {
                        Text("\(pendingReviewCount)")
                            .font(.system(size: 28, weight: .bold, design: .rounded))
                            .foregroundStyle(pendingReviewTone.color)
                            .monospacedDigit()
                            .accessibilityLabel(String(format: L("popover.controller.pending_count"), pendingReviewCount))
                            .accessibilityIdentifier("popover.pendingReview.count")

                        if isLoadingReviewInbox {
                            ProgressView()
                                .controlSize(.mini)
                        }
                    }
                }

                if appState.dailyReviewReminderDue && pendingReviewCount > 0 {
                    Label("popover.review_reminder.due", systemImage: "bell.badge.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(DesignSystem.StatusTone.warning.color)
                        .accessibilityIdentifier("popover.pendingReview.reminderDue")
                }

                if reviewInboxError != nil {
                    Button {
                        refreshReviewInbox()
                    } label: {
                        Label("actions.retry", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.bordered)
                    .disabled(isLoadingReviewInbox || !appState.archiveReady)
                    .accessibilityIdentifier("popover.pendingReview.retry")
                }

                if PopoverPendingReviewPresentation.showsOpenAction(
                    pendingCount: pendingReviewCount
                ) {
                    Button {
                        TelemetryService.shared.increment("dashboard_opened")
                        AppWindowRouter.shared.openDashboard(destination: .pendingReview)
                    } label: {
                        ActionButtonLabel(LocalizedStringKey("popover.controller.open_pending"), systemImage: "arrow.right.circle.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .accessibilityIdentifier("popover.openPendingReview")
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("popover.pendingReview")
    }

    @ViewBuilder
    private var pendingReviewSummary: some View {
        if let reviewInboxError {
            Text(reviewInboxError)
                .font(.caption)
                .foregroundStyle(DesignSystem.StatusTone.warning.color)
                .lineLimit(2)
        } else if isLoadingReviewInbox && reviewInbox == nil {
            Text("pending_review.loading")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else if pendingReviewCount == 0 {
            Text("pending_review.empty.title")
                .font(.caption)
                .foregroundStyle(.secondary)
        } else {
            Text(String(format: L("popover.controller.pending_summary"), formattedPendingDuration))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
    }

    private var quickActions: some View {
        HStack(spacing: DesignSystem.Spacing.sm) {
            Button {
                appState.quickMarkerMode = .point
                appState.quickMarkerAction = .toggle
                AppWindowRouter.shared.open(.quickMarker)
            } label: {
                ActionButtonLabel(LocalizedStringKey("popover.controller.quick_note"), systemImage: "square.and.pencil")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityIdentifier("popover.quickNote")
            .disabled(!runtimeCaptureAvailable)

            Button {
                AppWindowRouter.shared.openManualWorkBlock()
            } label: {
                ActionButtonLabel(LocalizedStringKey("popover.controller.manual_work"), systemImage: "plus.rectangle.on.rectangle")
            }
            .buttonStyle(.bordered)
            .controlSize(.large)
            .accessibilityIdentifier("popover.manualWork")
            .disabled(!runtimeCaptureAvailable)
        }
    }

    private var currentAppName: String {
        let name = appState.currentActiveAppName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.caseInsensitiveCompare("Unknown") != .orderedSame else {
            return L("popover.controller.no_active_app")
        }
        return name
    }

    private var trackingStatusText: String {
        switch captureRuntimeState {
        case .archivePreparing:
            return L("popover.tracking.archive_preparing")
        case .archiveUnavailable:
            return L("popover.tracking.archive_unavailable")
        case .setupRequired:
            return L("popover.tracking.setup_required")
        case .captureSaveFailed:
            return L("popover.tracking.capture_failed")
        case .paused:
            return L("popover.tracking.paused")
        case .recording:
            return L("popover.tracking.running")
        }
    }

    private var runtimeCaptureAvailable: Bool {
        appState.archiveReady && appState.onboardingCompleted
    }

    private var trackingStatusIconName: String {
        switch captureRuntimeState {
        case .archivePreparing:
            return "clock.arrow.circlepath"
        case .archiveUnavailable:
            return "externaldrive.badge.exclamationmark"
        case .setupRequired:
            return "checklist"
        case .captureSaveFailed:
            return "externaldrive.badge.exclamationmark"
        case .paused:
            return "pause.circle.fill"
        case .recording:
            return "record.circle"
        }
    }

    private var trackingStatusTone: DesignSystem.StatusTone {
        switch captureRuntimeState {
        case .archivePreparing:
            return .info
        case .archiveUnavailable, .captureSaveFailed:
            return .critical
        case .setupRequired:
            return .info
        case .paused:
            return .warning
        case .recording:
            return .success
        }
    }

    private var captureRuntimeState: CaptureRuntimePresentationState {
        appState.captureRuntimePresentationState
    }

    private func openCaptureHealth() {
        AppWindowRouter.shared.open(.settings(.supportHealth))
    }

    private var archiveUnavailableMessage: String? {
        guard let message = appState.archiveStartupErrorMessage?.trimmingCharacters(in: .whitespacesAndNewlines),
              !message.isEmpty else {
            return nil
        }
        return message
    }

    private var pendingReviewCount: Int {
        reviewInbox?.blocks.count ?? 0
    }

    private var pendingReviewTone: DesignSystem.StatusTone {
        if reviewInboxError != nil {
            return .warning
        }
        return pendingReviewCount > 0 ? .info : .success
    }

    private var formattedPendingDuration: String {
        formattedDuration(reviewInbox?.pendingSeconds ?? 0)
    }

    private func formattedDuration(_ rawSeconds: Int64) -> String {
        switch PopoverDurationPresentation.resolve(rawSeconds) {
        case .zero:
            return String(format: L("popover.controller.duration.minutes"), 0)
        case .lessThanMinute:
            return L("popover.controller.duration.less_than_minute")
        case .minutes(let minutes):
            return String(format: L("popover.controller.duration.minutes"), minutes)
        case .hoursMinutes(let hours, let minutes):
            return String(format: L("popover.controller.duration.hours_minutes"), hours, minutes)
        }
    }

    private var dailyLogSavedToday: Bool {
        reportSettings.dailyExportSucceeded(for: Date())
    }

    private var dailyLogFailedToday: Bool {
        reportSettings.dailyExportFailed(for: Date())
    }

    private var dailyLogStatusTone: DesignSystem.StatusTone {
        if dailyExportState.isRunning { return .info }
        if dailyLogFailedToday { return .critical }
        if dailyLogSavedToday { return .success }
        if reportSettings.dailyFolderBookmark == nil { return .warning }
        return .info
    }

    private var dailyLogStatusIconName: String {
        if dailyExportState.isRunning { return "arrow.clockwise" }
        if dailyLogFailedToday { return "exclamationmark.triangle.fill" }
        if dailyLogSavedToday { return "checkmark.seal.fill" }
        if reportSettings.dailyFolderBookmark == nil { return "folder.badge.plus" }
        return "doc.badge.plus"
    }

    private var dailyLogStatusText: String {
        if dailyExportState.isRunning {
            return L("popover.export_status.saving")
        }
        if reportSettings.dailyFolderBookmark == nil {
            return L("popover.export_status.setup_hint")
        }
        if dailyLogFailedToday {
            return String(
                format: L("popover.export_status.failed_today"),
                lastDailyExportTimeText,
                L("popover.export_status.failure_unknown")
            )
        }
        if dailyLogSavedToday {
            return String(format: L("popover.export_status.saved_today"), lastDailyExportTimeText)
        }
        return L("popover.export_status.ready")
    }

    private var dailyLogDisplayedStatusText: String {
        if let folderActionStatus {
            return folderActionStatus.text
        }
        if let message = appState.exportNowMessage {
            return message
        }
        return dailyLogStatusText
    }

    private var dailyLogDisplayedStatusIsError: Bool {
        dailyLogDisplayedStatusPresentation == .error
    }

    private var dailyLogDisplayedStatusPresentation: PopoverDailyLogReceiptPresentation {
        PopoverDailyLogReceiptPresentation.resolve(
            hasFolderActionStatus: folderActionStatus != nil,
            folderActionStatusIsError: folderActionStatus?.isError == true,
            fallbackStatusIsError: appState.exportNowMessageIsError
        )
    }

    private var dailyLogDisplayedStatusTone: DesignSystem.StatusTone {
        switch dailyLogDisplayedStatusPresentation {
        case .error: return .critical
        case .success: return .success
        case .base: return dailyLogStatusTone
        }
    }

    private var dailyLogDisplayedStatusIconName: String {
        switch dailyLogDisplayedStatusPresentation {
        case .error: return "exclamationmark.triangle.fill"
        case .success: return "checkmark.seal.fill"
        case .base: return dailyLogStatusIconName
        }
    }

    private var lastDailyExportTimeText: String {
        guard reportSettings.lastDailyExportAt > 0 else {
            return L("popover.export_status.time_unknown")
        }
        return Self.timeFormatter.string(
            from: Date(timeIntervalSince1970: reportSettings.lastDailyExportAt)
        )
    }

    private var dailyLogActionTitle: String {
        if dailyExportState.isRunning { return L("popover.export_status.saving") }
        if reportSettings.dailyFolderBookmark == nil { return L("popover.action.setup_exports") }
        if dailyLogFailedToday { return L("popover.action.retry_daily_log") }
        if dailyLogSavedToday { return L("popover.action.open_daily_folder") }
        return L("popover.action.export_daily")
    }

    private var dailyLogActionIconName: String {
        if reportSettings.dailyFolderBookmark == nil { return "folder.badge.plus" }
        if dailyLogFailedToday { return "arrow.clockwise" }
        if dailyLogSavedToday { return "folder" }
        return "doc.badge.plus"
    }

    private var dailyLogActionDisabled: Bool {
        if dailyExportState.isRunning { return true }
        if reportSettings.dailyFolderBookmark == nil || dailyLogSavedToday { return false }
        return !appState.archiveReady
    }

    private func toggleTracking() {
        if appState.trackingPaused {
            ActivityTracker.shared.requestTrackingPausedState(false)
        } else {
            showPauseTrackingConfirmation = true
        }
    }

    private func performDailyLogAction() {
        folderActionStatus = nil

        if reportSettings.dailyFolderBookmark == nil {
            AppWindowRouter.shared.openDashboard(destination: .integrations)
            return
        }

        if dailyLogSavedToday {
            switch ReportService.shared.openDailyFolder() {
            case .success:
                presentFolderActionStatus(StatusMessage(text: L("reports.opened_folder"), isError: false))
            case .failure(let error):
                let message = UserFacingErrorMessage.loggedMessage(
                    for: error,
                    context: "Open daily log folder from popover failed",
                    category: "report"
                )
                presentFolderActionStatus(StatusMessage(text: message, isError: true))
            }
            return
        }

        DailyLogExportAction.perform(source: .popover) {
            DispatchQueue.main.async {
                folderActionStatus = nil
            }
        }
    }

    private func presentFolderActionStatus(_ status: StatusMessage) {
        folderFeedbackSequence += 1
        let sequence = folderFeedbackSequence
        folderActionStatus = status
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            guard sequence == folderFeedbackSequence else { return }
            folderActionStatus = nil
        }
    }

    private func refreshTime() {
        guard hasLoadedCurrentPopoverPresentation, appState.archiveReady else { timeLoader.clear(); return }
        let today = DateRangeMode.day.bounds(for: Date())
        timeLoader.load(start: today.start, end: today.end, includeReading: includeReading, checkpoint: false)
    }

    private func refreshPopoverData() {
        guard hasLoadedCurrentPopoverPresentation else { return }
        refreshTime()
        _ = appState.idleSuppressionReasonsSeen()
        refreshReviewInbox(refreshTodayAfterProjection: true)
    }

    private func refreshForPresentationIfNeeded() {
        guard !hasLoadedCurrentPopoverPresentation else { return }
        hasLoadedCurrentPopoverPresentation = true
        refreshPopoverData()
    }

    private func refreshTodaySnapshot() {
        todayRefreshSequence += 1
        let sequence = todayRefreshSequence

        guard appState.archiveReady else {
            isLoadingTodaySnapshot = false
            todaySnapshotError = archiveUnavailableMessage == nil
                ? L("archive.preparing.detail")
                : L("popover.daily_snapshot.unavailable")
            return
        }

        isLoadingTodaySnapshot = true
        todaySnapshotError = nil

        let now = Date()
        let todayBounds = DateRangeMode.day.bounds(for: now)
        let yesterday = DateRangeMode.day.date(byShifting: now, value: -1)
        let yesterdayBounds = DateRangeMode.day.bounds(for: yesterday)
        let filters = AggregationFilters.default

        AggregationService.shared.computeSummary(
            rangeStart: todayBounds.start,
            rangeEnd: todayBounds.end,
            filters: filters
        ) { result in
            switch result {
            case .failure(let error):
                _ = UserFacingErrorMessage.loggedMessage(
                    for: error,
                    context: "Load popover today summary failed",
                    category: "aggregation"
                )
                DispatchQueue.main.async {
                    guard sequence == todayRefreshSequence else { return }
                    isLoadingTodaySnapshot = false
                    todaySnapshotError = L("popover.daily_snapshot.unavailable")
                }
            case .success(let summary):
                guard summary.totalSeconds > 0 else {
                    DispatchQueue.main.async {
                        guard sequence == todayRefreshSequence else { return }
                        todaySnapshot = PopoverTodaySnapshot(
                            summary: summary,
                            previousActiveSeconds: nil,
                            topContext: nil
                        )
                        todaySnapshotError = nil
                        isLoadingTodaySnapshot = false
                    }
                    return
                }

                DispatchQueue.main.async {
                    guard sequence == todayRefreshSequence else { return }
                    loadTodaySnapshotDetails(
                        sequence: sequence,
                        summary: summary,
                        todayBounds: todayBounds,
                        yesterdayBounds: yesterdayBounds,
                        filters: filters
                    )
                }
            }
        }
    }

    private func beginTodaySnapshotProjectionWait() {
        todayRefreshSequence += 1
        guard appState.archiveReady else {
            isLoadingTodaySnapshot = false
            todaySnapshotError = archiveUnavailableMessage == nil
                ? L("archive.preparing.detail")
                : L("popover.daily_snapshot.unavailable")
            return
        }
        isLoadingTodaySnapshot = true
        todaySnapshotError = nil
    }

    private func failTodaySnapshotProjectionWait() {
        todayRefreshSequence += 1
        isLoadingTodaySnapshot = false
        todaySnapshotError = L("popover.daily_snapshot.unavailable")
    }

    private func loadTodaySnapshotDetails(
        sequence: Int,
        summary: AggregationSummary,
        todayBounds: (start: Int64, end: Int64),
        yesterdayBounds: (start: Int64, end: Int64),
        filters: AggregationFilters
    ) {
        AggregationService.shared.computeSummary(
            rangeStart: yesterdayBounds.start,
            rangeEnd: yesterdayBounds.end,
            filters: filters
        ) { previousResult in
            let previousActiveSeconds: Int64?
            switch previousResult {
            case .success(let previousSummary):
                previousActiveSeconds = previousSummary.activeSeconds
            case .failure(let error):
                _ = UserFacingErrorMessage.loggedMessage(
                    for: error,
                    context: "Load popover previous-day summary failed",
                    category: "aggregation"
                )
                previousActiveSeconds = nil
            }

            AggregationService.shared.computeTopTags(
                rangeStart: todayBounds.start,
                rangeEnd: todayBounds.end,
                filters: filters,
                limit: 5,
                includeIdle: false
            ) { tagResult in
                if case .success(let tags) = tagResult,
                   let topTag = tags.first(where: { $0.tagId != nil && $0.durationSeconds > 0 }) {
                    finishTodaySnapshot(
                        sequence: sequence,
                        summary: summary,
                        previousActiveSeconds: previousActiveSeconds,
                        topContext: PopoverTodaySnapshot.TopContext(kind: .tag, name: topTag.name)
                    )
                    return
                }

                if case .failure(let error) = tagResult {
                    _ = UserFacingErrorMessage.loggedMessage(
                        for: error,
                        context: "Load popover top categories failed",
                        category: "aggregation"
                    )
                }

                AggregationService.shared.computeTopApps(
                    rangeStart: todayBounds.start,
                    rangeEnd: todayBounds.end,
                    filters: filters,
                    limit: 1,
                    includeIdle: false
                ) { appResult in
                    let topContext: PopoverTodaySnapshot.TopContext?
                    switch appResult {
                    case .success(let apps):
                        topContext = apps.first.map {
                            PopoverTodaySnapshot.TopContext(kind: .app, name: $0.name)
                        }
                    case .failure(let error):
                        _ = UserFacingErrorMessage.loggedMessage(
                            for: error,
                            context: "Load popover top app failed",
                            category: "aggregation"
                        )
                        topContext = nil
                    }

                    finishTodaySnapshot(
                        sequence: sequence,
                        summary: summary,
                        previousActiveSeconds: previousActiveSeconds,
                        topContext: topContext
                    )
                }
            }
        }
    }

    private func finishTodaySnapshot(
        sequence: Int,
        summary: AggregationSummary,
        previousActiveSeconds: Int64?,
        topContext: PopoverTodaySnapshot.TopContext?
    ) {
        DispatchQueue.main.async {
            guard sequence == todayRefreshSequence else { return }
            todaySnapshot = PopoverTodaySnapshot(
                summary: summary,
                previousActiveSeconds: previousActiveSeconds,
                topContext: topContext
            )
            todaySnapshotError = nil
            isLoadingTodaySnapshot = false
        }
    }

    private func refreshReviewInbox(refreshTodayAfterProjection: Bool = false) {
        if refreshTodayAfterProjection {
            beginTodaySnapshotProjectionWait()
        }
        guard let sequence = beginReviewInboxLoad() else { return }
        isPreparingReviewInbox = true
        let cutoff = Date()
        let cutoffEpoch = Int64(cutoff.timeIntervalSince1970)

        WorkBlockProjectionBarrierService.shared.prepareProjection(
            through: cutoff,
            boundary: .checkpointForRead
        ) { result in
            switch result {
            case .failure(let error):
                _ = UserFacingErrorMessage.loggedMessage(
                    for: error,
                    context: "Prepare popover Pending Review failed",
                    category: "review"
                )
                DispatchQueue.main.async {
                    guard sequence == reviewRefreshSequence else { return }
                    isPreparingReviewInbox = false
                    isLoadingReviewInbox = false
                    reviewInboxError = L("popover.controller.pending_unavailable")
                    if refreshTodayAfterProjection {
                        failTodaySnapshotProjectionWait()
                    }
                }
            case .success:
                DispatchQueue.main.async {
                    guard sequence == reviewRefreshSequence else { return }
                    isPreparingReviewInbox = false
                    if refreshTodayAfterProjection {
                        refreshTodaySnapshot()
                    }
                    fetchReviewInbox(through: cutoffEpoch, sequence: sequence)
                }
            }
        }
    }

    private func loadPersistedReviewInbox(through completedCutoff: Int64? = nil) {
        guard let sequence = beginReviewInboxLoad() else { return }
        fetchReviewInbox(
            through: completedCutoff ?? Int64(Date().timeIntervalSince1970),
            sequence: sequence
        )
    }

    private func beginReviewInboxLoad() -> Int? {
        if !appState.archiveReady {
            reviewRefreshSequence += 1
            isPreparingReviewInbox = false
            isLoadingReviewInbox = false
            reviewInboxError = archiveUnavailableMessage == nil
                ? L("archive.preparing.detail")
                : L("popover.controller.pending_unavailable")
            return nil
        }
        reviewRefreshSequence += 1
        let sequence = reviewRefreshSequence
        isLoadingReviewInbox = true
        reviewInboxError = nil
        return sequence
    }

    private func fetchReviewInbox(through cutoff: Int64, sequence: Int) {
        DatabaseService.shared.fetchReviewInbox(through: cutoff) { result in
            DispatchQueue.main.async {
                guard sequence == reviewRefreshSequence else { return }
                isLoadingReviewInbox = false
                switch result {
                case .success(let inbox):
                    reviewInbox = inbox
                    reviewInboxError = nil
                case .failure:
                    reviewInboxError = L("popover.controller.pending_unavailable")
                }
            }
        }
    }

    private static var timeFormatter: DateFormatter {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter
    }
}

#Preview {
    ContentView()
        .environmentObject(AppState.shared)
        .environmentObject(AppLanguageManager.shared)
}
