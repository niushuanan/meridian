import SwiftUI
import MenuPanel
import Instrument
import WorkbenchCore

struct RouterScopePanel: View {
    static let width: CGFloat = 510
    static let inset: CGFloat = 18
    @Bindable var state: RouterScopeState
    let height: CGFloat

    private var folders: [RouterScope.Folder] { state.overview.scope.folders.filter { $0.client == state.client } }
    private var enabled: [RouterScope.Folder] { folders.filter(\.enabled) }
    private var disabled: [RouterScope.Folder] { folders.filter { !$0.enabled } }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("路由范围").ui(14, .semibold)
                    Spacer()
                    Text("已启用 \(enabled.count) / \(folders.count)").ui(11, .medium, Theme.control)
                        .padding(.horizontal, 9).frame(height: 21).insetWell(radius: 10.5, color: Theme.pill)
                }
                Text("每个 Agent 只查找和汇总自己已启用的目录。")
                    .ui(11.5, .regular, Theme.muted)
            }
            let agents = state.agents
            if !agents.isEmpty {
                ScrollView(.horizontal) {
                    InsetSeg(items: agents.map(\.name), selected: Binding(
                        get: { agents.firstIndex { $0.client == state.client } ?? 0 },
                        set: { i in state.select(agents[i].client) }),
                        brands: agents.map(\.brand))
                }.scrollBounceBehavior(.basedOnSize).fixedSize(horizontal: false, vertical: true)
            }
            if folders.isEmpty {
                let name = agents.first { $0.client == state.client }?.name
                Text(name.map { "请先在 \($0) 打开项目目录。" } ?? "请先在系统设置中启用支持派发任务的 Agent。")
                    .ui(12, .regular, Theme.muted)
                    .frame(maxWidth: .infinity, minHeight: 78)
                    .insetWell()
            } else {
                directoryList
            }
            Hairline()
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.summaryProvider.map { "对话摘要 · " + $0.name } ?? "尚未设置摘要基座")
                        .ui(12, .medium, Theme.ink2).lineLimit(1)
                    let tip = state.status.isEmpty ? "只更新有新问答的对话，每条摘要不超过 200 字" : state.status
                    Text(state.error.isEmpty ? tip : state.error)
                        .ui(10.5, .regular, state.error.isEmpty ? Theme.muted : Theme.failed)
                        .lineLimit(2).help(state.error)
                }
                Spacer(minLength: 0)
                ActionButton(state.updating ? "正在更新" : "立即补齐摘要", icon: "arrow.clockwise", kind: .outline,
                             height: 29, spinning: state.updating) {
                    state.finishAlias()
                    state.update(backfill: true)
                }.disabled(state.updating || state.count == 0 || state.summaryProvider == nil).controlID("scope-sync")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(width: Self.width).floatingPanel(radius: Theme.cardRadius)
        .controlID("scope-panel")
        .task { await state.refresh() }
    }

    private var directoryList: some View {
        let visible = enabled + (state.expanded ? disabled : [])
        let footer: CGFloat = disabled.isEmpty ? 0 : 40
        let content = CGFloat(visible.count) * 62 + footer
        return ScrollView {
            VStack(spacing: 0) {
                ForEach(enabled) { folder in row(folder) }
                if !disabled.isEmpty {
                    Button {
                        state.finishAlias()
                        state.expanded.toggle()
                    } label: {
                        HStack(spacing: 7) {
                            Image(systemName: state.expanded ? "chevron.down" : "chevron.right")
                                .ui(10, .semibold, Theme.faint).frame(width: 14)
                            Text("未启用 \(disabled.count) 个目录").ui(11.5, .medium, Theme.muted)
                            Spacer()
                            Text(state.expanded ? "收起" : "展开").ui(11.5, .medium, Theme.control)
                        }
                        .padding(.horizontal, 14).frame(height: 40).background(Theme.inset).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).focusEffectDisabled().controlID("scope-disabled")
                    if state.expanded {
                        ForEach(disabled) { folder in row(folder) }
                    }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(content, max(100, height - 222)))
        .surfaceCard(radius: 10)
    }

    private func row(_ folder: RouterScope.Folder) -> some View {
        let index = folders.firstIndex(where: { $0.id == folder.id }) ?? 0
        return ScopeDirectory(state: state, folder: folder, index: index)
    }
}

private struct ScopeDirectory: View {
    @Bindable var state: RouterScopeState
    let folder: RouterScope.Folder
    let index: Int

    private var path: String {
        guard let base = state.profile?.path, folder.path.hasPrefix(base + "/") else { return folder.path }
        return "~" + folder.path.dropFirst(base.count)
    }

    private var recent: String? {
        guard let last = state.overview.latest[folder.id] else { return nil }
        let minutes = max(0, Int(-last.timeIntervalSinceNow / 60))
        if minutes < 1 { return "刚刚更新" }
        if minutes < 60 { return "\(minutes) 分钟前更新" }
        if minutes < 1440 { return "\(minutes / 60) 小时前更新" }
        return "\(minutes / 1440) 天前更新"
    }

    var body: some View {
        HStack(spacing: 9) {
            Image(systemName: "folder").ui(12, .medium, Theme.muted).frame(width: 14)
                .padding(.bottom, 20)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(folder.name).ui(12.5, .semibold).lineLimit(1).layoutPriority(1).help(path)
                    if state.editing == folder.id {
                        WorkbenchTextField("项目备注", text: $state.draft, icon: nil, height: 23, size: 11.5,
                            focusOnAppear: true, submit: { state.finishAlias() }, cancel: { state.finishAlias(save: false) })
                            .frame(minWidth: 88, maxWidth: 178)
                            .controlID("scope-alias-\(index)")
                    } else {
                        Button { state.editAlias(folder) } label: {
                            HStack(spacing: 5) {
                                Text(folder.alias.isEmpty ? "项目备注" : folder.alias)
                                    .ui(11.5, .medium, folder.alias.isEmpty ? Theme.faint : Theme.control).lineLimit(1)
                                Image(systemName: "pencil").ui(10, .medium, Theme.muted)
                            }
                            .padding(.horizontal, 8).frame(height: 21)
                            .insetWell(radius: Theme.segRadius, color: Theme.pill).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).focusEffectDisabled().help("编辑项目备注")
                        .controlID("scope-edit-\(index)")
                    }
                }.frame(height: 24)
                HStack(spacing: 7) {
                    if folder.enabled {
                        Text("\(state.overview.counts[folder.id, default: 0]) 条对话摘要").fixedSize()
                        if let recent { Text("·"); Text(recent).fixedSize() }
                        Text("·")
                    }
                    Text(path).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(Theme.faint)
                        .lineLimit(1).help(path)
                }.ui(11, .regular, Theme.muted)
            }.frame(maxWidth: .infinity, alignment: .leading)
            ToggleSwitch(title: "", value: Binding(get: { folder.enabled }, set: { state.enable(folder, $0) }))
                .frame(width: 46).accessibilityLabel(folder.name).controlID("scope-toggle-\(index)")
        }
        .padding(.horizontal, 14).frame(height: 62)
        .background(state.editing == folder.id ? Theme.inset : Theme.canvas).ruled()
    }
}
