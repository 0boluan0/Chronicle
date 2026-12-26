import SwiftUI

/// The course list and the activity key share a row only if the key can
/// keep every label and duration. Inside the key the dial has a square
/// proposal. Measure and place with the same width to avoid hiding the
/// last category behind the hourly chart when a column wraps.
struct TimePairLayout: Layout {
    enum Content { case panels, distribution }
    let content: Content
    let compact: Bool
    var shortKey = false

    struct Frames {
        let size: CGSize
        let first: CGRect
        let second: CGRect
    }

    private func frames(width: CGFloat?, views: Subviews) -> Frames {
        guard views.count == 2 else { return Frames(size: .zero, first: .zero, second: .zero) }
        let isDial = content == .distribution
        let gap: CGFloat = isDial ? 18 : compact ? 32 : 40
        let trailing = views[1].sizeThatFits(.unspecified)
        let minimumFirst = isDial ? max(shortKey ? 97 : 118, views[0].sizeThatFits(.unspecified).width) : 235
        let minimum = minimumFirst + gap + trailing.width
        let available = width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? minimum
        let sideBySide = available >= minimum
        let proposed = sideBySide ? available - gap - trailing.width : available
        let diameter: CGFloat = shortKey ? (compact ? 98 : 112) : (compact ? 150 : 166)
        let desired = isDial ? max(minimumFirst, diameter) : (available - gap) * 0.46
        let w1 = sideBySide || isDial ? min(max(minimumFirst, desired), proposed) : available
        let w2 = sideBySide ? available - w1 - gap : available
        let h1 = isDial ? w1 : views[0].sizeThatFits(.init(width: w1, height: nil)).height
        let h2 = views[1].sizeThatFits(.init(width: w2, height: nil)).height
        let nextY = h1 + (isDial ? 16 : 24)
        let total = sideBySide ? max(h1, h2) : nextY + h2
        let center = isDial && sideBySide
        let first = CGRect(x: sideBySide ? 0 : (available - w1) / 2, y: center ? (total - h1) / 2 : 0,
                           width: w1, height: h1)
        let second = CGRect(x: sideBySide ? w1 + gap : 0, y: sideBySide ? (center ? (total - h2) / 2 : 0) : nextY,
                            width: w2, height: h2)
        return Frames(size: CGSize(width: available, height: total), first: first, second: second)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        frames(width: proposal.width, views: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = frames(width: bounds.width, views: subviews)
        for (view, frame) in zip(subviews, [result.first, result.second]) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: .init(frame.size))
        }
    }
}
