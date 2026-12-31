import Foundation
import Instrument

extension CIRemoteReader {
    func codeup(_ previous: CIHistory, identity: CIIdentity, checkpoint: Checkpoint?) async throws -> CIPage {
        let token = service.isEmpty ? nil : try codeupCredential()
        // Reuse one ephemeral connection for all requests to this repository. The whole sync
        // shares the same deadline, including Keychain access and the last response body.
        let session = token.map { _ in
            let config = URLSessionConfiguration.ephemeral
            config.httpMaximumConnectionsPerHost = CodeupReader.concurrency
            return DirectSession.make(configuration: config)
        }
        let deadline = session.map { client in
            Task {
                try await Task.sleep(for: .seconds(command.remaining))
                client.invalidateAndCancel()
            }
        }
        defer {
            deadline?.cancel()
            session?.invalidateAndCancel()
        }
        let reader = CodeupReader(source: self, token: token, session: session)
        do { return try await reader.read(previous, identity: identity, checkpoint: checkpoint) }
        catch URLError.userAuthenticationRequired { throw Problem(CodeupReader.denied) }
    }
}

// Both transports use the same read-only resources and the same repository deadline.
struct CodeupReader: Sendable {
    static let concurrency = 4
    static let denied = "云效授权失败，请检查凭据和仓库读取权限。"
    private static let partial = "云效门禁尚未读完，已保存进度，下次同步会继续。"
    let source: CIRemoteReader
    let token: String?
    let session: URLSession?

    private var command: EfficiencyProcess { source.command }
    private var org: String { source.remote.organization }

