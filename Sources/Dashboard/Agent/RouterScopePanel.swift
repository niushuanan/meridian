import SwiftUI
import MenuPanel
import Instrument
import WorkbenchCore

struct RouterScopePanel: View {
    @Bindable var state: RouterScopeState
    let height: CGFloat

    private var folders: [RouterScope.Folder] { state.overview.scope.folders.filter { $0.client == state.client } }
    private var enabled: [RouterScope.Folder] { folders.filter(\.enabled) }
    private var disabled: [RouterScope.Folder] { folders.filter { !$0.enabled } }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 10) {
                Text("路由范围").ui(15, .semibold)
                Text("已启用 \(enabled.count) 个目录").ui(11.5, .regular, Theme.control)
                Spacer()
                ActionButton("添加本机目录", tint: Theme.ink) {
                    state.finishAlias()
                    state.add(LocalDirectories.choose("添加目录", multiple: true))
                }
                .disabled(state.client == nil || (state.profile != nil && !state.loaded))
                .controlID("scope-add").tourCue(.addFolder)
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
                Text(agents.isEmpty ? "请先在系统设置里启用能接收任务的 Agent。" : "添加本机目录后，这个 Agent 就能查找其中的对话。")
                    .ui(12, .regular, Theme.muted).frame(maxWidth: .infinity, minHeight: 78)
            } else {
                directoryList
            }
            Hairline()
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(state.summaryProvider.map { "对话摘要 · " + $0.name } ?? "尚未设置摘要引擎")
                        .ui(12, .medium, Theme.ink2).lineLimit(1)
                    let tip = state.status.isEmpty ? "只更新有新问答的对话，每条摘要不超过 200 字" : state.status
                    Text(state.error.isEmpty ? tip : state.error)
                        .ui(10.5, .regular, state.error.isEmpty ? Theme.muted : Theme.failed)
                        .lineLimit(2).help(state.error)
                }
                Spacer(minLength: 0)
                ActionButton(state.updating ? "正在更新" : "立即补齐摘要", height: 29) {
                    state.finishAlias()
                    state.update(backfill: true)
                }.disabled(state.updating || state.count == 0 || state.summaryProvider == nil).controlID("scope-sync")
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 18)
        .frame(maxWidth: 610).background(Theme.canvas)
        .controlID("scope-panel")
        .task { await state.refresh() }
    }

    private var directoryList: some View {
        let content = CGFloat(folders.count) * 56 + (disabled.isEmpty ? 0 : 35)
        return ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(enabled) { folder in row(folder) }
                if !disabled.isEmpty {
                    Text("可以添加目录").ui(11.5, .semibold, Theme.control)
                        .frame(height: 35, alignment: .bottom).controlID("scope-available")
                    ForEach(disabled) { folder in row(folder) }
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(height: min(content, max(100, height - 212)))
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
                            Text(folder.alias.isEmpty ? "添加备注" : folder.alias)
                                .ui(11.5, .medium, folder.alias.isEmpty ? Theme.faint : Theme.control)
                                .lineLimit(1).frame(height: 23).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).focusEffectDisabled().help("编辑项目备注或别名")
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
        .frame(height: 56)
    }
}
