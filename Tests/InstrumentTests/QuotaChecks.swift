import Foundation
import Synchronization
@testable import Instrument
@testable import WorkbenchCore

private final class QuotaProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let url = request.url!
        let denied = url.path == "/limited"
        let response = HTTPURLResponse(url: url, statusCode: denied ? 429 : 200, httpVersion: nil,
                                       headerFields: ["Retry-After": "840"])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if !denied {
            let chunk = Data(repeating: 32, count: 65536)
            for _ in 0..<16 { client?.urlProtocol(self, didLoad: chunk) }
            if url.path == "/oversize" { client?.urlProtocol(self, didLoad: Data([32])) }
        }
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

private final class QuotaClock: Sendable {
    private let date = Mutex(Date(timeIntervalSince1970: 1_800_000_000))
    func advance(_ seconds: Double) { date.withLock { $0.addTimeInterval(seconds) } }
    func now() -> Date { date.withLock { $0 } }
}

private actor QuotaService {
    var requests = [URLRequest]()
    var response = QuotaResponse(Data(), 403)
    func set(_ response: QuotaResponse) { self.response = response }
    func send(_ request: URLRequest) -> QuotaResponse {
        requests.append(request)
        return response
    }
}

extension Core {
    func testQuotaTransport() async throws {
        func session() -> URLSession {
            let config = URLSessionConfiguration.ephemeral
            config.protocolClasses = [QuotaProtocol.self]
            return DirectSession.make(configuration: config)
        }
        let first = session(), second = session()
        precondition(first !== second && first.delegate !== second.delegate)
        for value in [first, second] {
            let config = value.configuration
            precondition(config.urlCache == nil && config.httpCookieStorage == nil &&
                         config.urlCredentialStorage == nil && !config.httpShouldSetCookies)
        }
        let url = URL(string: "https://mock.invalid/limited")!
        let task = first.dataTask(with: url)
        let redirect = HTTPURLResponse(url: url, statusCode: 302, httpVersion: nil, headerFields: nil)!
        let destination = URLRequest(url: URL(string: "https://other.invalid/")!)
        let forwarded: URLRequest? = await withCheckedContinuation { continuation in
            (first.delegate as! DirectSession).urlSession(first, task: task, willPerformHTTPRedirection: redirect,
                                                         newRequest: destination) { continuation.resume(returning: $0) }
        }
        task.cancel()
        precondition(forwarded == nil)
        let limited = try await QuotaResponse.read(URLRequest(url: url), session: first)
        equal(limited.status, 429)
        equal(limited.retryAfter, "840")
        let full = try await QuotaResponse.read(URLRequest(url: URL(string: "https://mock.invalid/full")!), session: second)
        equal(full.data.count, 1_048_576)
        do {
            _ = try await QuotaResponse.read(URLRequest(url: URL(string: "https://mock.invalid/oversize")!), session: session())
            throw Problem("Accepted a chunked response over 1 MiB")
        } catch {
            try require(error.localizedDescription.contains("超过 1 MiB"), "Wrong streaming rejection")
        }
        print("PASS Quota transport · distinct ephemeral sessions, no redirects/cookies/cache, 1 MiB exact and chunked overflow")
    }

    func testQuotaPolicy() async throws {
        let root = Self.scratch.appending(path: UUID().uuidString)
        try PrivateFile.directory(root)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AccountStore(codexHome: root, vault: root.appending(path: "vault"))
        let original = try fakeLogin("quota")
        try PrivateFile.replace(store.auth, with: original)
        let clock = QuotaClock(), api = QuotaService()
        func reader() -> QuotaReader {
            QuotaReader(store, now: { clock.now() }, transport: { await api.send($0) })
        }
        func blocked(_ id: String, _ count: Int) async throws {
            do { _ = try await reader().refresh(id); preconditionFailure("Expected refusal") } catch {}
            equal(await api.requests.count, count)
        }
        let body = Data(#"{"rate_limit":{"primary_window":{"used_percent":22,"limit_window_seconds":18000}}}"#.utf8)
        await api.set(QuotaResponse(body, 200))
        equal(try await reader().refresh("current").windows.first?.remaining, 78)
        let id = try store.storeCurrent()
        let request = await api.requests[0]
        let os = ProcessInfo.processInfo.operatingSystemVersion
        equal(request.value(forHTTPHeaderField: "User-Agent"),
              "codex_cli_rs (Mac OS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion); arm64)")
        equal(request.value(forHTTPHeaderField: "Accept"), "application/json")
        equal(request.value(forHTTPHeaderField: "ChatGPT-Account-Id"), "room-quota")
        equal(request.timeoutInterval, 18)
        equal(request.cachePolicy, .reloadIgnoringLocalCacheData)
        equal(request.url?.absoluteString, "https://chatgpt.com/backend-api/wham/usage")
        let file = try store.folder(id).appending(path: "cooldown.json")
        let config = root.appending(path: "config.toml")
        try Data("chatgpt_base_url = 'https://mock.invalid/tenant/backend-api///' # active\n".utf8).write(to: config)
        clock.advance(44)
        try await blocked(id, 1)
        clock.advance(1)
        await api.set(QuotaResponse(Data(), 403))
        try await blocked(id, 2)
        equal(await api.requests.last?.url?.absoluteString, "https://mock.invalid/tenant/backend-api/wham/usage")
        func checkFile(_ seconds: Double) throws {
            let data = try PrivateFile.read(file)
            equal(object(data)?["until"] as? Double, clock.now().timeIntervalSince1970 + seconds)
            let attr = try FileManager.default.attributesOfItem(atPath: file.path)
            equal((attr[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        }
        try checkFile(300)
        clock.advance(299)
        try await blocked(id, 2)
        clock.advance(1)
        await api.set(QuotaResponse(Data(), 429, retryAfter: "20"))
        try await blocked(id, 3)
        try checkFile(300)
        clock.advance(299)
        try await blocked(id, 3)
        clock.advance(1)
        await api.set(QuotaResponse(Data(), 429, retryAfter: "781"))
        try await blocked(id, 4)
        try checkFile(781)
        clock.advance(780)
        try await blocked(id, 4)
        clock.advance(1)
        await api.set(QuotaResponse(Data(), 503))
        try await blocked(id, 5)
        clock.advance(45)
        await api.set(QuotaResponse(Data(), 401))
        try await blocked(id, 6)
        equal(QuotaPolicy.retryDelay("Sun, 06 Nov 1994 08:49:37 GMT", now: Date(timeIntervalSince1970: 784110777)), 1000)
        var padded = body
        padded.append(Data(repeating: 32, count: QuotaResponse.limit - body.count))
        equal(try Quota.parse(padded).windows.count, 1)
        padded.append(32)
        expectFailure { _ = try Quota.parse(padded) }
        equal(try PrivateFile.read(store.auth), original)
        print("PASS Quota policy · UA, base URL, 45s, restart, 403/429 300s, Retry-After 781s + HTTP-date, 0600, no retries")
    }
}
