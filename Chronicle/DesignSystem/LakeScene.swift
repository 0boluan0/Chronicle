import SwiftUI

/// The illustration occupies its own column. Its leading edge fades to a
/// solid colour so names and figures never have to compete with the picture.
struct LakeScene: View {
    static let sky = DesignSystem.Colors.adaptive(0xFAF6EE, 0x102341)

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let width = min(max(size.width, size.height * 3), size.height * 3.54)
            Image("Lake")
                .resizable()
                .interpolation(.high)
                .frame(width: width, height: width / 3)
                .frame(width: min(width, size.width), height: size.height, alignment: .trailing)
                .clipped()
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .white.opacity(0.35), location: 0.16),
                        .init(color: .white, location: 0.43)
                    ], startPoint: .leading, endPoint: .trailing)
                }
                .frame(width: size.width, height: size.height, alignment: .trailing)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
