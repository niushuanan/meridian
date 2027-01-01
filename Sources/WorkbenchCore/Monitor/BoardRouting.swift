import Foundation
import Instrument

extension BoardRoutePlan {
    package func targeting(_ config: WorkbenchConfig, defaultWorkspace: String) -> Self {
        var next = self
        let client = config.dispatchAgent?.id
        if let agentID, !agentID.isEmpty, agentID != client {
            next.conversationID = ""
            next.conversationTitle = ""
        }
        next.agentID = client
        if next.workspace.isEmpty { next.workspace = defaultWorkspace }
        if next.collab.rawValue.isEmpty { next.collab = .preferred(config) }
        return next
    }
}

package struct BoardRouteOption: Identifiable, Equatable, Sendable {
    package let plan: BoardRoutePlan
    package let projectName, summary: String
    package var id: String { plan.isNewConversation ? plan.workspace : plan.conversationID }
    package var label: String { projectName + " / " + (plan.isNewConversation ? "新对话" : plan.conversationTitle) }

    package var record: [String: Any] {
        var row = plan.record
        row["projectName"] = projectName
        row["summary"] = summary
        return row
    }
}

package struct BoardResolvedRoute: Equatable, Sendable {
    package var plan: BoardRoutePlan
    package let fellBackToNew: Bool
    package let error: String?
    var agent: AgentProfile?
    var managed: CollabLoop?
    var instructions = ""
    var projectName = ""
    package var action: String { plan.isNewConversation ? "new" : "send" }
}

