import SwiftUI
import Instrument
import WorkbenchCore

struct BoardBrief: View {
    let state: BoardState
    @Environment(Workspace.self) private var workspace

    var body: some View {
        let entries = state.briefEntries
        VStack(spacing: 15) {
            HStack(spacing: 10) {
                SpriteView(size: 30, poster: 0)
                VStack(alignment: .leading, spacing: 4) {
                    let title = workspace.agentName + " 今日早报"
                    Text(title).ui(15, .semibold).fixedSize(horizontal: false, vertical: true)
                        .scrollTargetFrame(title)
                    Text(entries.isEmpty ? "今天暂无新发现" : "今天发现 \(entries.count) 项，可连续打开多张查看")
                        .ui(11.5, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
                }.frame(maxWidth: .infinity, alignment: .leading)
                ActionButton("", icon: "xmark", action: state.dismissBrief)
                    .controlLabel("关闭早报")
            }
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(entries) { entry in
                        Button { state.openPin(entry.id) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                Text(entry.pin.title).ui(13, .semibold).lineSpacing(2)
                                    .fixedSize(horizontal: false, vertical: true)
                                BoardLabels(entry: entry, limit: 2)
                            }
                            .padding(12).frame(maxWidth: .infinity, alignment: .leading)
                            .boardSurface(entry.pin.kind, spread: 98, radius: 9,
                                          edge: state.reviews.last?.id == entry.id ? Theme.muted : Theme.line)
                        }
                        .buttonStyle(.plain).focusEffectDisabled().controlID("board-brief-" + entry.id)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            ActionButton("收起看画布", kind: .outline, height: 26, action: state.dismissBrief)
        }
        .padding(15).frame(maxWidth: .infinity, maxHeight: .infinity)
        .boardSurface(.ux, spread: 158).controlID("board-brief-card")
    }
}

struct BoardCollectorCard: View {
    @Bindable var state: BoardState
    @Environment(Workspace.self) private var workspace
    private let presets = [BoardRun.yesterday, "今日至今（00:00–当前）", "近 6 小时实时日志"]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                SpriteView(size: 24, poster: 0)
                let title = "选时段让 " + workspace.agentName + " 巡检"
                Text(title).ui(15, .semibold).fixedSize(horizontal: false, vertical: true)
                    .scrollTargetFrame(title)
            }
            ViewThatFits(in: .vertical) {
                environments
                ScrollView { environments }.frame(height: 110)
            }.frame(maxHeight: 110, alignment: .topLeading).fixedSize(horizontal: false, vertical: true)
            Hairline()
            VStack(alignment: .leading, spacing: 8) {
                ForEach(presets, id: \.self) { win in
                    let on = state.collectWindows.contains(win)
                    Button { toggle(&state.collectWindows, win) } label: {
                        HStack(spacing: 9) {
                            Image(systemName: on ? "checkmark.square.fill" : "square")
                                .ui(16, .medium, on ? Theme.ink : Theme.muted)
                            Text(win).ui(13, .regular)
                            Spacer()
                        }.frame(height: 24).contentShape(Rectangle())
                    }.buttonStyle(.plain).focusEffectDisabled().controlLabel(win)
                }
            }
            WorkbenchTextField("自定义时段（如 12/28 14:00–20:00）", text: $state.customWindow, icon: nil, height: 34)
            Button(action: state.triggerCollect) {
                HStack(spacing: 7) {
                    Text("立即巡检")
                    Image(systemName: "arrow.up.right")
                }.ui(13.5, .medium, Theme.canvas).frame(maxWidth: .infinity, minHeight: 35)
                    .insetWell(radius: 8, color: Theme.ink)
            }
            .buttonStyle(.plain).focusEffectDisabled().controlID("board-collect-submit")
        }
        .padding(20).frame(width: 326).boardSurface(.ux, spread: 155)
        .controlID("board-collector-card")
    }

    private var environments: some View {
        BoardWrap {
            ForEach(state.snapshot.configuredEnvironments, id: \.self) { env in
                let on = state.collectEnvs.contains(env)
                Button { toggle(&state.collectEnvs, env) } label: {
                    HStack(spacing: 5) {
                        if on { Image(systemName: "checkmark").ui(11, .semibold) }
                        Text(env).ui(12.5, on ? .medium : .regular, on ? Theme.ink : Theme.control)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(on ? Theme.selection : Theme.inset, in: Capsule())
                }.buttonStyle(.plain).focusEffectDisabled().controlLabel(env)
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func toggle(_ list: inout [String], _ value: String) {
        if let idx = list.firstIndex(of: value) { list.remove(at: idx) } else { list.append(value) }
    }
}

struct BoardMemories: View {
    let state: BoardState

    var body: some View {
        let memories = state.snapshot.entries.filter { $0.status == .declined }
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("已避坑").ui(14.5, .semibold)
                Spacer()
                ActionButton("", icon: "xmark") { state.tool = nil }.controlLabel("关闭已避坑")
            }
            if memories.isEmpty {
                Text("这里会保留你暂不同意的方案。").ui(12.5, .regular, Theme.control)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(memories) { entry in
                            Hairline()
                            HStack(alignment: .top, spacing: 12) {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(entry.pin.title).ui(13, .medium)
                                    if !entry.pin.declinedReason.isEmpty {
                                        Text(entry.pin.declinedReason).ui(12, .regular, Theme.control)
                                    }
                                }.frame(maxWidth: .infinity, alignment: .leading)
                                ActionButton("恢复", kind: .outline, height: 26) { state.restore(entry.pin) }
                                    .controlID("board-restore-" + entry.id)
                            }
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: 310).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16).frame(width: 340).surfaceCard().controlID("board-memory-card")
    }
}
