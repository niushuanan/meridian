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
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("代码仓库").ui(13, .semibold)
                Spacer(minLength: 6)
                let choices = config.value.workspaces
                if !choices.isEmpty {
                    SelectMenu(value: monitor.defaultWorkspace,
                               options: choices.map { SelectOption($0.path, $0.name) }, maxWidth: 160, prompt: "从工作区选择") { path in
                        config.save { $0.monitor.defaultWorkspace = path }
                    }.controlID("board-env-workspaces")
                }
                ActionButton("选择本机目录") {
                    guard let url = LocalDirectories.choose("选择仓库").first else { return }
                    config.save { $0.monitor.defaultWorkspace = url.path }
                }.controlID("board-env-browse")
            }
            SettingField(title: "填写代码仓库的路径", value: monitor.defaultWorkspace) { path in
                config.save { $0.monitor.defaultWorkspace = path }
            }.controlID("board-env-path")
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
