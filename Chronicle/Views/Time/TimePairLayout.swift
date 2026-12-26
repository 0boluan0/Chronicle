import SwiftUI

/// Measure the localised key before allocating the subject list. Give both
/// lists a full line in narrow windows. Keep the same controls and focus when
/// crossing the threshold, and share one rule between the two orientations.
struct TimePairLayout: Layout {
    let compact: Bool

    struct Frames {
        let size: CGSize
        let subjects: CGRect
        let rule: CGRect
        let activities: CGRect
    }

    static func frames(width: CGFloat, keyWidth: CGFloat, gap: CGFloat,
                       height: (CGFloat, CGFloat) -> (CGFloat, CGFloat)) -> Frames {
        let inline = width >= 260 + gap + keyWidth
        let room = width - gap
        let left = inline ? min(room * 0.52, room - keyWidth) : width
        let right = inline ? room - left : width
        let (a, b) = height(left, right)
        let total = inline ? max(a, b) : a + gap + b
        let rule = inline
            ? CGRect(x: (left + gap * 0.5).rounded(), y: 1, width: 1, height: max(0, total - 2))
            : CGRect(x: 0, y: (a + gap * 0.5).rounded(), width: width, height: 1)
        return Frames(size: CGSize(width: width, height: total),
                      subjects: CGRect(x: 0, y: 0, width: left, height: a), rule: rule,
                      activities: CGRect(x: inline ? left + gap : 0, y: inline ? 0 : a + gap,
                                         width: right, height: b))
    }

    private func frames(width: CGFloat?, views: Subviews) -> Frames {
        let gap: CGFloat = compact ? 44 : 54
        let key = max(252, views[2].sizeThatFits(.unspecified).width)
        let available = width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? (key + gap + 260)
        return Self.frames(width: available, keyWidth: key, gap: gap) { left, right in
            (views[0].sizeThatFits(.init(width: left, height: nil)).height,
             views[2].sizeThatFits(.init(width: right, height: nil)).height)
        }
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 3 else { return .zero }
        return frames(width: proposal.width, views: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 3 else { return }
        let layout = frames(width: bounds.width, views: subviews)
        for (view, frame) in zip(subviews, [layout.subjects, layout.rule, layout.activities]) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}
