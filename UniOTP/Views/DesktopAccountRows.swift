#if os(macOS)
import SwiftUI
import SwiftData

/// Keep the actual row under the pointer. No system drag session or drag image.
struct DesktopAccountRows<Row: View>: View {
    let rows: [OTPAccount]
    @Binding var selection: PersistentIdentifier?
    let canReorder: Bool
    let move: ([PersistentIdentifier], Int, Int) -> Void
    @ViewBuilder let row: (OTPAccount) -> Row

    private struct Drag {
        let order: [PersistentIdentifier]
        let source: Int
        let initialTop: CGFloat
        var translation: CGFloat = 0
        var cancelled = false

        var top: CGFloat { initialTop + translation }
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @FocusState private var focused: Bool
    @GestureState private var tracking = false
    @State private var drag: Drag?
    @State private var viewport = CGRect.zero
    @State private var scroll = ScrollPosition(edge: .top)

    private let height: CGFloat = 82
    private let inset: CGFloat = 8
    private var animation: Animation? { reduceMotion ? nil : .snappy(duration: 0.2) }
    private var active: Drag? { drag?.cancelled == false ? drag : nil }

    var body: some View {
        let destination = active.map { Int((position($0) / height).rounded()) }
        ScrollView {
            // Keep the source mounted even when edge scrolling past its original slot.
            VStack(spacing: 0) {
                ForEach(rows.enumerated(), id: \.element.persistentModelID) { index, account in
                    cell(account, at: index, destination: destination)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, inset)
        }
        .clipped()
        .scrollPosition($scroll)
        .onScrollGeometryChange(for: CGRect.self) { geometry in
            geometry.visibleRect
        } action: { _, rect in
            viewport = rect
        }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onMoveCommand(perform: moveSelection)
        .onKeyPress(.escape) {
            guard active != nil else { return .ignored }
            cancel()
            return .handled
        }
        .onChange(of: rows.map(\.persistentModelID)) { _, _ in cancel() }
        .onChange(of: scenePhase) { _, phase in
            if phase != .active { cancel() }
        }
        .onChange(of: tracking) { _, tracking in
            if !tracking { withAnimation(animation) { drag = nil } }
        }
        .task(id: active?.source) {
            while let drag = active, !Task.isCancelled {
                scrollAtEdge(drag)
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    private func cell(_ account: OTPAccount, at index: Int, destination: Int?) -> some View {
        let selected = selection == account.persistentModelID
        let lifted = active?.source == index
        let fill = selected ? Color.accentColor : (lifted ? Color(nsColor: .controlBackgroundColor) : .clear)
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return row(account)
            .lineLimit(1)
            .foregroundStyle(selected ? Color.white : .primary)
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .background {
                shape.fill(fill)
                    .overlay { shape.strokeBorder(Color.accentColor.opacity(lifted ? 0.4 : 0)) }
                    .shadow(color: .black.opacity(lifted ? 0.22 : 0), radius: 6, y: 3)
            }
            .contentShape(Rectangle())
            .accessibilityAddTraits(selected ? .isSelected : [])
            .simultaneousGesture(TapGesture().onEnded {
                focused = true
                selection = account.persistentModelID
            })
            .highPriorityGesture(reorder(at: index), isEnabled: canReorder)
            .offset(y: offset(at: index, destination: destination))
            .animation(lifted ? nil : animation, value: destination)
            .zIndex(lifted ? 1 : 0)
    }

    private func reorder(at index: Int) -> some Gesture {
        DragGesture(minimumDistance: 5, coordinateSpace: .global)
            .updating($tracking) { _, tracking, _ in tracking = true }
            .onChanged { value in
                if drag == nil {
                    focused = true
                    drag = Drag(order: rows.map(\.persistentModelID), source: index,
                                initialTop: inset + CGFloat(index) * height - viewport.minY)
                }
                drag?.translation = value.translation.height
            }
            .onEnded { value in
                guard var current = active else { return }
                current.translation = value.translation.height
                let destination = Int((position(current) / height).rounded())
                withAnimation(animation) {
                    drag = nil
                    move(current.order, current.source, destination)
                }
            }
    }

    private func cancel() {
        guard drag != nil else { return }
        withAnimation(animation) { drag?.cancelled = true }
    }

    private func visibleTop(_ drag: Drag) -> CGFloat {
        max(0, min(drag.top, viewport.height - height))
    }

    // Convert the visible top of the row into a position in the stack.
    private func position(_ drag: Drag) -> CGFloat {
        let top = visibleTop(drag) + viewport.minY - inset
        return max(0, min(top, CGFloat(drag.order.count - 1) * height))
    }

    private func offset(at index: Int, destination: Int?) -> CGFloat {
        guard let drag = active, let destination else { return 0 }
        if index == drag.source { return position(drag) - CGFloat(index) * height }
        if index > drag.source && index <= destination { return -height }
        if index < drag.source && index >= destination { return height }
        return 0
    }

    private func scrollAtEdge(_ drag: Drag) {
        let overshoot = drag.top - visibleTop(drag)
        guard overshoot != 0 else { return }
        let step = max(-9, min(9, overshoot))
        let limit = CGFloat(drag.order.count) * height + 2 * inset - viewport.height
        let y = max(0, min(limit, viewport.minY + step))
        if y != viewport.minY { scroll.scrollTo(y: y) }
    }

    private func moveSelection(_ direction: MoveCommandDirection) {
        guard !rows.isEmpty, drag == nil, direction == .up || direction == .down else { return }
        let current = rows.firstIndex { $0.persistentModelID == selection }
        let index = direction == .up ? max(0, (current ?? rows.count) - 1)
                                     : min(rows.count - 1, (current ?? -1) + 1)
        selection = rows[index].persistentModelID
        let top = inset + CGFloat(index) * height
        if top < viewport.minY { scroll.scrollTo(y: top - inset) }
        if top + height > viewport.maxY { scroll.scrollTo(y: top + height + inset - viewport.height) }
    }
}
#endif
