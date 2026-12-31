import Foundation
import Instrument

struct CIRemoteReader: Sendable {
    typealias Row = [String: Any]
    typealias Checkpoint = @Sendable (CIPage) throws -> Void
    private static let pageLimit = 20
    let remote: RepositoryRemote
    let service: String
    let command: EfficiencyProcess
    let since: Date
    let probe: Bool
    var pageSize: Int { probe ? 1 : 100 }

    init(_ remote: RepositoryRemote, profile: URL, service: String, now: Date, probe: Bool = false,
         seconds: Double = 15) {
        self.remote = remote
        self.service = service
        self.probe = probe
        since = now.addingTimeInterval(-90 * 86400)
        let name = remote.adapter == .github ? "gh" : remote.adapter == .gitlab ? "glab" : "aliyun"
        command = EfficiencyProcess(name, profile: profile, seconds: seconds)
    }

    func read(previous: inout CIHistory, authors: [String] = [], logins: CILogins = CILogins(),
              checkpoint: Checkpoint? = nil) async throws -> CIPage {
        try remote.validate()
        let login = probe || remote.adapter == .codeup ? "" : try await logins.login(host: remote.host, command: command)
        let identity = CIIdentity(authors: authors, login: login)
        // Once another account is confirmed, a failed list request must not restore the old account.
        if !login.isEmpty, previous.login != login {
            previous = CIHistory(remote: remote, service: service, login: login)
        }
        let known = previous.login == login ? previous : CIHistory()
        var page: CIPage
        switch remote.adapter {
        case .github: page = try github(known.runs, identity: identity)
        case .gitlab: page = try gitlab(known.runs, identity: identity)
        case .codeup: page = try await codeup(known, identity: identity, checkpoint: checkpoint)
        default: throw Problem("请选择 CI 适配器。")
        }
        if !probe && identity.unknown {
            page.warn("未识别到本人身份，CI 暂按全部作者统计。请在工作区补充 Git 作者别名。")
        } else if !probe && remote.adapter == .github && login.isEmpty {
            page.warn("未读到 GitHub 登录名，暂时只按 Git 身份匹配。")
        }
        page.login = login
        page.limit(since: since, adapter: remote.adapter, previous: known)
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

    private func pages(dateKey: String, arguments: (Int) -> [String],
                       consume: (Row, inout CIPage) throws -> Void) throws -> CIPage {
        var page = CIPage()
        do {
            for index in 1...Self.pageLimit {
                let rows = try Self.rows(command.output(arguments(index)))
                if probe { break }
                var reachedStart = false
                for row in rows {
                    if let date = Self.date(row.text(dateKey)), date < since {
                        reachedStart = true
                        continue
                    }
                    try consume(row, &page)
                }
                // Count the raw list. Even a full page of scheduled jobs can precede a push.
                if reachedStart || rows.count < pageSize { break }
                if index == Self.pageLimit { page.warn("运行记录较多，本次只读取了最近 \(index) 页。") }
            }
        } catch {
            guard !page.runs.isEmpty else { throw error }
            page.interrupt("CI 运行记录未读完，已保存本次读到的结果。")
        }
        return page
    }

    private func github(_ known: [CIRun], identity: CIIdentity) throws -> CIPage {
        let api = "repos/\(remote.project)/actions/runs"
        let fields = """
        {id, workflow_id, name, created_at, run_started_at, head_branch, run_attempt, conclusion,
         number:.pull_requests[0].number, event, status, actor:{login:.actor.login},
         head_commit:{author:{email:.head_commit.author.email},committer:{email:.head_commit.committer.email}}}
        """
        let args = ["api", "--hostname", remote.host]
        let previous = Dictionary(grouping: known, by: \.runID)
        var incomplete = [Int: Bool]()
        var jobs = [(index: Int, path: String)]()
        // Filtering by status or creation date at the API caps a search at 1,000 rows.
        var page = try pages(dateKey: "created_at") { index in
            args + ["\(api)?per_page=\(pageSize)&page=\(index)", "--jq", "[.workflow_runs[] | \(fields)]"]
        } consume: { row, page in
            guard identity.action(row), let id = row.number("id"),
                  row.text("status").isEmpty || row.text("status") == "completed" else { return }
            let number = row.number("number"), attempts = max(1, row.number("run_attempt") ?? 1)
            let cached = previous[id] ?? []
            var history = [(Int, Row)]()
            do {
                for attempt in 1..<attempts {
                    if cached.contains(where: { $0.attempt == attempt }) { continue }
                    let path = "\(api)/\(id)/attempts/\(attempt)"
                    guard let earlier = object(try command.output(args + [path, "--jq", fields])) else {
                        throw Problem("无法核实 GitHub 首跑结果。")
                    }
                    history.append((attempt, earlier))
                }
            } catch is Problem {
                if let number { incomplete[number] = true }
                page.notice = "部分重跑记录未读完，已排除无法核实的变更。"
                return
            }
            history.append((attempts, row))
            let created = Self.date(row.text("created_at"))
            for (attempt, info) in history {
                guard var run = Self.action(info, number: number, id: id, attempt: attempt,
                                            workflow: row.number("workflow_id"), created: created) else { continue }
                if ["failure", "timed_out"].contains(info.text("conclusion")) {
                    if let prior = cached.first(where: { $0.attempt == attempt && !$0.passed }) {
                        run = prior
                    } else {
                        jobs.append((page.runs.count, "\(api)/\(id)/attempts/\(attempt)/jobs?per_page=100"))
                    }
                }
                page.runs.append(run)
            }
        }
        let filter = #"[.jobs[] | select(.conclusion == "failure" or .conclusion == "timed_out") | {name}]"#
        loadJobs(jobs, page: &page) { args + [$0, "--jq", filter] }
        if !incomplete.isEmpty {
            page.runs.removeAll { run in run.change.flatMap { incomplete[$0] } == true }
        }
        if page.runs.isEmpty && !incomplete.isEmpty { throw Problem(page.notice) }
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

    private func gitlab(_ known: [CIRun], identity: CIIdentity) throws -> CIPage {
        let path = "projects/" + remote.encodedPath + "/pipelines"
        let args = ["api", "--hostname", remote.host]
        var query = "order_by=updated_at&sort=desc&updated_after=\(since.ISO8601Format())"
        if !identity.login.isEmpty {
            let username = identity.login.addingPercentEncoding(withAllowedCharacters: .alphanumerics)!
            query += "&username=" + username
        }
        let previous = Dictionary(grouping: known, by: \.runID)
        var jobs = [(index: Int, path: String)]()
        var page = try pages(dateKey: "updated_at") { index in
            args + ["\(path)?per_page=\(pageSize)&page=\(index)&\(query)"]
        } consume: { row, page in
            guard try identity.pipeline(row), let id = row.number("id") else { return }
            let cached = previous[id] ?? []
            guard var run = Self.pipeline(row, known: cached) else { return }
            if !run.passed {
                if let prior = cached.first(where: { !$0.passed }) {
                    run = prior
                } else {
                    jobs.append((page.runs.count, "\(path)/\(id)/jobs?scope%5B%5D=failed&per_page=100"))
                }
            }
            page.runs.append(run)
        }
        loadJobs(jobs, page: &page) { args + [$0] }
        return page
    }

    private func loadJobs(_ jobs: [(index: Int, path: String)], page: inout CIPage,
                          arguments: (String) -> [String]) {
        guard !jobs.isEmpty else { return }
        let newest = jobs.sorted { page.runs[$0.index].date > page.runs[$1.index].date }
        // Names are optional. Give all detail requests together at most five seconds.
        let details = EfficiencyProcess(command.name, profile: command.profile, seconds: min(5, command.remaining))
        for job in newest.prefix(20) {
            guard command.remaining > 5, details.remaining > 0, !Task.isCancelled else {
                page.warn("部分失败项仅显示工作流或流水线名称。")
                return
            }
            do {
                let rows = try Self.rows(details.output(arguments(job.path)))
                let names = rows.map { $0.text("name") }.filter { !$0.isEmpty }
                if !names.isEmpty { page.runs[job.index].replaceFailures(names) }
            } catch {
                page.warn("部分失败项仅显示工作流或流水线名称。")
                return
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
