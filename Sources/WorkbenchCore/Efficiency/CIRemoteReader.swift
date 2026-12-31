import Foundation
import Instrument

struct CIPage: Sendable {
    var runs = [CIRun]()
    var notice = ""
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
        page.runs = Array(page.runs.filter { $0.date >= since }.sorted { $0.date > $1.date }.prefix(100))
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
        let fields = "{id, name, created_at, run_started_at, head_branch, run_attempt, conclusion, number:.pull_requests[0].number}"
        let query = "status=completed&per_page=\(probe ? 1 : 100)&created=%3E%3D\(since.ISO8601Format())"
        let args = ["api", "--hostname", "github.com"]
        let data = try command.output(args + [api + "?" + query, "--jq", "[.workflow_runs[] | \(fields)]"])
        let records = try Self.rows(data)
        guard !probe else { return CIPage() }
        var page = CIPage()
        for row in records {
            guard let id = row.number("id") else { continue }
            let attempts = row.number("run_attempt") ?? 1
            // The runs endpoint returns only the latest outcome after a rerun.
            for attempt in 1...max(1, attempts) {
                let info: Row
                if attempt == attempts { info = row }
                else {
                    let path = "\(api)/\(id)/attempts/\(attempt)"
                    guard let previous = object(try command.output(args + [path, "--jq", fields])) else {
                        throw Problem("无法核实 GitHub 首跑结果。")
                    }
                    info = previous
                }
                guard var run = Self.action(info, number: row.number("number")) else { continue }
                if !run.passed, command.remaining > 2 {
                    let path = "\(api)/\(id)/attempts/\(attempt)/jobs?per_page=100"
                    let filter = #"[.jobs[] | select(.conclusion == "failure" or .conclusion == "timed_out") | {name}]"#
                    do {
                        let jobs = try Self.rows(command.output(args + [path, "--jq", filter]))
                        run = Self.withJobs(run, jobs)
                    } catch is Problem { page.notice = "部分失败项仅显示工作流名称。" }
                }
                page.runs.append(run)
            }
        }
        return page
    }

    static func action(_ row: Row, number: Int?) -> CIRun? {
        let result = row.text("conclusion")
        guard ["success", "failure", "timed_out", "action_required", "startup_failure"].contains(result),
              let date = date(row.text("run_started_at")) ?? date(row.text("created_at")) else { return nil }
        let passed = result == "success"
        return CIRun(date: date, change: number, branch: row.text("head_branch"), passed: passed,
                     failed: passed ? [] : [row.text("name")])
    }

    private func gitlab() throws -> CIPage {
        let path = "projects/" + remote.encodedPath + "/pipelines"
        let args = ["api", "--hostname", remote.host]
        let url = "\(path)?per_page=\(probe ? 1 : 100)&updated_after=\(since.ISO8601Format())"
        let records = try Self.rows(command.output(args + [url]))
        guard !probe else { return CIPage() }
        var page = CIPage()
        for row in records {
            guard var run = Self.pipeline(row) else { continue }
            if !run.passed, let id = row.number("id"), command.remaining > 2 {
                do {
                    let jobs = try Self.rows(command.output(args + ["\(path)/\(id)/jobs?scope%5B%5D=failed&per_page=100"]))
                    run = Self.withJobs(run, jobs)
                } catch is Problem { page.notice = "部分失败项仅显示流水线名称。" }
            }
            page.runs.append(run)
        }
        return page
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

    private static func withJobs(_ run: CIRun, _ jobs: [Row]) -> CIRun {
        let names = jobs.map { $0.text("name") }.filter { !$0.isEmpty }
        return names.isEmpty ? run : CIRun(date: run.date, change: run.change, branch: run.branch, passed: false, failed: names)
    }
}
