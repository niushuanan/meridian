import SwiftUI
import Instrument
import WorkbenchCore

struct AgentPageView: View {
    static let heroSize: CGFloat = 240
    let model: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var pointer: CGPoint?

    var body: some View {
        let state = model.agent
        let flight = state.flight
        VStack(spacing: 0) {
            PageHeader(page: .agent) { _ in
                Spacer(minLength: 0)
                let routing = state.routing
                ActionButton(routing.count > 0 ? "路由范围 · \(routing.count)" : "路由范围", icon: "folder", height: 26) {
                    state.recorder.cancel()
                    if routing.presented { routing.close() }
                    else { routing.presented = true }
                }
                .insetWell(radius: Theme.segRadius, color: routing.presented ? Theme.pill : .clear)
                .controlID("agent-scope")
                HotkeyKeycap(recorder: state.recorder)
            }
            GeometryReader { area in
                let stage: AgentState.Stage = state.floating ? .idle : state.stage
                let active = stage != .idle
                let showingScope = state.routing.presented && !active
                let freeWidth = area.size.width - RouterScopePanel.width - RouterScopePanel.inset
                let mid = area.size.width * 0.5
                let compact = area.size.width < 820
                let gap: CGFloat = compact ? 20 : 28
                let width: CGFloat = compact ? 448 : 480
                let idleX = showingScope ? min(mid, max(Self.heroSize / 2 + 12, freeWidth / 2)) : mid
                let x = active ? mid - (gap + (stage == .listening ? 162 : width)) / 2 : idleX
                let center = CGPoint(x: x, y: area.size.height * 0.46)
                let leading = x + Self.heroSize / 2 + gap
                let top = max(24, center.y - 96)
                let still = reduced || state.poster != nil
                ZStack(alignment: .topLeading) {
                    Color.clear.contentShape(Rectangle()).onTapGesture {
                        guard !state.floating else { return }
                        state.presetMenuOpen = false
                        if state.expanded { state.showCandidates() }
                    }
                    AgentHero(state: state, active: active,
                              pointer: state.dragOffset(from: CGPoint(x: center.x, y: center.y + Theme.headerHeight)) ?? pointer,
                              visible: model.agentPageVisible)
                        .position(center)
                        .opacity(showingScope ? 0.38 : 1)
                        .animation(reduced ? nil : .easeOut(duration: 0.16), value: showingScope)
                    if stage == .dispatched && (model.agentPageVisible || state.poster != nil) {
                        RunningClone(flight: flight, origin: center, rise: max(70, center.y - 26), poster: state.poster)
                            .transition(.identity)
                    }
                    Group {
                        if stage == .listening {
                            VoicePulse(state: state)
                                .transition(still ? .identity : .scale(scale: 0.78, anchor: .leading).combined(with: .opacity))
                                .offset(x: leading, y: center.y - 22)
                        } else if stage == .composing {
                            AgentCapsules(state: state, room: area.size.height - top, width: width, ceiling: top)
                                .fixedSize(horizontal: false, vertical: true)
                                .transition(still ? .identity : .scale(scale: 0.84, anchor: .leading).combined(with: .opacity))
                                .offset(x: leading, y: top)
                        }
                    }
                    .opacity(state.fading ? 0 : 1)
                    .animation(still ? nil : .easeIn(duration: 0.18), value: state.fading)
                }
                .frame(width: area.size.width, height: area.size.height)
                .onContinuousHover { phase in
                    if case .active(let p) = phase, !active, !showingScope {
                        pointer = CGPoint(x: p.x - center.x, y: p.y - center.y)
                    } else { pointer = nil }
                }
                .animation(still ? nil : .spring(duration: 0.38, bounce: 0.16), value: stage)
                .overlay(alignment: .bottom) {
                    if flight.arrived, let receipt = flight.receipt {
                        DispatchToast(receipt: receipt, agent: state.routing.agents.identity(receipt.client)) {
                            flight.clear()
                            model.navigate(.pipeline, id: receipt.taskID.isEmpty ? "" : "work:" + receipt.taskID)
                        }
                        .padding(.bottom, 28)
                    }
                }
                .animation(reduced ? nil : .easeOut(duration: 0.2), value: flight.arrived)
                .overlay {
                    if state.routing.presented {
                        ZStack(alignment: .topTrailing) {
                            Color.clear.contentShape(Rectangle()).onTapGesture { state.routing.close() }
                            RouterScopePanel(state: state.routing, height: area.size.height)
                                .padding(.top, 10).padding(.trailing, RouterScopePanel.inset)
                        }
                    }
                }
            }
        }
        .background(Theme.canvas)
        .onChange(of: model.config.value, initial: true) {
            state.workspace = model
            state.configure(model.config.value)
        }
        .task(id: model.agentPageVisible) {
            if model.agentPageVisible { await state.routing.refresh() }
        }
    }
}

private struct AgentHero: View {
    let state: AgentState
    let active: Bool
    let pointer: CGPoint?
    let visible: Bool
    @State private var hovered = false
    @GestureState private var pressed = false

    var body: some View {
        let phase: SpritePhase = state.floating ? .idle : state.dragging ? .dragHover : state.pose
        Button {
            guard state.stage != .dispatched else { return }
            if state.floating {
                state.panel?.hide()
                state.panel = nil
                state.floating = false
            } else if state.expanded { state.showCandidates() }
            else { state.listen() }
        } label: {
            SpriteView(size: AgentPageView.heroSize, phase: phase, rms: active ? state.rms : 0,
                       pointer: pointer,
                       hovered: hovered, pressed: pressed,
                       candidate: active && state.expanded ? state.highlighted : nil,
                       editing: active && state.editing, visible: visible, poster: state.poster)
                .frame(width: 252, height: 252)
                .contentShape(Rectangle())
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($pressed) { _, value, _ in value = true })
        .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
        .accessibilityLabel(state.stage == .listening ? "结束聆听" : "开始聆听").controlID("agent-hero")
    }
}
