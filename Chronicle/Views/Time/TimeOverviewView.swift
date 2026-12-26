import AppKit
import Combine
import SwiftUI

@MainActor
final class TimeOverviewLoader: ObservableObject {
    @Published private(set) var value: TimeEstimate?
    @Published private(set) var error: String?
    @Published private(set) var loading = false
    private var current = UUID()

    func clear() {
        current = UUID()
        value = nil
        error = nil
        loading = false
    }

    func load(start: Int64, end: Int64, includeReading: Bool, checkpoint: Bool) {
        let token = UUID()
        current = token
        if value?.start != start || value?.end != end { value = nil }
        error = nil
        loading = true
        func read() {
            guard current == token else { return }
            DatabaseService.shared.fetchTimeEstimate(start: start, end: end, includeReading: includeReading) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, self.current == token else { return }
                    self.loading = false
                    switch result {
                    case .success(let updated): self.value = updated
                    case .failure(let failure): self.fail(failure)
                    }
                }
            }
        }
        let now = Date()
        let epoch = Int64(now.timeIntervalSince1970)
        if checkpoint, start <= epoch, epoch < end, ActivityTracker.shared.isRunning {
            ActivityTracker.shared.checkpointCurrentSessionForRead(at: now) { [weak self] result in
                DispatchQueue.main.async {
                    guard let self, self.current == token else { return }
                    switch result {
                    case .success: read()
                    case .failure(let failure): self.fail(failure)
                    }
                }
            }
        } else {
            read()
        }
    }

    private func fail(_ failure: Error) {
        loading = false
        value = nil
        error = UserFacingErrorMessage.loggedMessage(for: failure, context: "Load time overview", category: "ui")
    }
}

