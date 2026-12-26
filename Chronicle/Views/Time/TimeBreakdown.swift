import SwiftUI

extension TimeKind {
    // Idle stays pale to separate it from unclassified activity. Its edge
    // remains legible on paper even without Increase Contrast.
    @MainActor var chartEdge: Color { self == .idle ? DesignSystem.Colors.mutedText : tint }

    @MainActor var tint: Color {
        switch self {
        case .study: return DesignSystem.Colors.adaptive(0x356BDF, 0x82A9FF)
        case .project: return DesignSystem.Colors.adaptive(0x168C80, 0x4ECDC0)
        case .practice: return DesignSystem.Colors.adaptive(0x8563C7, 0xB79AFF)
        case .light: return DesignSystem.Colors.adaptive(0xC77916, 0xFFC060)
        case .leisure: return DesignSystem.Colors.adaptive(0xD26A59, 0xFF9082)
        case .other: return DesignSystem.Colors.adaptive(0x8491A6, 0x8C9BB3)
        case .idle: return DesignSystem.Colors.adaptive(0xC4CEDD, 0x636E86)
        }
    }
}

/// Use the same marks in the chart, subject bars, record list and legend.
/// The macOS setting keeps the regular appearance clean for everyone else.
struct TimeKindFill: View {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(TimeEmphasis.self) private var emphasis: TimeEmphasis?
    let kind: TimeKind

    var body: some View {
        let state = emphasis?.state(for: kind) ?? .normal
        let outlined = contrast == .increased || differentiate
        Rectangle().fill(kind.tint)
            .overlay {
                if differentiate { TimeKindPattern(kind: kind) }
                if outlined {
                    let selected = state == .selected
                    Rectangle().strokeBorder(DesignSystem.Colors.primaryText.opacity(selected ? 1 : 0.7),
                                             lineWidth: selected ? 2 : 1)
                } else if kind == .idle {
                    Rectangle().strokeBorder(kind.chartEdge, lineWidth: 1)
                }
            }
            .opacity(state == .secondary && !outlined ? 0.26 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: state)
            .accessibilityHidden(true)
    }
}

struct TimeKindMark: View {
    @Environment(TimeEmphasis.self) private var emphasis: TimeEmphasis?
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast
    let kind: TimeKind

    var body: some View {
        let width: CGFloat = differentiate ? 17 : 9
        let height: CGFloat = differentiate ? 14 : 9
        let shape = RoundedRectangle(cornerRadius: differentiate ? 3 : 5)
        TimeKindFill(kind: kind)
            .frame(width: width, height: height)
            .clipShape(shape)
            .overlay {
                if contrast == .increased || differentiate {
                    shape.strokeBorder(DesignSystem.Colors.primaryText, lineWidth: 1)
                } else if kind == .idle {
                    shape.strokeBorder(kind.chartEdge, lineWidth: 1)
                }
                if emphasis?.state(for: kind) == .selected {
                    shape.stroke(kind.chartEdge, lineWidth: 1).padding(-2.5)
                }
            }
    }
}

struct TimeKindPattern: View {
    @Environment(\.colorScheme) private var scheme
    let kind: TimeKind

    var body: some View {
        Canvas { context, size in
            guard kind != .study, size.width > 0, size.height > 0 else { return }
            let ink: Color = scheme == .dark || kind == .idle ? .black : .white
            let pitch: CGFloat = 6
            var marks = Path()
            switch kind {
            case .study:
                break // Solid
            case .practice:
                for y in stride(from: 2.5, to: size.height, by: pitch) {
                    for x in stride(from: 2.5, to: size.width, by: pitch) {
                        marks.addEllipse(in: CGRect(x: x - 1.1, y: y - 1.1, width: 2.2, height: 2.2))
                    }
                }
                context.fill(marks, with: .color(ink.opacity(0.9)))
                return
            case .light, .leisure, .other:
                if kind != .leisure {
                    for x in stride(from: 3, to: size.width, by: pitch) {
                        marks.move(to: CGPoint(x: x, y: 0))
                        marks.addLine(to: CGPoint(x: x, y: size.height))
                    }
                }
                if kind != .light {
                    for y in stride(from: 3, to: size.height, by: pitch) {
                        marks.move(to: CGPoint(x: 0, y: y))
                        marks.addLine(to: CGPoint(x: size.width, y: y))
                    }
                }
            case .project, .idle:
                let rising = kind == .project
                for x in stride(from: -size.height, to: size.width, by: pitch) {
                    marks.move(to: CGPoint(x: x, y: rising ? size.height : 0))
                    marks.addLine(to: CGPoint(x: x + size.height, y: rising ? 0 : size.height))
                }
            }
            context.stroke(marks, with: .color(ink.opacity(0.8)), lineWidth: 1.3)
        }
        .clipped()
        .allowsHitTesting(false)
    }
}

/// Numbers share a baseline with their units. Both use the same localised
/// string as the plain-text report and the control's accessibility label.
struct DurationLabel: View {
    let seconds: Int64
    let size: CGFloat
    var compact = false
    var color = DesignSystem.Colors.primaryText
    var unitColor = DesignSystem.Colors.secondaryText

