import Foundation
import Instrument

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
    package let plan: BoardRoutePlan
    package let fellBackToNew: Bool
    package let error: String?
    package var action: String { plan.isNewConversation ? "new" : "send" }
}

package struct BoardRouting: Sendable {
    private let profile: URL

    package init(profile: URL = home) { self.profile = profile }

    private func available(_ path: String) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && folder.boolValue
    }

    package func options() throws -> [BoardRouteOption] {
        // RouterCatalog already reads RouterScope.read(profile) before exposing any conversations.
        let catalog = try RouterCatalog(profile: profile)
        let folders = catalog.scope.folders.filter { $0.client == .antigravity && $0.enabled && available($0.path) }
        guard !folders.isEmpty else { return [] }
        let scope = RouterScope(folders: folders)
        let map = try RouterMap(profile: profile).read(scope)
        let factory = FactoryLedger(root: profile.appending(path: "Library/Application Support/BigBrother"))
        let active = try factory.active().filter { $0.client == .antigravity }
        var options = [BoardRouteOption]()
        for hit in catalog.hits {
            let row = hit.candidate
            guard row.client == .antigravity, scope.allows(.antigravity, row.folderPath) else { continue }
            if !row.isNew, !row.active, !active.contains(where: { $0.source.conversation == row.conversationId }) { continue }
            let alias = scope.alias(row)
            let plan = BoardRoutePlan(workspace: row.folderPath, projectID: row.projectId, conversationID: row.conversationId,
                                      conversationTitle: row.isNew ? "" : row.summaryText)
            let record = map.records[row.key]
            let summary = record?.path == row.folderPath ? record?.summary?.headline : nil
            options.append(BoardRouteOption(plan: plan, projectName: alias.isEmpty ? WorkProject(row.folderName).displayName : alias, summary: summary ?? ""))
        }
        return options
    }

    package func resolve(_ plan: BoardRoutePlan, defaultWorkspace: String) -> BoardResolvedRoute {
        let raw = plan.workspace.isEmpty ? defaultWorkspace : plan.workspace
        let absolute = raw.hasPrefix("~/") ? profile.path + raw.dropFirst() : raw
        let path = (absolute as NSString).standardizingPath
        var target = BoardRoutePlan(workspace: path, collab: plan.collab)
        func unavailable(_ reason: String) -> BoardResolvedRoute {
            BoardResolvedRoute(plan: target, fellBackToNew: false, error: reason)
        }
        guard available(path) else { return unavailable("找不到项目目录，请重新选择。") }
        let catalog: RouterCatalog
        do { catalog = try RouterCatalog(profile: profile) }
        catch { return unavailable(error.localizedDescription) }
        guard catalog.scope.allows(.antigravity, path) else {
            return unavailable("该目录不在 Antigravity 路由范围内，请重新选择。")
        }
        // A stored summary is never proof that the conversation still exists.
        let matches = catalog.hits.lazy.map(\.candidate).filter { $0.client == .antigravity && $0.folderPath == path }
        if !plan.isNewConversation, let conversation = matches.first(where: { $0.conversationId == plan.conversationID }) {
            target.projectID = conversation.projectId
            target.conversationID = conversation.conversationId
            target.conversationTitle = conversation.summaryText
        } else {
            guard let project = matches.first(where: { $0.isNew }) else {
                return unavailable("找不到该目录对应的 Antigravity 项目，请先在桌面端打开项目。")
            }
            target.projectID = project.projectId
        }
        return BoardResolvedRoute(plan: target, fellBackToNew: !plan.isNewConversation && target.isNewConversation, error: nil)
    }
}
