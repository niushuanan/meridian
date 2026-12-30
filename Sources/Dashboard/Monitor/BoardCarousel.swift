import SwiftUI

enum BoardCarouselAction {
    case start, supplement(String), skip, decline
}

struct BoardCarousel<Item: Identifiable, Card: View>: View {
    // Call advance only after the decision succeeds, including any production confirmation.
    typealias Decide = (Item, BoardCarouselAction, @escaping () -> Void) -> Void

    let items: [Item]
    @Binding var selection: Item.ID?
    var drawerOpen = false
    var blocked = false
    var decide: Decide?
    @ViewBuilder let card: (Item, _ isCenter: Bool) -> Card

    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.isEnabled) private var enabled
    @Environment(Workspace.self) private var workspace: Workspace?
    @State private var center = 0
    @State private var translation: CGFloat = 0
    @State private var composing = false

    private let side: CGFloat = 0.94
    private let gap: CGFloat = 22
    private var motion: Animation? { reduced ? nil : .spring(duration: 0.32, bounce: 0.09) }
    private var paused: Bool {
        blocked || !enabled || composing || items.count < 2 || workspace?.commands.visible == true
    }

    var body: some View {
        let index = selection.flatMap { id in items.firstIndex { $0.id == id } } ?? 0
        return GeometryReader { area in
            if !items.isEmpty {
                let width = max(0, area.size.width - (drawerOpen ? Theme.inspectorWidth : 0))
                let span = min(620, max(width * 0.68, min(450, width - 84)))
                let height = min(500, max(0, area.size.height - 104))
                pages(index, width: width, span: span, height: height)
                    .frame(width: width, height: area.size.height)
                    .overlay {
                        if !paused {
                            let exposed = min(span * side, max(0, (width - span) / 2 - gap))
                            HStack(spacing: span + gap * 2) {
                                target(-1, from: index, width: exposed)
                                target(1, from: index, width: exposed)
                            }
                            .frame(height: height * side)
                        }
                    }
                    .clipped().contentShape(Rectangle())
                    .simultaneousGesture(drag(index, width: span), isEnabled: !paused)
                    .overlay(alignment: .bottom) {
                        if items.count > 1 {
                            indicator(index).padding(.bottom, min(40, area.size.height * 0.055))
                        }
                    }
                    .allowsHitTesting(!blocked)
                    .accessibilityHidden(blocked)
                    .frame(width: area.size.width, alignment: .leading)
                    .background {
                        BoardWheelInput(drawerOpen: drawerOpen, blocked: paused, pan: pan) {
                            move($0, from: index)
                        }
                    }
                    .onChange(of: paused) { if paused { translation = 0 } }
                    .controlID("board-carousel")
            }
        }
        .onChange(of: items.isEmpty ? nil : items[index].id) { composing = false }
    }

    // Hit zones stay on the visible edges even while the spring crosses the viewport.
    private func target(_ delta: Int, from index: Int, width: CGFloat) -> some View {
        Color.clear.frame(width: width).contentShape(Rectangle())
            .onTapGesture { move(delta, from: index) }
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(delta < 0 ? "上一张" : "下一张")
            .controlID(delta < 0 ? "board-carousel-previous" : "board-carousel-next")
    }

    private func indicator(_ index: Int) -> some View {
        let marks = min(9, items.count)
        let travel = CGFloat(marks - 1) * 30
        return ZStack(alignment: .leading) {
            if items.count == marks {
                HStack(spacing: 8) {
                    ForEach(0..<marks, id: \.self) { _ in Capsule().fill(Theme.switchOff).frame(width: 22) }
                }
            } else {
                Capsule().fill(Theme.line)
            }
            Capsule().fill(Theme.ink).frame(width: 22)
                .offset(x: travel * CGFloat(index) / CGFloat(items.count - 1))
        }
        .frame(width: travel + 22, height: 3.5)
        .allowsHitTesting(false).accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(index + 1) 张，共 \(items.count) 张")
        .controlID("board-carousel-position")
    }

    // Logical positions keep moving through the wrap. Only visible slots build card content.
    private func pages(_ index: Int, width: CGFloat, span: CGFloat, height: CGFloat) -> some View {
        let pitch = span * (1 + side) / 2 + gap
        let offset = max(-pitch, min(pitch, translation))
        let radius = items.count > 1 ? 2 : 0
        return ZStack {
            ForEach((center - radius)...(center + radius), id: \.self) { position in
                let distance = position - center
                let x = CGFloat(distance) * pitch + offset
                let scale = 1 - (1 - side) * min(1, abs(x) / pitch)
                ZStack {
                    if abs(distance) <= 1 || abs(x) < (width + span * side) / 2 {
                        let item = items[wrapped(index + distance)]
                        page(item, index: index, active: distance == 0)
                            .id(item.id)
                            .transition(reduced ? .identity : .asymmetric(insertion: .identity, removal:
                                distance == 0 ? .move(edge: .bottom) : .offset(x: CGFloat(distance) * gap)))
                    }
                }
                .frame(width: span, height: height)
                .scaleEffect(scale)
                .offset(x: x)
                .transition(.identity)
            }
        }
    }

    private func page(_ item: Item, index: Int, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            card(item, active)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            if let decide {
                BoardCarouselActions(active: active, editing: $composing) { action in
                    guard active, !blocked else { return }
                    let next = items[wrapped(index + 1)].id
                    let current = selection
                    decide(item, action) {
                        guard selection == current else { return }
                        composing = false
                        if next != item.id { select(next, by: 1) }
                    }
                }
                .animation(nil, value: active)
            }
        }
        .padding(20)
        .surfaceCard(radius: 15)
        .allowsHitTesting(active).accessibilityHidden(!active)
    }

    private func wrapped(_ index: Int) -> Int { (index + items.count) % items.count }

    private func pan(_ value: CGFloat) {
        guard !reduced else { return }
        if value == 0 { withAnimation(motion) { translation = 0 } }
        else { translation = value }
    }

    private func move(_ delta: Int, from index: Int) {
        guard !paused else { return }
        select(items[wrapped(index + delta)].id, by: delta)
    }

    private func select(_ id: Item.ID, by delta: Int) {
        withAnimation(motion) {
            translation = 0
            center += delta
            selection = id
        }
    }

    private func drag(_ index: Int, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                let delta = value.translation
                if abs(delta.width) > abs(delta.height) { pan(delta.width) }
            }
            .onEnded { value in
                let delta = value.translation
                let flick = abs(delta.width) > 16 && abs(value.predictedEndTranslation.width) > 120
                if abs(delta.width) > abs(delta.height), abs(delta.width) > min(78, width * 0.16) || flick {
                    move(delta.width < 0 ? 1 : -1, from: index)
                } else { pan(0) }
            }
    }
}

