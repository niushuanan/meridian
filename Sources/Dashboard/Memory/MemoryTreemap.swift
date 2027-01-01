import SwiftUI
import WorkbenchCore
import MenuPanel

struct AppMark: View {
    let app: ApplicationUsage
    var size: CGFloat = 24
    var body: some View {
        Group {
            switch app.group {
            case .task: Image(systemName: "list.bullet.rectangle").resizable().scaledToFit()
            case .agent(let client), .shared(let client):
                BrandSymbol(brand: client.brand)
            case nil:
                if let client = app.mainProcess?.attribution?.client, app.name == client.name {
                    BrandSymbol(brand: client.brand)
                } else {
                    Image(nsImage: MemoryArtwork.shared.icon(for: app))
                        .resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                }
            }
        }
        .frame(width: size, height: size).foregroundStyle(Theme.ink2).accessibilityHidden(true)
    }
}

struct MemoryTreemap: View {
    let state: MemoryState

    var body: some View {
        let items = state.apps
        let selected = state.current?.id
        GeometryReader { proxy in
            let size = proxy.size
            let tiles = MemoryTile.layout(items, width: size.width, height: size.height)
            ZStack(alignment: .topLeading) {
                ForEach(tiles, id: \.app.id) { tile in
                    let rect = tile.frame.applying(.init(scaleX: size.width, y: size.height))
                    // Round shared boundaries once. A half-point gutter exposes one grid pixel at 2×.
                    let x = (rect.minX * 2).rounded() / 2, y = (rect.minY * 2).rounded() / 2
                    let right = (rect.maxX * 2).rounded() / 2, bottom = (rect.maxY * 2).rounded() / 2
                    let active = selected == tile.app.id
                    let w = max(0, right - x - Theme.pixel), h = max(0, bottom - y - Theme.pixel)
                    Tile(app: tile.app, density: tile.density, selected: active, width: w, height: h) {
                        state.select(tile.app)
                    }.offset(x: x, y: y)
                }
            }.frame(width: size.width, height: size.height, alignment: .topLeading)
                .background(Theme.line).surfaceCard()
                .overlay(alignment: .topLeading) {
                    if let tile = tiles.first(where: { $0.app.id == selected }) {
                        let rect = tile.frame.applying(.init(scaleX: size.width, y: size.height))
                        let x = max(0, ((rect.minX * 2).rounded() - 1) / 2)
                        let y = max(0, ((rect.minY * 2).rounded() - 1) / 2)
                        let right = (rect.maxX * 2).rounded() / 2, bottom = (rect.maxY * 2).rounded() / 2
                        let lastX = right == (size.width * 2).rounded() / 2
                        let lastY = bottom == (size.height * 2).rounded() / 2
                        UnevenRoundedRectangle(topLeadingRadius: x == 0 && y == 0 ? Theme.cardRadius : 0,
                                               bottomLeadingRadius: x == 0 && lastY ? Theme.cardRadius : 0,
                                               bottomTrailingRadius: lastX && lastY ? Theme.cardRadius : 0,
                                               topTrailingRadius: lastX && y == 0 ? Theme.cardRadius : 0)
                            .strokeBorder(Theme.faint, lineWidth: Theme.pixel)
                            .frame(width: right - x, height: bottom - y).offset(x: x, y: y)
                            .allowsHitTesting(false)
                    }
                }
        }
    }

    private struct Tile: View {
        let app: ApplicationUsage
        let density: MemoryTile.Density
        let selected: Bool
        let width, height: CGFloat
        let action: () -> Void
        @State private var hover = false

        private var label: String {
            if case .shared = app.group, width < 150 { return "共享" }
            return app.name
        }

        private var inset: CGFloat {
            if width < 100 { return max(0, min(8, (min(width, height) - 16) / 2)) }
            if width >= 56 && height >= 48 { return min(14, (height - 36) / 2) }
            return min(14, max(0, (min(width, height) - 16) / 2))
        }

        var body: some View {
            let value = MemoryState.size(app.bytes)
            let title = "\(app.name) · \(value) · \(app.processes.count) 个进程"
            Button(action: action) {
                content(value).padding(inset)
                    .frame(width: width, height: height, alignment: .topLeading)
                    .background(selected ? Theme.grouped : hover ? Theme.pillHover : app.background ? Theme.inset : Theme.canvas)
                    .clipped().contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusEffectDisabled()
            .onHover { hover = $0 }
            .controlID("memory-" + app.bundleID).accessibilityLabel(title).accessibilityAddTraits(selected ? [.isSelected] : [])
            .help(title)
        }

        @ViewBuilder private func content(_ value: String) -> some View {
            if width >= 48 && height >= 74 {
                let spacing: CGFloat = height >= 124 ? 6 : 2
                VStack(alignment: .leading, spacing: spacing) {
                    AppMark(app: app, size: height >= 80 ? 26 : 20)
                        .padding(.bottom, height >= 90 ? 9 - spacing : 0)
                    if density == .normal {
                        Text(label).ui(13, .semibold).lineLimit(1).minimumScaleFactor(0.85)
                        if height >= 136 {
                            Text("\(app.processes.count) 个进程").ui(11.5, .regular, Theme.control)
                        }
                        Text(value).ui(width >= 180 ? 18 : 16, .semibold).tracking(-0.35).lineLimit(1)
                    } else {
                        compactLabels(value)
                    }
                }
            } else if density == .small {
                HStack(alignment: .top, spacing: 4) {
                    if width >= 60 { AppMark(app: app, size: 18) }
                    VStack(alignment: .leading, spacing: 2) {
                        compactLabels(value)
                    }
                }
            } else if width >= 56 && height >= 48 {
                VStack(alignment: .leading, spacing: 2) {
                    AppMark(app: app, size: 18)
                    Text(label).ui(11, .medium).lineLimit(1)
                }
            } else if min(width, height) >= 19 {
                HStack(alignment: .top, spacing: 5) {
                    AppMark(app: app, size: min(20, min(width, height) - 2 * inset))
                    if width >= 100 { Text(label).ui(11, .medium).lineLimit(1) }
                }
            }
        }

        @ViewBuilder private func compactLabels(_ value: String) -> some View {
            Text(label).ui(11.5, .medium).lineLimit(1).minimumScaleFactor(0.8)
            Text(value).ui(width > 110 ? 16 : 13, .semibold).lineLimit(1).minimumScaleFactor(0.7)
        }
    }
}
