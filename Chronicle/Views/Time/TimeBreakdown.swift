import SwiftUI

extension TimeKind {
    @MainActor var tint: Color {
        switch self {
        case .study: return .indigo
        case .project: return Color(red: 0.04, green: 0.62, blue: 0.56)
        case .practice: return .cyan
        case .light: return .orange
        case .leisure: return .pink
        case .other: return .secondary
        case .idle: return .secondary.opacity(0.4)
        }
    }
}

private extension View {
    func timePanel() -> some View {
        self.padding(17)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(DesignSystem.Colors.cardBackground, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.separator.opacity(0.45), lineWidth: 0.75))
    }
}

struct TimeHero: View {
    let data: TimeEstimate
    let mode: DateRangeMode
    let openEvidence: () -> Void
    let openReport: () -> Void
    let drill: (TimeBucket) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Label("time.invested", systemImage: "clock")
                    .foregroundStyle(.secondary).font(.headline)
                Spacer(minLength: 0)
                Button(action: openEvidence) {
                    Label("time.evidence", systemImage: "list.bullet")
                }
                .accessibilityIdentifier("time.records")
                Button(action: openReport) {
                    Label(mode == .week ? "time.report.week" : "time.report", systemImage: "doc.text")
                }
                .accessibilityIdentifier("time.report")
            }
            HStack(alignment: .lastTextBaseline, spacing: 18) {
                Text(TimeText.duration(data.invested))
                    .font(.system(size: 34, weight: .semibold, design: .rounded))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
                    .accessibilityIdentifier("time.invested")
                Spacer(minLength: 0)
                metric("time.learning", data.learning, "time.learning")
                metric("time.kind.project", data.seconds(.project), "time.project")
            }

            TimeTrend(data: data, mode: mode, drill: drill)
            Divider()
            HStack(spacing: 16) {
                item("time.active", data.active)
                item("time.kind.idle", data.seconds(.idle))
                Spacer(minLength: 0)
                item("time.observed", data.observed)
            }
            .font(.callout)
            .monospacedDigit()
        }
        .timePanel()
    }

    private func metric(_ title: LocalizedStringKey, _ seconds: Int64, _ identifier: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.callout).foregroundStyle(.secondary)
            Text(TimeText.duration(seconds, compact: true))
                .font(.system(size: 19, weight: .medium, design: .rounded)).monospacedDigit()
                .accessibilityIdentifier(identifier)
        }
        .lineLimit(1).minimumScaleFactor(0.76)
    }

    private func item(_ title: LocalizedStringKey, _ seconds: Int64) -> some View {
        HStack(spacing: 5) {
            Text(title).foregroundStyle(.secondary)
            Text(TimeText.duration(seconds, compact: true))
        }
        .lineLimit(1).minimumScaleFactor(0.75)
    }
}

/// Each bar is an actual local hour, day or month, including empty periods.
/// Daily views always use a 60-minute scale. The rest share the largest bucket.
private struct TimeTrend: View {
    let mode: DateRangeMode
    let buckets: [TimeBucket]
    let drill: (TimeBucket) -> Void
    private let axis: [String]
    private let fullLabels: [String]
    private let peak: Int64
    @State private var hovered: Date?

    init(data: TimeEstimate, mode: DateRangeMode, drill: @escaping (TimeBucket) -> Void) {
        self.mode = mode
        self.drill = drill
        let unit: Calendar.Component = mode == .day ? .hour : mode == .year ? .month : .day
        let values = data.buckets(by: unit)
        buckets = values
        peak = mode == .day ? 3_600 : max(values.map(\.observed).max() ?? 0, 1)
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        switch mode {
        case .day: formatter.dateFormat = "HH"
        case .week: formatter.setLocalizedDateFormatFromTemplate("EEE")
        case .month: formatter.dateFormat = "d"
        case .year: formatter.setLocalizedDateFormatFromTemplate("MMM")
        }
        axis = values.map { formatter.string(from: $0.date) }
        switch mode {
        case .day: formatter.timeStyle = .short
        case .week, .month: formatter.setLocalizedDateFormatFromTemplate("EEE MMM d")
        case .year: formatter.setLocalizedDateFormatFromTemplate("MMMM yyyy")
        }
        fullLabels = values.map { formatter.string(from: $0.date) }
    }

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                Text(title)
                Spacer()
                if let hovered, let index = buckets.firstIndex(where: { $0.date == hovered }) {
                    Text(label(index)).lineLimit(1).minimumScaleFactor(0.82)
                } else {
                    Text(TimeText.duration(peak, compact: true)).monospacedDigit()
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            HStack(alignment: .bottom, spacing: mode == .week ? 9 : 4) {
                ForEach(buckets.indices, id: \.self) { i in
                    let bucket = buckets[i]
                    Button { drill(bucket) } label: {
                        VStack(spacing: 6) {
                            GeometryReader { proxy in
                                VStack(spacing: 0) {
                                    Spacer(minLength: 0)
                                    ForEach(TimeKind.allCases.reversed()) { kind in
                                        let fraction = CGFloat(bucket.byKind[kind, default: 0]) / CGFloat(peak)
                                        Rectangle().fill(kind.tint).frame(height: proxy.size.height * fraction)
                                    }
                                }
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                                .background(.secondary.opacity(hovered == bucket.date ? 0.14 : 0.045))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                            }
                            .frame(height: 72)
                            Text(axis[i]).font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.65)
                                .opacity(showLabel(i) ? 1 : 0)
                                .frame(maxWidth: .infinity)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .onHover { inside in
                        if inside { hovered = bucket.date } else if hovered == bucket.date { hovered = nil }
                    }
                    .accessibilityLabel(label(i))
                    .accessibilityIdentifier("time.bucket.\(i)")
                    .help(tooltip(i))
                }
            }
        }
    }

