import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func checkEfficiencyConfig() throws {
        let old = Data(#"{"id":"studio","path":"/demo","name":"","enabled":true,"projectID":"","agentAliases":{}}"#.utf8)
        let entry = try JSONDecoder().decode(WorkspaceEntry.self, from: old)
        equal(entry.trackEfficiency, true)
        equal(entry.ciAdapter, .auto)
        let patch = Data(#"""
        {"workspaces":[{"id":"studio","path":"/demo","ciAdapter":"codeup","trackEfficiency":false,
                        "keychainService":"Studio CI","repositoryPath":"apps/studio"}],"gitAuthorAliases":["tester"]}
        """#.utf8)
        let next = try ConfigPatch.apply(patch, to: WorkbenchConfig())
        let scope = RouterScope(folders: [.init(.codex, path: "/demo", alias: "移动端")])
        var expected = next.workspaces[0]
        expected.agentAliases = ["codex": "移动端"]
        equal(scope.entries(previous: next.workspaces, projects: []), [expected])
        equal(expected.ciAdapter, .codeup)
        equal(expected.trackEfficiency, false)
        equal(try JSONDecoder().decode(WorkbenchConfig.self, from: JSONEncoder().encode(next)), next)
        expectFailure { _ = try ConfigPatch.apply(Data(#"{"workspaces":[{"id":"a","path":"/a","token":"private"}]}"#.utf8), to: next) }

        var disabled = WorkspaceEntry(id: "other", path: expected.path, enabled: false, agentAliases: ["antigravity": ""])
        disabled.ciAdapter = .gitlab
        let extra = RouterScope.Folder(.antigravity, path: expected.path, alias: "后端")
        let combined = [extra, scope.folders[0]]
        let prior = [disabled, expected]
        var merged = expected
        merged.agentAliases["antigravity"] = extra.alias
        for folders in [combined, Array(combined.reversed())] {
            equal(RouterScope(folders: folders).entries(previous: prior, projects: []), [merged])
        }
        var split = RouterScope(folders: combined)
        split.folders[0].enabled = false
        disabled.agentAliases["antigravity"] = extra.alias
        equal(split.entries(previous: prior, projects: []), [disabled, expected])

        var input = next
        input.workspaces[0].keychainService = "studio:ci=primary"
        try ConfigPatch.validate(input)
        for prefix in ["access_token=pt-", "credential:ghp_", "authorization:Bearer "] {
            input.workspaces[0].keychainService = prefix + String(repeating: "x", count: 18)
            expectFailure { try ConfigPatch.validate(input) }
        }
        print("PASS Workspace · merge enabled CI settings, retain split clients and reject pasted credentials")
    }
}