package struct BoardRouting: Sendable {
    private let profile: URL

    package init(profile: URL = home) { self.profile = profile }

    package func workspacePath(_ raw: String) -> String {
        (ConfigDetect.expand(raw, profile: profile) as NSString).standardizingPath
    }

    package func available(_ path: String) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
    }

    package func workspaces(in config: WorkbenchConfig, matching raw: String? = nil) -> [WorkspaceEntry] {
        guard let agent = config.dispatchAgent else { return [] }
        let target = raw.map(workspacePath)
        return config.workspaces.filter { entry in
            guard entry.enabled && entry.applies(to: agent.id) else { return false }
            let path = workspacePath(entry.path)
            return (target == nil || target == path) && available(path)
        }
    }

    // A disabled directory can still have aliases for several agents. Enable only the receiver.
    package func join(_ raw: String, in config: inout WorkbenchConfig) throws {
        let path = workspacePath(raw)
        guard available(path) else { throw Problem("找不到项目目录，请重新选择。") }
        guard let id = config.dispatchAgent?.id else { throw Problem("请先启用接收巡检任务的 Agent。") }
        let matches = config.workspaces.indices.filter { workspacePath(config.workspaces[$0].path) == path }
        let active = matches.first { config.workspaces[$0].enabled }
        let assigned = matches.first { config.workspaces[$0].applies(to: id) }
        let prior = assigned.map { config.workspaces[$0] }
        if prior?.enabled == true { return }
        let alias = prior?.agentAliases[id] ?? ""
        if let active { config.workspaces[active].agentAliases[id] = alias }
        if let assigned, let prior {
            var others = prior.agentAliases
            if others.isEmpty { for agent in config.agents { others[agent.id] = "" } }
            others[id] = nil
            if others.isEmpty {
                if active == nil { config.workspaces[assigned].enabled = true }
                else { config.workspaces.remove(at: assigned) }
                return
            }
            config.workspaces[assigned].agentAliases = others
        }
        if active == nil {
            let name = prior?.name ?? (path as NSString).lastPathComponent
            config.workspaces.append(.init(id: UUID().uuidString.lowercased(), path: raw, name: name,
                                           projectID: prior?.projectID ?? "", agentAliases: [id: alias]))
        }
    }

    package func options() throws -> [BoardRouteOption] {
        // RouterCatalog already reads RouterScope.read(profile) before exposing any conversations.
        let config = try ConfigStore(profile: profile).load()
        guard let client = config.dispatchAgent?.client else { return [] }
        let catalog = try RouterCatalog(profile: profile)
        let folders = catalog.scope.folders.filter { $0.client == client && $0.enabled && available($0.path) }
        guard !folders.isEmpty else { return [] }
        var scope = RouterScope(folders: folders)
        scope.bindings = catalog.scope.bindings.filter { $0.client == client }
        let map = try RouterMap(profile: profile).read(scope)
        let factory = FactoryLedger(root: profile.appending(path: "Library/Application Support/BigBrother"))
        let active = try factory.active().filter { $0.client == client }
        var options = [BoardRouteOption]()
        for hit in catalog.hits {
            let row = hit.candidate
            guard row.client == client, scope.allows(client, row.folderPath, conversation: row.conversationId) else { continue }
            if !row.isNew, !row.active, !active.contains(where: { $0.source.conversation == row.conversationId }) { continue }
            let alias = scope.alias(row)
            let plan = BoardRoutePlan(workspace: row.folderPath, projectID: row.projectId, conversationID: row.conversationId,
                                      conversationTitle: row.isNew ? "" : row.summaryText, collab: .preferred(config), agentID: client.rawValue)
            let record = map.records[row.key]
            let summary = record?.path == row.folderPath ? record?.summary?.headline : nil
            let name = alias.isEmpty ? projectName(row.folderPath, config) : alias
            options.append(BoardRouteOption(plan: plan, projectName: name, summary: summary ?? ""))
        }
        return options
    }

    private func projectName(_ path: String, _ config: WorkbenchConfig) -> String {
        WorkProject.assigned(path, in: config, profile: profile) ?? WorkProject(path, rules: config.projects).displayName
    }

    package func resolve(_ plan: BoardRoutePlan, defaultWorkspace: String, collect: Bool = false) -> BoardResolvedRoute {
        let raw = plan.workspace.isEmpty ? defaultWorkspace : plan.workspace
        let path = workspacePath(raw)
        var target = BoardRoutePlan(workspace: path, collab: plan.collab)
        func unavailable(_ reason: String) -> BoardResolvedRoute {
            BoardResolvedRoute(plan: target, fellBackToNew: false, error: reason, projectName: WorkProject(path).displayName)
        }
        guard available(path) else { return unavailable("找不到项目目录，请重新选择。") }
        let catalog: RouterCatalog
        let config: WorkbenchConfig
        do {
            if collect, let saved = try ConfigFile(profile: profile).read() { config = saved }
            else { config = try ConfigStore(profile: profile).load() }
            catalog = try RouterCatalog(profile: profile)
        }
        catch { return unavailable(error.localizedDescription) }
        guard let client = config.dispatchAgent?.client else {
            return unavailable("请重新选择接收任务的 Agent 和项目。")
        }
        let plan = plan.targeting(config, defaultWorkspace: defaultWorkspace)
        target.agentID = client.rawValue
        target.collab = collect ? .init(rawValue: "") : plan.collab
        guard catalog.scope.allows(client, path, conversation: plan.conversationID) else {
            return unavailable("该目录不在当前路由范围内，请重新选择。")
        }
        // A stored summary is never proof that the conversation still exists.
        let matches = catalog.hits.lazy.map(\.candidate).filter { $0.client == client && $0.folderPath == path }
        if !plan.isNewConversation, let conversation = matches.first(where: { $0.conversationId == plan.conversationID }) {
            target.projectID = conversation.projectId
            target.conversationID = conversation.conversationId
            target.conversationTitle = conversation.summaryText
        } else {
            guard let project = matches.first(where: { $0.isNew }) else {
                return unavailable("找不到该目录对应的项目，请检查路由设置。")
            }
            target.projectID = project.projectId
        }
        if collect {
            return BoardResolvedRoute(plan: target, fellBackToNew: false, error: nil,
                                      agent: config.dispatchAgent, projectName: projectName(path, config))
        }
        let loop = config.collaboration.loops.first { $0.id == target.collab.rawValue }
        if !target.collab.rawValue.isEmpty && loop == nil { return unavailable("该协作流程已移除，请重新选择。") }
        if let loop, plan.isNewConversation, loop.steps.first?.agentID == client.rawValue {
            let ready = CollaborationPolicy.available(in: config, profile: profile)
            if loop.steps.allSatisfy({ step in ready.contains { $0.id == step.agentID } }) {
                return BoardResolvedRoute(plan: target, fellBackToNew: false, error: nil, agent: config.dispatchAgent,
                                          managed: loop, projectName: projectName(path, config))
            }
        }
        var instructions = [loop?.name ?? "按任务需要自由协作。"]
        for step in loop?.steps ?? [] {
            guard let agent = config.agent(step.agentID), agent.enabled else {
                let name = config.agent(step.agentID)?.name ?? step.agentID
                return unavailable("「\(loop?.name ?? "")」中的 \(name) 已停用或移除，请更换协作流程或启用该 Agent。")
            }
            var line = "\(step.id) · \(agent.name) · --stage \(step.stageID) · \(step.action)"
            if step.freshSession { line += "，另开新对话" }
            if let back = step.onRejectStepID { line += "，驳回时返回 \(back)，最多返工 \(step.maxReworks) 次" }
            instructions.append(line)
        }
        return BoardResolvedRoute(plan: target, fellBackToNew: !plan.isNewConversation && target.isNewConversation,
                                  error: nil, agent: config.dispatchAgent, instructions: instructions.joined(separator: "\n"),
                                  projectName: projectName(path, config))
    }
}
