import SwiftUI

extension TimeKind {
    // Idle stays pale to separate it from unclassified activity. Its edge
    // remains legible on paper even without Increase Contrast.
    @MainActor var chartEdge: Color { self == .idle ? DesignSystem.Colors.mutedText : tint }

    @MainActor var tint: Color {
        switch self {
        case .study: return DesignSystem.Colors.adaptive(0x416ADB, 0x86A8FF)
        case .project: return DesignSystem.Colors.adaptive(0x248D84, 0x58C3B6)
        case .practice: return DesignSystem.Colors.adaptive(0x876BC2, 0xB89BEF)
        case .light: return DesignSystem.Colors.adaptive(0xC67B27, 0xF0AF5D)
        case .leisure: return DesignSystem.Colors.adaptive(0xD27266, 0xF18C82)
        case .other: return DesignSystem.Colors.adaptive(0x8492A9, 0x8997AC)
        case .idle: return DesignSystem.Colors.adaptive(0xC4CEDD, 0x636E86)
        }
    }
}

/// Use the same marks in the chart, subject bars, record list and legend.
/// The macOS setting keeps the regular appearance clean for everyone else.
struct TimeKindFill: View {
    @Environment(\.accessibilityDifferentiateWithoutColor) private var differentiate
    @Environment(\.colorSchemeContrast) private var contrast
    let kind: TimeKind

    var body: some View {
        Rectangle().fill(kind.tint)
            .overlay {
                if differentiate { TimeKindPattern(kind: kind) }
                if contrast == .increased || differentiate {
                    Rectangle().strokeBorder(DesignSystem.Colors.primaryText.opacity(0.7), lineWidth: 1)
                } else if kind == .idle {
                    Rectangle().strokeBorder(kind.chartEdge, lineWidth: 1)
                }
            }
            .accessibilityHidden(true)
    }
}

struct TimeKindMark: View {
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
        let numeral = Font.system(size: size, weight: size > 36 ? .medium : .semibold, design: size > 36 ? .serif : .default)
        let unit = Font.system(size: max(12, size * 0.32), weight: .medium)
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

    var body: some View {
        VStack(alignment: .leading, spacing: compactHeight ? 20 : 26) {
            metrics
            TimePairLayout(content: .panels, compact: compactHeight) {
                subjects
                activities
            }
            .padding(.horizontal, 5)
            VStack(spacing: compactHeight ? 14 : 18) {
                Rectangle().fill(DesignSystem.Colors.hairline).frame(height: 1)
                TimeTrend(data: data, mode: mode, plotHeight: compactHeight ? 78 : 94,
                          inspect: inspect, openReport: openReport, drill: drill)
            }
            .padding(.horizontal, 5)
        }
        .padding(.bottom, 7)
        .foregroundStyle(DesignSystem.Colors.primaryText)
        .padding(.horizontal, 2)
    }

    private var subjects: some View {
        TimeSubjectList(data: data, showAll: $showAll, compact: compactHeight) { inspect(.subject($0)) }
    }

    private var activities: some View {
        TimeActivityList(data: data, compact: compactHeight, inspect: inspect)
    }

    private var metrics: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                study().fixedSize()
                Rectangle().fill(DesignSystem.Colors.primaryText.opacity(0.13))
                    .frame(width: 1, height: 57)
                    .padding(.horizontal, compactHeight ? 21 : 27)
                summaries
                LakeScene()
                    .frame(minWidth: 206, idealWidth: 210)
                    .frame(height: compactHeight ? 116 : 132)
            }
            .padding(.leading, 22)

            HStack(spacing: 0) {
                VStack(alignment: .leading, spacing: 10) {
                    study()
                    smallSummaries
                }.fixedSize()
                LakeScene().frame(minWidth: 238, idealWidth: 240).frame(height: 164)
            }
            .padding(.leading, 20)

            // Keep the two smaller numbers in the margin below the picture.
            // Long annual totals still have the full-width text-only layout.
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 0) {
                    study(size: 46).fixedSize()
                    LakeScene()
                        .frame(minWidth: 148, idealWidth: 150)
                        .frame(height: 94)
                        .mask {
                            LinearGradient(stops: [
                                .init(color: .white, location: 0.74),
                                .init(color: .clear, location: 1)
                            ], startPoint: .top, endPoint: .bottom)
                        }
                }
                HStack(spacing: 16) {
                    secondary(stacked: true, expanded: true)
                }
                .padding(.trailing, 16)
                .padding(.bottom, 16)
            }
            .padding(.leading, 18)

            HStack(spacing: 0) {
                study().fixedSize()
                Spacer(minLength: 20)
                summaries
            }
            .padding(20)

            VStack(alignment: .leading, spacing: 14) {
                study()
                smallSummaries
            }
            .padding(18)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LakeScene.sky)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func study(size: CGFloat? = nil) -> some View {
        Button { inspect(.learning) } label: {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("time.learning")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(DesignSystem.Colors.primaryText)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .accessibilityHidden(true)
                }
                DurationLabel(seconds: data.learning, size: size ?? (compactHeight ? 50 : 57))
            }
        }
        .buttonStyle(SubtleButtonStyle())
        .accessibilityLabel("\(L("time.learning")), \(TimeText.duration(data.learning))")
        .accessibilityIdentifier("time.learning")
    }

    private var summaries: some View {
        VStack(alignment: .leading, spacing: 10) {
            secondary(stacked: false)
        }.fixedSize()
    }

    private var smallSummaries: some View {
        HStack(alignment: .top, spacing: 24) {
            secondary(stacked: true)
        }
    }

    @ViewBuilder private func secondary(stacked: Bool, expanded: Bool = false) -> some View {
        metric("time.kind.project", data.seconds(.project), "time.project", .kind(.project), stacked: stacked)
            .frame(maxWidth: expanded ? .infinity : nil, alignment: .leading)
        metric("time.invested", data.invested, "time.invested", .invested, stacked: stacked)
            .frame(maxWidth: expanded ? .infinity : nil, alignment: .leading)
    }

    private func metric(_ title: String, _ seconds: Int64, _ identifier: String,
                        _ filter: TimeRecordFilter, stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 4))
                             : AnyLayout(HStackLayout(alignment: .firstTextBaseline, spacing: 12))
        return Button { inspect(filter) } label: {
            layout {
                Text(L(title))
                    .font(DesignSystem.Typography.smallLabel)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .fixedSize()
                    .frame(width: stacked ? nil : 96, alignment: .leading)
                DurationLabel(seconds: seconds, size: stacked ? 17 : 19, compact: true)
            }
        }
        .buttonStyle(SubtleButtonStyle())
        .accessibilityLabel("\(L(title)), \(TimeText.duration(seconds, compact: true))")
        .accessibilityIdentifier(identifier)
    }
}
