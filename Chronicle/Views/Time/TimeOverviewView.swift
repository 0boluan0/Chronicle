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
    @State private var visible = false
    @State private var lastToday = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            Group {
                if let error = loader.error {
                    RecoverableContentUnavailableView(
                        title: "time.error", message: error, accessibilityIdentifier: "time.error",
                        retryAccessibilityIdentifier: "time.retry", onRetry: { load(checkpoint: true) }
                    )
                } else if let data = loader.value {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            if appState.trackingPaused || !appState.idleDetectionEnabled { trackingNotice }
                            if data.observed > 0 {
                                TimeHero(data: data, mode: mode, openEvidence: {
                                    showRecords(data, filter: .all)
                                }, openReport: {
                                    selectedSheet = .report(TimeText.report(data, dateLabel: mode.displaySubtitle(for: date), mode: mode))
                                }, drill: drill)
                                breakdown(data)
                            } else {
                                empty
                            }
                            if needsTitleGuidance { privacyNotice }
                            method(data)
                        }
                        .frame(maxWidth: 1100, alignment: .leading)
                        .padding(.bottom, 16)
                        .frame(maxWidth: .infinity)
                    }
                    .id("\(mode.rawValue)-\(data.start)")
                } else {
                    ProgressView()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .background(DesignSystem.Colors.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("time.page")
        .onAppear { visible = true; load(checkpoint: true) }
        .onDisappear { visible = false; loader.clear() }
        .onChange(of: mode) { _, _ in rangeChanged() }
        .onChange(of: date) { _, _ in rangeChanged() }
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
            if Calendar.current.isDate(date, inSameDayAs: lastToday) { date = Date() }
            lastToday = Date()
            load(checkpoint: false)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            load(checkpoint: false)
        }
        .sheet(item: $selectedSheet, onDismiss: { load(checkpoint: true) }) { sheet in
            switch sheet {
            case .records(let snapshot, let filter):
                TimeRecordsView(data: snapshot, filter: filter)
            case .report(let report):
                TimeReportView(text: report)
            }
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { title; Spacer(); rangePicker; navigation }
            VStack(alignment: .leading, spacing: 8) {
                HStack { title; Spacer(); navigation }
                rangePicker
            }
        }
    }

    private var title: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("time.title").font(.title2.bold())
            Text(mode.displaySubtitle(for: date)).foregroundStyle(.secondary).font(.callout)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private var rangePicker: some View {
        Picker("time.title", selection: $mode) {
            ForEach(DateRangeMode.allCases) { item in Text(item.titleKey).tag(item) }
        }
        .labelsHidden().pickerStyle(.segmented).frame(width: 210)
        .accessibilityIdentifier("time.range")
    }

    private var navigation: some View {
        HStack(spacing: 5) {
            Button { date = mode.date(byShifting: date, value: -1) } label: { Image(systemName: "chevron.left") }
                .accessibilityLabel(L("time.previous")).accessibilityIdentifier("time.previous")
            DatePicker("time.pick", selection: $date, displayedComponents: .date)
                .datePickerStyle(.field).labelsHidden().fixedSize().accessibilityIdentifier("time.date")
            Button { date = mode.date(byShifting: date, value: 1) } label: { Image(systemName: "chevron.right") }
                .accessibilityLabel(L("time.next")).accessibilityIdentifier("time.next")
            Button("time.now") { date = Date(); mode = .day }
                .accessibilityIdentifier("time.today")
            Button { load(checkpoint: true) } label: { Image(systemName: "arrow.clockwise") }
                .disabled(loader.loading).accessibilityLabel(L("actions.refresh"))
                .accessibilityIdentifier("time.refresh")
        }
        .controlSize(.small)
        .fixedSize()
    }

    private func breakdown(_ data: TimeEstimate) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 293), spacing: 14, alignment: .top)],
                  alignment: .leading, spacing: 14) {
            TimeActivityList(data: data) { showRecords(data, filter: .kind($0)) }
            TimeSubjectList(data: data, showAll: $showAll) { showRecords(data, filter: .subject($0)) }
        }
    }

    private var empty: some View {
        ContentUnavailableView {
            Label("time.empty", systemImage: "clock")
        } description: {
            Text(showingCurrentPeriod ? "time.empty.detail" : "time.empty.other")
        }
        .frame(maxWidth: .infinity, minHeight: 210)
        .accessibilityIdentifier("time.empty")
    }

    private var needsTitleGuidance: Bool {
        !appState.windowTitleCaptureEnabled || appState.windowTitleAllowedBundleIDs.isEmpty ||
            !appState.accessibilityAuthorized || appState.windowTitlePrivacyMode != .raw
    }

    private var trackingNotice: some View {
        HStack {
            Label(appState.trackingPaused ? "time.notice.paused" : "time.notice.disabled",
                  systemImage: "pause.circle").font(.callout)
            Spacer()
            Button("time.notice.idle") { AppWindowRouter.shared.open(.settings(.general)) }
        }
        .foregroundStyle(.secondary)
    }

    private var privacyNotice: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "lock.shield").font(.title3).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text("time.notice.titles").font(.subheadline.bold())
                Text("time.notice.detail").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button("time.notice.action") { AppWindowRouter.shared.open(.settings(.privacy)) }
                .accessibilityIdentifier("time.privacy")
        }
        .padding(.vertical, 5)
    }

    private func method(_ data: TimeEstimate) -> some View {
        DisclosureGroup {
            VStack(alignment: .leading, spacing: 8) {
                Text("time.method.explain")
                Text("time.method.context")
                Text("time.method.reading")
                Toggle("time.strict", isOn: $includeReading).accessibilityIdentifier("time.includeReading")
                Text("time.method.limit")
            }
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            .padding(.top, 6).frame(maxWidth: .infinity, alignment: .leading)
        } label: {
            HStack(spacing: 12) {
                Text("time.method").fontWeight(.medium)
                if data.reading > 0 {
                    Text(String(format: L("time.report.reading"), TimeText.duration(data.reading)))
                        .foregroundStyle(.secondary)
                }
                if data.contextual > 0 {
                    Text(String(format: L("time.report.context"), TimeText.duration(data.contextual)))
                        .foregroundStyle(.secondary)
                }
            }
        }
        .accessibilityIdentifier("time.method")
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

    private func rangeChanged() {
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

private enum TimeOverviewSheet: Identifiable {
    case records(TimeEstimate, TimeRecordFilter)
    case report(String)
    var id: String {
        switch self {
        case .records: return "records"
        case .report: return "report"
        }
    }
}
