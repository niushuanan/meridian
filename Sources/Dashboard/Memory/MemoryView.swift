import SwiftUI
import WorkbenchCore
import Instrument
import MenuPanel

struct MemoryBoardView: View {
    let state: MemoryState
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("内存看板").ui(14, .semibold).allowsHitTesting(false)
                Spacer(minLength: 0)
                Text("每 3 秒更新").ui(11.5, .regular, Theme.control)
                ActionButton("重新读取", icon: "arrow.clockwise", spinning: state.sampling, action: state.sample)
                    .disabled(state.sampling)
                    .help(state.snapshot.map { "上次读取 " + Display.date($0.system.generatedAt, "HH:mm:ss") } ?? "读取进程占用")
            }.pageHeader()
            if let snapshot = state.snapshot {
                GeometryReader { proxy in
                    let height = proxy.size.height
                    let compact = height < 600
                    VStack(alignment: .leading, spacing: 12) {
                        MemoryOverview(memory: snapshot.system)
                        MemoryTreemap(state: state)
                            .frame(height: compact ? max(178, height * 0.365) : min(360, height * 0.395))
                            .accessibilityLabel("应用物理占用，选择应用查看子进程")
                        if let current = state.current {
                            VStack(spacing: 0) {
                                tools(current)
                                MemoryTable(state: state)
                            }.surfaceCard()
                        }
                    }.frame(maxWidth: Theme.maxPageWidth)
                        .padding(.horizontal, 24).padding(.vertical, compact ? 12 : 16).frame(maxWidth: .infinity)
                }
            } else {
                Notice(title: state.failure.isEmpty ? "正在读取进程占用" : state.failure)
            }
        }
    }

    private func tools(_ app: ApplicationUsage) -> some View {
        @Bindable var state = state
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                if let candidate = state.quitting {
                    AppMark(app: app, size: 20)
                    Text("强制退出 \(candidate.name)？未保存的内容可能会丢失。").ui(13, .medium).lineLimit(2)
                    Spacer(minLength: 0)
                    ActionButton("取消") { state.cancelConfirmation() }
                    ActionButton("确认强制退出", kind: .outline, tint: Theme.failed) { state.quit(force: true) }
                } else {
                    Text(app.name).ui(12.5, .semibold).lineLimit(1)
                        .help(app.name + " · " + MemoryState.size(app.bytes))
                    TracklessSeg(items: ["子进程", "全部应用"], selected: $state.table,
                                 counts: [app.processes.count, nil], compact: true)
                    Spacer(minLength: 0)
                    ActionButton("复制路径") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(app.path, forType: .string)
                    }.disabled(app.background || app.path.isEmpty).help(app.path)
                    ActionButton("安全退出") { state.quit() }.disabled(!app.canQuit || state.pending)
                    ActionButton("强制退出", tint: Theme.failed) { state.requestForce() }
                        .disabled(!app.canQuit || state.pending)
                    WorkbenchTextField("搜索应用或进程", text: $state.query, height: 28).frame(width: 146)
                }
            }.padding(.horizontal, 14).frame(height: 46)
                .background(alignment: .bottom) { Hairline() }
            if !state.failure.isEmpty || !state.message.isEmpty {
                Text(state.failure.isEmpty ? state.message : state.failure)
                    .ui(12, .medium, state.failure.isEmpty ? Theme.ink2 : Theme.failed).padding(.bottom, 8)
            }
        }
    }
}

private struct MemoryOverview: View {
    let memory: PhysicalMemory

    var body: some View {
        let lead = "已使用 \(MemoryState.size(memory.used))（共 \(MemoryState.size(memory.total))），剩余 \(MemoryState.size(memory.remainingBytes))。"
        let swap = memory.swapUsed.map { " · 交换 " + MemoryState.size($0) } ?? ""
        let rest = "内存\(memory.pressure) · 应用 \(MemoryState.size(memory.appMemory)) · 已压缩 \(MemoryState.size(memory.compressed))"
            + " · 系统固定 \(MemoryState.size(memory.wired))" + swap + "。"
        VStack(alignment: .leading, spacing: 11) {
            TwoToneHeadline(lead: lead, rest: rest)
            GeometryReader { geometry in
                let colors = [Theme.graphite, Theme.done, Theme.pill]
                let bytes = [memory.used, memory.cached, memory.free]
                HStack(spacing: 0) {
                    ForEach(bytes.indices, id: \.self) { i in
                        colors[i].frame(width: geometry.size.width * Double(bytes[i]) / Double(memory.total))
                    }
                }
            }.frame(height: 4).clipShape(Capsule())
                .help("已用 \(MemoryState.size(memory.used)) · 可回收缓存 \(MemoryState.size(memory.cached)) · 空闲 \(MemoryState.size(memory.free))")
        }.padding(.vertical, 3)
    }
}

private struct MemoryTable: View {
    @Bindable var state: MemoryState

    var body: some View {
        let rows = state.rows
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                ForEach([MemoryState.Sort.name, .pid, .bytes], id: \.rawValue) { key in
                    Button { state.sort(key) } label: {
                        HStack(spacing: 4) {
                            Text(key.rawValue)
                            if state.order == key { Image(systemName: state.descending ? "arrow.down" : "arrow.up").font(.system(size: 10)) }
                        }.ui(11.5, .medium, state.order == key ? Theme.ink : Theme.control).frame(height: 28)
                            .frame(width: key == .bytes ? 96 : nil, alignment: .trailing)
                    }.focusEffectDisabled()
                    if key == .name { Spacer() }
                }
            }.frame(height: 30).ruled()
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        if state.table == 1 {
                            Button { state.select(row.app) } label: { detail(row) }.focusEffectDisabled()
                        } else {
                            detail(row).textSelection(.enabled)
                        }
                    }
                    if rows.isEmpty { Text("没有匹配的记录").ui(12, .regular, Theme.control).padding(.top, 10) }
                }
            }
        }.padding(.horizontal, 14).padding(.bottom, 4).frame(maxHeight: .infinity)
    }

    private func detail(_ row: MemoryState.Detail) -> some View {
        HStack(spacing: 8) {
            if state.table == 1 { AppMark(app: row.app, size: 18) }
            Text(row.name).fixedSize(horizontal: false, vertical: true)
            Spacer()
            Text(row.pid > 0 ? "PID \(String(row.pid))" : "系统进程").ui(11.5, .regular, Theme.control)
            Text(MemoryState.size(row.bytes, digits: 2)).ui(12.5, .medium).frame(width: 96, alignment: .trailing)
            if state.table == 1 { Image(systemName: "chevron.right").ui(10, .medium, Theme.control) }
        }.frame(minHeight: 36).ruled().contentShape(Rectangle())
    }
}
