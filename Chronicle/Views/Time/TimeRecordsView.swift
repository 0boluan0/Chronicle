import SwiftUI

enum TimeRecordFilter {
    case all, active, learning, invested, deep
    case kind(TimeKind)
    case subject(TimeSubject)
    case hour(Date)

    var title: String {
        switch self {
        case .all: return L("time.evidence.all")
        case .active: return L("time.active")
        case .learning: return L("time.learning")
        case .invested: return L("time.invested")
        case .deep: return L("time.deep")
        case .kind(let kind): return TimeText.kind(kind)
        case .subject(let subject): return TimeText.subject(subject)
        case .hour(let date):
            let formatter = AppLanguageManager.shared.makeDateFormatter()
            formatter.setLocalizedDateFormatFromTemplate("MMM d HH:mm")
            return TimeText.instant(date, using: formatter)
        }
    }

    func match(_ item: TimeSlice) -> TimeSlice? {
        switch self {
        case .all: return item
        case .active: return item.label.kind != .idle ? item : nil
        case .learning: return item.label.kind.isLearning ? item : nil
        case .invested: return item.label.kind.isInvested ? item : nil
        case .deep: return item.label.kind == .study || item.label.kind == .project ? item : nil
        case .kind(let kind): return item.label.kind == kind ? item : nil
        case .subject(let subject):
            return item.label.kind.isInvested && item.label.subject == subject ? item : nil
        case .hour(let date):
            guard let interval = Calendar.current.dateInterval(of: .hour, for: date) else { return nil }
            let start = max(item.start, Int64(interval.start.timeIntervalSince1970))
            let end = min(item.end, Int64(interval.end.timeIntervalSince1970))
            guard start < end else { return nil }
            return TimeSlice(source: item.source, start: start, end: end, label: item.label)
        }
    }
}

struct TimeRecordsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var limit = 100
    @State private var editing: TimeSlice?
    private let title: String
    private let records: [TimeSlice]
    private let checkpoint: Int64?
    private let clock: TimeRecordClock
    private let selectedKind: TimeKind?

    init(data: TimeEstimate, filter: TimeRecordFilter) {
        records = data.slices.reversed().compactMap(filter.match)
        checkpoint = data.reviewCheckpoint
        title = filter.title
        if case let .kind(kind) = filter { selectedKind = kind } else { selectedKind = nil }
        clock = TimeRecordClock(locale: AppLanguageManager.shared.currentLocale)
    }

    private var matches: [TimeSlice] {
        let text = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty { return records }
        return records.filter {
            $0.source.appName.localizedCaseInsensitiveContains(text) ||
            TimeText.subject($0.label.subject).localizedCaseInsensitiveContains(text) ||
            TimeClassifier.readable($0.source.windowTitle)?.localizedCaseInsensitiveContains(text) == true
        }
    }

    var body: some View {
        let rows = matches
        let total = rows.reduce(0) { $0 + $1.seconds }
        let days = TimeRecordDay.group(rows.prefix(limit), calendar: clock.calendar)
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 14) {
                Text(verbatim: title)
                    .font(DesignSystem.Typography.title)
                    .lineLimit(1).truncationMode(.middle)
                    .help(title).accessibilityAddTraits(.isHeader)
                DurationLabel(seconds: total, size: 21,
                              color: DesignSystem.Colors.accentSkyBlue)
                    .fixedSize()
                    .accessibilityLabel(Text(verbatim: TimeText.duration(total)))
                    .accessibilityIdentifier("time.records.duration")
                Spacer(minLength: 0)
                Button("time.evidence.done") { dismiss() }
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("time.records.done")
            }
            PageSearchField(title: "time.evidence.search", query: $query, fieldID: "time.records.search")
                .onChange(of: query) { _, _ in limit = 100 }
            if rows.isEmpty {
                ContentUnavailableView("time.evidence.none", systemImage: "magnifyingglass")
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(days) { day in
                            Section {
                                ForEach(day.rows) { item in
                                    record(item, last: item.id == day.rows.last?.id)
                                }
                            } header: {
                                dayHeading(day.id)
                            }
                        }
                        if rows.count > limit {
                            Button("time.evidence.more") { limit += 100 }
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 10)
                        }
                    }
                    .padding(.trailing, 8)
                }
            }
        }
        .padding(22).frame(minWidth: 530, idealWidth: 660, minHeight: 380, idealHeight: 510)
        .background(DesignSystem.Colors.paper)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("time.records.page")
        .sheet(item: $editing) { item in
            TimeCorrectionView(item: item) { dismiss() }
        }
    }

    private func dayHeading(_ day: Date) -> some View {
        JournalDayHeading(title: clock.dayTitle(day))
            .padding(.top, 4)
            .padding(.bottom, 18)
    }

    private func record(_ item: TimeSlice, last: Bool) -> some View {
        let kind = item.label.kind
        let stamps = clock.stamps(for: item)
        let rawTitle = TimeClassifier.readable(item.source.windowTitle)
        let name = recordName(item, title: rawTitle)
        return HStack(alignment: .top, spacing: 13) {
            VStack(alignment: .trailing, spacing: 5) {
                Text(stamps.start).fontWeight(.medium).foregroundStyle(DesignSystem.Colors.primaryText)
                Text(stamps.end).foregroundStyle(DesignSystem.Colors.secondaryText)
            }
            .font(.system(size: 13).monospacedDigit())
            .multilineTextAlignment(.trailing)
            .fixedSize(horizontal: false, vertical: true)
            .frame(width: 89, alignment: .trailing)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(String(format: L("time.evidence.interval"), stamps.start, stamps.end))

            TimeKindMark(kind: kind)
                .frame(width: 17, height: 18)
                .frame(maxHeight: .infinity, alignment: .top)
                .background {
                    if !last {
                        Rectangle().fill(DesignSystem.Colors.hairline)
                            .frame(width: 1)
                            .padding(.top, 21).padding(.bottom, -14)
                    }
                }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: name)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                    .lineLimit(2).truncationMode(.middle)
                    .help(name)
                    .textSelection(.enabled)
                Text(verbatim: metadata(item))
                    .font(DesignSystem.Typography.caption)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
                if let title = rawTitle, title != name {
                    Text(verbatim: title)
                        .lineLimit(2).truncationMode(.middle)
                        .textSelection(.enabled)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .help(title)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                DurationLabel(seconds: item.seconds, size: 17, compact: true)
                if let checkpoint, item.source.startTime < checkpoint {
                    Text("time.evidence.reviewed").font(DesignSystem.Typography.caption)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                } else if !item.source.isIdle {
                    Button("time.evidence.correct") { editing = item }
                        .buttonStyle(.link)
                        .accessibilityHint(Text(verbatim: name))
                        .accessibilityIdentifier("time.records.correct")
                }
            }
            .fixedSize()
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.bottom, last ? 21 : 26)
    }

    /// If a recognised topic and the window title differ only in case, keep
    /// the original title selectable once. Never recase a custom name.
    private func recordName(_ item: TimeSlice, title: String?) -> String {
        if item.label.kind == .idle { return TimeText.kind(.idle) }
        let name = TimeText.subject(item.label.subject)
        guard case .topic = item.label.subject, let title,
              title.caseInsensitiveCompare(name) == .orderedSame else { return name }
        return title
    }

    private func metadata(_ item: TimeSlice) -> String {
        let kind = TimeText.kind(item.label.kind)
        var parts = [String]()
        if !item.source.isIdle, item.source.appName != TimeText.subject(item.label.subject) {
            parts.append(item.source.appName)
        }
        if item.label.kind != .idle, item.label.kind != selectedKind { parts.append(kind) }
        parts.append(TimeText.reason(item.label.basis))
        return parts.joined(separator: " · ")
    }
}

