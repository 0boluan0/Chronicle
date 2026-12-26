import SwiftUI

/// The sky in the print is transparent. Keep the sun circular and place
/// the visible horizon against the lower edge or centre it in empty states.
struct DawnIllustration: View {
    var bleedsToEdge = false

    var body: some View {
        GeometryReader { geo in
            let height = geo.size.height
            let space = geo.size.width
            let width = bleedsToEdge ? min((space + 30) * 1.22, height * 6.6) : min(space, height * 4.5)
            Image("Dawn")
                .resizable()
                .interpolation(.high)
                .frame(width: width, height: width * (778 / 2021))
                .position(x: bleedsToEdge ? space + 26 - width * 0.34 : space / 2,
                          y: bleedsToEdge ? height - width * 0.146 : height / 2 - width * 0.068)
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}
