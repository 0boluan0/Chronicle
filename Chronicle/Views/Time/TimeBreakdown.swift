import SwiftUI

extension TimeKind {
    @MainActor var tint: Color {
        switch self {
        case .study: return Color(red: 0.30, green: 0.53, blue: 1)
        case .project: return Color(red: 0.06, green: 0.69, blue: 0.61)
        case .practice: return Color(red: 0.63, green: 0.48, blue: 0.94)
        case .light: return Color(red: 0.94, green: 0.63, blue: 0.24)
        case .leisure: return Color(red: 0.94, green: 0.43, blue: 0.44)
        case .other: return .secondary
        case .idle: return .secondary.opacity(0.4)
        }
    }
}

private extension View {
    func timePanel(highlight: Bool = false) -> some View {
        self.padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(DesignSystem.Colors.cardBackground)
                    .overlay {
                        if highlight {
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .fill(LinearGradient(colors: [TimeKind.study.tint.opacity(0.10), .clear, .clear],
                                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                        }
                    }
            }
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(.separator.opacity(0.45), lineWidth: 0.75))
    }
}

private struct InspectTimeButton: ButtonStyle {
    @State private var hovering = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background {
                RoundedRectangle(cornerRadius: 7).fill(Color.primary.opacity(
                    configuration.isPressed ? 0.09 : hovering ? 0.045 : 0
                )).padding(-4)
            }
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

/// The same filters back each displayed subtotal and its inspectable evidence.
struct TimeBreakdown: View {
    let data: TimeEstimate
    let mode: DateRangeMode
    @Binding var showAll: Bool
    let inspect: (TimeRecordFilter) -> Void
    let openReport: () -> Void
    let drill: (TimeBucket) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 17) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 22) {
                        study
                        Spacer(minLength: 0)
                        projects
                        Divider().frame(height: 34)
                        investment
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    VStack(alignment: .leading, spacing: 14) {
                        study
                        HStack(alignment: .top, spacing: 14) {
                            projects.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                            investment.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                TimeTrend(data: data, mode: mode, drill: drill)
                Divider()
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 14) {
                        activityTotals()
                        Spacer(minLength: 0)
                        controls
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        ViewThatFits(in: .horizontal) {
                            HStack(spacing: 14) { activityTotals() }
                            HStack(alignment: .top, spacing: 10) { activityTotals(stacked: true) }
                        }
                        controls
                    }
                }
            }
            .timePanel(highlight: true)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 294), spacing: 14, alignment: .top)],
                      alignment: .leading, spacing: 14) {
                TimeSubjectList(data: data, showAll: $showAll) { inspect(.subject($0)) }
                TimeActivityList(data: data, inspect: inspect)
            }
        }
    }

    private var study: some View {
        metric("time.learning", data.learning, "time.learning", .learning, symbol: "book.fill",
               color: TimeKind.study.tint, leading: true)
    }

    private var projects: some View {
        metric("time.kind.project", data.seconds(.project), "time.project", .kind(.project),
               symbol: "hammer.fill", color: TimeKind.project.tint)
    }

    private var investment: some View {
        metric("time.invested", data.invested, "time.invested", .invested,
               symbol: "sum", color: .secondary)
    }

    private func metric(_ title: String, _ seconds: Int64, _ identifier: String, _ filter: TimeRecordFilter,
                        symbol: String, color: Color, leading: Bool = false) -> some View {
        let text = TimeText.duration(seconds, compact: !leading)
        return Button { inspect(filter) } label: {
            VStack(alignment: .leading, spacing: leading ? 4 : 7) {
                HStack(spacing: 6) {
                    Image(systemName: symbol).foregroundStyle(color)
                    Text(L(title)).fontWeight(.medium).foregroundStyle(.secondary)
                }
                .font(.callout)
                Text(text)
                    .font(.system(size: leading ? 38 : 23, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.64)
            }
        }
        .buttonStyle(InspectTimeButton())
        .accessibilityLabel("\(L(title)), \(text)")
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder private func activityTotals(stacked: Bool = false) -> some View {
        total("time.active", data.active, .active, stacked: stacked)
        total("time.kind.idle", data.seconds(.idle), .kind(.idle), stacked: stacked)
        total("time.observed", data.observed, .all, stacked: stacked)
    }

    private var controls: some View {
        HStack(spacing: 10) {
            Button { inspect(.all) } label: {
                Label("time.evidence", systemImage: "list.bullet")
            }
            .accessibilityIdentifier("time.records")
            Button(action: openReport) {
                Label(mode == .week ? "time.report.week" : "time.report", systemImage: "doc.text")
            }
            .accessibilityIdentifier("time.report")
        }
        .controlSize(.small)
        .fixedSize()
    }

    private func total(_ title: LocalizedStringKey, _ seconds: Int64, _ filter: TimeRecordFilter,
                       stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                             : AnyLayout(HStackLayout(spacing: 4))
        return Button { inspect(filter) } label: {
            layout {
                Text(title).foregroundStyle(.secondary)
                Text(TimeText.duration(seconds, compact: true)).fontWeight(.medium)
            }
            .font(.callout).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.75)
        }
        .buttonStyle(InspectTimeButton())
        .fixedSize(horizontal: !stacked, vertical: true)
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
                            .frame(height: 86)
                            Text(showLabel(i) ? axis[i] : " ").font(.caption2).foregroundStyle(.secondary)
                                .lineLimit(1).minimumScaleFactor(0.65)
                                .frame(minWidth: 0, maxWidth: .infinity)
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
    let inspect: (TimeRecordFilter) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("time.breakdown").font(.headline)
                Spacer()
                Button { inspect(.deep) } label: {
                    Text("\(L("time.deep"))  \(TimeText.duration(data.deep, compact: true))")
                        .font(.caption).foregroundStyle(.secondary)
                }
                .buttonStyle(InspectTimeButton())
            }
            .padding(.bottom, 3)
            ForEach(TimeKind.allCases) { kind in
                let seconds = data.seconds(kind)
                Button { inspect(.kind(kind)) } label: {
                    HStack(spacing: 8) {
                        RoundedRectangle(cornerRadius: 3).fill(kind.tint).frame(width: 10, height: 10)
                        Text(TimeText.kind(kind)).lineLimit(1)
                        Spacer(minLength: 5)
                        Text(TimeText.duration(seconds, compact: true)).monospacedDigit().fontWeight(.medium)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(InspectTimeButton())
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
                                Text(TimeText.duration(item.seconds, compact: true)).monospacedDigit().fontWeight(.medium)
                            }
                            GeometryReader { geo in
                                Capsule().fill(.secondary.opacity(0.1))
                                    .overlay(alignment: .leading) {
                                        HStack(spacing: 0) {
                                            ForEach(TimeKind.allCases.filter(\.isInvested)) { kind in
                                                let seconds = item.byKind[kind, default: 0]
                                                Rectangle().fill(kind.tint)
                                                    .frame(width: geo.size.width * CGFloat(seconds) / CGFloat(max(data.invested, 1)))
                                            }
                                        }
                                        .clipShape(Capsule())
                                    }
                            }.frame(height: 4)
                        }.contentShape(Rectangle())
                    }
                    .buttonStyle(InspectTimeButton())
                    .help(TimeText.subject(item.subject))
                    .accessibilityIdentifier("time.subject")
                }
            }
        }
        .timePanel()
    }
}
