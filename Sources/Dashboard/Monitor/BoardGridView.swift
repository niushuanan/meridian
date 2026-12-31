import SwiftUI
import Instrument
import WorkbenchCore

enum BoardGridFilter: String, CaseIterable {
    case all = "全部", unread = "待审阅", active = "处理中", done = "已解决"

    func includes(_ entry: BoardPinEntry) -> Bool {
        switch self {
        case .all: true
        case .unread: entry.status == .unread
        case .active: entry.status == .active || entry.status == .verifying
        case .done: entry.status == .done
        }
    }
}

extension BoardState {
    func trackGridHover(_ id: String, inside: Bool) {
        if inside { hoveredGridCard = id }
        else if hoveredGridCard == id { hoveredGridCard = nil }
    }

    func changeLayout() {
        if layout == .carousel { showGrid() }
        else if let entry = cards.first(where: { $0.id == selection && gridFilter.includes($0) })
                    ?? cards.first(where: gridFilter.includes) ?? cards.first {
            openPin(entry.id, fromGrid: true)
        }
    }

    func destinationName(_ plan: BoardRoutePlan) -> String {
        WorkProject.assigned(plan.workspace, in: config, profile: profile ?? home)
            ?? WorkProject(plan.workspace, rules: config.projects).displayName
    }
}

struct BoardReviewBar: View {
    let state: BoardState
    let entries: [BoardPinEntry]
    let index: Int?

    var body: some View {
        HStack(spacing: 8) {
            if state.layout == .grid {
                ForEach(BoardGridFilter.allCases.indices, id: \.self) { i in
                    let status = BoardGridFilter.allCases[i]
                    let count = entries.count(where: status.includes)
                    let selected = state.gridFilter == status
                    Button { state.gridFilter = status } label: {
                        HStack(spacing: 5) {
                            Text(status.rawValue).ui(12.5, selected ? .semibold : .regular, selected ? Theme.ink : Theme.control)
                            Text(String(count)).ui(12, .medium, selected ? Theme.ink : Theme.muted).monospacedDigit()
                        }
                        .padding(.horizontal, 6).frame(height: 28).contentShape(Rectangle())
                        .overlay(alignment: .bottom) { if selected { Hairline(color: Theme.ink) } }
                    }
                    .buttonStyle(.plain).controlID("board-filter-" + String(i))
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            } else {
                if state.fromGrid {
                    ActionButton("返回画布", action: state.showGrid).controlID("board-grid-back")
                    Hairline(axis: .vertical).frame(height: 12)
                }
                let position = index.map { "\($0 + 1) / \(entries.count)　\(entries[$0].status.label)" }
                Text(position ?? "\(entries.count) / \(entries.count)　已审阅")
                    .ui(12, .medium, Theme.control).monospacedDigit().controlID("board-carousel-position")
            }
            Spacer()
            layoutButton(.carousel, icon: "rectangle.stack", title: "聚焦轮盘", id: "carousel")
            layoutButton(.grid, icon: "square.grid.2x2", title: "画布总览", id: "grid")
        }
        .padding(.horizontal, 24).frame(height: 44).background(Theme.canvas).ruled()
        .disabled(state.sending).controlID("board-review-bar")
    }

    private func layoutButton(_ layout: BoardState.Layout, icon: String, title: String, id: String) -> some View {
        let active = state.layout == layout
        return ActionButton("", icon: icon, tint: active ? Theme.ink : Theme.faint) {
            if !active { state.changeLayout() }
        }
        .insetWell(radius: Theme.rowRadius, color: active ? Theme.pill : .clear)
        .accessibilityLabel(title).accessibilityAddTraits(active ? .isSelected : [])
            .help(title + "  G").controlID("board-layout-" + id).tourCue(layout == .grid ? .grid : nil)
    }
}

struct BoardGridView: View {
    let state: BoardState
    let entries: [BoardPinEntry]
    let width: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let count = width >= 960 ? 3 : width >= 560 ? 2 : 1
        let results = entries.filter(state.gridFilter.includes)
        ScrollView {
            BoardGridTiles(state: state, entries: results, columns: count)
            .padding(.horizontal, 24).padding(.vertical, 18)
            .animation(reduced ? nil : .easeOut(duration: 0.2), value: results.map(\.id))
            if results.isEmpty {
                Text("没有符合条件的发现").ui(13, .regular, Theme.control)
                ActionButton("显示全部") { state.gridFilter = .all }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .controlID("board-grid")
    }
}

struct BoardGridTiles: View {
    let state: BoardState
    let entries: [BoardPinEntry]
    let columns: Int
    @Environment(\.tourShowcasing) private var demo