private struct TimeCorrectionView: View {
    @Environment(\.dismiss) private var dismiss
    let item: TimeSlice
    let onSave: () -> Void
    @State private var kind: TimeKind
    @State private var subject: String
    @State private var remember = false
    @State private var saving = false
    @State private var error: String?

    init(item: TimeSlice, onSave: @escaping () -> Void) {
        self.item = item
        self.onSave = onSave
        _kind = State(initialValue: item.label.kind)
        _subject = State(initialValue: TimeText.subject(item.label.subject))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("time.evidence.edit")
                .font(DesignSystem.Typography.title)
                .foregroundStyle(DesignSystem.Colors.primaryText)
                .accessibilityAddTraits(.isHeader)
            VStack(alignment: .leading, spacing: 6) {
                Label {
                    Text(verbatim: item.source.appName).font(.body.weight(.medium))
                } icon: {
                    Image(systemName: "macwindow").foregroundStyle(DesignSystem.Colors.secondaryText)
                }
                if let title = TimeClassifier.readable(item.source.windowTitle) {
                    Text(verbatim: title)
                        .lineLimit(3).truncationMode(.middle).textSelection(.enabled)
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 10))
            if item.start != item.source.startTime || item.end != item.source.endTime {
                Label("time.evidence.coverage", systemImage: "exclamationmark.triangle").foregroundStyle(DesignSystem.Colors.caution)
            }
            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 13) {
                GridRow {
                    Text("time.evidence.kind").fontWeight(.medium)
                    Picker("time.evidence.kind", selection: $kind) {
                        ForEach(TimeKind.allCases.filter { $0 != .idle }) { kind in
                            Text(TimeText.kind(kind)).tag(kind)
                        }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .accessibilityIdentifier("time.correction.kind")
                }
                GridRow {
                    Text("time.evidence.subject").fontWeight(.medium)
                    TextField("time.evidence.example", text: $subject)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityLabel(L("time.evidence.subject"))
                        .accessibilityIdentifier("time.correction.subject")
                }
            }
            .padding(.vertical, 5)
            if let title = item.source.windowTitle, TimeClassifier.readable(title) == title {
                VStack(alignment: .leading, spacing: 4) {
                    Toggle("time.evidence.repeat", isOn: $remember).accessibilityIdentifier("time.correction.remember")
                    Text("time.evidence.repeat.detail")
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .font(DesignSystem.Typography.caption)
                        .lineSpacing(2).padding(.leading, 20)
                }
            }
            if let error { Text(error).foregroundStyle(DesignSystem.Colors.danger) }
            Divider()
            HStack {
                if item.source.userTagOverrideId != nil {
                    Button("time.evidence.undo") { save(.automatic) }
                }
                Spacer()
                Button("actions.cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(saving ? "time.evidence.working" : "time.evidence.save") {
                    save(.set(kind, subject, remember: remember))
                }
                .keyboardShortcut(.defaultAction).accessibilityIdentifier("time.correction.save")
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(22).frame(width: 470)
        .background(DesignSystem.Colors.paper)
        .disabled(saving)
        .interactiveDismissDisabled(saving)
    }

    private func save(_ edit: TimeCorrection) {
        saving = true
        error = nil
        DatabaseService.shared.correctTime(item.source, edit: edit) { result in
            DispatchQueue.main.async {
                saving = false
                switch result {
                case .success:
                    NotificationCenter.default.post(name: .chronicleTaggingSetupDidChange, object: nil)
                    dismiss()
                    DispatchQueue.main.async { onSave() }
                case .failure(let cause):
                    switch cause as? TimeCorrectionError {
                    case .stale: error = L("time.evidence.stale")
                    case .invalid: error = L("time.evidence.invalid")
                    case .frozen: error = L("time.evidence.frozen")
                    case .conflictingRule: error = L("time.evidence.conflict")
                    case nil: error = L("time.evidence.failure")
                    }
                }
            }
        }
    }
}

struct TimeReportView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied: Bool?
    @State private var includeAll = false
    let data: TimeEstimate
    let dateLabel: String
    let mode: DateRangeMode

