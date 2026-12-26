import SwiftUI

/// Same visual anchor as the open overview, sized for a menu bar window.
/// Text determines the width available to the illustration.
struct MenuStudySummary: View {
    let learning: Int64?
    @State private var hovering = false

    var body: some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 5) {
                Text("time.popover")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .lineLimit(1).minimumScaleFactor(0.87)
                if let learning {
                    DurationLabel(seconds: learning, size: 33, color: .white, unitColor: .white.opacity(0.86))
                } else {
                    Text("time.open").font(DesignSystem.Typography.panelTitle)
                }
            }
            .frame(minHeight: 60, alignment: .leading)
            .layoutPriority(1)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .semibold))
                .frame(minWidth: 68, maxWidth: .infinity, alignment: .trailing)
                .frame(height: 60, alignment: .top)
                .padding(.top, 2)
                .overlay(alignment: .bottomTrailing) {
                    DawnIllustration(bleedsToEdge: true).frame(height: 52).offset(y: 14)
                }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(DesignSystem.Colors.horizon)
        .overlay(Color.white.opacity(hovering ? 0.055 : 0))
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }
}
