import SwiftUI

/// Groups on a continuous page. Keep the controls that belong to a single
/// record together, with a single rule where a new topic starts.
struct JournalSection<Summary: View, Content: View>: View {
    let title: LocalizedStringKey
    let summary: Summary
    let content: Content

    init(title: LocalizedStringKey, @ViewBuilder summary: () -> Summary = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.summary = summary()
        self.content = content()
    }

    private var heading: some View {
        Text(title)
            .font(DesignSystem.Typography.panelTitle)
            .foregroundStyle(DesignSystem.Colors.primaryText)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Rectangle().fill(DesignSystem.Colors.hairline).frame(height: 1)
                .accessibilityHidden(true)
            if Summary.self == EmptyView.self {
                heading.padding(.top, 4)
            } else {
                AdaptiveRow(leadingWidth: 170, rowSpacing: 8) {
                    heading
                    MetadataLine(spacing: 16) { summary }
                }
                .padding(.top, 4)
            }
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Small reference counts stay next to the heading, leaving the actual
/// categories and actions in view. A label wraps with its value as one unit.
struct JournalCount: View {
    let title: LocalizedStringKey
    let value: String
    var tone: DesignSystem.StatusTone = .neutral

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(title)
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            Text(verbatim: value)
                .font(.system(size: 14, weight: .semibold).monospacedDigit())
                .foregroundStyle(tone == .neutral ? DesignSystem.Colors.primaryText : tone.color)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: value))
    }
}

/// The first two figures describe the same quantities in both work views.
/// Do not use session figures for a review that only contains notes.
struct SessionFigures: View {
    enum Context {
        case review(days: Int, notes: Int)
        case history(average: Int64, reviewed: Int)
    }
    let seconds: Int64
    let count: Int
    let context: Context

    var body: some View {
        SummaryGrid(minimum: 128) {
            duration("insights.work_blocks.metric.time", seconds)
            number("pending_review.metric.blocks", "\(count)")
            switch context {
            case .review(let days, let notes):
                number("pending_review.metric.days", "\(days)")
                number("pending_review.metric.notes", "\(notes)")
            case .history(let average, let reviewed):
                duration("insights.work_blocks.metric.average", average)
                number("insights.work_blocks.metric.reviewed", "\(reviewed)/\(count)")
            }
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(DesignSystem.Colors.hairline).frame(height: 1)
        }
    }

    private func duration(_ title: LocalizedStringKey, _ value: Int64) -> some View {
        column(title, reading: TimeText.duration(value)) {
            DurationLabel(seconds: value, size: 28, compact: true)
        }
    }

    private func number(_ title: LocalizedStringKey, _ text: String) -> some View {
        column(title, reading: text) {
            Text(verbatim: text)
                .font(.system(size: 28, weight: .medium, design: .serif).monospacedDigit())
                .foregroundStyle(DesignSystem.Colors.primaryText)
                .lineLimit(1).minimumScaleFactor(0.72)
        }
    }

    private func column(_ title: LocalizedStringKey, reading: String, @ViewBuilder value: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
            value()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(Text(verbatim: reading))
    }
}

/// Align dates between the overview's detail sheet and the timeline.
struct JournalDayHeading: View {
    let title: String

    var body: some View {
        HStack(spacing: 14) {
            Text(verbatim: title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Rectangle().fill(DesignSystem.Colors.hairline).frame(height: 1)
                .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}

/// A sequence of rows shares a single page. Only a highlighted row has a filled background.
struct JournalRow<Content: View>: View {
    var highlighted = false
    @ViewBuilder let content: () -> Content
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let rule = contrast == .increased ? DesignSystem.Colors.mutedText : DesignSystem.Colors.hairline
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 12)
            .background {
                if highlighted {
                    let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
                    shape.fill(DesignSystem.Colors.accentWash)
                    shape.strokeBorder(DesignSystem.Colors.accentSkyBlue, lineWidth: contrast == .increased ? 2 : 1)
                } else {
                    Rectangle().fill(rule).frame(height: 1)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
    }
}

/// Display the range and duration as a single unit wherever the session appears.
struct SessionTimeLabel: View {
    let range: String
    let seconds: Int64

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            DurationLabel(seconds: seconds, size: 16, compact: true)
                .accessibilityLabel(TimeText.duration(seconds, compact: true))
            Text(verbatim: range)
                .font(DesignSystem.Typography.caption.monospacedDigit())
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(width: 118, alignment: .leading)
    }
}

/// Keep each date, status and category intact when a column narrows.
/// The same subview is used at every width, including its accessibility identifier.
struct MetadataLine: Layout {
    var spacing: CGFloat = 12
    var lineSpacing: CGFloat = 5

    private func layout(width: CGFloat?, views: Subviews) -> (CGSize, [CGRect]) {
        let limit = width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? .infinity
        var frames: [CGRect] = []
        var x: CGFloat = 0
        var y: CGFloat = 0
        var height: CGFloat = 0
        var longest: CGFloat = 0
        for view in views {
            let ideal = view.sizeThatFits(.unspecified)
            if x > 0 && x + ideal.width > limit {
                y += height + lineSpacing
                x = 0
                height = 0
            }
            let size = ideal.width <= limit ? ideal : view.sizeThatFits(.init(width: limit, height: nil))
            frames.append(CGRect(x: x, y: y, width: size.width, height: size.height))
            longest = max(longest, x + size.width)
            height = max(height, size.height)
            x += size.width + spacing
        }
        return (CGSize(width: min(limit, longest), height: y + height), frames)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        layout(width: proposal.width, views: subviews).0
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let frames = layout(width: bounds.width, views: subviews).1
        for (frame, view) in zip(frames, subviews) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}

/// Note and review editors use the same surface and focus ring.
struct WritingPaper: ViewModifier {
    let focused: Bool
    var inset: CGFloat = 15
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
        let edge = contrast == .increased ? DesignSystem.Colors.mutedText : DesignSystem.Colors.separator
        content
            .padding(inset)
            .background(LakeScene.sky, in: shape)
            .overlay {
                shape.strokeBorder(focused ? DesignSystem.Colors.accentSkyBlue : edge,
                                   lineWidth: focused ? 1.5 : 0.8)
                    .allowsHitTesting(false)
            }
    }
}
