import SwiftUI

/// Each bar is an actual local hour, day or month, including empty periods.
/// Daily views always use a 60-minute scale. The rest share the largest bucket.
struct TimeTrend: View {
    let mode: DateRangeMode
    private let data: TimeEstimate
    private let inspect: (TimeRecordFilter) -> Void
    private let openReport: () -> Void
    let buckets: [TimeBucket]
    let drill: (TimeBucket) -> Void
    private let axis: [String]
    private let fullLabels: [String]
    private let peak: Int64
    @State private var hovered: Date?
    @State private var overTotals = false
    @FocusState private var keyboardBucket: Date?

    init(data: TimeEstimate, mode: DateRangeMode, plotHeight: CGFloat, calendar: Calendar = .current,
         inspect: @escaping (TimeRecordFilter) -> Void, openReport: @escaping () -> Void,
         drill: @escaping (TimeBucket) -> Void) {
        self.data = data
        self.inspect = inspect
        self.openReport = openReport
        self.mode = mode
        self.plotHeight = plotHeight
        self.drill = drill
        let unit: Calendar.Component = mode == .day ? .hour : mode == .year ? .month : .day
        let values = data.buckets(by: unit, calendar: calendar)
        buckets = values
        peak = mode == .day ? 3_600 : max(values.map(\.observed).max() ?? 0, 1)
        let formatter = AppLanguageManager.shared.makeDateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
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
        fullLabels = values.map {
            mode == .day ? TimeText.instant($0.date, using: formatter) : formatter.string(from: $0.date)
        }
    }

    enum Mark: Equatable {
        case empty
        case trace
        case bar(CGFloat)
    }

    /// A point marks presence when a proportional column would disappear.
    /// Never change the domain or inflate the duration to a minimum bar.
    static func mark(seconds: Int64, peak: Int64, height: CGFloat) -> Mark {
        guard seconds > 0, peak > 0, height > 0 else { return .empty }
        let scaled = height * CGFloat(seconds) / CGFloat(peak)
        return scaled < 2 ? .trace : .bar(scaled)
    }

    private let plotHeight: CGFloat
    private let axisHeight: CGFloat = 23

