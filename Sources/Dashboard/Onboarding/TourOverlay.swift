import SwiftUI
import Instrument

struct TourOverlay: View {
    let model: Workspace
    let spots: [TourSpotEntry]
    private var tour: TourState { model.tour }

    var body: some View {
        GeometryReader { area in
            let frames = resolve(in: area)
            ZStack {
                switch tour.phase {
                case .inactive:
                    EmptyView()
                case .welcome:
                    backdrop(holes: [])
                    TourWelcome(tour: tour)
                case .concept:
                    backdrop(holes: [])
                    TourConcept(tour: tour)
                case .spotlight(let index):
                    let stations = tour.stations
                    if stations.indices.contains(index) {
                        let step = stations[index]
                        let layout = spotlightLayout(for: step, area: area.size, frames: frames)
                        backdrop(holes: layout.holes)
                        if layout.pointerEdge == .left {
                            TourStepCard(model: model, step: step, index: index, total: stations.count,
                                         pointerEdge: .left, pointerOffset: layout.pointerOffset)
                                .frame(width: layout.cardWidth)
                                .fixedSize(horizontal: false, vertical: true)
                                .controlID("tour-callout")
                                .position(x: layout.cardOriginX + layout.cardWidth / 2, y: layout.cardTop)
                        } else {
                            VStack(spacing: 0) {
                                Color.clear.frame(height: layout.cardTop).allowsHitTesting(false)
                                TourStepCard(model: model, step: step, index: index, total: stations.count,
                                             pointerEdge: .top, pointerOffset: layout.pointerOffset)
                                    .frame(width: layout.cardWidth)
                                    .fixedSize(horizontal: false, vertical: true)
                                    .controlID("tour-callout")
                                Spacer(minLength: 0)
                            }
                            .frame(width: area.size.width - layout.sidebarWidth)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        }
                    }
                }
            }
            .frame(width: area.size.width, height: area.size.height)
        }
        .onAppear {
            if let window = NSApp.keyWindow, (window.delegate as? DashboardWindow)?.model === model {
                SelectSurface.current(in: window)?.dismiss()
            }
        }
        .controlID("tour-overlay")
    }

    private func backdrop(holes: [SpotlightHole]) -> some View {
        ZStack {
            SpotlightScrim(holes: holes)
            Color.clear.contentShape(Rectangle())
                .onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) }
                .accessibilityHidden(true)
        }
    }

    private func resolve(in area: GeometryProxy) -> [String: CGRect] {
        var result = [String: CGRect]()
        for item in spots {
            result[item.id] = area[item.anchor]
        }
        return result
    }

    private struct Layout {
        let holes: [SpotlightHole]
        let sidebarWidth: CGFloat
        let cardWidth: CGFloat
        let cardOriginX: CGFloat
        let cardTop: CGFloat
        let pointerEdge: TourPointer.Edge
        let pointerOffset: CGFloat
    }

    private func spotlightLayout(for step: TourStep, area: CGSize, frames: [String: CGRect]) -> Layout {
        let sidebarW: CGFloat = model.sidebarCollapsed ? 0 : Theme.sidebarWidth
        let contentX = sidebarW
        let contentW = max(400, area.width - sidebarW)
        var holes = [SpotlightHole]()
        if let nav = frames["nav-" + step.page.configID], !nav.isEmpty {
            holes.append(.init(rect: nav.insetBy(dx: -3, dy: -2), radius: Theme.rowRadius + 2))
        }
        if step == .pipeline, let settings = frames["nav-settings"], !settings.isEmpty {
            holes.append(.init(rect: settings.insetBy(dx: -3, dy: -2), radius: Theme.rowRadius + 2))
        }

        if step == .commander {
            let contentH = max(400, area.height - Theme.headerHeight)
            let compactHero = contentW < 820
            let gap: CGFloat = compactHero ? 20 : 28
            let deckW: CGFloat = compactHero ? 448 : 480
            let heroX = contentX + contentW * 0.5 - (gap + deckW) / 2
            let heroY = Theme.headerHeight + contentH * 0.46
            let spriteSide: CGFloat = 248
            let holeRect = CGRect(x: heroX - spriteSide / 2, y: heroY - spriteSide / 2, width: spriteSide, height: spriteSide)
            holes.append(.init(rect: holeRect, radius: spriteSide / 2))
            let cardWidth = min(468, max(396, area.width - holeRect.maxX - 36))
            let cardOriginX = min(area.width - cardWidth - 18, holeRect.maxX + 18)
            let cardCenterY = min(area.height - 210, max(226, area.height * 0.52))
            let pointerY = max(-110, min(110, holeRect.midY - cardCenterY))
            return Layout(holes: holes, sidebarWidth: sidebarW, cardWidth: cardWidth,
                          cardOriginX: cardOriginX, cardTop: cardCenterY, pointerEdge: .left, pointerOffset: pointerY)
        }

        let compact = area.height <= 660
        let litTop: CGFloat = 8
        let litBottom: CGFloat = compact
            ? (step == .monitor ? 184 : 212)
            : (step == .monitor ? 260 : min(286, area.height * 0.39))
        let litRect = CGRect(x: contentX + 12, y: litTop, width: contentW - 24, height: litBottom - litTop)
        holes.append(.init(rect: litRect, radius: 14))
        let cardWidth = min(536, contentW - 44)
        return Layout(holes: holes, sidebarWidth: sidebarW, cardWidth: cardWidth,
                      cardOriginX: contentX + (contentW - cardWidth) * 0.5,
                      cardTop: litRect.maxY + 14, pointerEdge: .top, pointerOffset: 0)
    }
}
