import SwiftUI

/// Both sidebars are destinations, not multiselect lists. Send arrow keys
/// through the same departure checks as clicks; a cancelled navigation must
/// leave the original selection, edited text and keyboard focus in place.
struct JournalSidebar<Item: Hashable & Identifiable, Content: View>: View {
    let items: [Item]
    let selected: Item
    let navigate: (Item) -> Void
    let identifier: (Item) -> String
    var startsGroup: (Item) -> Bool = { _ in false }
    @ViewBuilder let label: (Item) -> Content
    @FocusState private var focus: Item?

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(items) { item in
                        if startsGroup(item) {
                            Divider()
                                .padding(.horizontal, 11)
                                .padding(.vertical, 8)
                                .accessibilityHidden(true)
                        }
                        Button { navigate(item) } label: {
                            label(item)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(DestinationStyle(selected: selected == item))
                        .accessibilityIdentifier(identifier(item))
                        .accessibilityAddTraits(selected == item ? [.isSelected] : [])
                        .focused($focus, equals: item)
                        .onMoveCommand { direction in
                            guard let index = items.firstIndex(of: item),
                                  direction == .up || direction == .down else { return }
                            let next = index + (direction == .up ? -1 : 1)
                            guard items.indices.contains(next) else { return }
                            navigate(items[next])
                        }
                        .id(item.id)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 12)
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: selected, initial: true) { _, selection in
                if focus != nil { focus = selection }
                scroll.scrollTo(selection.id)
            }
        }
    }

    private struct DestinationStyle: ButtonStyle {
        let selected: Bool
        @Environment(\.isEnabled) private var enabled
        @Environment(\.colorSchemeContrast) private var contrast
        @Environment(\.accessibilityDifferentiateWithoutColor) private var patterns

        func makeBody(configuration: Configuration) -> some View {
            let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
            let color = DesignSystem.Colors.accentSkyBlue
            return configuration.label
                .foregroundStyle(selected ? color : DesignSystem.Colors.primaryText)
                .padding(.horizontal, 11)
                .padding(.vertical, 10)
                .background {
                    if selected {
                        shape.fill(DesignSystem.Colors.accentWash)
                        shape.fill(color.opacity(configuration.isPressed ? 0.18 : 0.035))
                        if patterns || contrast == .increased {
                            shape.strokeBorder(color, lineWidth: 1.5)
                        }
                    } else {
                        HoverFill(pressed: configuration.isPressed)
                    }
                }
                .contentShape(shape)
                .opacity(enabled ? 1 : 0.55)
        }
    }

    private struct HoverFill: View {
        let pressed: Bool
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(DesignSystem.Colors.secondaryText.opacity(pressed ? 0.16 : hovering ? 0.08 : 0))
                .onHover { hovering = $0 }
                .animation(reduceMotion || pressed ? nil : .easeOut(duration: 0.12), value: hovering)
        }
    }
}
