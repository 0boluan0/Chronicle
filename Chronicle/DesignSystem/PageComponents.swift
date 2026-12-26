import SwiftUI

/// Draw the original artwork inside the journal. The application icon
/// supplied by macOS may include an additional system plate and margin.
struct JournalMark: View {
    let side: CGFloat
    private static let image = Bundle.main.url(forResource: "Journal", withExtension: "icns")
        .flatMap { NSImage(contentsOf: $0) } ?? NSApp.applicationIconImage ?? NSImage()

    var body: some View {
        Image(nsImage: Self.image)
            .resizable()
            .interpolation(.high)
            .scaledToFit()
            .frame(width: side, height: side)
            .accessibilityHidden(true)
    }
}

struct SidebarIdentity<Detail: View>: View {
    @ViewBuilder let detail: () -> Detail

    var body: some View {
        HStack(spacing: 9) {
            JournalMark(side: 39)
            VStack(alignment: .leading, spacing: 3) {
                Text("app.name").font(DesignSystem.Typography.wordmark)
                detail().font(DesignSystem.Typography.caption)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 15)
        .padding(.top, 10)
        .padding(.bottom, 16)
        .accessibilityElement(children: .combine)
    }
}

struct RecordingStatus: View {
    let title: String
    let color: Color

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
                .accessibilityHidden(true)
            Text(verbatim: title)
                .font(DesignSystem.Typography.caption)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
        }
    }
}

struct PageHeading: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(DesignSystem.Typography.pageTitle)
                .foregroundStyle(DesignSystem.Colors.primaryText)
                .accessibilityAddTraits(.isHeader)
            Text(detail)
                .font(.body)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Keep the same native text field and first responder when tools wrap to a new line.
struct AdaptiveRow: Layout {
    var leadingWidth: CGFloat
    var spacing: CGFloat = 12
    var rowSpacing: CGFloat = 10
    var alignTop = false
    /// A sidebar takes this width next to the editor and the entire row beneath it.
    /// Other trailing controls keep their intrinsic width.
    var sidebarWidth: CGFloat?

    private struct Arrangement {
        let size: CGSize
        let leading: CGRect
        let trailing: CGRect
    }

    private func arrange(_ width: CGFloat?, _ views: Subviews) -> Arrangement {
        guard views.count == 2 else {
            let size = views.first?.sizeThatFits(.init(width: width, height: nil)) ?? .zero
            return Arrangement(size: size, leading: CGRect(origin: .zero, size: size), trailing: .zero)
        }
        let toolsWidth = sidebarWidth ?? views[1].sizeThatFits(.unspecified).width
        let minimum = leadingWidth + spacing + toolsWidth
        let available = width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? minimum
        let fits = available >= minimum
        let leftWidth = fits ? available - spacing - toolsWidth : available
        let rightWidth = !fits && sidebarWidth != nil ? available : min(toolsWidth, available)
        let left = views[0].sizeThatFits(.init(width: leftWidth, height: nil))
        let right = views[1].sizeThatFits(.init(width: rightWidth, height: nil))
        let height = fits ? max(left.height, right.height) : left.height + rowSpacing + right.height
        let leading = CGRect(x: 0, y: fits && !alignTop ? (height - left.height) / 2 : 0,
                             width: leftWidth, height: left.height)
        let trailing = CGRect(x: fits ? available - rightWidth : 0,
                              y: fits ? (alignTop ? 0 : (height - right.height) / 2) : left.height + rowSpacing,
                              width: rightWidth, height: right.height)
        return Arrangement(size: CGSize(width: available, height: height), leading: leading, trailing: trailing)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(bounds.width, subviews)
        for (view, frame) in zip(subviews, [result.leading, result.trailing]) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                       anchor: .topLeading, proposal: ProposedViewSize(frame.size))
        }
    }
}

/// Each illustration has a clear margin inside its own quarter of the asset.
/// Clip before drawing so the surrounding paper follows the window appearance.
enum JournalVignette: CaseIterable {
    case notebook, watch, postcards, telescope
    case compass, lock, index, lighthouse

    private var sheet: String {
        switch self {
        case .notebook, .watch, .postcards, .telescope: "Vignettes"
        case .compass, .lock, .index, .lighthouse: "Navigation"
        }
    }

    private var corner: Alignment {
        switch self {
        case .notebook, .compass: .topLeading
        case .watch, .lock: .topTrailing
        case .postcards, .index: .bottomLeading
        case .telescope, .lighthouse: .bottomTrailing
        }
    }