    var body: some View {
        let dense = demo && columns == 2
        let layout = Array(repeating: GridItem(.flexible(), spacing: 14), count: columns)
        LazyVGrid(columns: layout, spacing: dense ? 4 : 14) {
            ForEach(entries) { entry in
                GridDiscovery(state: state, entry: entry, dense: dense)
            }
        }
    }
}

private struct GridDiscovery: View {
    let state: BoardState
    let entry: BoardPinEntry
    let dense: Bool
    private var hovered: Bool { state.hoveredGridCard == entry.id }
    private var footerHeight: CGFloat { dense ? 30 : 38 }

    var body: some View {
        let pin = entry.pin
        let plan = state.pendingDispatches[pin.id]?.target.plan ?? state.route(for: pin)
        let name = state.destinationName(plan)
        Button(action: focus) {
            VStack(alignment: .leading, spacing: dense ? 5 : 11) {
                HStack(spacing: 8) {
                    Text(pin.severity.rawValue.uppercased()).ui(12, .semibold, pin.severity.tone)
                    Text(pin.environment).ui(11.5, .regular, Theme.control).lineLimit(1)
                }.frame(height: 22)
                Text(pin.title).ui(14, .semibold).lineSpacing(3).lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Text(entry.signal(limit: 2)).ui(12, .regular, Theme.ink2).lineLimit(1)
            }
            .padding(.horizontal, 16).padding(.top, dense ? 6 : 12).padding(.bottom, footerHeight)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: dense ? 134 : 168, alignment: .top)
            .surfaceCard(radius: 14, edge: hovered ? Theme.muted.opacity(0.6) : Theme.line)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain).controlID("board-grid-card-" + pin.id)
        .tourCue(pin.id == "polling" ? .finding : nil)
        .overlay(alignment: .bottom) {
            HStack(spacing: 6) {
                HStack(spacing: 6) {
                    if let agent = state.receiver(plan) { AgentLogo(agent: agent, size: 14) }
                    Text(name.isEmpty ? "选择工作区" : name).ui(11.5, .medium, Theme.control).lineLimit(1)
                }.allowsHitTesting(false).scrollTargetFrame("board-grid-destination-" + pin.id)
                Spacer(minLength: 0)
                if hovered {
                    let height: CGFloat = dense ? 24 : 26
                    HStack(spacing: 2) {
                        if entry.status == .unread && state.pendingDispatches[entry.id] == nil && !pin.awaitingReceipt {
                            ActionButton("忽略", height: height) { state.ignore(pin) }.controlID("board-grid-ignore-" + pin.id)
                        }
                        ActionButton("聚焦", tint: Theme.ink, height: height, action: focus).controlID("board-grid-focus-" + pin.id)
                    }.padding(.trailing, -7)
                } else if entry.status != .unread {
                    Text(entry.deliveryLabel ?? entry.status.label).ui(11.5, .medium, BoardPalette.sage).fixedSize()
                        .allowsHitTesting(false).scrollTargetFrame("board-grid-status-" + pin.id)
                }
            }
            .frame(height: footerHeight).overlay(alignment: .top) { Hairline() }.padding(.horizontal, 16)
        }
        .onHover { [weak state, id = entry.id] inside in state?.trackGridHover(id, inside: inside) }
        .onDisappear { state.trackGridHover(entry.id, inside: false) }
    }

    private func focus() { state.openPin(entry.id, fromGrid: true) }
}