    private func request(_ operation: String, _ path: String, _ arguments: [String],
                         query: [String: String] = [:]) async throws -> Data {
        try Task.checkCancellation()
        guard let token, let session else {
            return try command.output(["devops", "codeup-" + operation, "--organization-id", org] + arguments)
        }
        guard command.remaining > 0 else { throw Problem("云效读取超时，请稍后重试。") }
        var parts = URLComponents()
        parts.scheme = "https"
        parts.host = "openapi-rdc.aliyuncs.com"
        parts.percentEncodedPath = "/oapi/v1/codeup/organizations/\(org)/\(path)"
        if !query.isEmpty { parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        guard let url = parts.url else { throw Problem("请检查云效组织和仓库路径。") }
        var call = URLRequest(url: url, timeoutInterval: command.remaining)
        call.setValue(token, forHTTPHeaderField: "x-yunxiao-token")
        let (bytes, response) = try await session.data(for: call)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status == 401 || status == 403 { throw URLError(.userAuthenticationRequired) }
        guard status == 200 else { throw Problem("云效读取失败（\(status)），请检查仓库路径和只读权限。") }
        return bytes
    }

    private struct Change: Sendable {
        let number: Int
        let branch: String
        let finalUpdate: Date?
    }

    func read(_ previous: CIHistory, identity: CIIdentity, checkpoint: CIRemoteReader.Checkpoint?) async throws -> CIPage {
        let fullPath = org + "%2F" + source.remote.encodedPath
        let repo = try await request("get-repository", "repositories/" + fullPath, ["--repository-id", fullPath])
        let reply = object(repo)
        guard let id = ((reply?["data"] as? CIRemoteReader.Row) ?? reply)?.number("id") else {
            throw Problem("未找到云效仓库。")
        }
        let count = String(source.pageSize)
        var page = CIPage(settled: (previous.settled ?? [:]).filter { $0.value >= source.since })
        var seen = [Int: Bool]()
        var saved = 0
        for index in 1... {
            do {
                let data = try await request("list-change-requests", "changeRequests",
                                             ["--project-ids", String(id), "--per-page", count, "--page", String(index),
                                              "--order-by", "updated_at", "--sort", "desc"],
                                             query: ["projectIds": String(id), "perPage": count, "page": String(index),
                                                     "orderBy": "updated_at", "sort": "desc"])
                let rows = try CIRemoteReader.rows(data)
                if source.probe { return page }
                var pending = [Change]()
                var reachedStart = false
                for row in rows {
                    let updated = CIRemoteReader.date(row.text("updatedAt"))
                    if let updated, updated < source.since {
                        reachedStart = true
                        break
                    }
                    guard identity.owns(row["author"] as? CIRemoteReader.Row), let number = row.number("localId"),
                          seen.updateValue(true, forKey: number) == nil else { continue }
                    let final = ["MERGED", "CLOSED"].contains(row.text("state").uppercased())
                    if final, let updated, page.settled[number] == updated { continue }
                    page.settled[number] = nil
                    pending.append(Change(number: number, branch: row.text("sourceBranch"), finalUpdate: final ? updated : nil))
                }
                try await load(pending, repository: id, page: &page)
                if reachedStart || rows.count < source.pageSize { break }
            } catch {
                guard !page.runs.isEmpty || page.settled != (previous.settled ?? [:]) else { throw error }
                if (error as? URLError)?.code == .userAuthenticationRequired { page.warn(Self.denied) }
                page.interrupt(Self.partial)
                break
            }
            // Persist a batch, not the entire cache for every MR. Interruption flushes the last partial batch.
            if let checkpoint, page.runs.count - saved >= source.pageSize {
                var snapshot = page
                snapshot.interrupt(Self.partial)
                snapshot.limit(since: source.since, adapter: .codeup, previous: previous)
                try checkpoint(snapshot)
                saved = page.runs.count
            }
        }
        return page
    }

    private struct Detail: Sendable {
        let number: Int
        var runs = [CIRun]()
        var settled: Date?
        var error: Error?
    }

    private func load(_ pending: [Change], repository: Int, page: inout CIPage) async throws {
        guard !pending.isEmpty else { return }
        var failure: Error?
        // Only a repository-wide failure stops the queue. Drain completed siblings before returning.
        await withTaskGroup(of: Detail.self) { group in
            var queue = pending.makeIterator()
            func schedule() {
                guard !Task.isCancelled, failure == nil, let change = queue.next() else { return }
                _ = group.addTaskUnlessCancelled { await detail(change, repository: repository) }
            }
            for _ in 0..<Self.concurrency { schedule() }
            while let item = await group.next() {
                page.runs += item.runs
                page.settled[item.number] = item.settled
                if let error = item.error {
                    let code = (error as? URLError)?.code
                    if Task.isCancelled || error is CancellationError || command.remaining == 0 ||
                        code == .timedOut || code == .cancelled || code == .userAuthenticationRequired {
                        failure = error
                    } else if page.notice.isEmpty {
                        let reason = (error as? Problem)?.localizedDescription ?? "门禁读取失败。"
                        page.warn("部分合并请求未读完，已继续同步其他记录。!\(item.number) \(reason)")
                    }
                }
                schedule()
            }
        }
        if let failure { throw failure }
        try Task.checkCancellation()
    }

    private func detail(_ change: Change, repository: Int) async -> Detail {
        let path = "repositories/\(repository)/changeRequests/\(change.number)"
        let args = ["--repository-id", String(repository), "--local-id", String(change.number)]
        var detail = Detail(number: change.number)
        do {
            let patches = try await request("list-change-request-patch-sets", path + "/diffs/patches", args)
            let versions = try CIRemoteReader.rows(patches).filter { $0.text("relatedMergeItemType") == "MERGE_SOURCE" }
                .sorted { ($0.number("versionNo") ?? 0) < ($1.number("versionNo") ?? 0) }
            var complete = !versions.isEmpty
            for version in versions {
                let created = CIRemoteReader.date(version.text("createTime"))
                if let created, created < source.since { continue }
                let key = version.text("patchSetBizId")
                guard !key.isEmpty else { throw Problem("云效缺少合并请求版本号。") }
                let checks = try await request("list-change-request-ci-check-list", path + "/ciCheckList",
                                               args + ["--patch-set-biz-id", key], query: ["patchSetBizId": key])
                let result = try CodeupChecks.read(checks)
                if let run = result.run(change.number, branch: change.branch,
                                        created: created, version: version.number("versionNo")) {
                    detail.runs.append(run)
                } else if !result.unconfigured {
                    complete = false
                }
            }
            if complete { detail.settled = change.finalUpdate }
        } catch {
            detail.error = error
        }
        return detail
    }
}
