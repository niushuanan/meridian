import Foundation
import Instrument

struct CIPage: Sendable {
    var runs = [CIRun]()
    var notice = ""

    mutating func limit(since: Date, adapter: CIAdapter) {
        runs.removeAll { $0.date < since }
        guard runs.count > 100 else { return }
        // A retry may be newer than the cutoff while the original attempt sits just beyond it.
        // Keep the newest changes, retaining the first attempt before any retries for each.
        let changes = CIChange.group(runs, project: "", name: "", adapter: adapter).sorted { $0.latest > $1.latest }
        runs = Array(changes.flatMap(\.attempts).prefix(100))
    }
}

struct CIRemoteReader: Sendable {
    typealias Row = [String: Any]
    let remote: RepositoryRemote
    let service: String
    let command: EfficiencyProcess
    let since: Date
    let probe: Bool

    init(_ remote: RepositoryRemote, profile: URL, service: String, now: Date, probe: Bool = false) {
        self.remote = remote
        self.service = service
        self.probe = probe
        since = now.addingTimeInterval(-90 * 86400)
        let name = remote.adapter == .github ? "gh" : remote.adapter == .gitlab ? "glab" : "aliyun"
        command = EfficiencyProcess(name, profile: profile, seconds: 15)
    }

    func read() async throws -> CIPage {
        try remote.validate()
        var page: CIPage
        switch remote.adapter {
        case .github: page = try github()
        case .gitlab: page = try gitlab()
        case .codeup: page = try await codeup()
        default: throw Problem("请选择 CI 适配器。")
        }
        page.limit(since: since, adapter: remote.adapter)
        return page
    }

    static func date(_ raw: String) -> Date? {
        try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: raw.contains(".")))
    }

    static func rows(_ data: Data) throws -> [Row] {
        guard let value = try? JSONSerialization.jsonObject(with: data),
              let list = (value as? [Row]) ?? (value as? Row)?["data"] as? [Row] else {
            throw Problem("CI 返回格式有误，请检查命令行版本和读取权限。")
        }
        return list
    }

    private func github() throws -> CIPage {
        let api = "repos/\(remote.project)/actions/runs"
        let fields = "{id, workflow_id, name, created_at, run_started_at, head_branch, run_attempt, conclusion, number:.pull_requests[0].number}"
        let query = "status=completed&per_page=\(probe ? 1 : 100)&created=%3E%3D\(since.ISO8601Format())"
        let args = ["api", "--hostname", remote.host]
        let data = try command.output(args + [api + "?" + query, "--jq", "[.workflow_runs[] | \(fields)]"])
        let records = try Self.rows(data)
        guard !probe else { return CIPage() }
        var page = CIPage()
        var jobs = [(index: Int, path: String)]()
        // The list only includes the latest outcome of a rerun. Establish the history before
        // spending any remaining time on job names. Never count a retry as a verified first run.
        var incomplete = [Int]()
        for row in records {
            guard let id = row.number("id") else { continue }
            let number = row.number("number"), attempts = max(1, row.number("run_attempt") ?? 1)
            var history = [Row]()
            do {
                for attempt in 1..<attempts {
                    let path = "\(api)/\(id)/attempts/\(attempt)"
                    guard let previous = object(try command.output(args + [path, "--jq", fields])) else {
                        throw Problem("无法核实 GitHub 首跑结果。")
                    }
                    history.append(previous)
                }
            } catch is Problem {
                if let number { incomplete.append(number) }
                page.notice = "部分重跑记录未读完，已排除无法核实的变更。"
                continue
            }
            history.append(row)
            let created = Self.date(row.text("created_at"))
            for (i, info) in history.enumerated() {
                guard let run = Self.action(info, number: number, id: id, attempt: i + 1,
                                            workflow: row.number("workflow_id"), created: created) else { continue }
                if ["failure", "timed_out"].contains(info.text("conclusion")) {
                    jobs.append((page.runs.count, "\(api)/\(id)/attempts/\(i + 1)/jobs?per_page=100"))
                }
                page.runs.append(run)
            }
        }
        let filter = #"[.jobs[] | select(.conclusion == "failure" or .conclusion == "timed_out") | {name}]"#
        try loadJobs(jobs, page: &page) { args + [$0, "--jq", filter] }
        if !incomplete.isEmpty {
            page.runs.removeAll { run in run.change.map { incomplete.contains($0) } ?? false }
        }
        if page.runs.isEmpty && !page.notice.isEmpty { throw Problem(page.notice) }
        return page
    }

    private static func action(_ row: Row, number: Int?, id: Int, attempt: Int,
                               workflow: Int?, created: Date?) -> CIRun? {
        let result = row.text("conclusion")
        guard ["success", "failure", "timed_out", "action_required", "startup_failure"].contains(result),
              let date = date(row.text("run_started_at")) ?? date(row.text("created_at")) else { return nil }
        let passed = result == "success"
        return CIRun(date: date, change: number, branch: row.text("head_branch"), passed: passed,
                     failed: passed ? [] : [row.text("name")], runID: id, attempt: attempt,
                     workflowID: workflow, createdAt: created)
    }

    private func gitlab() throws -> CIPage {
        let path = "projects/" + remote.encodedPath + "/pipelines"
        let args = ["api", "--hostname", remote.host]
        let url = "\(path)?per_page=\(probe ? 1 : 100)&updated_after=\(since.ISO8601Format())"
        let records = try Self.rows(command.output(args + [url]))
        guard !probe else { return CIPage() }
        var page = CIPage()
        var jobs = [(index: Int, path: String)]()
        for row in records {
            guard let run = Self.pipeline(row) else { continue }
            if !run.passed, let id = row.number("id") {
                jobs.append((page.runs.count, "\(path)/\(id)/jobs?scope%5B%5D=failed&per_page=100"))
            }
            page.runs.append(run)
        }
        try loadJobs(jobs, page: &page) { args + [$0] }
        return page
    }

    private func loadJobs(_ jobs: [(index: Int, path: String)], page: inout CIPage,
                          arguments: (String) -> [String]) throws {
        for job in jobs {
            guard command.remaining > 1.5 else {
                if page.notice.isEmpty { page.notice = "部分失败项仅显示工作流或流水线名称。" }
                break
            }
            do {
                let rows = try Self.rows(command.output(arguments(job.path)))
                let names = rows.map { $0.text("name") }.filter { !$0.isEmpty }
                if !names.isEmpty { page.runs[job.index].replaceFailures(names) }
            } catch is Problem {
                if page.notice.isEmpty { page.notice = "部分失败项仅显示工作流或流水线名称。" }
                break
            }
        }
    }

    static func pipeline(_ row: Row) -> CIRun? {
        let result = row.text("status"), ref = row.text("ref")
        guard ["success", "failed"].contains(result), let date = date(row.text("created_at")) else { return nil }
        let parts = ref.split(separator: "/")
        let number = parts.count >= 3 && parts[0] == "refs" && parts[1] == "merge-requests" ? Int(parts[2]) : nil
        let label = row.text("name")
        return CIRun(date: date, change: number, branch: ref, passed: result == "success",
                     failed: result == "failed" ? [label.isEmpty ? "GitLab CI" : label] : [])
    }
}
