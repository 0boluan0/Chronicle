//
//  WorkBlockInsightsView.swift
//  Chronicle
//

import Charts
import SwiftUI

struct WorkBlockInsightsView: View {
    @EnvironmentObject private var appState: AppState
    @State private var loadState = LatestValueLoadState<WorkBlockInsightSummary>(
        initialValue: .empty,
        initiallyLoading: true
    )
    @State private var projectionLoadSequence: UInt64 = 0
    @State private var isPreparingProjectionForLoad = false
    @State private var projectionPreparationError: String?

    var body: some View {
        VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
            DateNavigationHeader(
                title: "insights.work_blocks.title",
                subtitle: appState.dateRangeMode.displaySubtitle(for: appState.selectedDate),
                dateRangeMode: $appState.dateRangeMode,
                selectedDate: $appState.selectedDate,
                isLoading: isLoading,
                isTodaySelected: Calendar.current.isDateInToday(appState.selectedDate),
                accessibilityPrefix: "insights.workBlocks",
                onPreviousDay: { shiftDate(by: -1) },
                onNextDay: { shiftDate(by: 1) },
                onToday: { appState.selectedDate = Date() },
                onRefresh: load
            )

            ScrollView {
                VStack(alignment: .leading, spacing: DesignSystem.Spacing.lg) {
                    scopeCard

                    if let staleLoadStatus {
                        StatusBannerView(
                            status: staleLoadStatus,
                            accessibilityIdentifier: "insights.workBlocks.staleStatus"
                        )
                    }

                    if isLoading, !hasSuccessfulSummary {
                        ProgressView("insights.work_blocks.loading")
                            .frame(maxWidth: .infinity, minHeight: 260)
                    } else if let errorText, !hasSuccessfulSummary {
                        RecoverableContentUnavailableView(
                            title: "insights.work_blocks.error",
                            message: errorText,
                            accessibilityIdentifier: "insights.workBlocks.error",
                            retryAccessibilityIdentifier: "insights.workBlocks.retry",
                            onRetry: load
                        )
                        .frame(maxWidth: .infinity, minHeight: 260)
                    } else if !isLoading, summary.blockCount == 0 {
                        ContentUnavailableView(
                            "insights.work_blocks.empty",
                            systemImage: "chart.bar.xaxis",
                            description: Text("insights.work_blocks.empty_detail")
                        )
                        .frame(maxWidth: .infinity, minHeight: 260)
                    } else {
                        metricGrid
                        focusBlocksCard
                        dailyTrendCard
                        if appState.dateRangeMode == .week {
                            weeklyStructureCard
                        }
                        categoryCard
                        switchingCard
                    }
                }
                .frame(maxWidth: 1040, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
        }
        .padding(DesignSystem.Spacing.xl)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(DesignSystem.Colors.background)
        .accessibilityIdentifier("insights.workBlocks.page")
        .onAppear { load() }
        .onChange(of: appState.selectedDate) { _, _ in loadPersistedSummary() }
        .onChange(of: appState.dateRangeMode) { _, _ in loadPersistedSummary() }
        .onReceive(NotificationCenter.default.publisher(for: WorkBlockProjectionService.didRefreshNotification)) { _ in
            guard !isPreparingProjectionForLoad else { return }
            projectionPreparationError = nil
            loadPersistedSummary()
        }
    }

    private var summary: WorkBlockInsightSummary { loadState.value }
    private var isLoading: Bool { loadState.isLoading }
    private var errorText: String? {
        projectionPreparationError ?? loadState.errorDescription
    }
    private var hasSuccessfulSummary: Bool { loadState.hasSuccessfulValue }

    private var staleLoadStatus: StatusMessage? {
        guard hasSuccessfulSummary, let errorText else { return nil }
        return StatusMessage(
            text: String(format: L("insights.work_blocks.stale"), errorText),
            isError: true
        )
    }

    private var scopeCard: some View {
        SectionCard {
            HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                IconWell(systemImage: "eye", tone: .info, accessibilityLabel: L("insights.work_blocks.scope.title"))
                VStack(alignment: .leading, spacing: 4) {
                    Text("insights.work_blocks.scope.title")
                        .font(.headline)
                    Text("insights.work_blocks.scope.detail")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var metricGrid: some View {
        LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 180), spacing: DesignSystem.Spacing.md)],
            spacing: DesignSystem.Spacing.md
        ) {
            metricCard("insights.work_blocks.metric.time", duration(summary.totalSeconds), "clock")
            metricCard("insights.work_blocks.metric.blocks", "\(summary.blockCount)", "rectangle.stack")
            metricCard("insights.work_blocks.metric.average", duration(summary.averageBlockSeconds), "timer")
            metricCard("insights.work_blocks.metric.reviewed", "\(summary.reviewedBlockCount)/\(summary.blockCount)", "checkmark.seal")
        }
    }

