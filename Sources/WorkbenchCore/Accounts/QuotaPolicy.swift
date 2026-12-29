import Foundation
import Instrument

enum QuotaPolicy {
    static let minimum: TimeInterval = 45
    static let backoff: TimeInterval = 300

    static func retryDelay(_ value: String?, now: Date) -> TimeInterval {
        guard let raw = value?.trimmingCharacters(in: .whitespaces) else { return backoff }
        if let seconds = Int(raw) { return max(backoff, Double(seconds)) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE',' dd MMM yyyy HH':'mm':'ss z"
        return max(backoff, formatter.date(from: raw)?.timeIntervalSince(now) ?? 0)
    }

    // Only a top-level setting can select the destination for a bearer credential.
    static func endpoint(_ home: URL) throws -> URL {
        let fallback = URL(string: "https://chatgpt.com/backend-api/wham/usage")!
        let config = home.appending(path: "config.toml")
        guard config.exists else { return fallback }
        let text = try String(contentsOf: config, encoding: .utf8)
        for line in text.split(whereSeparator: \.isNewline) {
            let row = line.trimmingCharacters(in: .whitespaces)
            if row.hasPrefix("[") { break }
            let parts = row.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "chatgpt_base_url" else { continue }
            let rhs = parts[1].trimmingCharacters(in: .whitespaces)
            guard let quote = rhs.first, quote == "\"" || quote == "'",
                  let end = rhs.dropFirst().firstIndex(of: quote) else {
                throw Problem("请检查 config.toml 中的 chatgpt_base_url。")
            }
            let base = rhs[rhs.index(after: rhs.startIndex)..<end].trimmingCharacters(in: .whitespaces)
            if base.isEmpty { return fallback }
            guard var parts = URLComponents(string: base), let host = parts.host?.lowercased(), !host.isEmpty,
                  parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
                  parts.scheme?.lowercased() == "https" ||
                    (parts.scheme == "http" && ["127.0.0.1", "localhost", "[::1]"].contains(host)) else {
                throw Problem("额度地址须使用 HTTPS 或本机回环地址。")
            }
            var path = parts.percentEncodedPath
            while path.hasSuffix("/") { path.removeLast() }
            if path.isEmpty && ["chatgpt.com", "chat.openai.com"].contains(host) { path = "/backend-api" }
            if !path.hasSuffix("/wham/usage") { path += "/wham/usage" }
            parts.percentEncodedPath = path
            guard let url = parts.url else { throw Problem("无法读取额度地址。") }
            return url
        }
        return fallback
    }
}

extension AccountStore {
    private struct Cooldown: Codable {
        let until: TimeInterval
        // The unsaved slot can be occupied by a different login after the official client switches.
        let identity: Identity?
    }

    private func cooldownURL(_ id: String) throws -> URL {
        if id != "current" { return try folder(id).appending(path: "cooldown.json") }
        let path = vault.appending(path: "current")
        try PrivateFile.directory(path)
        return path.appending(path: "cooldown.json")
    }

    package func quotaAllowed(_ id: String, now: Date) -> Bool {
        let file = vault.appending(path: id + "/cooldown.json")
        guard file.exists else { return true }
        guard let value = try? JSONDecoder().decode(Cooldown.self, from: PrivateFile.read(file)) else { return false }
        return value.until <= now.timeIntervalSince1970
    }

    func reserveQuota(_ id: String, identity: Identity, now: Date, penalty: TimeInterval? = nil) throws {
        try locked {
            let file = try cooldownURL(id)
            var deadline: TimeInterval = 0
            if file.exists {
                let saved = try JSONDecoder().decode(Cooldown.self, from: PrivateFile.read(file))
                if saved.identity == nil || saved.identity == identity { deadline = saved.until }
            }
            let seconds = now.timeIntervalSince1970
            if penalty == nil && deadline > seconds {
                throw Problem("额度查询冷却中，请在 \(Int(ceil(deadline - seconds))) 秒后重试。")
            }
            let value = Cooldown(until: max(deadline, seconds + (penalty ?? QuotaPolicy.minimum)),
                                 identity: id == "current" ? identity : nil)
            try PrivateFile.replace(file, with: JSONEncoder().encode(value))
        }
    }

    // Called inside the vault lock when the current, previously unsaved login gets a stable ID.
    func inheritCooldown(_ identity: Identity, into id: String) throws {
        let source = vault.appending(path: "current/cooldown.json")
        guard source.exists else { return }
        let pending = try JSONDecoder().decode(Cooldown.self, from: PrivateFile.read(source))
        guard pending.identity == identity else { return }
        let target = try cooldownURL(id)
        let prior = target.exists ? try JSONDecoder().decode(Cooldown.self, from: PrivateFile.read(target)).until : 0
        if pending.until > prior {
            try PrivateFile.replace(target, with: JSONEncoder().encode(Cooldown(until: pending.until, identity: nil)))
        }
        try FileManager.default.removeItem(at: source)
    }
}
