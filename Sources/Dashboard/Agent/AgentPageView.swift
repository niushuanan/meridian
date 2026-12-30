import SwiftUI
import Instrument
import WorkbenchCore

struct AgentPageView: View {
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
                let x = showingScope ? min(mid, max(freeWidth * 0.5, freeWidth - 190)) : mid
                let center = CGPoint(x: x, y: area.size.height * 0.46 - (active ? 54 : 0))
                let top = center.y + (stage == .listening ? 84 : 80)
                ZStack(alignment: .top) {
                    Color.clear.contentShape(Rectangle()).onTapGesture {
                        if !state.floating && state.expanded { state.showCandidates() }
                    }
                    AgentHero(state: state, active: active,
                              pointer: state.dragOffset(from: CGPoint(x: center.x, y: center.y + Theme.headerHeight)) ?? pointer,
                              visible: model.agentPageVisible)
                        .position(center)
                        .opacity(showingScope ? 0.38 : 1)
                        .animation(reduced ? nil : .easeOut(duration: 0.16), value: showingScope)
                    Group {
                        if stage == .listening {
                            VoicePulse(state: state).transition(.scale(scale: 0.7, anchor: .top).combined(with: .opacity))
                        } else if stage == .composing {
                            AgentCapsules(state: state)
                                .transition(.scale(scale: 0.84, anchor: .top).combined(with: .opacity))
                        } else if stage == .dispatched, let receipt = flight.receipt {
                            HStack(spacing: 8) {
                                ClientMark(client: receipt.client)
                                Text((receipt.queued ? "已排队 · " : "已派发至 ") + receipt.client.name)
                                    .ui(12.5, .medium, HudPalette.primary)
                            }
                            .frame(width: 176, height: 32).background(HudPalette.surface, in: Capsule())
                            .opacity(flight.start == nil ? 1 : 0)
                            .scaleEffect(flight.start == nil ? 1 : 0.1)
                            .animation(reduced ? nil : .easeIn(duration: 0.10), value: flight.start != nil)
                            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { bounds in
                                if flight.start == nil {
                                    flight.origin = CGPoint(x: bounds.midX, y: bounds.midY)
                                }
                            }
                        }
                    }
                    .opacity(state.fading ? 0 : 1)
                    .padding(.top, top)
                    .animation(reduced ? nil : .easeIn(duration: 0.18), value: state.fading)
                }
                .frame(width: area.size.width, height: area.size.height)
                .onContinuousHover { phase in
                    if case .active(let p) = phase, !active, !showingScope {
                        pointer = CGPoint(x: p.x - center.x, y: p.y - center.y)
                    } else { pointer = nil }
                }
                .animation(reduced ? nil : .spring(duration: 0.38, bounce: 0.20), value: stage)
                .overlay(alignment: .bottom) {
                    if let arrival = flight.arrived, let receipt = flight.receipt {
                        DispatchToast(receipt: receipt, date: arrival) {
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
            if state.floating {
                state.panel?.hide()
                state.panel = nil
                state.floating = false
            } else if state.expanded { state.showCandidates() }
            else { state.listen() }
        } label: {
            SpriteView(size: 168, phase: phase, rms: active ? state.rms : 0,
                       pointer: pointer,
                       hovered: hovered, pressed: pressed,
                       candidate: active && state.expanded ? state.highlighted : nil,
                       editing: active && state.editing, visible: visible, poster: state.poster)
                .scaleEffect(active ? 124.0 / 168 : 1)
                .frame(width: 200, height: active ? 152 : 200)
                .contentShape(Rectangle())
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($pressed) { _, value, _ in value = true })
        .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
        .accessibilityLabel(state.stage == .listening ? "结束聆听" : "开始聆听").controlID("agent-hero")
    }
}