    private func metricCard(_ title: LocalizedStringKey, _ value: String, _ icon: String) -> some View {
        SectionCard {
            HStack(spacing: DesignSystem.Spacing.md) {
                IconWell(systemImage: icon, tone: .info, accessibilityLabel: nil)
                VStack(alignment: .leading, spacing: 2) {
                    Text(value)
                        .font(.title3.bold().monospacedDigit())
                    Text(title)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var dailyTrendCard: some View {
        SectionCard(title: trendTitleKey) {
            if trendBuckets.isEmpty {
                Text("insights.work_blocks.no_data")
                    .foregroundStyle(.secondary)
            } else {
                Chart(trendBuckets) { item in
                    BarMark(
                        x: .value(
                            L(trendAxisKey),
                            Date(timeIntervalSince1970: TimeInterval(item.dayStart)),
                            unit: trendCalendarComponent
                        ),
                        y: .value(L("insights.work_blocks.daily.axis_hours"), Double(item.seconds) / 3600)
                    )
                    .foregroundStyle(DesignSystem.Colors.accentSkyBlue.gradient)
                    .accessibilityLabel(trendLabel(for: item.dayStart))
                    .accessibilityValue(duration(item.seconds))
                }
                .chartYAxisLabel("insights.work_blocks.daily.hours")
                .frame(height: 210)
            }
        }
    }

    private var focusBlocksCard: some View {
        SectionCard(title: "insights.work_blocks.focus.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                Text("insights.work_blocks.focus.detail")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if summary.focusBlocks.isEmpty {
                    Text("insights.work_blocks.focus.empty")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("insights.workBlocks.focus.empty")
                } else {
                    ForEach(Array(summary.focusBlocks.prefix(6).enumerated()), id: \.element.id) { index, block in
                        if index > 0 { Divider() }
                        evidenceButton(
                            title: block.title,
                            subtitle: focusBlockSubtitle(block),
                            value: duration(block.durationSeconds),
                            status: block.isReviewed
                                ? L("timeline.work_blocks.reviewed")
                                : L("timeline.work_blocks.pending"),
                            accessibilityIdentifier: "insights.workBlocks.focus.open.\(block.id)"
                        ) {
                            openTimeline(
                                title: block.title,
                                startTime: block.startTime,
                                endTime: block.endTime
                            )
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("insights.workBlocks.focus.card")
    }

    private var weeklyStructureCard: some View {
        SectionCard(title: "insights.work_blocks.weekly_structure.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                Text("insights.work_blocks.weekly_structure.detail")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                if weeklyCategoryBuckets.isEmpty {
                    Text("insights.work_blocks.weekly_structure.empty")
                        .foregroundStyle(.secondary)
                } else {
                    Chart(weeklyCategoryBuckets) { item in
                        BarMark(
                            x: .value(
                                L("insights.work_blocks.daily.axis_day"),
                                Date(timeIntervalSince1970: TimeInterval(item.dayStart)),
                                unit: .day
                            ),
                            y: .value(
                                L("insights.work_blocks.daily.axis_hours"),
                                Double(item.seconds) / 3600
                            )
                        )
                        .foregroundStyle(by: .value(
                            L("insights.work_blocks.weekly_structure.axis_category"),
                            weeklyCategoryName(item)
                        ))
                        .accessibilityLabel(
                            "\(trendLabel(for: item.dayStart)), \(weeklyCategoryName(item))"
                        )
                        .accessibilityValue(duration(item.seconds))
                    }
                    .chartYAxisLabel("insights.work_blocks.daily.hours")
                    .chartLegend(
                        position: .bottom,
                        alignment: .leading,
                        spacing: DesignSystem.Spacing.sm
                    )
                    .frame(height: 260)
                    .accessibilityIdentifier("insights.workBlocks.weeklyStructure.chart")
                }
            }
        }
        .accessibilityIdentifier("insights.workBlocks.weeklyStructure.card")
    }

    private var weeklyCategoryBuckets: [WorkBlockDayCategoryChartInsight] {
        summary.dailyCategoryChartBuckets()
    }

    private func weeklyCategoryName(_ item: WorkBlockDayCategoryChartInsight) -> String {
        if item.isOther { return L("insights.work_blocks.weekly_structure.other") }
        guard let tagName = item.tagName?.trimmingCharacters(in: .whitespacesAndNewlines),
              !tagName.isEmpty else {
            return L("insights.work_blocks.categories.untagged")
        }
        return tagName
    }

    private var trendBuckets: [WorkBlockDayInsight] {
        summary.trendBuckets(for: appState.dateRangeMode)
    }

    private var trendTitleKey: LocalizedStringKey {
        appState.dateRangeMode == .year
            ? "insights.work_blocks.monthly.title"
            : "insights.work_blocks.daily.title"
    }

    private var trendAxisKey: String {
        appState.dateRangeMode == .year
            ? "insights.work_blocks.monthly.axis_month"
            : "insights.work_blocks.daily.axis_day"
    }

    private var trendCalendarComponent: Calendar.Component {
        appState.dateRangeMode == .year ? .month : .day
    }

    private func trendLabel(for epoch: Int64) -> String {
        let date = Date(timeIntervalSince1970: TimeInterval(epoch))
        return appState.dateRangeMode == .year
            ? Self.monthFormatter.string(from: date)
            : Self.dayFormatter.string(from: date)
    }

    private var categoryCard: some View {
        SectionCard(title: "insights.work_blocks.categories.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                Text("insights.work_blocks.categories.detail")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ForEach(summary.categories.prefix(8)) { category in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(category.tagName ?? L("insights.work_blocks.categories.untagged"))
                                .font(.subheadline.weight(.medium))
                            Spacer()
                            Text(duration(category.seconds))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text(String(format: L("insights.work_blocks.categories.blocks"), category.blockCount))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        GeometryReader { proxy in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.quaternary)
                                Capsule()
                                    .fill(DesignSystem.Colors.accentSkyBlue.opacity(0.75))
                                    .frame(width: proxy.size.width * categoryShare(category))
                            }
                        }
                        .frame(height: 7)
                    }
                }
            }
        }
    }

