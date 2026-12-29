import Foundation
import Instrument

package struct UsageWindow: Codable, Sendable, Equatable {
    package let seconds: Int, remaining: Double
    package let reset: Date?
    package var label: String {
        if seconds % 86400 == 0 { return "\(seconds/86400)d" }
        if seconds % 3600 == 0 { return "\(seconds/3600)h" }
        return "\(seconds/60) 分钟"
    }
    package init(_ seconds:Int, remaining:Double, reset:Date? = nil) {
        self.seconds = seconds; self.remaining = remaining; self.reset = reset
    }
}

package struct Quota: Codable, Sendable {
    package var windows: [UsageWindow]
    package var updated: Date
    package init(_ windows:[UsageWindow], updated:Date = Date()) { self.windows = windows; self.updated = updated }
    static func parse(_ bytes:Data, at: Date = Date()) throws -> Quota {
        guard bytes.count <= QuotaResponse.limit else { throw Problem("额度响应超过 1 MiB，已拒绝解析。") }
        guard let result = object(bytes), let limit = (result["rate_limit"] ?? result["rate_limits"]) as? [String:Any] else {
            throw Problem("服务商暂未提供额度窗口。")
        }
        var windows = [UsageWindow]()
        for key in ["primary_window","secondary_window","primary","secondary"] {
            guard let item = limit[key] as? [String:Any],
                  let used = (item["used_percent"] as? NSNumber)?.doubleValue,
                  let length = item.number("limit_window_seconds") ?? item.number("window_minutes").map({ $0*60 }),
                  length > 0, !windows.contains(where:{ $0.seconds == length }) else { continue }
            let reset = (item.number("reset_at") ?? item.number("resets_at")).map { Date(timeIntervalSince1970:TimeInterval($0)) }
                ?? item.number("reset_after_seconds").map { at.addingTimeInterval(TimeInterval($0)) }
            windows.append(.init(length,remaining:max(0,min(100,100-used)),reset:reset))
        }
        guard !windows.isEmpty else { throw Problem("尚无额度数据，保留上次读数。") }
        return Quota(windows.sorted { $0.seconds < $1.seconds },updated:at)
    }
}

package actor QuotaReader {
    package typealias Request = @Sendable (URLRequest) async throws -> QuotaResponse
    private let store: AccountStore
    private let transport: Request
    private let now: @Sendable () -> Date
    private var busy = false
    private var previewUntil = [String: Date]()

    package init(_ store: AccountStore, now: @escaping @Sendable () -> Date = { Date() },
                 transport: @escaping Request = QuotaResponse.request) {
        self.store = store
        self.now = now
        self.transport = transport
    }

    package func refresh(_ id: String, current: Bool = true) async throws -> Quota {
        try await read(id, current: current, preview: false)
    }

    // Auto-selection is read-only until it has a destination. Honour persisted cooldowns too.
    func probe(_ id: String) async throws -> Quota {
        try await read(id, current: false, preview: true)
    }

    private func read(_ id: String, current: Bool, preview: Bool) async throws -> Quota {
        guard !busy else { throw Problem("正在查询额度，请稍后再试。") }
        busy = true
        defer { busy = false }
        var credential = try store.credentials(id, checkActive: current)
        let endpoint = try QuotaPolicy.endpoint(store.codexHome)
        let os = ProcessInfo.processInfo.operatingSystemVersion
        let agent = "codex_cli_rs (Mac OS \(os.majorVersion).\(os.minorVersion).\(os.patchVersion); arm64)"
        for attempt in 0...1 {
            try Task.checkCancellation()
            let start = now()
            if let expiry = credential.expires, expiry <= start {
                throw Problem("访问凭据已到期，请在官方客户端更新登录。")
            }
            if preview {
                guard store.quotaAllowed(id, now: start), (previewUntil[id] ?? .distantPast) <= start
                    else { throw Problem("额度查询冷却中。") }
                previewUntil[id] = start.addingTimeInterval(QuotaPolicy.minimum)
            } else if attempt == 0 { try store.reserveQuota(id, identity: credential.identity, now: start) }
            var request = URLRequest(url: endpoint, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 18)
            request.httpMethod = "GET"
            request.setValue("Bearer " + credential.bearer, forHTTPHeaderField: "Authorization")
            request.setValue(credential.identity.workspace, forHTTPHeaderField: "ChatGPT-Account-Id")
            request.setValue(agent, forHTTPHeaderField: "User-Agent")
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let response = try await transport(request)
            let finish = now()
            switch response.status {
            case 200: return try Quota.parse(response.data, at: finish)
            case 401 where attempt == 0:
                let updated = try store.credentials(id, checkActive: current)
                guard updated.identity == credential.identity, updated.bearer != credential.bearer else {
                    throw Problem("需要在 Codex 重新登录，已保留原凭据。")
                }
                credential = updated
            case 401: throw Problem("登录失效，请在 Codex 中更新登录。")
            case 403, 429:
                let delay = QuotaPolicy.retryDelay(response.status == 429 ? response.retryAfter : nil, now: finish)
                if preview { previewUntil[id] = finish.addingTimeInterval(delay) }
                else { try store.reserveQuota(id, identity: credential.identity, now: finish, penalty: delay) }
                let reason = response.status == 403 ? "额度访问受限" : "额度查询过于频繁"
                throw Problem("\(reason)，请在 \(Int(ceil(delay))) 秒后重试。")
            default: throw Problem("额度服务暂不可用，已保留上次读数。")
            }
        }
        throw Problem("请重新登录。")
    }
}