    func image(side: CGFloat) -> some View {
        Image(sheet)
            .resizable()
            .interpolation(.high)
            .frame(width: 2 * side, height: 2 * side)
            .frame(width: side, height: side, alignment: corner)
            .clipped()
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

struct PagePlaceholder: View {
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let icon: String
    var tone: DesignSystem.StatusTone = .info
    var vignette: JournalVignette?
    var compact = false

    var body: some View {
        VStack(spacing: compact ? 6 : 9) {
            if let vignette {
                vignette.image(side: compact ? 76 : 112)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 25, weight: .medium))
                    .foregroundStyle(tone.color)
                    .frame(width: 56, height: 56)
                    .background(tone.color.opacity(0.085), in: Circle())
                    .padding(.bottom, 4)
                    .accessibilityHidden(true)
            }
            HStack(spacing: 7) {
                if vignette != nil && tone == .warning {
                    Image(systemName: icon)
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(tone.color)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.system(size: compact ? 17 : 20, weight: .semibold, design: .serif))
                    .foregroundStyle(DesignSystem.Colors.primaryText)
                    .accessibilityAddTraits(.isHeader)
            }
            Text(detail)
                .font(.body)
                .lineSpacing(3)
                .foregroundStyle(DesignSystem.Colors.secondaryText)
                .frame(maxWidth: 354)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity)
    }
}

struct PageSearchField: View {
    let title: LocalizedStringKey
    @Binding var query: String
    let fieldID: String
    var clearID: String?
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(DesignSystem.Colors.mutedText)
                .accessibilityHidden(true)
            TextField(title, text: $query)
                .textFieldStyle(.plain)
                .focused($focused)
                .accessibilityIdentifier(fieldID)
            if let clearID, !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    query = ""
                    focused = true
                } label: {
                    Image(systemName: "xmark.circle.fill").frame(width: 20, height: 22)
                }
                    .buttonStyle(.plain)
                    .foregroundStyle(DesignSystem.Colors.secondaryText)
                    .help(L("actions.clear_search"))
                    .accessibilityLabel(L("actions.clear_search"))
                    .accessibilityIdentifier(clearID)
            }
        }
        .padding(.horizontal, 9)
        .frame(height: 30)
        .background(DesignSystem.Colors.inset, in: RoundedRectangle(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(focused ? DesignSystem.Colors.accentSkyBlue : DesignSystem.Colors.hairline,
                              lineWidth: focused ? 1.5 : 1)
                .allowsHitTesting(false)
        }
    }
}

/// A row of four metrics becomes two even rows instead of a row of three and an orphan.
struct SummaryGrid: Layout {
    var minimum: CGFloat = 132
    var spacing: CGFloat = 16

    private func metrics(width: CGFloat?, views: Subviews) -> (size: CGSize, cell: CGSize, columns: Int) {
        guard !views.isEmpty else { return (.zero, .zero, 1) }
        let available = width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? (minimum + spacing) * CGFloat(views.count) - spacing
        var columns = views.count
        while columns > 1 && CGFloat(columns) * (minimum + spacing) > available + spacing {
            columns = columns.isMultiple(of: 2) ? columns / 2 : 1
        }
        let columnWidth = max(0, (available + spacing) / CGFloat(columns) - spacing)
        let proposal = ProposedViewSize(width: columnWidth, height: nil)
        let height = views.map { $0.sizeThatFits(proposal).height }.max() ?? 0
        let rows = CGFloat(views.count / columns)
        return (CGSize(width: available, height: (height + spacing) * rows - spacing),
                CGSize(width: columnWidth, height: height), columns)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        metrics(width: proposal.width, views: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let layout = metrics(width: bounds.width, views: subviews)
        for (index, item) in subviews.enumerated() {
            let x = bounds.minX + CGFloat(index % layout.columns) * (layout.cell.width + spacing)
            let y = bounds.minY + CGFloat(index / layout.columns) * (layout.cell.height + spacing)
            item.place(at: CGPoint(x: x, y: y), anchor: .topLeading, proposal: ProposedViewSize(layout.cell))
        }
    }
}

struct SubtleButtonStyle: ButtonStyle {
    var tint = DesignSystem.Colors.accentSkyBlue
    var horizontalInset: CGFloat = 2

    func makeBody(configuration: Configuration) -> some View {
        HoverLabel(label: configuration.label, pressed: configuration.isPressed, tint: tint,
                   horizontalInset: horizontalInset)
    }

    private struct HoverLabel: View {
        let label: ButtonStyleConfiguration.Label
        let pressed: Bool
        let tint: Color
        let horizontalInset: CGFloat
        @State private var hovering = false
        @Environment(\.isEnabled) private var enabled
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            // Keep the ink inside the hit target even while the tint animates.
            // The outer spacing lets labels align with the surrounding type.
            label
                .padding(.horizontal, horizontalInset)
                .padding(.vertical, 3)
                .background {
                    let visible = enabled && (pressed || hovering)
                    let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                    shape.fill(tint.opacity(visible ? (pressed ? 0.16 : 0.085) : 0))
                        .overlay {
                            if visible && contrast == .increased {
                                shape.strokeBorder(tint, lineWidth: 1)
                            }
                        }
                        .animation(reduceMotion || pressed ? nil : .easeOut(duration: 0.12), value: visible)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                .contentShape([.interaction, .accessibility], Rectangle())
                .opacity(enabled ? 1 : 0.5)
                .onHover { hovering = $0 }
                .padding(.horizontal, -horizontalInset)
                .padding(.vertical, -3)
        }
    }
}
