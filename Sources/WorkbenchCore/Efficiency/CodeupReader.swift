import Foundation
import Instrument
import Security
import LocalAuthentication

extension CIRemoteReader {
    // The CLI and Keychain use the same four read-only Codeup resources.
    func codeup() async throws -> CIPage {
        let token = service.isEmpty ? nil : try codeupCredential()
        let org = remote.organization
        let fullPath = org + "%2F" + remote.encodedPath
        func request(_ operation: String, _ path: String, _ arguments: [String],
                     query: [String: String] = [:]) async throws -> Data {
            try Task.checkCancellation()
            guard let token else {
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
            let (bytes, status) = try await directRequest(call, resourceTimeout: command.remaining)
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
            guard let number = change.number("localId") else { continue }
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
                    guard let result = Self.codeupObject(checks),
                          result["checkList"] != nil || result["commitStatuses"] != nil || result["checkStatInfo"] != nil else {
                        throw Problem("未读到云效门禁列表，请检查合并请求权限。")
                    }
                    if let run = Self.codeupRun(number, branch: change.text("sourceBranch"), result: result,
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

    // One patch is one attempt. A green gate cannot mask a failed sibling, or a gate still running.
    static func codeupRun(_ change: Int, branch: String, result: Row, created: Date? = nil, version: Int? = nil) -> CIRun? {
        let checks = (result["checkList"] as? [Row] ?? []).filter { ($0["invalid"] as? Bool) != true }
        let statuses = result["commitStatuses"] as? [Row] ?? []
        let counts = result["checkStatInfo"] as? Row ?? [:]
        func count(_ key: String) -> Int { counts.number(key) ?? 0 }
        guard result.text("status") != "RUNNING", count("runningCount") + count("inProgressCount") == 0,
              checks.allSatisfy({ ["PASS", "FAIL"].contains($0.text("state")) }),
              statuses.allSatisfy({ ["success", "failed"].contains($0.text("state")) }) else { return nil }
        let gates = checks + statuses
        let errors = count("failureCount") + count("errorCount")
        guard !gates.isEmpty || count("successCount") + errors > 0,
              let time = gates.compactMap({ date($0.text("createdAt")) }).min() ?? created else { return nil }
        let failed = checks.filter { $0.text("state") == "FAIL" }.map { $0.text("taskName") }
            + statuses.filter { $0.text("state") == "failed" }.map { $0.text("context") }
        let passed = failed.isEmpty && errors == 0 && result.text("status") != "FAIL"
        let names = Dictionary(grouping: failed.filter { !$0.isEmpty }, by: { $0 }).keys.sorted()
        return CIRun(date: time, change: change, branch: branch, passed: passed, failed: names, attempt: version)
    }

    private func codeupCredential() throws -> String {
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecUseAuthenticationContext as String: context,
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data,
              let token = String(data: data, encoding: .utf8), !token.isEmpty else {
            throw Problem("无法读取云效凭据，请检查钥匙串服务名和访问权限。")
        }
        return token
    }
}