    var body: some View {
        Text(attributed)
            .lineLimit(1)
            .minimumScaleFactor(0.68)
            .monospacedDigit()
    }

    private var attributed: AttributedString {
        let text = TimeText.duration(seconds, compact: compact)
        let numeral = Font.system(size: size, weight: size >= 28 ? .medium : .semibold, design: size >= 28 ? .serif : .default)
        let unit = Font.system(size: max(12, size * 0.30), weight: .medium)
        var result = AttributedString()
        var remaining = text[...]
        while let first = remaining.first {
            let number = first.isNumber
            let group = remaining.prefix { $0.isNumber == number }
            var run = AttributedString(String(group))
            if !number && first.isLetter && size >= 16 { result.append(AttributedString("\u{2009}")) }
            run.font = number ? numeral : unit
            run.foregroundColor = number ? color : unitColor
            result.append(run)
            remaining.removeFirst(group.count)
        }
        return result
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
    var compactHeight = false

    enum Edge { case page, window }
    var edge: Edge = .page

    var body: some View {
        VStack(alignment: .leading, spacing: compactHeight ? 22 : 30) {
            metrics
            TimeTrend(data: data, mode: mode, plotHeight: compactHeight ? 72 : 90,
                      inspect: inspect, openReport: openReport, drill: drill)
            TimePairLayout(compact: compactHeight) {
                TimeSubjectList(data: data, showAll: $showAll, compact: compactHeight) { inspect(.subject($0)) }
                Rectangle().fill(DesignSystem.Colors.hairline).accessibilityHidden(true)
                TimeActivityList(data: data, compact: compactHeight, inspect: inspect)
            }
        }
        .foregroundStyle(DesignSystem.Colors.primaryText)
        .padding(.horizontal, 5)
        .padding(.bottom, compactHeight ? 15 : 24)
    }

    /// Negotiate the complete text first. Only the free right hand margin
    /// is painted. A long period or a small window can take back that space.
    private var metrics: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: compactHeight ? 7 : 12) {
                    study(size: compactHeight ? 64 : 72)
                    subtotals
                }
                .fixedSize()
                lake(minimum: 225)
            }

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 0) {
                    study(size: 51).fixedSize()
                    lake(minimum: 138)
                }
                subtotals.fixedSize()
            }

            VStack(alignment: .leading, spacing: 9) {
                study(size: 50)
                ViewThatFits(in: .horizontal) {
                    subtotals
                    VStack(alignment: .leading, spacing: 8) {
                        project
                        invested
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, compactHeight ? 7 : 10)
    }

    private func lake(minimum: CGFloat) -> some View {
        Color.clear
            .frame(minWidth: minimum, idealWidth: minimum, maxWidth: .infinity, maxHeight: .infinity)
            .overlay {
                LakeScene(panorama: true, softEdge: edge == .page)
                    // Keep the fade out of the totals row when the picture
                    // shares just the first line with the study duration.
                    .padding(.bottom, minimum < 200 ? 21 : 0)
                    .padding(.leading, minimum < 200 ? 0 : -12)
                    .padding(.trailing, edge == .window ? -29 : 0)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private func study(size: CGFloat) -> some View {
        Button { inspect(.learning) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 7) {
                    Text("time.learning")
                        .font(.system(size: 16, weight: .semibold))
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .accessibilityHidden(true)
                }
                DurationLabel(seconds: data.learning, size: size, unitColor: DesignSystem.Colors.primaryText)
            }
        }
        .buttonStyle(SubtleButtonStyle(horizontalInset: 6))
        .modifier(TimeEmphasisSource(filter: .learning, available: data.learning > 0))
        .accessibilityLabel("\(L("time.learning")), \(TimeText.duration(data.learning))")
        .accessibilityIdentifier("time.learning")
    }

    private var subtotals: some View {
        HStack(alignment: .center, spacing: 16) {
            project
            Rectangle().fill(DesignSystem.Colors.separator).frame(width: 1, height: 16)
            invested
        }
    }

    private var project: some View {
        metric("time.kind.project", data.seconds(.project), "time.project", .kind(.project))
    }

    private var invested: some View {
        metric("time.invested", data.invested, "time.invested", .invested, shortTitle: "time.combined.short")
    }

    private func metric(_ title: String, _ seconds: Int64, _ identifier: String,
                        _ filter: TimeRecordFilter, shortTitle: String? = nil) -> some View {
        Button { inspect(filter) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(L(shortTitle ?? title))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                DurationLabel(seconds: seconds, size: 17, compact: true)
            }
            .fixedSize()
        }
        .buttonStyle(SubtleButtonStyle(horizontalInset: 6))
        .modifier(TimeEmphasisSource(filter: filter, available: seconds > 0))
        .help(L(title))
        .accessibilityLabel("\(L(title)), \(TimeText.duration(seconds, compact: true))")
        .accessibilityIdentifier(identifier)
    }
}
