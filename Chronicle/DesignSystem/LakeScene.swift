import SwiftUI

/// The red sail sits at 56% of the painting. Keep it inside the illustration
/// column even on a short menu row. The artwork never receives pointer events.
struct LakeScene: View {
    static let sky = DesignSystem.Colors.adaptive(0xFBF6EE, 0x10223C)
    static let aspect: CGFloat = 2_046 / 769
    var panorama = false
    var softEdge = false

    var body: some View {
        GeometryReader { proxy in
            let box = proxy.size
            let width = min(box.width * 1.46, (box.height + (panorama ? 46 : 4)) * Self.aspect)
            let height = width / Self.aspect
            let visible = min(box.width, width)
            Image("Lake")
                .resizable()
                .interpolation(.high)
                .frame(width: width, height: height)
                .frame(width: visible, height: height, alignment: .trailing)
                .clipped()
                .mask {
                    LinearGradient(stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .white.opacity(0.27), location: 0.12),
                        .init(color: .white, location: 0.34),
                        .init(color: .white, location: 0.87),
                        .init(color: softEdge ? .clear : .white, location: 1)
                    ], startPoint: .leading, endPoint: .trailing)
                }
                .mask {
                    LinearGradient(stops: [
                        .init(color: panorama ? .clear : .white, location: 0),
                        .init(color: .white, location: 0.16),
                        .init(color: .white, location: 0.73),
                        .init(color: panorama ? .clear : .white, location: 1)
                    ], startPoint: .top, endPoint: .bottom)
                }
                .position(x: box.width - visible / 2, y: box.height / 2)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
