import DownloaderCore
import SwiftUI

/// State of a list whose rows are sorted by dragging a handle.
struct RowReorder<ID: Hashable> {
    var dragged: ID?
    var offset: CGFloat = 0
    /// Distance already covered by swaps during the current drag.
    var swapped: CGFloat = 0
    var heights: [ID: CGFloat] = [:]
}

struct ReorderHandle<ID: Hashable>: View {
    let id: ID
    @Binding var state: RowReorder<ID>
    let spacing: CGFloat
    /// Read during the drag, so it must return the current order.
    let order: () -> [ID]
    /// Moves this row by one position, up (-1) or down (1).
    let move: (Int) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: "line.3.horizontal")
            .fontWeight(.semibold)
            .frame(width: 28, height: 28)
            .glassEffect(.regular.interactive(), in: .circle)
            .contentShape(.circle)
            .pointerStyle(.grabIdle)
            .gesture(drag)
            .appTooltip(L("Zum Sortieren ziehen"))
            .accessibilityHidden(true)
    }

    private var drag: some Gesture {
        DragGesture(minimumDistance: 2, coordinateSpace: .global)
            .onChanged { value in
                if state.dragged != id {
                    // The previous drag may have lost its row, such as a finished download.
                    state.dragged = id
                    state.swapped = 0
                }
                var offset = value.translation.height - state.swapped
                // One direction per event, so the loop always ends.
                let step = offset > 0 ? 1 : -1
                while true {
                    let rows = order()
                    guard let index = rows.firstIndex(of: id), rows.indices.contains(index + step),
                          let height = state.heights[rows[index + step]],
                          offset * CGFloat(step) > (height + spacing) / 2 else { break }
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { move(step) }
                    state.swapped += CGFloat(step) * (height + spacing)
                    offset = value.translation.height - state.swapped
                }
                state.offset = offset
            }
            .onEnded { _ in
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                    state.dragged = nil
                    state.offset = 0
                }
                state.swapped = 0
            }
    }
}

/// Moves a row without dragging, for the context menu and VoiceOver.
struct MoveButtons<ID: Hashable>: View {
    let id: ID
    /// Left out where long names would stretch the menu.
    var name: String?
    let order: [ID]
    let move: (Int) -> Void

    var body: some View {
        Button(name.map { L("\($0) nach oben") } ?? L("Nach oben"), systemImage: "arrow.up") { move(-1) }
            .disabled(id == order.first)
        Button(name.map { L("\($0) nach unten") } ?? L("Nach unten"), systemImage: "arrow.down") { move(1) }
            .disabled(id == order.last)
    }
}

private struct ReorderableRow<ID: Hashable>: ViewModifier {
    let id: ID
    @Binding var state: RowReorder<ID>
    @Environment(\.colorTheme) private var colorTheme

    func body(content: Content) -> some View {
        let isDragged = state.dragged == id
        // The dragged row lifts and follows the pointer; the others slide aside.
        content
            .background(colorTheme.accent.opacity(isDragged ? 0.18 : 0), in: .rect(cornerRadius: 10))
            .shadow(color: .black.opacity(isDragged ? 0.35 : 0), radius: 8, y: 3)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { state.heights[id] = $0 }
            .offset(y: isDragged ? state.offset : 0)
            .zIndex(isDragged ? 1 : 0)
    }
}

extension View {
    func reorderableRow<ID: Hashable>(_ id: ID, _ state: Binding<RowReorder<ID>>) -> some View {
        modifier(ReorderableRow(id: id, state: state))
    }
}

/// A checkbox centered next to a label with several lines, level with the handle and buttons of its row.
struct RowToggle<Label: View>: View {
    let title: String
    @Binding var isOn: Bool
    @ViewBuilder let label: Label

    var body: some View {
        HStack(spacing: 6) {
            Toggle(title, isOn: $isOn)
                .toggleStyle(.checkbox)
                .labelsHidden()
            label
                .contentShape(.rect)
                .onTapGesture { isOn.toggle() }
        }
    }
}
