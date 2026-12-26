import SwiftUI

extension TimeKind {
    @MainActor var tint: Color {
        switch self {
        case .study: return DesignSystem.Colors.adaptive(0x416ADB, 0x86A8FF)
        case .project: return DesignSystem.Colors.adaptive(0x248D84, 0x58C3B6)
        case .practice: return DesignSystem.Colors.adaptive(0x876BC2, 0xB89BEF)
        case .light: return DesignSystem.Colors.adaptive(0xD58B36, 0xF0AF5D)
        case .leisure: return DesignSystem.Colors.adaptive(0xD27266, 0xF18C82)
        case .other: return DesignSystem.Colors.adaptive(0x8492A9, 0x8997AC)
        case .idle: return DesignSystem.Colors.adaptive(0xCDD4DF, 0x596278)
        }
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
        let numeral = Font.system(size: size, weight: size > 36 ? .medium : .semibold, design: .rounded)
        let unit = Font.system(size: max(12, size * 0.39), weight: .medium)
        var result = AttributedString()
        var remaining = text[...]
        while let first = remaining.first {
            let number = first.isNumber
            let group = remaining.prefix { $0.isNumber == number }
            var run = AttributedString(String(group))
            run.font = number ? numeral : unit
            run.foregroundColor = number ? color : unitColor
            result.append(run)
            remaining.removeFirst(group.count)
        }
        return result
    }
}

struct InspectTimeButton: ButtonStyle {
    var tint = DesignSystem.Colors.accentSkyBlue

    func makeBody(configuration: Configuration) -> some View {
        HoverLabel(label: configuration.label, pressed: configuration.isPressed, tint: tint)
    }

    private struct HoverLabel: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let tint: Color
        @State private var hovering = false

        var body: some View {
            label
                .contentShape(Rectangle())
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(pressed ? 0.15 : hovering ? 0.085 : 0))
                        .padding(.horizontal, -6)
                        .padding(.vertical, -3)
                }
                .onHover { hovering = $0 }
        }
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
        VStack(alignment: .leading, spacing: 0) {
            metrics
                .padding(.top, 2)
                .padding(.bottom, compactHeight ? 15 : 20)
                .padding(.horizontal, -6)

            TimeTrend(data: data, mode: mode, plotHeight: compactHeight ? 86 : 98, drill: drill)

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
            .padding(.vertical, compactHeight ? 13 : 17)
            Rectangle().fill(DesignSystem.Colors.hairline).frame(height: 1)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 44) {
                    subjects.frame(minWidth: 264, idealWidth: 278, maxWidth: .infinity)
                    activities.frame(minWidth: 264, idealWidth: 278, maxWidth: .infinity)
                }
                VStack(alignment: .leading, spacing: 26) {
                    subjects
                    activities
                }
            }
            .padding(.top, compactHeight ? 15 : 20)
            .padding(.bottom, 6)
        }
        .foregroundStyle(DesignSystem.Colors.primaryText)
        .padding(.horizontal, 7)
    }

    private var subjects: some View {
        TimeSubjectList(data: data, showAll: $showAll, compact: compactHeight) { inspect(.subject($0)) }
    }

    private var activities: some View {
        TimeActivityList(data: data, compact: compactHeight, inspect: inspect)
    }

    private var metrics: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .lastTextBaseline, spacing: 34) {
                study.fixedSize().padding(.trailing, 12)
                projects.fixedSize()
                investment.fixedSize()
                Color.clear
                    .frame(minWidth: 144, maxWidth: .infinity)
                    .frame(height: 1)
                    .overlay(alignment: .bottomTrailing) {
                        DawnIllustration(bleedsToEdge: true)
                            .frame(height: 75)
                            .offset(y: compactHeight ? 26 : 30)
                    }
            }
            HStack(alignment: .lastTextBaseline, spacing: 22) {
                study.fixedSize()
                Spacer(minLength: 4)
                projects.fixedSize()
                investment.fixedSize()
            }
            VStack(alignment: .leading, spacing: 14) {
                study
                HStack(alignment: .top, spacing: 18) {
                    projects.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                    investment.frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 22)
        .padding(.vertical, compactHeight ? 14 : 18)
        .background(DesignSystem.Colors.horizon)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var study: some View {
        metric("time.learning", data.learning, "time.learning", .learning,
               leading: true)
    }

    private var projects: some View {
        metric("time.kind.project", data.seconds(.project), "time.project", .kind(.project))
    }

    private var investment: some View {
        metric("time.invested", data.invested, "time.invested", .invested)
    }

    private func metric(_ title: String, _ seconds: Int64, _ identifier: String, _ filter: TimeRecordFilter,
                        leading: Bool = false) -> some View {
        let text = TimeText.duration(seconds, compact: !leading)
        return Button { inspect(filter) } label: {
            VStack(alignment: .leading, spacing: leading ? 2 : 8) {
                HStack(spacing: 6) {
                    if leading { Image(systemName: "book") }
                    Text(L(title)).lineLimit(1).minimumScaleFactor(0.84)
                }
                .font(.system(size: leading ? 14 : 12, weight: .medium))
                .foregroundStyle(leading ? Color.white : Color.white.opacity(0.8))
                DurationLabel(seconds: seconds, size: leading ? 51 : 26, compact: !leading, color: .white, unitColor: .white.opacity(0.85))
            }
        }
        .buttonStyle(InspectTimeButton(tint: .white))
        .accessibilityLabel("\(L(title)), \(text)")
        .accessibilityIdentifier(identifier)
    }

    @ViewBuilder private func activityTotals(stacked: Bool = false) -> some View {
        total("time.active", data.active, .active, stacked: stacked)
        total("time.kind.idle", data.seconds(.idle), .kind(.idle), stacked: stacked)
        total("time.observed", data.observed, .all, stacked: stacked)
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
        .buttonStyle(.borderless)
        .foregroundStyle(DesignSystem.Colors.accentSkyBlue)
        .fixedSize()
    }

    private func total(_ title: LocalizedStringKey, _ seconds: Int64, _ filter: TimeRecordFilter,
                       stacked: Bool) -> some View {
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 3))
                             : AnyLayout(HStackLayout(spacing: 5))
        return Button { inspect(filter) } label: {
            layout {
                Text(title).foregroundStyle(DesignSystem.Colors.secondaryText)
                Text(TimeText.duration(seconds, compact: true)).fontWeight(.medium)
            }
            .font(DesignSystem.Typography.caption).monospacedDigit()
            .lineLimit(1).minimumScaleFactor(0.75)
        }
        .buttonStyle(InspectTimeButton())
        .fixedSize(horizontal: !stacked, vertical: true)
    }
}
