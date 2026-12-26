import SwiftUI

/// Each bar is an actual local hour, day or month, including empty periods.
/// Daily views always use a 60-minute scale. The rest share the largest bucket.
struct TimeTrend: View {
    let mode: DateRangeMode
    let buckets: [TimeBucket]
    let drill: (TimeBucket) -> Void
    private let axis: [String]
    private let fullLabels: [String]
    private let peak: Int64
    @State private var hovered: Date?

    init(data: TimeEstimate, mode: DateRangeMode, plotHeight: CGFloat, calendar: Calendar = .current,
         drill: @escaping (TimeBucket) -> Void) {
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

    private let plotHeight: CGFloat
    private let axisHeight: CGFloat = 23

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(DesignSystem.Typography.smallLabel)
                Spacer(minLength: 4)
                if let hovered, let index = buckets.firstIndex(where: { $0.date == hovered }) {
                    Text(label(index)).lineLimit(1).minimumScaleFactor(0.82)
                } else if mode == .day {
                    Text("time.axis.hour")
                } else {
                    Text(TimeText.duration(buckets.map(\.observed).max() ?? 0, compact: true))
                }
            }
            .font(DesignSystem.Typography.caption)
            .monospacedDigit()
            .foregroundStyle(DesignSystem.Colors.secondaryText)
            GeometryReader { proxy in
                let step = proxy.size.width / CGFloat(max(buckets.count, 1))
                let width = max(1, min(mode == .week ? 50 : 32, step * (mode == .day ? 0.69 : 0.64)))
                ZStack(alignment: .topLeading) {
                    grid
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(buckets.indices, id: \.self) { i in
                            column(i, step: step, width: width)
                        }
                    }
                }
            }
            .frame(height: plotHeight + axisHeight)
        }
    }

    private var grid: some View {
        VStack(spacing: 0) {
            Rectangle().fill(DesignSystem.Colors.hairline).frame(height: 1)
            Spacer()
            Rectangle().fill(DesignSystem.Colors.hairline).frame(height: 1)
            Spacer()
            Rectangle().fill(DesignSystem.Colors.separator).frame(height: 1)
        }
        .frame(height: plotHeight)
        .accessibilityHidden(true)
    }

    private func column(_ index: Int, step: CGFloat, width: CGFloat) -> some View {
        let bucket = buckets[index]
        let isHovered = hovered == bucket.date
        let height = plotHeight * CGFloat(bucket.observed) / CGFloat(peak)
        let radius = min(4, width / 4, height * 0.5)
        return Button { drill(bucket) } label: {
            VStack(spacing: 0) {
                VStack(spacing: 0) {
                    ForEach(TimeKind.allCases.reversed()) { kind in
                        if let seconds = bucket.byKind[kind], seconds > 0 {
                            TimeKindFill(kind: kind)
                                .frame(height: plotHeight * CGFloat(seconds) / CGFloat(peak))
                        }
                    }
                }
                .frame(width: width, height: height, alignment: .bottom)
                .clipShape(UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius))
                .frame(width: step, height: plotHeight, alignment: .bottom)
                .background {
                    if isHovered {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(DesignSystem.Colors.accentSkyBlue.opacity(0.10))
                    }
                }
                Color.clear.frame(width: step, height: axisHeight)
                    .overlay(alignment: .bottom) {
                        if showLabel(index) {
                            Text(axis[index])
                                .font(.system(size: 11, weight: isHovered ? .semibold : .regular))
                                .monospacedDigit()
                                .foregroundStyle(isHovered ? DesignSystem.Colors.accentSkyBlue : DesignSystem.Colors.mutedText)
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)
                                .frame(width: max(step, mode == .month ? 17 : 16))
                        }
                    }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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
            ? "\(L("time.observed")) \(TimeText.duration(value.observed, compact: true))"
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
