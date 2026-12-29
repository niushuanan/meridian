import SwiftUI
import Instrument
import WorkbenchCore

struct BoardCanvasView: View {
    let state: BoardState
    let openPipeline: (String) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var draggingID: String?
    @State private var dragOffset: CGSize = .zero

    var body: some View {
        let entries = state.visibleCanvasEntries
        let running = state.snapshot.activeRuns
        let isEmptyDay = entries.isEmpty && running.isEmpty && !state.panorama

        GeometryReader { geo in
            ZStack {
                BoardGridCanvas(entries: entries, size: geo.size)
                    .allowsHitTesting(false)

                if isEmptyDay {
                    quietState
                } else {
                    ForEach(entries) { entry in
                        pinItem(entry, in: geo.size)
                    }
                    ForEach(running) { run in
                        runningPin(run, in: geo.size)
                    }
                    if entries.contains(where: { $0.effectiveStatus == .active }) {
                        pipelineDock(entries: entries, in: geo.size)
                    }
                }

                VStack {
                    Spacer()
                    HStack(alignment: .bottom, spacing: 12) {
                        if !isEmptyDay { legendBar }
                        Spacer(minLength: 0)
                        dayScrubber
                        Spacer(minLength: 0)
                        if !isEmptyDay { Color.clear.frame(width: 96, height: 1) }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 16)
                }
            }
        }
        .background(BoardPalette.canvasBg)
    }

    private func pinItem(_ entry: BoardPinEntry, in size: CGSize) -> some View {
        let pin = entry.pin
        let status = entry.effectiveStatus
        let isDragging = draggingID == entry.id
        let x = size.width * pin.posX + (isDragging ? dragOffset.width : 0)
        let y = size.height * pin.posY + (isDragging ? dragOffset.height : 0)
        let accent = status == .active ? BoardPalette.teal
            : status == .done ? Theme.done
            : status == .declined ? BoardPalette.quietMist
            : entry.faded ? BoardPalette.quietMist
            : pin.kind == .frontend ? BoardPalette.amber : BoardPalette.indigo
        let opacity: Double = status == .declined ? 0.64 : entry.faded ? 0.72 : 1.0

        return Button { state.openPin(entry.id) } label: {
            VStack(spacing: 6) {
                HStack(spacing: 8) {
                    PinAnchorGlyph(color: accent, dashed: status == .declined, glowing: status == .unread && !entry.faded)
                    VStack(alignment: .leading, spacing: 2) {
                        if entry.faded {
                            Text("\(entry.ageDays) 天未看 · 渐淡").ui(10.5, .regular, Theme.muted)
                        } else if status == .declined {
                            Text("已不同意 · \(pin.declinedReason.isEmpty ? "已记入避坑" : pin.declinedReason)")
                                .ui(11, .regular, Theme.muted).lineLimit(1)
                        }
                        Text(pin.title).ui(12.5, status == .declined ? .regular : .semibold,
                                           status == .declined || entry.faded ? Theme.control : Theme.ink)
                            .lineLimit(1).frame(maxWidth: 196, alignment: .leading)
                        if status == .active, let flow = entry.flow {
                            Text(flow.statusLine).ui(10.5, .medium, Theme.done).lineLimit(1)
                        } else if status != .declined && !entry.faded {
                            let detail = pin.summary.isEmpty ? pin.environment : pin.environment + " · " + pin.summary
                            Text("\(pin.kind.label) · \(detail)").ui(10.5, .regular, Theme.muted).lineLimit(1)
                        }
                    }
                }
                .padding(.horizontal, 11).padding(.vertical, 8)
                .surfaceCard(radius: 10, edge: status == .unread && !entry.faded ? accent.opacity(0.35) : Theme.line)
                .opacity(opacity)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .controlID("board-pin-" + entry.id)
        .position(x: min(size.width - 125, max(125, x)), y: min(size.height - 96, max(54, y)))
        .gesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    draggingID = entry.id
                    dragOffset = value.translation
                }
                .onEnded { value in
                    let nx = Double((size.width * pin.posX + value.translation.width) / max(1, size.width))
                    let ny = Double((size.height * pin.posY + value.translation.height) / max(1, size.height))
                    draggingID = nil
                    dragOffset = .zero
                    state.movePin(entry.id, x: nx, y: ny)
                }
        )
    }