    private var switchingCard: some View {
        SectionCard(title: "insights.work_blocks.switching.title") {
            VStack(alignment: .leading, spacing: DesignSystem.Spacing.md) {
                HStack(alignment: .top, spacing: DesignSystem.Spacing.md) {
                    IconWell(systemImage: "arrow.left.arrow.right", tone: .neutral, accessibilityLabel: nil)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: L("insights.work_blocks.switching.value"), summary.contextSwitchCount))
                            .font(.title3.bold().monospacedDigit())
                        Text("insights.work_blocks.switching.detail")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Text(String(format: L("insights.work_blocks.manual.detail"), summary.manualBlockCount))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Divider()

                VStack(alignment: .leading, spacing: DesignSystem.Spacing.sm) {
                    Text("insights.work_blocks.hotspots.title")
                        .font(.subheadline.weight(.semibold))
                    Text("insights.work_blocks.hotspots.detail")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if summary.switchingHotspots.isEmpty {
                        Text("insights.work_blocks.hotspots.empty")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .accessibilityIdentifier("insights.workBlocks.hotspots.empty")
                    } else {
                        ForEach(Array(summary.switchingHotspots.prefix(5).enumerated()), id: \.element.id) { index, hotspot in
                            if index > 0 { Divider() }
                            evidenceButton(
                                title: hotspotRange(hotspot),
                                subtitle: hotspot.titles.prefix(3).joined(separator: " · "),
                                value: String(
                                    format: L("insights.work_blocks.hotspots.value"),
                                    hotspot.switchCount
                                ),
                                status: nil,
                                accessibilityIdentifier: "insights.workBlocks.hotspot.open.\(hotspot.id)"
                            ) {
                                openTimeline(
                                    title: L("insights.work_blocks.hotspots.focus_title"),
                                    startTime: hotspot.startTime,
                                    endTime: hotspot.endTime
                                )
                            }
                        }
                    }
                }
            }
        }
        .accessibilityIdentifier("insights.workBlocks.switching.card")
    }

    private func evidenceButton(
        title: String,
        subtitle: String,
        value: String,
        status: String?,
        accessibilityIdentifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(alignment: .center, spacing: DesignSystem.Spacing.md) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: DesignSystem.Spacing.md)
                VStack(alignment: .trailing, spacing: 3) {
                    Text(value)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.primary)
                    if let status {
                        Text(status)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                Image(systemName: "arrow.right.circle")
                    .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(L("insights.work_blocks.open_timeline"))
        .accessibilityLabel(
            String(
                format: L("insights.work_blocks.open_timeline.accessibility"),
                title,
                subtitle,
                value
            )
        )
        .accessibilityIdentifier(accessibilityIdentifier)
    }

    private func categoryShare(_ category: WorkBlockCategoryInsight) -> CGFloat {
        guard let maximum = summary.categories.first?.seconds, maximum > 0 else { return 0 }
        return CGFloat(Double(category.seconds) / Double(maximum))
    }

    private func shiftDate(by value: Int) {
        appState.selectedDate = appState.dateRangeMode.date(byShifting: appState.selectedDate, value: value)
    }

    private func focusBlockSubtitle(_ block: WorkBlockFocusInsight) -> String {
        let range = Self.evidenceRangeFormatter.string(
            from: Date(timeIntervalSince1970: TimeInterval(block.startTime)),
            to: Date(timeIntervalSince1970: TimeInterval(block.endTime))
        )
        guard let tagName = block.tagName, tagName != block.title else { return range }
        return "\(range) · \(tagName)"
    }

    private func hotspotRange(_ hotspot: WorkBlockSwitchingHotspotInsight) -> String {
        Self.evidenceRangeFormatter.string(
            from: Date(timeIntervalSince1970: TimeInterval(hotspot.startTime)),
            to: Date(timeIntervalSince1970: TimeInterval(hotspot.endTime))
        )
    }

    private func openTimeline(title: String, startTime: Int64, endTime: Int64) {
        appState.focusTimelineRange(title: title, startTime: startTime, endTime: endTime)
        AppWindowRouter.shared.openDashboard(destination: .timeline)
    }

    private func load() {
        let token = loadState.begin()
        projectionLoadSequence &+= 1
        let sequence = projectionLoadSequence
        isPreparingProjectionForLoad = true
        projectionPreparationError = nil

        WorkBlockProjectionBarrierService.shared.prepareProjection(
            through: Date(),
            boundary: .checkpointForRead
        ) { result in
            DispatchQueue.main.async {
                guard sequence == projectionLoadSequence,
                      loadState.isCurrent(token: token) else { return }
                isPreparingProjectionForLoad = false
                switch result {
                case .success:
                    loadPersistedSummary()
                case .failure(let error):
                    projectionPreparationError = describeLoadFailure(error)
                    loadState.complete(
                        token: token,
                        result: Result<WorkBlockInsightSummary, Error>.failure(error),
                        describeFailure: { _ in projectionPreparationError ?? L("insights.work_blocks.error") }
                    )
                }
            }
        }
    }

    private func loadPersistedSummary() {
        if isPreparingProjectionForLoad {
            projectionLoadSequence &+= 1
            isPreparingProjectionForLoad = false
        }
        projectionPreparationError = nil
        let bounds = appState.dateRangeMode.bounds(for: appState.selectedDate)
        let token = loadState.begin()
        fetchPersistedSummary(bounds: bounds, token: token)
    }

    private func fetchPersistedSummary(
        bounds: (start: Int64, end: Int64),
        token: UInt64
    ) {
        DatabaseService.shared.fetchWorkBlockHistory(rangeStart: bounds.start, rangeEnd: bounds.end) { result in
            DispatchQueue.main.async {
                let summaryResult = result.map { items in
                    WorkBlockInsightSummary.calculate(
                        items: items,
                        rangeStart: bounds.start,
                        rangeEnd: bounds.end
                    )
                }
                loadState.complete(
                    token: token,
                    result: summaryResult,
                    describeFailure: describeLoadFailure
                )
            }
        }
    }

    private func describeLoadFailure(_ error: Error) -> String {
        UserFacingErrorMessage.loggedMessage(
            for: error,
            context: "Work-block insights refresh failed",
            category: "ui"
        )
    }

    private func duration(_ seconds: Int64) -> String {
        let hours = seconds / 3600
        let minutes = (seconds % 3600) / 60
        if hours > 0 { return String(format: L("duration.hours_minutes"), hours, minutes) }
        return String(format: L("duration.minutes"), minutes)
    }

    private static var dayFormatter: DateFormatter {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .none
        return formatter
    }

    private static var monthFormatter: DateFormatter {
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.setLocalizedDateFormatFromTemplate("LLLL yyyy")
        return formatter
    }

    private static var evidenceRangeFormatter: DateIntervalFormatter {
        let formatter = AppLanguageManager.shared.makeDateIntervalFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter
    }
}