    var body: some View {
        VStack(alignment: .leading, spacing: 17) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 16) {
                    heading
                    readout.frame(minWidth: 215, idealWidth: 224, maxWidth: .infinity, alignment: .leading)
                    controls
                }
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        heading
                        Spacer(minLength: 0)
                        controls
                    }
                    readout
                }
                VStack(alignment: .leading, spacing: 10) {
                    heading
                    readout
                    controls
                }
            }
            HStack(alignment: .top, spacing: 10) {
                GeometryReader { proxy in
                    let step = proxy.size.width / CGFloat(max(buckets.count, 1))
                    let width = max(1, min(mode == .week ? 46 : 32, step * (mode == .day ? 0.62 : 0.59)))
                    ZStack(alignment: .topLeading) {
                        grid
                        HStack(alignment: .bottom, spacing: 0) {
                            ForEach(buckets.indices, id: \.self) { i in
                                column(i, step: step, width: width)
                            }
                        }
                    }
                }
                scale
            }
            .frame(height: plotHeight + axisHeight)
        }
    }

    private var heading: some View {
        Text(title)
            .font(DesignSystem.Typography.panelTitle)
            .foregroundStyle(DesignSystem.Colors.primaryText)
            .accessibilityAddTraits(.isHeader)
            .fixedSize()
    }

    private var readout: some View {
        let hoveredIndex = (hovered ?? keyboardBucket).flatMap { date in buckets.firstIndex { $0.date == date } }
        return activityTotals
            .frame(maxWidth: .infinity, alignment: .leading)
            .overlay(alignment: .leading) {
                if let hoveredIndex, !overTotals {
                    ViewThatFits(in: .horizontal) {
                        Text(verbatim: label(hoveredIndex)).fixedSize()
                        Text(verbatim: label(hoveredIndex, concise: true)).lineLimit(1).minimumScaleFactor(0.86)
                    }
                    .font(DesignSystem.Typography.caption.monospacedDigit())
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .background(DesignSystem.Colors.paper)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            // A focused hour can outlive its sheet. Reveal both buttons
            // before the pointer reaches them again.
            .onHover { overTotals = $0 }
    }

    /// Daily bars have a fixed, exact half-hour line. Other maxima can be uneven.
    private var scale: some View {
        VStack(alignment: .trailing, spacing: 0) {
            Text(mode == .day ? L("time.axis.hour") : TimeText.duration(peak, compact: true))
            Spacer(minLength: 0)
            if mode == .day {
                Text(TimeText.duration(1_800))
                Spacer(minLength: 0)
            }
            Text("0")
        }
        .font(.system(size: 11).monospacedDigit())
        .foregroundStyle(DesignSystem.Colors.mutedText)
        .fixedSize(horizontal: true, vertical: false)
        .frame(height: plotHeight + 14).offset(y: -7)
        .accessibilityHidden(true)
    }

    private var activityTotals: some View {
        HStack(spacing: 16) {
            total("time.active", data.active, .active)
            total("time.kind.idle", data.seconds(.idle), .kind(.idle))
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button { inspect(.all) } label: {
                Label("time.evidence", systemImage: "list.bullet")
            }
            .accessibilityIdentifier("time.records")
            Button(action: openReport) {
                Label(mode == .week ? "time.report.week" : "time.report", systemImage: "doc.text")
            }
            .accessibilityIdentifier("time.report")
        }
        .font(DesignSystem.Typography.smallLabel)
        .buttonStyle(SubtleButtonStyle(horizontalInset: 6))
        .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
        .fixedSize()
    }

    private func total(_ title: LocalizedStringKey, _ seconds: Int64, _ filter: TimeRecordFilter) -> some View {
        Button { inspect(filter) } label: {
            HStack(spacing: 6) {
                Text(title).foregroundStyle(DesignSystem.Colors.secondaryText)
                Text(TimeText.duration(seconds, compact: true)).fontWeight(.semibold)
            }
            .font(DesignSystem.Typography.caption.monospacedDigit())
            .lineLimit(1)
        }
        .buttonStyle(SubtleButtonStyle(horizontalInset: 6))
        .modifier(TimeEmphasisSource(filter: filter, available: seconds > 0))
        .fixedSize()
    }

    private var grid: some View {
        Canvas { context, size in
            for fraction in [0.0, 0.5, 1.0] {
                let baseline = fraction == 1
                let y = fraction * (size.height - 1) + 0.5
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y))
                line.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(line, with: .color(baseline ? DesignSystem.Colors.separator : DesignSystem.Colors.separator.opacity(0.85)),
                               style: StrokeStyle(lineWidth: 1, dash: baseline ? [] : [2, 4]))
            }
        }
        .frame(height: plotHeight)
        .accessibilityHidden(true)
    }

    @ViewBuilder private func ink(_ bucket: TimeBucket, width: CGFloat) -> some View {
        switch Self.mark(seconds: bucket.observed, peak: peak, height: plotHeight) {
        case .empty:
            Color.clear.frame(width: width, height: 0)
        case .trace:
            let kind = TimeKind.allCases.max { bucket.byKind[$0, default: 0] < bucket.byKind[$1, default: 0] }
            if let kind {
                TimeKindFill(kind: kind)
                    .frame(width: 5, height: 5)
                    .clipShape(Circle())
                    .overlay { Circle().strokeBorder(kind.chartEdge, lineWidth: 1) }
            }
        case .bar(let height):
            let radius = min(5, width / 3, height / 2)
            VStack(spacing: 0) {
                layers(in: bucket)
            }
            .frame(width: width, height: height, alignment: .bottom)
            .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius))
        }
    }

    private func layers(in bucket: TimeBucket) -> some View {
        ForEach(TimeKind.allCases.reversed()) { kind in
            if let seconds = bucket.byKind[kind], seconds > 0 {
                TimeKindFill(kind: kind)
                    .frame(height: plotHeight * CGFloat(seconds) / CGFloat(peak))
            }
        }
    }

    private func column(_ index: Int, step: CGFloat, width: CGFloat) -> some View {
        let bucket = buckets[index]
        let isHovered = (hovered ?? keyboardBucket) == bucket.date
        return Button { drill(bucket) } label: {
            VStack(spacing: 0) {
                ink(bucket, width: width)
                    .frame(width: step, height: plotHeight, alignment: .bottom)
                    .background {
                        if isHovered {
                            RoundedRectangle(cornerRadius: 5, style: .continuous)
                                .fill(DesignSystem.Colors.accentSkyBlue.opacity(0.10))
                        }
                    }
                Color.clear.frame(width: step, height: axisHeight)
                    .overlay(alignment: .bottom) {
                        if showLabel(index, step: step) {
                            Text(axis[index])
                                .font(.system(size: 11.5, weight: isHovered ? .semibold : .regular))
                                .monospacedDigit()
                                .foregroundStyle(isHovered ? DesignSystem.Colors.accentSkyBlue : DesignSystem.Colors.mutedText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)
                                .frame(width: max(step, mode == .year ? 27 : 17))
                        }
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($keyboardBucket, equals: bucket.date)
        .onHover { inside in
            if inside { hovered = bucket.date } else if hovered == bucket.date { hovered = nil }
        }
        .accessibilityLabel(tooltip(index))
        .accessibilityIdentifier("time.bucket.\(index)")
        .help(tooltip(index))
    }

    private var title: LocalizedStringKey {
        switch mode {
        case .day: return "time.range.hour"
        case .year: return "time.range.month"
        default: return "time.range.day"
        }
    }

    private func showLabel(_ index: Int, step: CGFloat) -> Bool {
        switch mode {
        case .day: return index.isMultiple(of: 3)
        case .month: return index.isMultiple(of: 5)
        // Keep November and December from touching on a narrow annual plot.
        // Every month retains its full hover text and accessibility label.
        case .year: return step >= 29 || index.isMultiple(of: 2)
        default: return true
        }
    }

    private func label(_ index: Int, concise: Bool = false) -> String {
        let value = buckets[index]
        let duration = TimeText.duration(value.observed, compact: true)
        let text = value.observed > 0
            ? (concise ? duration : "\(L("time.observed")) \(duration)")
            : L("time.range.noData")
        return "\(fullLabels[index])  ·  \(text)"
    }

    func tooltip(_ index: Int) -> String {
        let bucket = buckets[index]
        var lines = [label(index)]
        if bucket.invested > 0 && bucket.invested < bucket.observed {
            lines.append("\(L("time.invested")) \(TimeText.duration(bucket.invested, compact: true))")
        }
        for kind in TimeKind.allCases {
            if let seconds = bucket.byKind[kind], seconds > 0 {
                lines.append("\(TimeText.kind(kind))   \(TimeText.duration(seconds, compact: true))")
            }
        }
        return lines.joined(separator: "\n")
    }
}