    private func runningPin(_ run: BoardRun, in size: CGSize) -> some View {
        VStack(spacing: 6) {
            PinAnchorGlyph(color: BoardPalette.indigo, dashed: true, glowing: !reduced)
            Text("Antigravity 正在收集并绘制概念图")
                .ui(12, .medium, Theme.ink2)
            Text(run.environments.joined(separator: "、") + " · " + run.windows.joined(separator: "、"))
                .ui(10.5, .regular, Theme.muted).lineLimit(1)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .surfaceCard(radius: 10, edge: BoardPalette.indigo.opacity(0.35))
        .position(x: size.width * 0.52, y: size.height * 0.72)
    }

    private func pipelineDock(entries: [BoardPinEntry], in size: CGSize) -> some View {
        let firstTask = entries.first { $0.effectiveStatus == .active }?.pin.linkedTaskID ?? ""
        return Button { openPipeline(firstTask) } label: {
            VStack(spacing: 4) {
                ForEach(["交", "付", "流", "水", "线"], id: \.self) { ch in
                    Text(ch).ui(11.5, .medium, Theme.ink2)
                }
                Image(systemName: "arrow.up.right").ui(10, .semibold, Theme.control).padding(.top, 2)
            }
            .padding(.horizontal, 8).padding(.vertical, 12)
            .floatingPanel(radius: 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .controlID("board-pipeline-dock")
        .position(x: size.width - 24, y: size.height * 0.54)
    }

    private var quietState: some View {
        VStack(spacing: 14) {
            QuietRippleGraphic().frame(width: 150, height: 150).allowsHitTesting(false)
            Text(BoardClock.shortLabel(state.selectedDay, today: state.snapshot.today) + "风平浪静")
                .ui(18, .semibold, Theme.ink)
            Text("当日\(state.snapshot.environments.joined(separator: "与"))运行平稳，未捕获明显报错、异常慢等待或操作卡点。")
                .ui(12.5, .regular, Theme.control).multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack(spacing: 6) {
                Capsule().fill(BoardPalette.teal).frame(width: 7, height: 7)
                Text("定时采集正常 · 下次自动推送 明日 03:00").ui(11.5, .medium, Theme.control)
            }
            .padding(.horizontal, 12).frame(height: 26).surfaceCard(radius: 13)
            HStack(spacing: 10) {
                ActionButton("选几个时段立刻补采", icon: "plus", kind: .outline) {
                    state.collectorOpen = true
                }.controlID("board-quiet-collect")
                ActionButton("去「往期沉淀」翻阅历史 →", kind: .ghost) {
                    state.tab = 1
                }.controlID("board-quiet-archive")
            }.padding(.top, 4)
        }
        .padding(.bottom, 36)
    }

    private var legendBar: some View {
        VStack(alignment: .leading, spacing: 5) {
            legendItem(BoardPalette.amber, "前端 UI")
            legendItem(BoardPalette.indigo, "后端 Bug")
            legendItem(BoardPalette.teal, "流向交付")
            legendItem(BoardPalette.quietMist, "未看渐淡")
        }
        .padding(.horizontal, 10).padding(.vertical, 8)
        .floatingPanel(radius: 10)
    }

    private func legendItem(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            Capsule().fill(color).frame(width: 7, height: 7)
            Text(text).ui(11, .regular, Theme.control)
        }
    }

    private var dayScrubber: some View {
        let days = state.snapshot.recentDays(count: 5, now: state.now)
        return HStack(spacing: 4) {
            ActionButton("", icon: "chevron.left") { state.stepDay(-1) }.controlLabel("前一天")
            ForEach(days) { item in
                let active = !state.panorama && state.selectedDay == item.day
                Button { state.selectDay(item.day) } label: {
                    HStack(spacing: 4) {
                        Text(item.label).ui(12, active ? .semibold : .regular, active ? Theme.ink : Theme.control)
                        if item.unreadCount > 0 && !active {
                            Capsule().fill(BoardPalette.amber).frame(width: 5, height: 5)
                        }
                    }
                    .padding(.horizontal, 9).frame(height: 26)
                    .insetWell(radius: 6, color: active ? Theme.selection : .clear)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain).focusEffectDisabled()
            }
            ActionButton("", icon: "chevron.right") { state.stepDay(1) }
                .disabled(state.selectedDay >= state.snapshot.today).controlLabel("后一天")
            Hairline(axis: .vertical).frame(height: 14).padding(.horizontal, 4)
            Button { state.panorama.toggle() } label: {
                Text("近 7 天全景").ui(12, state.panorama ? .semibold : .regular, state.panorama ? Theme.ink : Theme.control)
                    .padding(.horizontal, 9).frame(height: 26)
                    .insetWell(radius: 6, color: state.panorama ? Theme.selection : .clear)
            }.buttonStyle(.plain).focusEffectDisabled().controlID("board-panorama")
        }
        .padding(.horizontal, 8).frame(height: 36).floatingPanel(radius: 10)
    }
}

private struct PinAnchorGlyph: View {
    let color: Color
    let dashed: Bool
    let glowing: Bool

    var body: some View {
        Canvas { ctx, size in
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            if glowing {
                let halo = Path(ellipseIn: CGRect(x: mid.x - 10, y: mid.y - 10, width: 20, height: 20))
                ctx.fill(halo, with: .color(color.opacity(0.18)))
            }
            let core = Path(ellipseIn: CGRect(x: mid.x - 5.5, y: mid.y - 5.5, width: 11, height: 11))
            if dashed {
                ctx.stroke(core, with: .color(color.opacity(0.85)),
                           style: StrokeStyle(lineWidth: 1.2, dash: [2.5, 2.2]))
            } else {
                ctx.fill(core, with: .color(color))
            }
        }
        .frame(width: 22, height: 22).accessibilityHidden(true)
    }
}

private struct BoardGridCanvas: View {
    let entries: [BoardPinEntry]
    let size: CGSize

    private static let tile: CGImage? = {
        let side = 48
        let space = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(data: nil, width: side, height: side, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.setFillColor(red: 0.831, green: 0.847, blue: 0.875, alpha: 0.55)
        ctx.fillEllipse(in: CGRect(x: 22, y: 22, width: 4, height: 4))
        return ctx.makeImage()
    }()

    var body: some View {
        ZStack {
            if let tile = Self.tile {
                Image(decorative: tile, scale: 2).resizable(resizingMode: .tile)
            }
            let active = entries.filter { $0.effectiveStatus == .active }
            if !active.isEmpty {
                Canvas { ctx, canvasSize in
                    let dock = CGPoint(x: canvasSize.width - 42, y: canvasSize.height * 0.54)
                    for item in active {
                        let start = CGPoint(x: canvasSize.width * item.pin.posX + 90, y: canvasSize.height * item.pin.posY)
                        var curve = Path()
                        curve.move(to: start)
                        curve.addCurve(to: dock,
                                       control1: CGPoint(x: (start.x + dock.x) * 0.52, y: start.y),
                                       control2: CGPoint(x: (start.x + dock.x) * 0.62, y: dock.y))
                        ctx.stroke(curve, with: .color(BoardPalette.teal.opacity(0.58)),
                                   style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
                    }
                }
            }
        }
    }
}

private struct QuietRippleGraphic: View {
    var body: some View {
        Canvas { ctx, size in
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            for r: CGFloat in [18, 36, 54, 70] {
                let ring = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2))
                ctx.stroke(ring, with: .color(BoardPalette.gridMark.opacity(0.75 - Double(r) / 140)),
                           style: StrokeStyle(lineWidth: 0.9))
            }
            ctx.fill(Path(ellipseIn: CGRect(x: c.x - 3.5, y: c.y - 3.5, width: 7, height: 7)),
                     with: .color(BoardPalette.quietMist))
        }
    }
}
