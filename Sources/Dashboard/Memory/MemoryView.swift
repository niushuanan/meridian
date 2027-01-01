import SwiftUI
import WorkbenchCore
import Instrument
import MenuPanel

struct MemoryBoardView: View {
    let state: MemoryState
    var body: some View {
        @Bindable var state = state
        VStack(spacing: 0) {
            PageHeader(page: .memory) { _ in
                InsetSeg(items: MemoryDimension.allCases.map(\.title), selected: $state.dimension.choiceIndex)
                    .controlID("memory-dimension")
                Spacer(minLength: 0)
                Text("每 3 秒更新").ui(11.5, .regular, Theme.control)
                ActionButton("重新读取", icon: "arrow.clockwise", spinning: state.sampling, action: state.sample)
                    .disabled(state.sampling)
                    .help(state.snapshot.map { "上次读取 " + Display.date($0.system.generatedAt, "HH:mm:ss") } ?? "读取进程占用")
            }
            if let snapshot = state.snapshot {
                GeometryReader { proxy in
                    let height = proxy.size.height
                    let compact = height < 600
                    let treemapHeight = state.pressure.visible
                        ? min(360, height * 0.34)
                        : (compact ? max(178, height * 0.365) : min(360, height * 0.395))
                    VStack(alignment: .leading, spacing: 12) {
                        MemoryOverview(memory: snapshot.system)
                        if state.pressure.visible { pressureNotice }
                        MemoryTreemap(state: state)
                            .frame(height: treemapHeight)
                            .accessibilityLabel(state.dimension.title + "查看内存占用，选择区块查看进程")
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
        .overlay(alignment: .bottom) {
            if state.snapshot != nil && (!state.failure.isEmpty || !state.message.isEmpty) {
                let text = state.failure.isEmpty ? state.message : state.failure
                let close: (() -> Void)? = state.pending ? nil : { state.clearMessage() }
                FloatingToast(text: text,
                              tone: state.failure.isEmpty ? Theme.ink2 : Theme.failed,
                              dismiss: close)
                    .padding(.bottom, 18)
            }
        }
    }

    private var pressureNotice: some View {
        HStack(spacing: 9) {
            Image(systemName: "exclamationmark.triangle").ui(13, .medium, Theme.graphite)
            Text(state.pressureText).ui(12).lineLimit(2)
            Spacer(minLength: 0)
            ActionButton("忽略", trailingIcon: "xmark", height: 24, action: state.ignorePressure)
                .controlID("memory-ignore").help("本次压力解除前不再提醒")
        }
        .padding(.horizontal, 12).frame(minHeight: 34)
        .insetWell(radius: 8, color: Theme.inset).hairline(radius: 8)
    }

    private func tools(_ app: ApplicationUsage) -> some View {
        @Bindable var state = state
        return HStack(spacing: 6) {
            Text(app.name).ui(12.5, .semibold).lineLimit(1)
                .help(app.name + " · " + MemoryState.size(app.bytes))
            InsetSeg(items: ["子进程", "全部应用"], selected: $state.table,
                     counts: [app.processes.count, nil], compact: true)
            Spacer(minLength: 0)
            if !app.path.isEmpty {
                ActionButton("复制路径") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(app.path, forType: .string)
                }.disabled(app.background).help(app.path)
                ActionButton("安全退出") { state.quit() }.disabled(!app.canQuit || state.pending)
                ActionButton("强制退出") { state.requestForce() }.disabled(!app.canQuit || state.pending)
            }
            WorkbenchTextField("搜索应用或进程", text: $state.query, height: 28).frame(width: 146)
        }.padding(.horizontal, 14).frame(height: 46)
            .background(alignment: .bottom) { Hairline() }
    }
}

struct MemoryQuitDialog: View {
    let state: MemoryState
    let app: MemoryState.Detail

    var body: some View {
        ConfirmDialog(
            title: "强制退出 \(app.name)？",
            detail: "强制退出会立即终止进程，未保存的内容可能会丢失。",
            dialogID: "memory-quit-dialog",
            busy: state.pending,
            dismiss: state.cancelConfirmation
        ) {
            Text("PID \(app.pid) · 占用 \(MemoryState.size(app.bytes))")
                .ui(12, .regular, Theme.control).padding(.top, 6)
        } actions: {
            Spacer()
            ActionButton("取消", kind: .outline, height: 30, radius: 7, action: state.cancelConfirmation)
                .controlID("cancel-memory-quit")
            ActionButton("确认强制退出", kind: .primary, tint: Theme.failed, height: 30, radius: 7) {
                state.quit(force: true)
            }.controlID("confirm-memory-quit")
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
    let state: MemoryState
    private var all: Bool { state.table == 1 }

    var body: some View {
        let rows = state.rows
        GeometryReader { area in
            let nameWidth = area.size.width * (all ? 0.34 : 0.28)
            VStack(spacing: 0) {
                HStack(spacing: 8) {
                    sort(.name).frame(width: nameWidth, alignment: .leading)
                    sort(.pid).frame(width: 132, alignment: .leading)
                    Text("任务关联").ui(11.5, .medium, Theme.control).frame(maxWidth: .infinity, alignment: .leading)
                    sort(.bytes).frame(width: 84, alignment: .trailing)
                    Color.clear.frame(width: all ? 14 : 132)
                }.frame(height: 30).ruled()
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(rows) { row in
                            if all {
                                Button {
                                    state.dimension = .application
                                    state.select(row.app)
                                } label: { detail(row, width: nameWidth) }
                                    .buttonStyle(.plain).focusEffectDisabled()
                            } else { detail(row, width: nameWidth) }
                        }
                        if rows.isEmpty { Text("没有匹配的记录").ui(12, .regular, Theme.control).padding(.top, 10) }
                    }
                }
            }
        }.padding(.horizontal, 14).padding(.bottom, 4)
    }

    private func sort(_ key: MemoryState.Sort) -> some View {
        Button { state.sort(key) } label: {
            HStack(spacing: 4) {
                Text(key.rawValue)
                if state.order == key {
                    Image(systemName: state.descending ? "arrow.down" : "arrow.up").font(.system(size: 10))
                }
            }.ui(11.5, .medium, state.order == key ? Theme.ink : Theme.control).frame(height: 28)
        }.buttonStyle(.plain).focusEffectDisabled()
    }

    private func detail(_ row: MemoryState.Detail, width: CGFloat) -> some View {
        let name = row.name + (row.process != nil && row.pid == row.app.pid ? "（主进程）" : "")
        let started = row.started
        let note = started.isEmpty ? "" : " · " + started
        let pid = row.pid > 0 ? "PID \(String(row.pid))" + note : "系统进程"
        let owner = row.owner?.client.name ?? row.app.name
        return HStack(spacing: 8) {
            HStack(spacing: 6) {
                if all { AppMark(app: row.app, size: 18) }
                Text(name).ui(12.5).lineLimit(1)
                if !all && !row.name.localizedCaseInsensitiveContains(owner) {
                    Text(owner).ui(11, .regular, Theme.control).lineLimit(1)
                }
            }.frame(width: width, alignment: .leading).help(name + " · " + owner)
            Text(pid).ui(11.5, .regular, Theme.control).frame(width: 132, alignment: .leading)
            Text(row.relation).ui(12).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(row.relation)
            Text(MemoryState.size(row.bytes, digits: 2)).ui(12.5, .medium).frame(width: 84, alignment: .trailing)
            if all {
                Image(systemName: "chevron.right").ui(10, .medium, Theme.control).frame(width: 14)
            } else {
                HStack(spacing: 0) {
                    if row.app.canQuit {
                        ActionButton("安全退出", height: 24) { state.quit(row) }
                        ActionButton("强制退出", height: 24) { state.requestForce(row) }
                    }
                }.frame(width: 132, alignment: .trailing).disabled(state.pending)
            }
        }.frame(minHeight: 36).ruled().contentShape(Rectangle())
    }
}
