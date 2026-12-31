import Foundation
import Instrument

struct CIPage: Sendable {
    var runs = [CIRun]()
    var notice = ""
    var prior = [Int: CIChange.FirstRound]()

    mutating func limit(since: Date, adapter: CIAdapter, previous: CIHistory = CIHistory()) {
        prior = (previous.prior ?? [:]).filter { $0.value.date >= since }
        let retained = previous.runs.filter { old in
            !runs.contains(where: { $0.sameAttempt(as: old, adapter: adapter) })
        }
        runs.insert(contentsOf: retained, at: 0)
        runs.removeAll { $0.date < since }
        guard runs.count > 100 else { return }
        let changes = CIChange.group(runs, project: "", name: "", adapter: adapter, prior: prior)
            .sorted { $0.latest > $1.latest }
        runs.removeAll(keepingCapacity: true)
        for change in changes {
            let room = 100 - runs.count
            if change.attempts.count <= room {
                runs += change.attempts
                continue
            }
            // A PR can leave the entire page and return on a later sync. Remember the first
            // verdict separately so it never counts as an extra run in the overall rate.
            if let number = change.attempts[0].change {
                prior[number] = change.first
                runs += change.attempts.suffix(room)
            } else if change.attempts.count > 100 {
                runs += change.attempts.prefix(room)
            }
        }
        if prior.count > 100 {
            let active = runs.compactMap(\.change)
            let recent = prior.sorted {
                let left = active.contains($0.key), right = active.contains($1.key)
                return left != right ? left : $0.value.date > $1.value.date
            }.prefix(100)
            prior = Dictionary(uniqueKeysWithValues: recent.map { ($0.key, $0.value) })
        }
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

    func read(previous: CIHistory = CIHistory()) async throws -> CIPage {
        try remote.validate()
        var page: CIPage
        switch remote.adapter {
        case .github: page = try github(previous.runs)
        case .gitlab: page = try gitlab(previous.runs)
        case .codeup: page = try await codeup()
        default: throw Problem("请选择 CI 适配器。")
        }
        page.limit(since: since, adapter: remote.adapter, previous: previous)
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

    private func github(_ known: [CIRun]) throws -> CIPage {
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
            var history = [(Int, Row)]()
            do {
                for attempt in 1..<attempts {
                    if known.contains(where: { $0.runID == id && $0.attempt == attempt }) { continue }
                    let path = "\(api)/\(id)/attempts/\(attempt)"
                    guard let previous = object(try command.output(args + [path, "--jq", fields])) else {
                        throw Problem("无法核实 GitHub 首跑结果。")
                    }
                    history.append((attempt, previous))
                }
            } catch is Problem {
                if let number { incomplete.append(number) }
                page.notice = "部分重跑记录未读完，已排除无法核实的变更。"
                continue
            }
            history.append((attempts, row))
            let created = Self.date(row.text("created_at"))
            for (attempt, info) in history {
                guard let run = Self.action(info, number: number, id: id, attempt: attempt,
                                            workflow: row.number("workflow_id"), created: created) else { continue }
                if ["failure", "timed_out"].contains(info.text("conclusion")) {
                    jobs.append((page.runs.count, "\(api)/\(id)/attempts/\(attempt)/jobs?per_page=100"))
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

    private func gitlab(_ known: [CIRun]) throws -> CIPage {
        let path = "projects/" + remote.encodedPath + "/pipelines"
        let args = ["api", "--hostname", remote.host]
        let url = "\(path)?per_page=\(probe ? 1 : 100)&updated_after=\(since.ISO8601Format())"
        let records = try Self.rows(command.output(args + [url]))
        guard !probe else { return CIPage() }
        var page = CIPage()
        var jobs = [(index: Int, path: String)]()
        for row in records {
            guard let run = Self.pipeline(row, known: known) else { continue }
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

    static func pipeline(_ row: Row, known: [CIRun]) -> CIRun? {
        let result = row.text("status"), ref = row.text("ref")
        guard ["success", "failed"].contains(result), let created = date(row.text("created_at")) else { return nil }
        let passed = result == "success", id = row.number("id")
        // A retry can change the outcome in place. Only count transitions observed in the list.
        let history = known.filter { id != nil && $0.runID == id }
        let observed = history.first { $0.passed == passed }?.date
        let time = observed ?? (history.isEmpty ? created : date(row.text("updated_at")) ?? created)
        let parts = ref.split(separator: "/")
        let number = parts.count >= 3 && parts[0] == "refs" && parts[1] == "merge-requests" ? Int(parts[2]) : nil
        let label = row.text("name")
        return CIRun(date: time, change: number, branch: ref, passed: passed,
                     failed: passed ? [] : [label.isEmpty ? "GitLab CI" : label], runID: id)
    }
}
