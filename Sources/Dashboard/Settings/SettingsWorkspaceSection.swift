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
                VStack(alignment: .leading, spacing: 10) {
                    Text("Git 作者别名").ui(15, .semibold)
                    Text("统计时会读取仓库和全局 Git 身份。可补充本人用过的邮箱或用户名。")
                        .ui(12, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
                    SettingField(title: "多个别名用逗号分隔", value: config.value.gitAuthorAliases?.joined(separator: "，") ?? "") { text in
                        let values = text.split { ",，".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }
                            .filter { !$0.isEmpty }
                        config.save { $0.gitAuthorAliases = values.isEmpty ? nil : values }
                    }.controlID("efficiency-aliases")
                }.padding(16).surfaceCard(radius: 12)
            }.frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 16) {
                folders.padding(16).surfaceCard(radius: 12)
                sidebar.padding(16).surfaceCard(radius: 12)
            }.frame(maxWidth: .infinity)
        }
        ActionButton(Page.board.title, navIcon: NavIcon(page: .board, selected: true),
                     trailingIcon: "arrow.up.right", kind: .outline) { model.navigate(.board) }
            .controlID("settings-open-board")
    }

    private var folders: some View {
        let inactive = config.value.workspaces.filter { !$0.enabled }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("代码工作区").ui(15, .semibold)
                Spacer()
                ActionButton("", icon: "folder.badge.plus", kind: .outline, action: chooseFolder)
                    .help("添加目录").accessibilityLabel("添加目录").controlID("workspace-add")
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
                Image(systemName: "folder").ui(13, .medium, Theme.control).accessibilityHidden(true)
                Text(name).ui(13, .medium).lineLimit(1).layoutPriority(1)
                Text((item.path as NSString).abbreviatingWithTildeInPath).ui(12, .regular, Theme.control)
                    .lineLimit(1).frame(maxWidth: .infinity, alignment: .leading).help(item.path)
                if !open, item.enabled, item.trackEfficiency, model.efficiency.statuses[item.id]?.ready == true {
                    Label("CI 已连", systemImage: "checkmark").ui(11, .medium, Theme.done)
                        .fixedSize().padding(.horizontal, 5).frame(height: 20).insetWell(radius: 5)
                        .controlID("ci-ready-\(item.id)")
                } else if !open, let project {
                    Text(project.name).ui(12, .medium, Theme.ink2).lineLimit(1).frame(maxWidth: 74)
                }
                ToggleSwitch(title: "", value: Binding(get: { item.enabled }, set: { enabled in
                    editing = nil
                    update(item.id) { $0.enabled = enabled }
                })).frame(width: 40).controlID("workspace-enabled-\(item.id)").accessibilityLabel("启用 \(name)")
                ActionButton("", icon: open ? "chevron.up" : "pencil") { editing = open ? nil : item.id }
                    .help(open ? "收起" : "编辑工作区").accessibilityLabel(open ? "收起工作区" : "编辑工作区")
                    .controlID("workspace-edit-\(item.id)")
            }
            if open {
                WorkspaceEditor(model: model, item: item) { change in update(item.id, change) }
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
                Text("项目分组").ui(15, .semibold)
                Spacer()
                ActionButton("", icon: "plus", kind: .outline) {
                    config.save { draft in
                        draft.projects.append(.init(id: UUID().uuidString.lowercased(), name: "项目 \(draft.projects.count + 1)"))
                    }
                }.help("添加项目").accessibilityLabel("添加项目").controlID("settings-add-project")
            }
            ForEach(config.value.projects) { project in
                VStack(spacing: 6) {
                    HStack {
                        SettingField(title: "项目名称", value: project.name) { name in
                            config.save { draft in
                                guard !name.isEmpty else { throw Problem("请填写项目名称。") }
                                if let i = draft.projects.firstIndex(where: { $0.id == project.id }) { draft.projects[i].name = name }
                            }
                        }
                        ActionButton("", icon: "trash") {
                            config.save { draft in
                                draft.projects.removeAll { $0.id == project.id }
                                for i in draft.workspaces.indices where draft.workspaces[i].projectID == project.id {
                                    draft.workspaces[i].projectID = ""
                                }
                            }
                        }.help("删除项目").accessibilityLabel("删除项目").controlID("project-delete-\(project.id)")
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
        let shown = model.sidebarPages
        let pages = shown + Page.primaryCases.filter { $0 != .pipeline && !shown.contains($0) }
        return VStack(alignment: .leading, spacing: 4) {
            Text("侧栏导航").ui(15, .semibold).padding(.bottom, 4)
            ForEach(pages, id: \.rawValue) { page in
                HStack {
                    NavIcon(page: page, selected: shown.contains(page)).frame(width: 16, height: 16)
                    ToggleSwitch(title: model.title(for: page), value: Binding(get: { shown.contains(page) }, set: { enabled in
                        config.save { draft in
                            draft.sidebar.removeAll { $0 == Page.pipeline.configID }
                            if enabled { if !draft.sidebar.contains(page.configID) { draft.sidebar.append(page.configID) } }
                            else { draft.sidebar.removeAll { $0 == page.configID } }
                            if draft.home == Page.pipeline.configID || (draft.home != "settings" && !draft.sidebar.contains(draft.home)) {
                                draft.home = draft.sidebar.first ?? "settings"
                            }
                        }
                    })).controlID("settings-visible-\(page.configID)")
                    if let index = shown.firstIndex(of: page) {
                        SettingsOrder(index: index, count: shown.count) { offset in
                            config.save { draft in
                                draft.sidebar.removeAll { $0 == Page.pipeline.configID }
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
}
