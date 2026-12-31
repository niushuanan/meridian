import Foundation
import Instrument

extension CIRemoteReader {
    // The CLI and Keychain use the same four read-only Codeup resources.
    func codeup(identity: CIIdentity) async throws -> CIPage {
        let token = service.isEmpty ? nil : try codeupCredential()
        // Reuse one ephemeral connection for all requests to this repository. The whole sync
        // shares the same deadline, including Keychain access and the last response body.
        let session = token.map { _ in DirectSession.make() }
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
        let org = remote.organization
        let fullPath = org + "%2F" + remote.encodedPath
        func request(_ operation: String, _ path: String, _ arguments: [String],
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
            guard status == 200 else { throw Problem("云效读取失败（\(status)），请检查仓库路径和只读权限。") }
            return bytes
        }

        let repo = try await request("get-repository", "repositories/" + fullPath, ["--repository-id", fullPath])
        guard let id = Self.codeupObject(repo)?.number("id") else { throw Problem("未找到云效仓库。") }
        let count = probe ? "1" : "20"
        // An older MR can still have a new patch. Limit by update time and then by actual check time.
        let data = try await request("list-change-requests", "changeRequests",
                                     ["--project-ids", String(id), "--per-page", count, "--order-by", "updated_at", "--sort", "desc"],
                                     query: ["projectIds": String(id), "perPage": count, "orderBy": "updated_at", "sort": "desc"])
        let changes = try Self.rows(data)
        var page = CIPage()
        guard !probe else { return page }
        for change in changes {
            guard identity.owns(change["author"] as? Row), let number = change.number("localId") else { continue }
            if let updated = Self.date(change.text("updatedAt")), updated < since { continue }
            if command.remaining < 1 || page.runs.count >= 100 {
                page.notice = "本次仅同步了最近一部分合并请求。"
                break
            }
            let path = "repositories/\(id)/changeRequests/\(number)"
            let args = ["--repository-id", String(id), "--local-id", String(number)]
            do {
                let patches = try await request("list-change-request-patch-sets", path + "/diffs/patches", args)
                let versions = try Self.rows(patches).filter { $0.text("relatedMergeItemType") == "MERGE_SOURCE" }
                    .sorted { ($0.number("versionNo") ?? 0) < ($1.number("versionNo") ?? 0) }
                var attempts = [CIRun]()
                for version in versions {
                    let created = Self.date(version.text("createTime"))
                    if let created, created < since { continue }
                    let key = version.text("patchSetBizId")
                    guard !key.isEmpty else { throw Problem("云效缺少合并请求版本号。") }
                    let checks = try await request("list-change-request-ci-check-list", path + "/ciCheckList",
                                                   args + ["--patch-set-biz-id", key], query: ["patchSetBizId": key])
                    let result = try CodeupChecks.read(checks)
                    if let run = result.run(number, branch: change.text("sourceBranch"),
                                            created: created, version: version.number("versionNo")) {
                        attempts.append(run)
                    }
                }
                page.runs += attempts
            } catch {
                try Task.checkCancellation()
                guard !page.runs.isEmpty else { throw error }
                page.notice = "云效未读完全部门禁，当前只统计已核实的合并请求。"
                break
            }
        }
        return page
    }

    private static func codeupObject(_ data: Data) -> Row? {
        guard let row = object(data) else { return nil }
        return row["data"] as? Row ?? row
    }
}
