import SwiftUI
import Instrument
import MenuPanel

struct SettingsAgentEditor: View {
    enum Source {
        case saved(AgentProfile)
        case pending(Binding<AgentProfile>, (AgentProfile) -> Void)
    }

    let config: ConfigState
    let source: Source
    let close: () -> Void
    @State private var advanced = false
    @State private var dispatch: String?
    @State private var launch: String?
    @State private var issue = ""

    private var agent: AgentProfile {
        switch source {
        case .saved(let profile): profile
        case .pending(let draft, _): draft.wrappedValue
        }
    }

    private var controlPrefix: String {
        if case .pending = source { return "settings-draft" }
        return "settings-agent"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                field("名称", \.name).controlID(controlPrefix + "-name")
                field("角色", \.role).controlID(controlPrefix + "-role")
                if case .saved = source {
                    ToggleSwitch(title: "启用", value: Binding(get: { agent.enabled }, set: { set(\.enabled, $0) }))
                        .frame(width: 76).controlID("agent-enabled-\(agent.id)")
                }
            }
            identity
            FoldHeader(title: "高级路径与命令", expanded: advanced, fullWidth: true) { advanced.toggle() }
                .controlID(controlPrefix + "-advanced")
            if advanced {
                HStack {
                    Text("Skill 目录").frame(width: 72, alignment: .leading)
                    field("目录路径", \.skillDir).controlID(controlPrefix + "-skill-path")
                }
                command("派发命令", \.dispatchCommand, $dispatch).controlID(controlPrefix + "-dispatch")
                command("启动命令", \.launchCommand, $launch).controlID(controlPrefix + "-launch")
            }
            switch source {
            case .pending(let draft, let add):
                HStack {
                    Text(issue.isEmpty ? "确认添加后自动启用" : issue)
                        .ui(12.5, .regular, issue.isEmpty ? Theme.control : Theme.failed)
                    Spacer()
                    ActionButton("取消", height: 30, action: close)
                        .keyboardShortcut(.cancelAction).controlID("settings-agent-cancel")
                    ActionButton("确认添加", kind: .primary, height: 30) {
                        var profile = draft.wrappedValue
                        profile.name = profile.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        do {
                            if let dispatch { profile.dispatchCommand = try SettingsCommand.parse(dispatch) }
                            if let launch { profile.launchCommand = try SettingsCommand.parse(launch) }
                            issue = ""
                            add(profile)
                        } catch { issue = error.localizedDescription }
                    }
                    .disabled(agent.name.allSatisfy(\.isWhitespace)).controlID("settings-agent-confirm")
                }
            case .saved(let profile):
                HStack {
                    ActionButton("移除", icon: "trash", kind: .remove, action: remove).controlID("settings-agent-remove")
                    if config.value.collaboration.loops.contains(where: { $0.steps.contains { $0.agentID == profile.id } }) {
                        Text("移除时会一并删除这个 Agent 的接力步骤。").ui(12, .regular, Theme.control)
                    }
                }
            }
        }
        .padding(14).surfaceCard(radius: 12).controlID(controlPrefix + "-editor")
    }

    private var identity: some View {
        let icons = BrandLogos.allCases.map { SelectOption($0.rawValue, $0.rawValue, brand: $0) }
        let adapters: [AgentProfile.Adapter] = [.antigravity, .codex, .claudeCode, .openCode, .dsh, .cli, .custom]
        let types = adapters.map { adapter in
            SelectOption(adapter, WorkClient.builtins.first { $0.adapter == adapter }?.name ?? (adapter == .cli ? "CLI" : "自定义"))
        }
        return HStack {
            Text("标志")
            SelectMenu(value: agent.brand?.rawValue ?? "", options: icons) { set(\.logoKey, $0) }
                .controlID(controlPrefix + "-logo")
            Spacer()
            Text("接入方式")
            SelectMenu(value: agent.adapter, options: types) { set(\.adapter, $0) }
                .controlID(controlPrefix + "-adapter")
        }
    }

    @ViewBuilder private func field(_ title: String, _ key: WritableKeyPath<AgentProfile, String>) -> some View {
        switch source {
        case .pending(let draft, _):
            WorkbenchTextField(title, text: draft[dynamicMember: key], icon: nil, size: 13, cancel: close)
        case .saved(let profile):
            SettingField(title: title, value: profile[keyPath: key]) { set(key, $0) }
        }
    }

    private func command(_ title: String, _ key: WritableKeyPath<AgentProfile, [String]>, _ raw: Binding<String?>) -> some View {
        let text = SettingsCommand.format(agent[keyPath: key])
        let prompt = "可执行文件路径与参数"
        return HStack {
            Text(title).frame(width: 72, alignment: .leading)
            if case .pending = source {
                WorkbenchTextField(prompt, text: Binding(get: { raw.wrappedValue ?? text }, set: { raw.wrappedValue = $0 }),
                                   icon: nil, size: 13, cancel: close)
            } else {
                SettingField(title: prompt, value: text) { input in
                    change { $0[keyPath: key] = try SettingsCommand.parse(input) }
                }
            }
        }
    }

    private func set<Value>(_ key: WritableKeyPath<AgentProfile, Value>, _ value: Value) {
        switch source {
        case .pending(let draft, _): draft.wrappedValue[keyPath: key] = value
        case .saved: change { $0[keyPath: key] = value }
        }
    }

    private func change(_ edit: (inout AgentProfile) throws -> Void) {
        let id = agent.id
        config.save { draft in
            guard let i = draft.agents.firstIndex(where: { $0.id == id }) else { return }
            try edit(&draft.agents[i])
            if !draft.agents[i].enabled || !draft.agents[i].canDispatch { draft.clearDispatch(id) }
        }
    }

    private func remove() {
        let id = agent.id
        if config.save({ draft in
            draft.agents.removeAll { $0.id == id }
            draft.clearDispatch(id)
            draft.routing.contextSources.removeAll { $0 == id }
            for i in draft.collaboration.loops.indices {
                draft.collaboration.loops[i].steps.removeSteps { $0.agentID == id }
            }
            let empty = draft.collaboration.loops.filter { $0.steps.isEmpty }.map(\.id)
            draft.collaboration.loops.removeAll { $0.steps.isEmpty }
            if empty.contains(draft.monitor.defaultLoopID) { draft.monitor.defaultLoopID = "" }
            if empty.contains(draft.collaboration.defaultLoopID) {
                draft.collaboration.defaultLoopID = ""
                draft.collaboration.mode = .free
            }
        }) { close() }
    }
}

private extension WorkbenchConfig {
    mutating func clearDispatch(_ id: String) {
        if monitor.dispatchAgentID == id { monitor.dispatchAgentID = "" }
        if routing.defaultAgentID == id { routing.defaultAgentID = "" }
    }
}

extension Array where Element == CollabStep {
    mutating func removeSteps(where matches: (CollabStep) -> Bool) {
        removeAll(where: matches)
        for i in indices {
            if let target = self[i].onRejectStepID, !contains(where: { $0.id == target }) {
                self[i].onRejectStepID = nil
                self[i].maxReworks = 0
            }
        }
    }
}