private struct BoardCarouselActions: View {
    let active: Bool
    @Binding var editing: Bool
    let submit: (BoardCarouselAction) -> Void

    var body: some View {
        if active && editing {
            BoardCarouselNote(cancel: { editing = false }, submit: submit).transition(.identity)
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { start; Spacer(minLength: 0); deferActions }
                VStack(alignment: .leading, spacing: 8) { start; deferActions }
            }
        }
    }

    private var start: some View {
        HStack(spacing: 8) {
            ActionButton("OK，开始干活", kind: .primary, tint: Theme.ink, height: 30) { submit(.start) }
                .controlID(active ? "board-carousel-start" : "")
            ActionButton("补充一句", kind: .outline, height: 30) { if active { editing = true } }
                .controlID(active ? "board-carousel-supplement" : "")
        }
    }

    private var deferActions: some View {
        HStack(spacing: 8) {
            ActionButton("先跳过", kind: .outline, height: 30) { submit(.skip) }
                .controlID(active ? "board-carousel-skip" : "")
            ActionButton("暂不同意", kind: .outline, height: 30) { submit(.decline) }
                .controlID(active ? "board-carousel-decline" : "")
        }
    }
}

private struct BoardCarouselNote: View {
    let cancel: () -> Void
    let submit: (BoardCarouselAction) -> Void
    @State private var draft = ""
    private var note: String { draft.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        HStack(spacing: 8) {
            WorkbenchTextField("写下补充意见", text: $draft, icon: nil, focusOnAppear: true,
                               submit: send, cancel: cancel)
                .controlID("board-carousel-note")
            ActionButton("取消", action: cancel).controlID("board-carousel-cancel-note")
            ActionButton("补充并执行", kind: .primary, height: 30, action: send)
                .disabled(note.isEmpty).controlID("board-carousel-submit")
        }
    }

    private func send() { if !note.isEmpty { submit(.supplement(note)) } }
}
