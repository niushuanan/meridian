import Foundation
import Instrument
import WorkbenchCore

extension WorkflowConfig {
    func caption(_ stage: WorkStage) -> String {
        guard let definition = definition(stage) else { return "历史环节 · " + stage.rawValue }
        return stage == outside?.stage ? definition.name : number(stage) + " " + definition.name
    }

    func columns(for tasks: [WorkItem]) -> [StageDefinition] {
        var columns = all
        var included = [String: Bool]()
        for column in columns { included[column.id] = true }
        for task in tasks {
            let id = task.latest.stage.rawValue
            guard included[id] == nil else { continue }
            included[id] = true
            columns.append(StageDefinition(id: id, name: "历史环节 · " + id, progress: 0))
        }
        return columns
    }
}

extension DeliveryState {
    var skillAgents: [AgentProfile] { agents.filter { $0.enabled && !$0.skillDir.isEmpty } }

    func workingSources(_ tasks: [WorkItem]) -> [WorkSource] {
        var windows = [String: Bool]()
        let sources = tasks.map(\.latest.source).filter { windows.updateValue(true, forKey: $0.windowID) == nil }
        var grouped = Dictionary(grouping: sources, by: \.client.rawValue)
        var ordered = [WorkSource]()
        for agent in agents { ordered += grouped.removeValue(forKey: agent.id) ?? [] }
        return ordered + sources.filter { grouped[$0.client.rawValue] != nil }
    }

    func configure(_ config: WorkbenchConfig) {
        if agents != config.agents {
            let previous = skillAgents.sorted { $0.id < $1.id }
            agents = config.agents
            let current = skillAgents.sorted { $0.id < $1.id }
            if previous.map(\.id) != current.map(\.id) || previous.map(\.skillDir) != current.map(\.skillDir) {
                installed.removeAll { client in !current.contains { $0.client == client } }
                invalidateSkills()
            }
        }
        if workflow != config.workflow {
            workflow = config.workflow
            reconcileFocus()
            if let item = finishPrompt, !canFinish(item) { cancelFinish() }
        }
        if projects != config.projects {
            let prior = projects
            projects = config.projects
            guard !data.tasks.isEmpty else { return }
            // Keep the original events while names are edited repeatedly, until the next ledger update.
            if sourceProjects == nil { sourceProjects = (prior, data.tasks.map(\.events)) }
            guard let sourceProjects else { return }
            var rules = projects
            for i in rules.indices {
                if let original = sourceProjects.rules.first(where: { $0.id == rules[i].id }) {
                    rules[i].aliases.append(original.name)
                }
            }
            relabel(FactorySnapshot(sourceProjects.events, rules: rules))
        }
    }

    func invalidateSkills() {
        skillCheck?.cancel()
        skillCheck = nil
        skillsDirty = true
        if scope == .page { checkSkills() }
    }

    func checkSkills() {
        guard let profile, skillsDirty, skillCheck == nil else { return }
        let installation = SkillInstallation(profile: profile, executable: Bundle.main.executableURL!, agents: skillAgents)
        skillCheck = Task {
            let ready = await Task.detached(priority: .utility) {
                installation.clients.filter { installation.ready($0) }
            }.value
            guard !Task.isCancelled else { return }
            if installed != ready { installed = ready }
            skillsDirty = false
            skillCheck = nil
        }
    }

    func reconcileFocus() {
        let ids = workflow.columns(for: overviewItems).map(\.id)
        if let firstVisibleStageID, !ids.contains(firstVisibleStageID) { self.firstVisibleStageID = nil }
        if let stageFocusID, !ids.contains(stageFocusID) { self.stageFocusID = filteredStageID }
    }
}