struct TimeOverviewView: View {
    @EnvironmentObject private var appState: AppState
    @AppStorage("time.includeLikelyReading") private var includeReading = true
    @StateObject private var loader = TimeOverviewLoader()
    @State private var mode: DateRangeMode = .day
    @State private var date = Date()
    @State private var selectedSheet: TimeOverviewSheet?
    @State private var showAll = false
    @State private var emphasis = TimeEmphasis()
    @State private var visible = false
    @State private var lastToday = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TimeOverviewHeader(mode: $mode, date: $date, loading: loader.loading) { load(checkpoint: true) }
                .frame(maxWidth: 1_048)
                .padding(.horizontal, 24)
                .frame(maxWidth: .infinity)
            Group {
                if let error = loader.error {
                    RecoverableContentUnavailableView(
                        title: "time.error", message: error, accessibilityIdentifier: "time.error",
                        retryAccessibilityIdentifier: "time.retry", onRetry: { load(checkpoint: true) }
                    )
                } else if let data = loader.value {
                    GeometryReader { viewport in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                trackingNotice
                                if data.observed > 0 {
                                    TimeBreakdown(data: data, mode: mode, showAll: $showAll, inspect: {
                                        showRecords(data, filter: $0)
                                    }, openReport: {
                                        selectedSheet = .report(data, mode.displaySubtitle(for: date), mode)
                                    }, drill: drill, compactHeight: viewport.size.height < 610,
                                       edge: viewport.size.width < 1_097 ? .window : .page)
                                    .environment(emphasis)
                                } else {
                                    EmptyTimeOverview(
                                        mode: mode, current: showingCurrentPeriod,
                                        recording: appState.captureRuntimePresentationState == .recording,
                                        edge: viewport.size.width < 1_097 ? .window : .page
                                    )
                                }
                                if needsTitleGuidance { privacyNotice }
                                method(data)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 5)
                            }
                            .frame(maxWidth: 1_048, alignment: .leading)
                            .padding(.horizontal, 24)
                            .padding(.bottom, 16)
                            .frame(maxWidth: .infinity)
                        }
                        .id("\(mode.rawValue)-\(data.start)")
                    }
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.top, 18)
        .background(DesignSystem.Colors.paper)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("time.page")
        .onAppear { visible = true; load(checkpoint: true) }
        .onDisappear { visible = false; loader.clear(); emphasis.clear() }
        .onChange(of: selectedSheet != nil) { _, presented in
            if presented { emphasis.clear() }
        }
        // A chart drill can change the period and date in a single event.
        // One selection change should issue one checkpoint and one read.
        .onChange(of: Selection(mode: mode, date: date)) { _, _ in rangeChanged() }
        .onChange(of: includeReading) { _, _ in load(checkpoint: false) }
        .onReceive(NotificationCenter.default.publisher(for: ActivityTracker.didRecordSessionNotification)
            .debounce(for: .milliseconds(650), scheduler: RunLoop.main)) { _ in
            guard visible, selectedSheet == nil, !loader.loading, showingCurrentPeriod else { return }
            load(checkpoint: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .chronicleTaggingSetupDidChange)) { _ in
            load(checkpoint: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            let wasToday = Calendar.current.isDate(date, inSameDayAs: lastToday)
            lastToday = Date()
            if wasToday { date = lastToday } else { load(checkpoint: false) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            load(checkpoint: false)
        }
        .sheet(item: $selectedSheet, onDismiss: { load(checkpoint: true) }) { sheet in
            switch sheet {
            case .records(let snapshot, let filter):
                TimeRecordsView(data: snapshot, filter: filter)
            case .report(let data, let dateLabel, let mode):
                TimeReportView(data: data, dateLabel: dateLabel, mode: mode)
            }
        }
    }

    private var needsTitleGuidance: Bool {
        !appState.windowTitleCaptureEnabled || appState.windowTitleAllowedBundleIDs.isEmpty ||
            !appState.accessibilityAuthorized || appState.windowTitlePrivacyMode != .raw
    }

    @ViewBuilder private var trackingNotice: some View {
        switch appState.captureRuntimePresentationState {
        case .captureSaveFailed:
            notice("time.notice.failure", icon: "exclamationmark.triangle", action: "popover.tracking.open_health",
                   identifier: "time.openHealth") {
                AppWindowRouter.shared.open(.settings(.supportHealth))
            }
        case .setupRequired:
            notice("time.notice.setup", icon: "person.crop.circle", action: "time.notice.welcome",
                   identifier: "time.setup") {
                AppWindowRouter.shared.open(.welcome)
            }
        case .paused:
            notice("time.notice.paused", icon: "pause.circle", action: "menu.resume_tracking",
                   identifier: "time.resume") {
                ActivityTracker.shared.requestTrackingPausedState(false)
            }
        case .recording where !appState.idleDetectionEnabled:
            notice("time.notice.disabled", icon: "moon.zzz", action: "time.notice.idle",
                   identifier: "time.idleSettings") {
                AppWindowRouter.shared.open(.settings(.general))
            }
        default:
            EmptyView()
        }
    }

    private func notice(_ text: LocalizedStringKey, icon: String, action: LocalizedStringKey,
                        identifier: String, perform: @escaping () -> Void) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(DesignSystem.Colors.caution)
                .accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(action, action: perform).accessibilityIdentifier(identifier)
        }
        .padding(13)
        .background(DesignSystem.Colors.caution.opacity(0.075), in: RoundedRectangle(cornerRadius: 12))
    }

    private var privacyNotice: some View {
        AdaptiveRow(leadingWidth: 260, spacing: 14) {
            privacyCopy
            privacyButton
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) {
            Rectangle().fill(DesignSystem.Colors.hairline).frame(height: 1).padding(.horizontal, 7)
        }
    }

    private var privacyCopy: some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: "lock.shield")
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text("time.notice.titles")
                    .font(.body.weight(.semibold))
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                Text("time.notice.detail")
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var privacyButton: some View {
        Button("time.notice.action") { AppWindowRouter.shared.open(.settings(.privacy)) }
            .accessibilityIdentifier("time.privacy")
    }

    private func method(_ data: TimeEstimate) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 10) {
                explanation("time.method.totals", body: "time.method.explain")
                explanation("time.method.tools", body: "time.method.context")
                explanation("time.method.pause", body: "time.method.reading")
                Toggle("time.strict", isOn: $includeReading)
                    .font(.body).foregroundStyle(DesignSystem.Colors.primaryText)
                    .accessibilityIdentifier("time.includeReading")
                Text("time.method.limit")
            }
            .lineSpacing(3)
            .font(DesignSystem.Typography.caption)
            .foregroundStyle(DesignSystem.Colors.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.top, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 14) { methodLabel(data) }
                VStack(alignment: .leading, spacing: 5) { methodLabel(data) }
            }
            .font(DesignSystem.Typography.caption)
            .foregroundStyle(DesignSystem.Colors.secondaryText)
        }
        .accessibilityIdentifier("time.method")
    }

    private func explanation(_ title: LocalizedStringKey, body: LocalizedStringKey) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.body.weight(.medium)).foregroundStyle(DesignSystem.Colors.primaryText)
                .accessibilityAddTraits(.isHeader)
            Text(body)
        }
        .padding(.vertical, 4)
    }

    @ViewBuilder private func methodLabel(_ data: TimeEstimate) -> some View {
        Text("time.method").fontWeight(.medium)
        if data.reading > 0 {
            Text(String(format: L("time.report.reading"), TimeText.duration(data.reading)))
        }
        if data.contextual > 0 {
            Text(String(format: L("time.report.context"), TimeText.duration(data.contextual)))
        }
    }

    private var showingCurrentPeriod: Bool {
        mode.bounds(for: date).start == mode.bounds(for: Date()).start
    }

    private func drill(_ bucket: TimeBucket) {
        if mode == .day {
            if let value = loader.value { showRecords(value, filter: .hour(bucket.date)) }
        } else {
            date = bucket.date
            mode = mode == .year ? .month : .day
        }
    }

    private struct Selection: Equatable {
        let mode: DateRangeMode
        let date: Date
    }

    private func rangeChanged() {
        emphasis.clear()
        showAll = false
        load(checkpoint: true)
    }

    private func load(checkpoint: Bool) {
        guard visible, appState.archiveReady else { loader.clear(); return }
        let bounds = mode.bounds(for: date)
        loader.load(start: bounds.start, end: bounds.end, includeReading: includeReading, checkpoint: checkpoint)
    }

    private func showRecords(_ data: TimeEstimate, filter: TimeRecordFilter) {
        selectedSheet = .records(data, filter)
    }
}