    var body: some View {
        let text = TimeText.report(data, dateLabel: dateLabel, mode: mode, includeAll: includeAll)
        VStack(alignment: .leading, spacing: 14) {
            Text(mode == .week ? "time.report.week" : "time.report")
                .font(DesignSystem.Typography.title)
                .accessibilityAddTraits(.isHeader)
            Toggle("time.report.includeAll", isOn: $includeAll)
                .onChange(of: includeAll) { _, _ in copied = nil }
                .accessibilityIdentifier("time.report.includeAll")
            ScrollView {
                Text(TimeReportTypography.style(text))
                    .accessibilityValue(Text(verbatim: text))
                    .font(.body.monospacedDigit())
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                    .lineSpacing(5).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(19)
                    .accessibilityIdentifier("time.report.body")
            }
            .background(DesignSystem.Colors.paper, in: RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(DesignSystem.Colors.hairline))
            Label("time.report.details", systemImage: "lock")
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                if let copied {
                    Text(copied ? "time.report.copied" : "time.report.failed")
                        .foregroundStyle(copied ? DesignSystem.Colors.positive : DesignSystem.Colors.danger)
                }
                Spacer()
                Button("time.evidence.done") { dismiss() }.keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("time.report.done")
                Button("time.report.copy") { copied = ClipboardService.copy(text) }
                    .keyboardShortcut(.defaultAction).accessibilityIdentifier("time.report.copy")
            }
        }
        .padding(22).frame(minWidth: 490, idealWidth: 580, minHeight: 360, idealHeight: 510)
        .background(DesignSystem.Colors.background)
    }
}

/// Only annotate the exact string shown in the preview. Selection,
/// VoiceOver and the clipboard all receive the same characters.
enum TimeReportTypography {
    static func style(_ text: String) -> AttributedString {
        let headings = Set(["time.breakdown", "time.subjects", "time.report.day", "time.report.month"].map(L))
        var result = AttributedString()
        for (index, line) in text.components(separatedBy: "\n").enumerated() {
            if index != 0 { result.append(AttributedString("\n")) }
            var run = AttributedString(line)
            if index == 0 {
                run.font = .system(size: 18, weight: .semibold)
            } else if index == 1 {
                run.font = DesignSystem.Typography.caption
                run.foregroundColor = DesignSystem.Colors.secondaryText
            } else if headings.contains(line) {
                run.font = DesignSystem.Typography.sectionHeader
                run.foregroundColor = DesignSystem.Colors.accentSkyBlue
            }
            result.append(run)
        }
        return result
    }
}
