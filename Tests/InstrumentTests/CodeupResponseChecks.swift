import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func checkCodeup(_ now: Date) throws {
        func run(_ body: String) throws -> CIRun? {
            try CodeupChecks.read(Data(body.utf8)).run(8, branch: "desktop", created: now)
        }
        let grouped = #"""
        {"display_type":"DISPLAY_CHECK_RUN_RECORD","check_stat_info":{"failure_count":1,"success_count":1},
         "check_list":[],"commit_statuses":[],
         "check_runs":{"grouped_check_runs":[{"status":"completed","suite_check_runs":[
            {"status":"completed","conclusion":"failure","name":"lint","created_at":"2026-11-13T08:00:00+08:00"},
            {"status":"completed","conclusion":"success","name":"build","created_at":"2026-11-13T08:00:05+08:00"}]}]}}
        """#
        let check = try run(grouped)
        equal(check?.passed, false)
        equal(check?.failed, ["lint"])
        equal(check?.date, CIRemoteReader.date("2026-11-13T00:00:00Z"))
        let mixed = #"""
        {"data":{"checkList":[{"invalid":true,"state":"FAIL"},{"state":"PASS"}],
          "checkRuns":{"tiledCheckRuns":[{"name":"gate","status":"completed","conclusion":"success"}]},
          "commit_statuses":[{"context":"typecheck","state":"success"}]}}
        """#
        equal(try run(mixed)?.passed, true)
        equal(try run(mixed.replacingOccurrences(of: "completed", with: "in_progress")) == nil, true)
        equal(try run(mixed.replacingOccurrences(of: "success", with: "pending")) == nil, true)
        equal(try run(#"{"check_stat_info":{"success_count":2}}"#)?.passed, true)
        equal(try run(#"{"check_stat_info":{"success_count":2,"in_progress_count":1}}"#) == nil, true)
        equal(try run(#"{"check_stat_info":{"success_count":1,"error_count":1}}"#)?.passed, false)
        equal(try run(#"{"display_type":"DEFAULT_PAGE_NO_CONFIG","item_count":0}"#) == nil, true)
        expectFailure { _ = try run(#"{"error":"permission"}"#) }

        let entry = WorkspaceEntry(id: "studio", path: "/studio")
        let remote = RepositoryRemote("https://codeup.aliyun.com/group/app.git", entry: entry)
        func host(_ service: String) -> String? {
            CIRemoteReader(remote, profile: Self.scratch, service: service, now: now).codeupLoginHost
        }
        equal(host("codeup.aliyun.com"), "codeup.aliyun.com")
        equal(host("other.codeup.aliyun.com"), nil)
        equal(host("studio"), nil)
        let marker = "pt-" + "example"
        var queries = [String]()
        let result = try CIRemoteReader.gitToken("codeup.aliyun.com", accounts: ["git", "ci"]) { input in
            queries.append(String(decoding: input, as: UTF8.self))
            return Data(("password=" + (queries.count == 1 ? "ordinary" : marker) + "\n").utf8)
        }
        equal(queries, ["git", "ci"].map { "protocol=https\nhost=codeup.aliyun.com\nusername=\($0)\n\n" })
        equal(result, marker)
        print("PASS Codeup · grouped and tiled checks, two key styles, unfinished gates, empty projects and HTTPS accounts")
    }
}
