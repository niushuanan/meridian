import SwiftUI
import Instrument

struct SettingsWorkspaceSection: View {
    let model: Workspace
    let columns: Bool
    @State private var presetID = ""
    private var config: ConfigState { model.config }
    private var monitor: MonitorConfig { config.value.monitor }

    var body: some View {
        let layout = columns ? AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                             : AnyLayout(VStackLayout(alignment: .leading, spacing: 22))
        layout {
            VStack(alignment: .leading, spacing: 16) {
                presets
                Hairline()
                folders
                Hairline()
                projects
            }.frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 16) {
                monitoring
                Hairline()
                sidebar
            }.frame(maxWidth: .infinity)
        }
    }

    private var presets: some View {
        let list = config.value.routing.presets
        let selected = list.first { $0.id == presetID } ?? list.first
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("路由预设").ui(15, .semibold)
                Spacer()
                if let selected {
                    SelectMenu(value: selected.id, options: list.map { SelectOption($0.id, $0.name) }, maxWidth: 136) {
                        presetID = $0
                    }.controlID("preset-select")
                    remove("删除预设") {
                        config.save { draft in draft.routing.presets.removeAll { $0.id == selected.id } }
                    }.controlID("preset-delete")
                }
                ActionButton("新增", icon: "plus", kind: .outline) {
                    let id = UUID().uuidString.lowercased()
                    if config.save({ $0.routing.presets.append(.init(id: id, name: "预设 \(list.count + 1)", suffix: "")) }) {
                        presetID = id
                    }
                }.controlID("preset-add")
            }
            if let item = selected {
                VStack(spacing: 6) {
                    presetField(item, \.name, "名称", "预设名称").controlID("preset-name")
                    presetField(item, \.routingHint, "适用场景", "何时使用这个预设").controlID("preset-hint")
                    presetField(item, \.suffix, "追加指令", "发送时附在正文后").controlID("preset-suffix")
                }.id(item.id)
            }
        }
    }

    private func presetField(_ item: RoutingConfig.Preset, _ key: WritableKeyPath<RoutingConfig.Preset, String>,
                             _ label: String, _ hint: String) -> some View {
        HStack {
            Text(label).ui(13).frame(width: 54, alignment: .leading)
            SettingField(title: hint, value: item[keyPath: key]) { text in
                config.save { draft in
                    guard let i = draft.routing.presets.firstIndex(where: { $0.id == item.id }) else { return }
                    if key == \.name && text.isEmpty { throw Problem("请填写预设名称。") }
                    draft.routing.presets[i][keyPath: key] = text
                }
            }
        }
    }

    private var folders: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("工作区").ui(15, .semibold)
                Spacer()
                ActionButton("添加目录", icon: "plus", kind: .outline, action: chooseFolder)
            }
            ForEach(config.value.workspaces) { item in
                VStack(spacing: 6) {
                    HStack {
                        SettingField(title: "工作区名称", value: item.name) { text in
                            update(item.id) { $0.name = text }
                        }
                        ToggleSwitch(title: "启用", value: Binding(get: { item.enabled }, set: { active in
                            update(item.id) { $0.enabled = active }
                        })).frame(width: 74)
                        remove("移除工作区") {
                            config.save { draft in draft.workspaces.removeAll { $0.id == item.id } }
                        }
                    }
                    SettingField(title: "工作区路径", value: item.path) { path in
                        update(item.id) { $0.path = path }
                    }
                    if !config.value.projects.isEmpty {
                        SelectMenu(value: item.projectID, options: [SelectOption("", "不归并项目")] +
                                   config.value.projects.map { SelectOption($0.id, $0.name) }) { id in
                            update(item.id) { $0.projectID = id }
                        }.frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.prompt = "添加工作区"
        guard panel.runModal() == .OK, let url = panel.url else { return }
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
                Text("项目归并").ui(15, .semibold)
                Spacer()
                ActionButton("添加项目", icon: "plus", kind: .outline) {
                    config.save { draft in
                        draft.projects.append(.init(id: UUID().uuidString.lowercased(), name: "项目 \(draft.projects.count + 1)"))
                    }
                }.controlID("settings-add-project")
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
                        remove("删除项目归并") {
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

    private var monitoring: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToggleSwitch(title: "启用监控", value: Binding(get: { monitor.enabled }, set: { enabled in
                config.save { $0.monitor.enabled = enabled }
            })).controlID("monitor-enabled")
            HStack {
                Text("监控工作区").ui(13)
                SettingField(title: "目录路径", value: monitor.defaultWorkspace) { path in
                    config.save { $0.monitor.defaultWorkspace = path }
                }
            }
            HStack {
                Text("目标环境").ui(14, .medium)
                Spacer()
                ActionButton("添加环境", icon: "plus", kind: .outline) {
                    config.save { draft in
                        let name = "环境 \(draft.monitor.targets.count + 1)"
                        draft.monitor.targets.append(.init(id: UUID().uuidString.lowercased(), name: name, enabled: false))
                    }
                }.controlID("monitor-add")
            }
            ForEach(monitor.targets) { target in
                HStack {
                    SettingField(title: "环境名称", value: target.name) { name in
                        updateTarget(target.id) { $0.name = name }
                    }.controlID("target-name-\(target.id)")
                    ToggleSwitch(title: "启用", value: Binding(get: { target.enabled }, set: { active in
                        updateTarget(target.id) { $0.enabled = active }
                    })).frame(width: 74).controlID("target-enabled-\(target.id)")
                    remove("移除环境") { config.save { draft in draft.monitor.targets.removeAll { $0.id == target.id } } }
                }
            }
        }
    }

    private func updateTarget(_ id: String, _ edit: (inout MonitorTarget) -> Void) {
        config.save { draft in
            guard let i = draft.monitor.targets.firstIndex(where: { $0.id == id }) else { return }
            edit(&draft.monitor.targets[i])
        }
    }

    private var sidebar: some View {
        let shown = model.visiblePrimaryPages
        let pages = shown + Page.primaryCases.filter { !shown.contains($0) }
        return VStack(alignment: .leading, spacing: 4) {
            Text("侧栏模块").ui(15, .semibold).padding(.bottom, 4)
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
        ActionButton("", icon: "trash", action: action).accessibilityLabel(title).help(title)
    }
}
