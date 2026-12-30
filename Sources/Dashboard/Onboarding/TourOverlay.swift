import SwiftUI
import Instrument

struct TourOverlay: View {
    let model: Workspace
    private var tour: TourState { model.tour }
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        ZStack {
            (tour.showcase == nil ? Theme.ink.opacity(0.16) : Theme.canvas)
                .contentShape(Rectangle()).onTapGesture {}
            if let demo = tour.showcase {
                TourStage(tour: tour, demo: demo)
                    .environment(\.tourShowcase, demo)
                    .onChange(of: reduced, initial: true) { demo.setReduced(reduced) }
                    .task(id: demo.playing) {
                        if demo.playing { await demo.play(in: tour) }
                    }
            } else if tour.phase == .welcome {
                TourWelcome(tour: tour)
            } else if tour.phase == .finale {
                TourFinale(model: model)
            }
        }
        .onAppear {
            if let window = NSApp.keyWindow, (window.delegate as? DashboardWindow)?.model === model {
                SelectSurface.current(in: window)?.dismiss()
            }
        }
        .controlID("tour-overlay")
    }
}

private struct TourStage: View {
    let tour: TourState
    let demo: TourShowcase

    var body: some View {
        HStack(spacing: 0) {
            ZStack(alignment: .topLeading) {
                Sidebar(model: demo.model)
                SidebarHeader(model: demo.model)
            }
            .frame(width: Theme.sidebarWidth)
            .allowsHitTesting(false).accessibilityHidden(true)
            .background(Theme.grouped)
            .overlay(alignment: .trailing) { Hairline(axis: .vertical) }
            .coordinateSpace(name: "tour-canvas")
            GeometryReader { geometry in
                ZStack(alignment: .bottom) {
                    WorkbenchPages(model: demo.model)
                        .overlay {
                            if demo.showingProof {
                                EvidenceViewer(caption: "监控看板 · 画布总览", close: {}) {
                                    TourProof(demo: demo).padding(.horizontal, 62).padding(.vertical, 44)
                                }.controlID("tour-proof")
                            }
                        }
                        .padding(.bottom, 96)
                        .overlay { TourStageEffects(demo: demo) }
                        .allowsHitTesting(false).accessibilityHidden(true)
                    // Keep the app's own controls live visually. Only the director accepts input.
                    Color.clear.contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true)
                    TourDirectorDock(tour: tour, demo: demo)
                        .controlID("tour-callout")
                        .frame(width: min(580, geometry.size.width - 40), height: 82)
                        .padding(.bottom, 10)
                }
                .coordinateSpace(name: "tour-canvas")
            }
        }
        .overlay {
            if demo.beat.event == .send, let origin = demo.cues[.hero], let end = demo.cues[.pipeline] {
                RunningClone(flight: demo.model.agent.flight,
                             origin: CGPoint(x: Theme.sidebarWidth + origin.midX, y: origin.midY),
                             rise: 100, poster: demo.elapsed - demo.beat.time,
                             destination: CGPoint(x: end.maxX - 18, y: end.midY))
            }
        }
        .overlay(alignment: .topLeading) {
            Color.clear.frame(width: Theme.sidebarWidth).contentShape(Rectangle()).onTapGesture {}.accessibilityHidden(true)
        }
    }
}

private struct TourStageEffects: View {
    let demo: TourShowcase

    var body: some View {
        ZStack(alignment: .topLeading) {
            if demo.beat.event == .environment, let rect = demo.cues[.environment] {
                let options = [SelectOption("", "全部环境")] + demo.model.board.snapshot.environments.map { SelectOption($0, $0) }
                OptionList(value: "", options: options, width: 248,
                           footer: SelectFooter(title: "管理监控环境…", id: "board-env-manage", perform: {}),
                           cancel: {}, choose: { _ in })
                    .offset(x: rect.maxX - 220, y: rect.maxY + 5)
            }
            if !demo.reduced { TourGhostCursor(demo: demo) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay(alignment: .bottom) {
            if demo.beat.event == .handle {
                Text("已交给 Codex 处理").ui(13, .medium, Theme.done).padding(.bottom, 108)
            }
        }
    }
}