    private var title: LocalizedStringKey {
        switch mode {
        case .day: return "time.range.hour"
        case .year: return "time.range.month"
        default: return "time.range.day"
        }
    }

    private func showLabel(_ index: Int) -> Bool {
        switch mode {
        case .day: return index.isMultiple(of: 3)
        case .month: return index.isMultiple(of: 5)
        default: return true
        }
    }

    private func label(_ index: Int) -> String {
        let value = buckets[index]
        let text = value.observed > 0
            ? "\(L("time.invested")) \(TimeText.duration(value.invested, compact: true))"
            : L("time.range.noData")
        return "\(fullLabels[index])  ·  \(text)"
    }

    private func tooltip(_ index: Int) -> String {
        var lines = [label(index)]
        for kind in TimeKind.allCases {
            if let seconds = buckets[index].byKind[kind], seconds > 0 {
                lines.append("\(TimeText.kind(kind))   \(TimeText.duration(seconds, compact: true))")
            }
        }
        return lines.joined(separator: "\n")
    }
}

struct TimeActivityList: View {
    let data: TimeEstimate
    let open: (TimeKind) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("time.breakdown").font(.headline)
                Spacer()
                Text("\(L("time.deep"))  \(TimeText.duration(data.deep, compact: true))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.bottom, 3)
            ForEach(TimeKind.allCases) { kind in
                let seconds = data.seconds(kind)
                Button { open(kind) } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3).fill(kind.tint).frame(width: 10, height: 10)
                        Text(TimeText.kind(kind)).lineLimit(1)
                        Spacer(minLength: 5)
                        Text(TimeText.duration(seconds, compact: true)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(seconds == 0)
                .accessibilityIdentifier("time.kind.\(kind.rawValue)")
            }
        }
        .timePanel()
    }
}

struct TimeSubjectList: View {
    let data: TimeEstimate
    @Binding var showAll: Bool
    let open: (TimeSubject) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("time.subjects").font(.headline)
                Spacer()
                if data.subjects.count > 5 {
                    Button(showAll ? L("time.subjects.less") : String(format: L("time.subjects.count"), data.subjects.count)) {
                        showAll.toggle()
                    }
                    .buttonStyle(.link).font(.caption)
                }
            }
            if data.subjects.isEmpty {
                Text("time.subjects.empty").foregroundStyle(.secondary).padding(.vertical)
            } else {
                ForEach(data.subjects.prefix(showAll ? data.subjects.count : 5)) { item in
                    Button { open(item.subject) } label: {
                        VStack(spacing: 5) {
                            HStack {
                                Text(TimeText.subject(item.subject)).lineLimit(1).truncationMode(.middle)
                                Spacer()
                                Text(TimeText.duration(item.seconds, compact: true)).monospacedDigit()
                                Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                            }
                            GeometryReader { geo in
                                Capsule().fill(.secondary.opacity(0.1))
                                    .overlay(alignment: .leading) {
                                        Capsule().fill(.indigo.opacity(0.68))
                                            .frame(width: geo.size.width * CGFloat(item.seconds) / CGFloat(max(data.invested, 1)))
                                    }
                            }.frame(height: 4)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(TimeText.subject(item.subject))
                    .accessibilityIdentifier("time.subject")
                }
            }
        }
        .timePanel()
    }
}
