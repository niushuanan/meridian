import SwiftUI
import Instrument
import MenuPanel

struct SettingsAgentsSection: View {
    let config: ConfigState
    @State private var selected: String?
    @State private var advanced = false
    private var agents: [AgentProfile] { config.value.agents }
    private var collaboration: CollaborationConfig { config.value.collaboration }
    private var looping: Bool { collaboration.mode == .loop }
    private var loop: CollabLoop? { collaboration.loops.first { $0.id == collaboration.defaultLoopID } }
    private var steps: [CollabStep] { looping ? loop?.steps ?? [] : [] }
    private var selectedStep: CollabStep? { steps.first { $0.id == selected } }
    private let adapters: [AgentProfile.Adapter] = [.antigravity, .codex, .claudeCode, .openCode, .dsh, .cli, .custom]

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                InsetSeg(items: ["独立", "接力"], selected: Binding(get: { looping ? 1 : 0 }, set: { setMode($0) }))
                if looping, collaboration.loops.count > 1 {
                    SelectMenu(value: collaboration.defaultLoopID, options: collaboration.loops.map { SelectOption($0.id, $0.name) }) { id in
                        config.save {
                            if $0.monitor.defaultLoopID == $0.collaboration.defaultLoopID { $0.monitor.defaultLoopID = "" }
                            $0.collaboration.defaultLoopID = id
                        }
                        selected = nil
                    }
                }
                Spacer()
                if looping {
                    SelectMenu(value: "", options: agentOptions, triggerTitle: "加入步骤", triggerIcon: "plus") { id in
                        if let agent = config.value.agent(id) { add(agent, new: false) }
                    }.controlID("settings-add-step")
                }
                SelectMenu(value: "", options: additions, triggerTitle: "添加 Agent", triggerIcon: "plus", choose: addAgent)
                    .controlID("settings-add-agent")
            }
            if agents.isEmpty {
                Text("暂无 Agent").ui(14, .medium).frame(maxWidth: .infinity)
                    .padding(22).insetWell(radius: 12)
            } else {
                diagram
                if let step = selectedStep { stepEditor(step).id(step.id) }
                if let id = selectedStep?.agentID ?? selected, let agent = config.value.agent(id) {
                    agentEditor(agent).id(agent.id)
                }
                agentStatuses
            }
        }.onChange(of: selected) { advanced = false }
    }

    private var agentStatuses: some View {
        VStack(spacing: 10) {
            ForEach(agents) { agent in
                let open = selected == agent.id
                Button { selected = open ? nil : agent.id } label: {
                    HStack(spacing: 8) {
                        if let brand = logo(agent) {
                            BrandSymbol(brand: brand).frame(width: 18, height: 18).accessibilityHidden(true)
                        } else {
                            Image(systemName: "terminal").ui(14, .medium, Theme.control).frame(width: 18)
                        }
                        Text(agent.name).ui(13, .medium).lineLimit(1)
                        Spacer()
                        if agent.enabled {
                            Text(capability(agent)).ui(12.5, .regular, Theme.control)
                            skillStatus(agent).frame(width: 72, alignment: .trailing)
                        } else {
                            Text("已停用").ui(12.5, .regular, Theme.control)
                        }
                        Image(systemName: open ? "chevron.down" : "chevron.right")
                            .ui(10, .medium, Theme.control).frame(width: 14).accessibilityHidden(true)
                    }.frame(height: 26).contentShape(Rectangle())
                }.buttonStyle(.plain).focusEffectDisabled().controlID("agent-status-\(agent.id)")
                    .help(open ? "收起" : "编辑 \(agent.name)").accessibilityValue(open ? "已展开" : "已折叠")
            }
        }.padding(14).surfaceCard(radius: 12)
    }

    private var agentOptions: [SelectOption<String>] {
        agents.map { SelectOption($0.id, $0.name, brand: logo($0), enabled: $0.enabled) }
    }

    private var additions: [SelectOption<String>] {
        WorkClient.builtins.filter { config.value.agent($0.id) == nil }.map {
            SelectOption($0.id, $0.name, brand: logo($0))
        } + [SelectOption("custom", "自定义 Agent")]
    }

    private func logo(_ agent: AgentProfile) -> BrandLogos? {
        BrandLogos.resolve(agent.logoKey) ?? BrandLogos.resolve(agent.id)
    }

    private var diagram: some View {
        let nodes: [AgentLoopDiagram.Node] = looping ? steps.compactMap { step in
            guard let agent = config.value.agent(step.agentID) else { return nil }
            return .init(id: step.id, name: agent.name, logo: logo(agent), role: agent.enabled ? step.action : "已停用")
        } : agents.map { .init(id: $0.id, name: $0.name, logo: logo($0), role: $0.role) }
        let source = selectedStep ?? steps.first { $0.onRejectStepID != nil }
        let target = steps.firstIndex { $0.id == source?.onRejectStepID }
        return AgentLoopDiagram(nodes: nodes, isLoop: looping, returnTo: target, returnFrom: steps.firstIndex { $0.id == source?.id },
                                selectedID: selected) { id in selected = selected == id ? nil : id }
            .padding(10).insetWell(radius: 12)
    }

    private func capability(_ agent: AgentProfile) -> String {
        if agent.usesDesktopBridge && config.health?.bridge != true { return "待连接" }
        if agent.adapter == .codex || agent.adapter == .antigravity || !agent.launchCommand.isEmpty { return "直达" }
        return agent.canDispatch ? "派发" : "打卡"
    }

    private func skillStatus(_ agent: AgentProfile) -> some View {
        let ready = config.health?.skills[agent.id] == true
        let status = ready ? "已同步" : config.health == nil ? "待检测" : "未同步"
        let detail = agent.skillDir.isEmpty ? "未设 Skill 目录" : "Skill " + status
        return HStack(spacing: 4) {
            if ready { Image(systemName: "checkmark.circle.fill") }
            Text(status)
        }.ui(12.5, .medium, ready ? Theme.done : Theme.control)
            .accessibilityElement(children: .ignore).accessibilityLabel(detail).help(detail)
    }

    private func setMode(_ index: Int) {
        config.save { draft in
            if index == 1, draft.collaboration.defaultLoopID.isEmpty {
                if draft.collaboration.loops.isEmpty {
                    let entries = draft.agents.filter(\.enabled).enumerated().map { newStep($1, draft.workflow, $0) }
                    guard !entries.isEmpty else { throw Problem("请先添加并启用参与接力的 Agent。") }
                    draft.collaboration.loops = [.init(id: "team", name: "团队接力", steps: entries)]
                }
                draft.collaboration.defaultLoopID = draft.collaboration.loops[0].id
            }
            if index == 0, draft.monitor.defaultLoopID == draft.collaboration.defaultLoopID { draft.monitor.defaultLoopID = "" }
            draft.collaboration.mode = index == 1 ? .loop : .free
        }
        selected = nil
    }

    private func addAgent(_ id: String) {
        let agent = WorkClient.builtins.first { $0.id == id } ??
            AgentProfile(id: "agent-" + UUID().uuidString.lowercased(), name: "新 Agent")
        add(agent, new: true)
    }

    private func newStep(_ agent: AgentProfile, _ workflow: WorkflowConfig, _ position: Int) -> CollabStep {
        let stage = workflow.stages[min(position, workflow.stages.count - 2)]
        return .init(id: "step-" + UUID().uuidString.lowercased(), agentID: agent.id, stageID: stage.id,
                     action: agent.role.isEmpty ? stage.name : agent.role)
    }

    private func add(_ agent: AgentProfile, new: Bool) {
        let step = newStep(agent, config.value.workflow, steps.count)
        if config.save({ draft in
            if new { draft.agents.append(agent) }
            if looping, let i = draft.collaboration.loops.firstIndex(where: { $0.id == loop?.id }) {
                draft.collaboration.loops[i].steps.append(step)
            }
        }) { selected = looping ? step.id : agent.id }
    }

    private func changeSteps(_ edit: (inout [CollabStep]) throws -> Void) {
        config.save { draft in
            guard let i = draft.collaboration.loops.firstIndex(where: { $0.id == loop?.id }) else { return }
            try edit(&draft.collaboration.loops[i].steps)
        }
    }

    private func changeAgent(_ id: String, _ edit: (inout AgentProfile) throws -> Void) {
        config.save { draft in
            guard let i = draft.agents.firstIndex(where: { $0.id == id }) else { return }
            try edit(&draft.agents[i])
            if !draft.agents[i].enabled || !draft.agents[i].canDispatch {
                if draft.monitor.dispatchAgentID == id { draft.monitor.dispatchAgentID = "" }
                if draft.routing.defaultAgentID == id { draft.routing.defaultAgentID = "" }
            }
        }
    }

    private func agentEditor(_ agent: AgentProfile) -> some View {
        let icons = BrandLogos.allCases.map { SelectOption($0.rawValue, $0.rawValue, brand: $0) }
        let types = adapters.map { adapter in
            SelectOption(adapter.rawValue, WorkClient.builtins.first { $0.adapter == adapter }?.name ?? (adapter == .cli ? "CLI" : "自定义"))
        }
        return VStack(spacing: 8) {
            HStack {
                SettingField(title: "名称", value: agent.name) { name in changeAgent(agent.id) { $0.name = name } }
                SettingField(title: "角色", value: agent.role) { role in changeAgent(agent.id) { $0.role = role } }
                ToggleSwitch(title: "启用", value: Binding(get: { agent.enabled }, set: { enabled in
                    changeAgent(agent.id) { $0.enabled = enabled }
                })).frame(width: 76).controlID("agent-enabled-\(agent.id)")
            }
            HStack {
                Text("标志")
                SelectMenu(value: logo(agent)?.rawValue ?? "", options: icons) { key in changeAgent(agent.id) { $0.logoKey = key } }
                Spacer()
                Text("接入方式")
                SelectMenu(value: agent.adapter.rawValue, options: types) { key in
                    if let adapter = AgentProfile.Adapter(rawValue: key) { changeAgent(agent.id) { $0.adapter = adapter } }
                }
            }
            FoldHeader(title: "高级路径与命令", expanded: advanced, fullWidth: true) { advanced.toggle() }
                .controlID("settings-agent-advanced")
            if advanced {
                HStack {
                    Text("Skill 目录").frame(width: 72, alignment: .leading)
                    SettingField(title: "目录路径", value: agent.skillDir) { path in changeAgent(agent.id) { $0.skillDir = path } }
                        .controlID("settings-skill-path")
                }
                command("派发命令", agent, \.dispatchCommand)
                command("启动命令", agent, \.launchCommand)
            }
        }.padding(14).surfaceCard(radius: 12).controlID("settings-agent-editor")
    }

    private func command(_ title: String, _ agent: AgentProfile, _ key: WritableKeyPath<AgentProfile, [String]>) -> some View {
        HStack {
            Text(title).frame(width: 72, alignment: .leading)
            SettingField(title: "可执行文件路径与参数", value: SettingsCommand.format(agent[keyPath: key])) { text in
                changeAgent(agent.id) { $0[keyPath: key] = try SettingsCommand.parse(text) }
            }
        }
    }

    private func stepEditor(_ step: CollabStep) -> some View {
        let index = steps.firstIndex(of: step) ?? 0
        let stages = config.value.workflow.all.filter { $0.role != .terminal }.map { SelectOption($0.id, $0.name) }
        let targets = [SelectOption("", "不打回")] + steps.enumerated().filter { $0.element.id != step.id }.map {
            SelectOption($0.element.id, "\($0.offset + 1) · \(config.value.agent($0.element.agentID)?.name ?? $0.element.action)")
        }
        func edit(_ update: (inout CollabStep) throws -> Void) {
            changeSteps { list in
                if let i = list.firstIndex(where: { $0.id == step.id }) { try update(&list[i]) }
            }
        }
        return VStack(spacing: 10) {
            HStack {
                Text("步骤 \(index + 1)").ui(13, .semibold)
                SelectMenu(value: step.agentID, options: agentOptions) { id in edit { $0.agentID = id } }
                SelectMenu(value: step.stageID, options: stages) { id in edit { $0.stageID = id } }
                SettingField(title: "任务", value: step.action) { text in edit { $0.action = text } }
                SettingsOrder(index: index, count: steps.count) { delta in
                    changeSteps { list in
                        if let i = list.firstIndex(where: { $0.id == step.id }), list.indices.contains(i + delta) {
                            list.swapAt(i, i + delta)
                        }
                    }
                }
                ActionButton("", icon: "trash") {
                    changeSteps { list in
                        list.removeAll { $0.id == step.id }
                        for i in list.indices where list[i].onRejectStepID == step.id { list[i].onRejectStepID = nil }
                    }
                    selected = nil
                }.disabled(steps.count == 1).help("移除步骤").accessibilityLabel("移除步骤").controlID("settings-remove-step")
            }
            HStack {
                ToggleSwitch(title: "独立新会话", value: Binding(get: { step.freshSession }, set: { flag in
                    edit { $0.freshSession = flag }
                })).frame(width: 118)
                Spacer()
                Text("打回至")
                SelectMenu(value: step.onRejectStepID ?? "", options: targets) { id in
                    edit {
                        $0.onRejectStepID = id.isEmpty ? nil : id
                        $0.maxReworks = id.isEmpty ? 0 : max(1, $0.maxReworks)
                    }
                }.controlID("step-reject")
                Text("最多返工")
                SettingField(title: "次数", value: String(step.maxReworks)) { text in
                    edit {
                        guard let count = Int(text), count >= 0 else { throw Problem("返工次数请填非负整数。") }
                        $0.maxReworks = count
                    }
                }.frame(width: 52).disabled(step.onRejectStepID == nil).controlID("step-reworks")
                Text("次")
            }
        }.padding(14).surfaceCard(radius: 12)
    }
}
