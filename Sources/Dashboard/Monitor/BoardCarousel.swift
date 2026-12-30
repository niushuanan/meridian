import SwiftUI
import WorkbenchCore

struct BoardCarousel: View {
    let state: BoardState
    let items: [BoardPinEntry]
    @Environment(Workspace.self) private var workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var translation: CGFloat = 0

    static let side: CGFloat = 0.94
    static let gap: CGFloat = 20
    private var motion: Animation? { reduced ? nil : .spring(duration: 0.29, bounce: 0.06) }
    private var paused: Bool {
        !state.visible || state.inputBlocked || items.count < 2 || workspace.commands.visible
    }

    var body: some View {
        let index = items.firstIndex { $0.id == state.selection } ?? 0
        GeometryReader { area in
            let width = area.size.width
            let narrow = width < 640
            let span = narrow ? max(0, width - 32) : min(680, max(486, (width * 0.65).rounded()))
            let height = min(504, max(0, area.size.height - 128))
            VStack(spacing: 0) {
                pages(index, width: width, span: span, height: height)
                    .frame(width: width, height: height)
                    .overlay {
                        if !paused && !narrow {
                            let exposed = min(span * Self.side, max(0, (width - span) / 2 - Self.gap))
                            HStack(spacing: span + Self.gap * 2) {
                                target(-1, width: exposed)
                                target(1, width: exposed)
                            }
                            .frame(height: height * Self.side)
                        }
                    }
                    .contentShape(Rectangle())
                    .simultaneousGesture(drag(width: span), isEnabled: !paused)
                    .animation(motion, value: state.position)
                ZStack {
                    if items[index].status == .unread {
                        BoardRouteCapsule(state: state, pin: items[index].pin)
                            .id(items[index].id)
                            .disabled(state.sending)
                    }
                }
                .frame(width: span, height: 38).padding(.top, 18)
                if items.count > 1 {
                    indicator(index)
                        .padding(.top, 24)
                        .animation(motion, value: index)
                }
            }
            .frame(width: width, height: area.size.height)
            .clipped()
            .background {
                if state.visible, items.count > 1 {
                    BoardWheelInput(blocked: paused, pan: pan, step: state.step)
                }
            }
            .onChange(of: paused) { if paused { translation = 0 } }
            .controlID("board-carousel")
        }
    }

    private func target(_ delta: Int, width: CGFloat) -> some View {
        Button { state.step(delta) } label: {
            Color.clear.frame(width: width).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .accessibilityLabel(delta < 0 ? "上一张" : "下一张")
        .controlID(delta < 0 ? "board-carousel-previous" : "board-carousel-next")
    }

    private func indicator(_ index: Int) -> some View {
        let marks = min(9, items.count)
        let travel = CGFloat(marks - 1) * 26
        return ZStack(alignment: .leading) {
            if items.count == marks {
                HStack(spacing: 8) {
                    ForEach(0..<marks, id: \.self) { _ in Capsule().fill(Theme.switchOff).frame(width: 18) }
                }
            } else { Capsule().fill(Theme.line) }
            Capsule().fill(Theme.ink).frame(width: 18)
                .offset(x: travel * CGFloat(index) / CGFloat(items.count - 1))
        }
        .frame(width: travel + 18, height: 3)
        .allowsHitTesting(false).accessibilityElement(children: .ignore)
        .accessibilityLabel("第 \(index + 1) 张，共 \(items.count) 张")
        .controlID("board-carousel-position")
    }

    // A continuous slot index keeps the incoming neighbor alive through wraparound.
    private func pages(_ index: Int, width: CGFloat, span: CGFloat, height: CGFloat) -> some View {
        let pitch = span * (1 + Self.side) / 2 + Self.gap
        let offset = max(-pitch, min(pitch, translation))
        let radius = items.count > 1 ? 2 : 0
        let center = state.position
        return ZStack {
            ForEach((center - radius)...(center + radius), id: \.self) { position in
                let distance = position - center
                let x = CGFloat(distance) * pitch + offset
                let scale = 1 - (1 - Self.side) * min(1, abs(x) / pitch)
                ZStack {
                    if distance == 0 || abs(x) < (width + span * Self.side) / 2 {
                        let item = items[(index + distance + items.count) % items.count]
                        BoardCardView(state: state, entry: item, active: distance == 0, width: span)
                            .id(item.id)
                            .allowsHitTesting(distance == 0)
                            .accessibilityHidden(distance != 0)
                            .transition(.identity)
                    }
                }
                .frame(width: span, height: height)
                .scaleEffect(scale)
                .offset(x: x)
                .transition(.identity)
            }
        }
    }

    private func pan(_ value: CGFloat) {
        guard !reduced else { return }
        if value == 0 { withAnimation(motion) { translation = 0 } }
        else { translation = value }
    }

    private func drag(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 8, coordinateSpace: .global)
            .onChanged { value in
                let delta = value.translation
                if abs(delta.width) > abs(delta.height) { pan(delta.width) }
            }
            .onEnded { value in
                let delta = value.translation
                let flick = abs(delta.width) > 16 && abs(value.predictedEndTranslation.width) > 120
                if abs(delta.width) > abs(delta.height), abs(delta.width) > min(78, width * 0.16) || flick {
                    state.step(delta.width < 0 ? 1 : -1)
                }
                pan(0)
            }
    }
}
