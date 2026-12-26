import Observation
import SwiftUI

/// A transient visual guide. Only the coloured marks observe this state,
/// so moving between totals never rebuilds date labels or aggregates.
@MainActor @Observable
final class TimeEmphasis {
    enum Input { case pointer, keyboard }
    enum State { case normal, selected, secondary }

    private struct Source {
        let id: UUID
        let filter: TimeRecordFilter
    }
    private var pointer: Source?
    private var keyboard: Source?

    func state(for kind: TimeKind) -> State {
        guard let source = pointer ?? keyboard, let included = source.filter.includes(kind) else { return .normal }
        return included ? .selected : .secondary
    }

    /// A single course may include both lectures and practice. Its symbol
    /// stays the same, but its color should follow the visible part of the bar.
    func visibleKind(primary: TimeKind, amounts: [TimeKind: Int64]) -> TimeKind? {
        guard state(for: primary) == .secondary else { return primary }
        return TimeKind.allCases
            .filter { amounts[$0, default: 0] > 0 && state(for: $0) == .selected }
            .max { amounts[$0, default: 0] < amounts[$1, default: 0] }
    }

    func set(_ filter: TimeRecordFilter, id: UUID, input: Input, active: Bool) {
        let source = active ? Source(id: id, filter: filter) : nil
        // A late exit from the previous row must not cancel the next one.
        switch input {
        case .pointer:
            if active || pointer?.id == id { pointer = source }
        case .keyboard:
            if active || keyboard?.id == id { keyboard = source }
        }
    }

    func clear() {
        pointer = nil
        keyboard = nil
    }
}

struct TimeEmphasisSource: ViewModifier {
    let filter: TimeRecordFilter
    var available = true
    @Environment(TimeEmphasis.self) private var emphasis: TimeEmphasis?
    @State private var id = UUID()
    @FocusState private var focused: Bool

    func body(content: Content) -> some View {
        content
            .focused($focused)
            .onHover { inside in
                emphasis?.set(filter, id: id, input: .pointer, active: available && inside)
            }
            .onChange(of: focused) { _, active in
                emphasis?.set(filter, id: id, input: .keyboard, active: available && active)
            }
            .onChange(of: available) { _, available in if !available { release() } }
            .onDisappear { release() }
    }

    private func release() {
        emphasis?.set(filter, id: id, input: .pointer, active: false)
        emphasis?.set(filter, id: id, input: .keyboard, active: false)
    }
}