struct EmptyTimeOverview: View {
    let mode: DateRangeMode
    let current: Bool
    let recording: Bool
    var edge: TimeBreakdown.Edge = .page

    private var title: LocalizedStringKey {
        guard current && recording else { return "time.empty" }
        switch mode {
        case .day: return "time.empty.today"
        case .week: return "time.empty.week"
        case .month: return "time.empty.month"
        case .year: return "time.empty.year"
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                copy
                    .frame(minWidth: 233, idealWidth: 260, maxWidth: 329, alignment: .leading)
                LakeScene(panorama: true, softEdge: edge == .page)
                    .padding(.trailing, edge == .window ? -24 : 0)
                    .frame(minWidth: 222, idealWidth: 240).frame(height: 197)
            }
            VStack(alignment: .leading, spacing: 16) {
                LakeScene(panorama: true, softEdge: true).frame(height: 129)
                copy
            }
        }
        .padding(.top, 12)
        .padding(.bottom, 20)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("time.empty")
    }

    private var copy: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title)
                .font(DesignSystem.Typography.pageTitle)
                .foregroundStyle(DesignSystem.Colors.primaryText)
                .accessibilityAddTraits(.isHeader)
            Text(current && recording ? "time.empty.detail" : "time.empty.other")
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .lineSpacing(3)
        }
        .padding(.horizontal, 5)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private enum TimeOverviewSheet: Identifiable {
    case records(TimeEstimate, TimeRecordFilter)
    case report(TimeEstimate, String, DateRangeMode)
    var id: String {
        switch self {
        case .records: return "records"
        case .report: return "report"
        }
    }
}
