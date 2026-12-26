import SwiftUI

/// Reserve the longest duration first. The lake can flow right to the
/// popover edge, but can never form a backdrop for the elapsed time.
struct MenuStudySummary: View {
    let learning: Int64?
    var bleed: CGFloat = 0
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 6) {
                    Text("time.popover")
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .offset(x: hovering && !reduceMotion ? 2 : 0)
                        .accessibilityHidden(true)
                }
                .foregroundStyle(hovering ? DesignSystem.Colors.accentSkyBlue : DesignSystem.Colors.secondaryText)
                if let learning {
                    DurationLabel(seconds: learning, size: 43)
                        .contentTransition(reduceMotion ? .identity : .numericText(value: Double(learning)))
                } else {
                    Text("time.open")
                        .font(.system(size: 16, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.85)
                        .frame(minHeight: 44)
                }
            }
            .layoutPriority(1)
            LakeScene(panorama: true, softEdge: bleed == 0)
                .padding(.trailing, -bleed)
                .frame(minWidth: 122, maxWidth: .infinity)
                .allowsHitTesting(false)
        }
        .frame(height: 96)
        .foregroundStyle(DesignSystem.Colors.primaryText)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: hovering)
    }
}
