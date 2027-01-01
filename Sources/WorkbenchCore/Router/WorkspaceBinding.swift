import Foundation
import Instrument

// A task grants a route to its own conversation, never to every tenant of the folder.
struct WorkspaceBinding: Equatable, Sendable {
    let task: String
    let client: WorkClient
    let session, path: String

    static func destination(parent: String, proposed: String?, access: AgentAccess, profile: URL) throws -> String {
        guard let proposed, proposed != parent else { return parent }
        let git = EfficiencyProcess("git", profile: profile, seconds: 8)
        let changes = try git.output(["--no-optional-locks", "-C", parent, "status", "--porcelain", "--untracked-files=normal"])
        if !changes.isEmpty {
            if access == .verify { return parent }
            throw Problem("当前目录有未提交的修改。请在原目录继续，或先提交再切换工作区。")
        }
        let checkout = URL(fileURLWithPath: proposed, isDirectory: true).resolvingSymlinksInPath()
        guard let source = WorkProject.Checkout.repository(URL(fileURLWithPath: parent, isDirectory: true)),
              checkout.appending(path: ".git").exists,
              WorkProject.Checkout.repository(checkout)?.rootURL.path == source.rootURL.path else {
            throw Problem("请选择当前仓库已绑定的工作区。")
        }
        return checkout.path
    }
}

extension RouterScope {
    func bound(to profile: URL) throws -> Self {
        let ledger = FactoryLedger(root: profile.appending(path: "Library/Application Support/BigBrother"))
        let active = try ledger.read { db in
            try db.rows("""
                WITH latest AS (SELECT max(seq) AS seq FROM events GROUP BY task)
                SELECT h.task, json_extract(h.body,'$.source.client'), h.conversation,
                       json_extract(h.body,'$.workspace'), max(h.seq)
                FROM latest JOIN events e USING(seq) JOIN events h ON h.task=e.task
                WHERE e.state!='done' AND h.conversation!=''
                GROUP BY h.task,2,h.conversation
                """) { row -> WorkspaceBinding in
                    let raw = row.text(3)
                    let path = raw.hasPrefix("/") ? (raw as NSString).standardizingPath : raw
                    return WorkspaceBinding(task: row.text(0), client: .init(rawValue: row.text(1)),
                                            session: row.text(2), path: path)
                }
        } ?? []
        var result = self
        result.bindings = active.filter { item in
            guard item.path.hasPrefix("/"), !folders.contains(where: { $0.client == item.client && $0.path == item.path })
            else { return false }
            let checkout = URL(fileURLWithPath: item.path, isDirectory: true)
            guard let repo = WorkProject.Checkout.repository(checkout),
                  repo.rootURL.path != checkout.resolvingSymlinksInPath().path,
                  checkout.appending(path: ".git").exists else { return false }
            return folders.contains {
                $0.enabled && $0.client == item.client &&
                    URL(fileURLWithPath: $0.path).resolvingSymlinksInPath().path == repo.rootURL.path
            }
        }
        return result
    }
}
