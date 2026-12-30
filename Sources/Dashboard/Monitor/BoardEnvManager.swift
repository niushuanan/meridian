import SwiftUI
import Instrument
import WorkbenchCore

extension BoardState {
    var environmentSetup: (title: String, detail: String, action: String) {
        let monitor = config.monitor
        if monitor.targets.isEmpty {
            return ("先添加监控环境", "选择代码仓库和需要巡检的环境。", "添加监控环境")
        }
        if !monitor.enabled {
            return ("监控已关闭", "在监控环境里打开「启用监控」，即可继续补采。", "管理监控环境")
        }
        return ("还没有启用的环境", "启用至少一个环境，就能按时段补采日志。", "管理监控环境")
    }
}

struct BoardEnvManager: View {
    let state: BoardState
    @Environment(Workspace.self) private var workspace
    private var config: ConfigState { workspace.config }
    private var monitor: MonitorConfig { config.value.monitor }
    @State private var pendingPath: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("监控环境").ui(16, .semibold)
                Spacer()
                ActionButton("完成") { state.tool = nil }.controlID("board-env-done")
            }
            ToggleSwitch(title: "启用监控", value: Binding(get: { monitor.enabled }, set: { enabled in
                config.save { $0.monitor.enabled = enabled }
            })).controlID("monitor-enabled")
            repository
            Hairline()
            HStack {
                Text("环境").ui(13, .semibold)
                Spacer()
                ActionButton("添加环境", action: add).controlID("monitor-add")
            }
            if monitor.targets.isEmpty {
                Text("添加环境后，在配置文件中填写连接信息，再开启采集。")
                    .ui(12, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
            } else {
                ScrollViewReader { reader in
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(monitor.targets) { target in row(target).id(target.id) }
                        }
                    }
                    .frame(height: min(222, CGFloat(monitor.targets.count) * 42 - 6))
                    .scrollBounceBehavior(.basedOnSize)
                    .onChange(of: monitor.targets.count) { before, count in
                        if count > before, let id = monitor.targets.last?.id { reader.scrollTo(id, anchor: .bottom) }
                    }
                }
            }
            if !config.error.isEmpty {
                Text(config.error).ui(12, .regular, Theme.failed).fixedSize(horizontal: false, vertical: true)
            }
            if let path = config.store?.monitorFile {
                ActionButton("在访达打开配置文件") {
                    guard path.exists else { state.flash("添加环境后会生成配置文件。"); return }
                    NSWorkspace.shared.activateFileViewerSelecting([path])
                }.controlID("board-env-file")
            }
        }
        .padding(20).frame(width: 438).background(Theme.canvas).controlID("board-env-manager")
    }

    private var repository: some View {
        let route = state.profile.map(BoardRouting.init(profile:))
        let choices = route?.workspaces(in: config.value) ?? []
        let path = pendingPath ?? monitor.defaultWorkspace
        let selected = choices.first { route?.workspacePath($0.path) == route?.workspacePath(path) }
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("代码仓库").ui(13, .semibold)
                Spacer(minLength: 6)
                if !choices.isEmpty {
                    let options = choices.map { SelectOption($0.path, $0.name.isEmpty ? ($0.path as NSString).lastPathComponent : $0.name) }
                    SelectMenu(value: selected?.path ?? "", options: options, maxWidth: 160, prompt: "从工作区选择") { select($0) }
                        .controlID("board-env-workspaces")
                }
                ActionButton("选择本机目录") {
                    if let url = LocalDirectories.choose("选择仓库").first { select(url.path) }
                }.controlID("board-env-browse")
            }
            SettingField(title: "填写代码仓库的路径", value: path, save: select).controlID("board-env-path")
            if route != nil, config.value.dispatchAgent == nil {
                HStack {
                    Text("还没有可接收巡检任务的 Agent。").ui(12, .regular, Theme.control)
                    ActionButton("设置 Agent") { workspace.navigate(.settings, id: "section:agents") }
                }
            } else if let route, let agent = config.value.dispatchAgent, !path.isEmpty, selected == nil {
                if route.available(route.workspacePath(path)) {
                    HStack {
                        Text("此目录不在 \(agent.name) 的路由范围内").ui(12, .regular, Theme.control)
                        Spacer(minLength: 4)
                        ActionButton("加入路由范围") {
                            if config.save({ draft in
                                try route.join(path, in: &draft)
                                draft.monitor.defaultWorkspace = path
                            }) { pendingPath = nil }
                        }.controlID("board-env-join")
                    }
                } else {
                    Text("找不到这个目录，请重新选择。").ui(12, .regular, Theme.failed)
                }
            }
        }
    }

    private func select(_ raw: String) {
        let path = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let profile = state.profile, !path.isEmpty,
           BoardRouting(profile: profile).workspaces(in: config.value, matching: path).isEmpty {
            pendingPath = path
        } else if config.save({ $0.monitor.defaultWorkspace = path }) {
            pendingPath = nil
        }
    }

    private func row(_ target: MonitorTarget) -> some View {
        HStack(spacing: 12) {
            SettingField(title: "环境名称", value: target.name) { name in
                config.save { draft in
                    guard !name.isEmpty else { throw Problem("请填写环境名称。") }
                    guard !draft.monitor.targets.contains(where: { $0.id != target.id && $0.name == name }) else {
                        throw Problem("已有同名环境，请换一个名称。")
                    }
                    if let i = draft.monitor.targets.firstIndex(where: { $0.id == target.id }) {
                        draft.monitor.targets[i].name = name
                    }
                }
            }.controlID("target-name-\(target.id)")
            ToggleSwitch(title: "", value: Binding(get: { target.enabled }, set: { enabled in
                config.save { draft in
                    if let i = draft.monitor.targets.firstIndex(where: { $0.id == target.id }) {
                        draft.monitor.targets[i].enabled = enabled
                    }
                }
            })).frame(width: 42).accessibilityLabel("采集" + target.name).controlID("target-enabled-\(target.id)")
            ActionButton("移除") {
                config.save { draft in draft.monitor.targets.removeAll { $0.id == target.id } }
            }.help("停止采集，保留本机连接信息").controlID("target-remove-\(target.id)")
        }.frame(height: 36)
    }

    private func add() {
        config.save { draft in
            var index = draft.monitor.targets.count + 1
            while draft.monitor.targets.contains(where: { $0.name == "环境 \(index)" }) { index += 1 }
            draft.monitor.targets.append(.init(id: UUID().uuidString.lowercased(), name: "环境 \(index)", enabled: false))
        }
    }
}
