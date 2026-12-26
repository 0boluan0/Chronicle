import SwiftUI

/// Use the same landscape, type and reading order as the overview, with
/// a quiet area for the full two-digit hour and minute label.
struct MenuStudySummary: View {
    let learning: Int64?
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 5) {
                    Text("time.popover")
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.88)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(DesignSystem.Colors.secondaryText)
                        .accessibilityHidden(true)
                }
                if let learning {
                    DurationLabel(seconds: learning, size: 38)
                } else {
                    Text("time.open")
                        .font(.system(size: 15, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.86)
                }
            }
            .layoutPriority(1)
            LakeScene().frame(minWidth: 134, maxWidth: .infinity).frame(height: 88)
        }
        .foregroundStyle(DesignSystem.Colors.primaryText)
        .padding(.leading, 16)
        .background(LakeScene.sky)
        .overlay(DesignSystem.Colors.accentSkyBlue.opacity(hovering ? 0.07 : 0))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
