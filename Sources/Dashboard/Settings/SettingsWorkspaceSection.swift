import SwiftUI
import Instrument

struct SettingsWorkspaceSection: View {
    let model: Workspace
    let columns: Bool
    @State private var editing: String?
    @State private var showInactive = false
    private var config: ConfigState { model.config }

    var body: some View {
        let layout = columns ? AnyLayout(HStackLayout(alignment: .top, spacing: 16))
                             : AnyLayout(VStackLayout(alignment: .leading, spacing: 16))
        layout {
            VStack(alignment: .leading, spacing: 16) {
                SettingsPresetCard(config: config)
                projects.padding(16).surfaceCard(radius: 12)
            }.frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 16) {
                folders.padding(16).surfaceCard(radius: 12)
                sidebar.padding(16).surfaceCard(radius: 12)
            }.frame(maxWidth: .infinity)
        }
        HStack {
            Text("监控环境和巡检排班可以直接在看板里调整。").ui(12.5, .regular, Theme.control)
            ActionButton("前往监控看板", tint: Theme.ink) { model.navigate(.board) }
                .controlID("settings-open-board")
        }
    }

    private var folders: some View {
        let inactive = config.value.workspaces.filter { !$0.enabled }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("代码工作区").ui(15, .semibold)
                Spacer()
                ActionButton("添加目录", action: chooseFolder).controlID("workspace-add")
            }
            ForEach(config.value.workspaces.filter(\.enabled)) { folder($0) }
            if !inactive.isEmpty {
                FoldHeader(title: "已停用工作区", count: inactive.count, expanded: showInactive, fullWidth: true) {
                    showInactive.toggle()
                }.controlID("workspace-inactive")
                if showInactive { ForEach(inactive) { folder($0) } }
            }
        }
    }

    private func folder(_ item: WorkspaceEntry) -> some View {
        let open = editing == item.id
        let name = item.name.isEmpty ? (item.path as NSString).lastPathComponent : item.name
        let project = config.value.projects.first { $0.id == item.projectID }
        return VStack(spacing: 6) {
            HStack(spacing: 10) {
                Text(name).ui(13, .medium).lineLimit(1).layoutPriority(1)
                Text((item.path as NSString).abbreviatingWithTildeInPath).ui(12, .regular, Theme.control)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(item.path)
                if let project { Text(project.name).ui(12, .medium, Theme.ink2).lineLimit(1).frame(maxWidth: 74) }
                ToggleSwitch(title: "", value: Binding(get: { item.enabled }, set: { enabled in
                    editing = nil
                    update(item.id) { $0.enabled = enabled }
                })).frame(width: 40).controlID("workspace-enabled-\(item.id)").accessibilityLabel("启用 \(name)")
                ActionButton(open ? "收起" : "编辑") { editing = open ? nil : item.id }
                    .controlID("workspace-edit-\(item.id)")
            }
            if open {
                SettingField(title: "工作区名称", value: item.name) { text in
                    update(item.id) { $0.name = text }
                }.controlID("workspace-name-\(item.id)")
                SettingField(title: "工作区路径", value: item.path) { path in
                    update(item.id) { $0.path = path }
                }
                HStack {
                    if !config.value.projects.isEmpty {
                        SelectMenu(value: item.projectID, options: [SelectOption("", "不归并项目")] +
                                   config.value.projects.map { SelectOption($0.id, $0.name) }) { id in
                            update(item.id) { $0.projectID = id }
                        }.controlID("workspace-project-\(item.id)")
                    }
                    Spacer()
                    remove("移除工作区") {
                        config.save { draft in draft.workspaces.removeAll { $0.id == item.id } }
                    }.controlID("workspace-delete-\(item.id)")
                }
            }
        }
    }

    private func chooseFolder() {
        guard let url = LocalDirectories.choose("添加工作区").first else { return }
        config.save { draft in
            guard !draft.workspaces.contains(where: { $0.path == url.path }) else { throw Problem("这个目录已在工作区中。") }
            draft.workspaces.append(.init(id: UUID().uuidString.lowercased(), path: url.path, name: url.lastPathComponent))
        }
    }

    private func update(_ id: String, _ edit: (inout WorkspaceEntry) -> Void) {
        config.save { draft in
            guard let index = draft.workspaces.firstIndex(where: { $0.id == id }) else { return }
            edit(&draft.workspaces[index])
        }
    }

    private var projects: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("项目分组与别名").ui(15, .semibold)
                Spacer()
                ActionButton("添加项目") {
                    config.save { draft in
                        draft.projects.append(.init(id: UUID().uuidString.lowercased(), name: "项目 \(draft.projects.count + 1)"))
                    }
                }.controlID("settings-add-project")
            }
            Text("把多个目录或旧项目名合并为一个项目显示。").ui(12.5, .regular, Theme.control)
            ForEach(config.value.projects) { project in
                VStack(spacing: 6) {
                    HStack {
                        SettingField(title: "项目名称", value: project.name) { name in
                            config.save { draft in
                                guard !name.isEmpty else { throw Problem("请填写项目名称。") }
                                if let i = draft.projects.firstIndex(where: { $0.id == project.id }) { draft.projects[i].name = name }
                            }
                        }
                        remove("删除项目") {
                            config.save { draft in
                                draft.projects.removeAll { $0.id == project.id }
                                for i in draft.workspaces.indices where draft.workspaces[i].projectID == project.id {
                                    draft.workspaces[i].projectID = ""
                                }
                            }
                        }
                    }
                    SettingField(title: "项目别名，用逗号分隔", value: project.aliases.joined(separator: "，")) { text in
                        let names = text.split { ",，".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }
                        config.save { draft in
                            if let i = draft.projects.firstIndex(where: { $0.id == project.id }) {
                                draft.projects[i].aliases = names.filter { !$0.isEmpty }
                            }
                        }
                    }
                }
            }
        }
    }

    private var sidebar: some View {
        let shown = model.visiblePrimaryPages
        let pages = shown + Page.primaryCases.filter { !shown.contains($0) }
        return VStack(alignment: .leading, spacing: 4) {
            Text("侧栏导航").ui(15, .semibold).padding(.bottom, 4)
            ForEach(pages, id: \.rawValue) { page in
                HStack {
                    ToggleSwitch(title: model.title(for: page), value: Binding(get: { shown.contains(page) }, set: { enabled in
                        config.save { draft in
                            if enabled { draft.sidebar.append(page.configID) }
                            else { draft.sidebar.removeAll { $0 == page.configID } }
                            if draft.home != "settings" && !draft.sidebar.contains(draft.home) {
                                draft.home = draft.sidebar.first ?? "settings"
                            }
                        }
                    })).controlID("settings-visible-\(page.configID)")
                    if let index = shown.firstIndex(of: page) {
                        SettingsOrder(index: index, count: shown.count) { offset in
                            config.save { draft in
                                guard let i = draft.sidebar.firstIndex(of: page.configID),
                                      draft.sidebar.indices.contains(i + offset) else { return }
                                draft.sidebar.swapAt(i, i + offset)
                            }
                        }.controlID("settings-order-\(page.configID)")
                    } else { Color.clear.frame(width: 52, height: 26) }
                }
            }
        }
    }

    private func remove(_ title: String, _ action: @escaping () -> Void) -> some View {
        ActionButton("删除", action: action).accessibilityLabel(title).help(title)
    }
}
