import Foundation
import Synchronization
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func checkCodeupSync(_ root: URL, now: Date) async throws {
        var sandbox = try CIWorkspace(root.appending(path: "codeup"))
        let origin = "https://codeup.aliyun.com/studio/group/desktop.git"
        try sandbox.add("desktop", origin: origin, user: "Local Author")
        _ = try EfficiencyProcess("git", profile: sandbox.root, seconds: 8)
            .output(["config", "--global", "user.name", "Global Author"])
        sandbox.config.gitAuthorAliases = ["Former@Example.invalid"]
        let work = sandbox
        try work.tool("aliyun", #"""
        case "$2" in
          codeup-get-repository) echo '{"data":{"id":123}}' ;;
          codeup-list-change-requests)
            [[ "$*" == *"--per-page 100 --page "*"--order-by updated_at --sort desc" ]] || exit 1
            echo "$10" >> "$HOME/lists"
            cat "$HOME/list-$10" ;;
          codeup-list-change-request-patch-sets)
            echo "$8" >> "$HOME/patches"
            if [[ "$8" == 8 ]]; then exit 1; fi
            if [[ "$8" != 1 && ! -e "$HOME/resume" ]]; then exec /bin/sleep 10; fi
            if [[ "$8" == 3 ]]; then
              echo '[{"patchSetBizId":"first","relatedMergeItemType":"MERGE_SOURCE","versionNo":1},
                     {"patchSetBizId":"retry","relatedMergeItemType":"MERGE_SOURCE","versionNo":2}]'
            else
              echo '[{"patchSetBizId":"first","relatedMergeItemType":"MERGE_SOURCE","versionNo":1}]'
            fi ;;
          codeup-list-change-request-ci-check-list)
            echo "$8" >> "$HOME/gates"
            if [[ "$8" == 5 ]]; then echo '{"displayType":"DEFAULT_PAGE_NO_CONFIG"}'
            elif [[ "$8" == 6 ]]; then
              echo '{"checkList":[{"state":"FAIL","taskName":"lint","createdAt":"2026-11-14T04:00:00Z"}]}'
            elif [[ "$10" == retry && ! -e "$HOME/settle" ]]; then echo '{"checkList":[{"state":"RUNNING"}]}'
            else echo '{"checkList":[{"state":"PASS","createdAt":"2026-11-14T05:00:00Z"}]}'
            fi ;;
          *) exit 1 ;;
        esac
        """#)
        typealias Row = CIRemoteReader.Row
        func change(_ number: Int, _ state: String, _ author: [String: String], age: Int = 1) -> Row {
            ["localId": number, "state": state, "author": author, "sourceBranch": "topic-\(number)",
             "updatedAt": now.addingTimeInterval(Double(-age) * 86400).ISO8601Format()]
        }
        let me = ["email": "Dev@example.invalid"]
        var first = [change(1, "MERGED", me), change(2, "CLOSED", ["name": "GLOBAL AUTHOR"]),
                     change(3, "MERGED", ["name": "local author"]), change(4, "OPENED", me),
                     change(5, "MERGED", me), change(6, "MERGED", ["email": "former@example.invalid"])]
        first += (7...100).map { change($0, "MERGED", ["name": "Local Author II", "email": "other@example.invalid"]) }
        try work.write(first, to: "list-1")
        let second = [change(101, "CLOSED", me, age: 7)] + (102...200).map { change($0, "MERGED", me, age: 91) }
        try work.write(second, to: "list-2")
        equal(CIHistory().budget(force: false), 45)
        let task = Task { try await work.reader.refresh(work.config, now: now) }
        defer { task.cancel() }
        // The fifth request can start only after the first MR's checks have completed.
        for _ in 0..<250 {
            if try work.calls("patches").count >= 5 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        task.cancel()
        do {
            _ = try await task.value
            throw Problem("取消同步后仍返回了完整报表。")
        } catch is CancellationError {}
        equal(try work.calls("patches").sorted(), ["1", "2", "3", "4", "5"])
        equal(try work.calls("gates"), ["1"])
        let saved = try work.cache.read()[0].ci
        equal(saved.synced, nil)
        equal(saved.runs.compactMap(\.change), [1])
        equal(saved.settled?[1], now.addingTimeInterval(-86400))
        equal(saved.backfill, true)
        equal(saved.budget(force: false), 45)

        try Data().write(to: work.root.appending(path: "resume"))
        let resumed = try await work.reader.refresh(work.config, now: now.addingTimeInterval(1))
        let complete = try work.cache.read()[0].ci
        equal(complete.synced, now.addingTimeInterval(1))
        equal(complete.budget(force: false), 15)
        equal(complete.budget(force: true), 45)
        equal(complete.settled?.keys.sorted(), [1, 2, 5, 6, 101])
        equal(try work.calls("lists"), ["1", "1", "2"])
        equal(try work.calls("patches").dropFirst(5).sorted(), ["2", "3", "4", "5", "6", "101"].sorted())
        equal(try work.calls("gates").sorted(), ["1", "2", "3", "3", "4", "5", "6", "101"].sorted())
        let changes = resumed.repositories[0].changes
        equal(changes.count, 6)
        equal(changes.flatMap(\.first.failed), ["lint"])
        let count = try work.calls("patches").count
        try Data().write(to: work.root.appending(path: "settle"))
        first[0] = change(1, "MERGED", me, age: 0)
        try work.write(first, to: "list-1")
        _ = try await work.reader.refresh(work.config, force: true, now: now.addingTimeInterval(2))
        equal(try work.calls("patches").dropFirst(count).sorted(), ["1", "3", "4"])
        let updated = try work.cache.read()[0].ci
        equal(updated.runs.count, 7)
        equal(updated.settled?[1], now)
        equal(updated.settled?.keys.sorted(), [1, 2, 3, 5, 6, 101])
        let remote = RepositoryRemote(origin, entry: work.config.workspaces[0])
        try work.write([change(7, "CLOSED", ["name": "Any Author"])], to: "list-1")
        var history = CIHistory()
        let reader = CIRemoteReader(remote, profile: work.root, service: "", now: now, seconds: 45)
        let unknown = try await reader.read(previous: &history)
        equal(unknown.runs.compactMap(\.change), [7])
        equal(unknown.notice.contains("全部作者"), true)
        // One inaccessible MR must not block an older change beyond 2,000 team records.
        for page in 1...20 {
            let rows = (1...100).map { index in
                let id = (page - 1) * 100 + index
                return change(id, "MERGED", id == 8 ? me : ["name": "team"])
            }
            try work.write(rows, to: "list-\(page)")
        }
        try work.write([change(2001, "MERGED", me)], to: "list-21")
        let recovered = try await reader.read(previous: &history, authors: ["dev@example.invalid"])
        equal(recovered.runs.compactMap(\.change), [2001])
        equal(recovered.settled.keys.sorted(), [2001])
        equal(recovered.notice.contains("!8"), true)
        equal(recovered.interrupted, false)
        try await checkCodeupHTTP(root, remote: remote, now: now)
        print("PASS Codeup sync · 4 slots, cancellation, local resume, 21 pages, author aliases and isolated MR failure")
    }
}

// Exercise the HTTP transport without a Keychain item or any network access.
private final class CodeupProtocol: URLProtocol, @unchecked Sendable {
    static let calls = Mutex((pages: [Int](), patches: 0, gates: 0))

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let url = request.url!
        let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        func value(_ key: String) -> String? { query.first { $0.name == key }?.value }
        precondition(request.value(forHTTPHeaderField: "x-yunxiao-token") == "fixture")
        let body: Data
        if url.lastPathComponent == "changeRequests" {
            precondition(value("perPage") == "100" && value("projectIds") == "12")
            precondition(value("orderBy") == "updated_at" && value("sort") == "desc")
            let index = Int(value("page")!)!
            let timeout = Self.calls.withLock { state in
                state.pages.append(index)
                return state.pages == [1, 2, 3]
            }
            if timeout {
                client?.urlProtocol(self, didFailWithError: URLError(.timedOut))
                return
            }
            let start = (index - 1) * 100
            let rows: [CIRemoteReader.Row] = (start..<min(start + 100, 420)).map { id in
                ["localId": id + 1, "sourceBranch": "topic-\(id)", "state": "MERGED",
                 "updatedAt": "2026-11-14T04:00:00Z", "author": ["name": id % 10 == 0 ? "team" : "dev"]]
            }
            body = try! JSONSerialization.data(withJSONObject: rows)
        } else if url.lastPathComponent == "patches" {
            Self.calls.withLock { $0.patches += 1 }
            body = Data(#"[{"relatedMergeItemType":"MERGE_SOURCE","patchSetBizId":"patch","versionNo":1}]"#.utf8)
        } else if url.lastPathComponent == "ciCheckList" {
            precondition(value("patchSetBizId") == "patch")
            Self.calls.withLock { $0.gates += 1 }
            body = Data(#"{"commitStatuses":[{"createdAt":"2026-11-14T03:00:00Z","state":"success"}]}"#.utf8)
        } else {
            precondition(url.absoluteString.hasSuffix("repositories/studio%2Fgroup%2Fdesktop"))
            body = Data(#"{"id":12}"#.utf8)
        }
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
}

extension Core {
    private func checkCodeupHTTP(_ root: URL, remote: RepositoryRemote, now: Date) async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CodeupProtocol.self]
        let session = DirectSession.make(configuration: config)
        defer { session.invalidateAndCancel() }
        let source = CIRemoteReader(remote, profile: root, service: "", now: now, seconds: 45)
        let http = CodeupReader(source: source, token: "fixture", session: session)
        let identity = CIIdentity(authors: ["dev"], login: "")
        let cache = EfficiencyCache(root: root.appending(path: "checkpoint"))
        let partial = try await http.read(CIHistory(), identity: identity) { page in
            var row = RepositoryCache(common: "example")
            row.ci.record(page, at: now)
            try cache.write([row])
        }
        equal(partial.interrupted, true)
        equal(partial.runs.count, 180)
        let saved = try cache.read()[0].ci
        equal(saved.runs.count, 180)
        equal(saved.backfill, true)
        var resumed = try await http.read(saved, identity: identity, checkpoint: nil)
        equal(resumed.interrupted, false)
        equal(resumed.runs.count, 198)
        resumed.limit(since: source.since, adapter: .codeup, previous: saved)
        var complete = saved
        complete.record(resumed, at: now)
        equal(complete.runs.count, 378)
        let repeatPage = try await http.read(complete, identity: identity, checkpoint: nil)
        equal(repeatPage.runs.count, 0)
        let calls = CodeupProtocol.calls.withLock { $0 }
        equal(calls.pages, [1, 2, 3] + Array(1...5) + Array(1...5))
        equal([calls.patches, calls.gates], [378, 378])
        print("PASS Codeup HTTP · 420 MRs, 378 personal, timeout after 180, 198 resumed and no repeated details")
    }
}
