import Foundation
import Instrument
import LocalAuthentication
import Security

// Only the active Google login goes into the probe. Never return it with the readings.
package struct AntigravityQuota: Sendable {
    package struct Bucket: Sendable, Identifiable, Equatable {
        package let id, family, window: String
        package let remaining: Double
        package let reset: Date?
    }

    private struct Credential: Equatable {
        let name: String
        let bytes: Data
    }

    private let profile: URL
    private let executable: URL
    private let unified: Bool
    private static let legacy = "antigravity-oauth-token"
    private static let token = legacy + "-unified"
    private static let marker = token + "-session"

    package init?(profile: URL) {
        guard let binary = ConfigDetect(profile: profile).executable("agy") else { return nil }
        self.profile = profile
        executable = binary
        let choice = ProcessInfo.processInfo.environment["AGY_UNIFIED_LOGIN"] ?? ""
        unified = ["", "1", "true", "on"].contains(choice.lowercased())
    }

    private func credential(allowPrompt: Bool) throws -> Credential {
        let base = profile.appending(path: ".gemini")
        let cli = base.appending(path: "antigravity-cli")
        let unifiedFile = unified && cli.appending(path: Self.marker).exists
        let systemLogin = unified && !unifiedFile && base.appending(path: "antigravity-unified-session").exists
        let name = unifiedFile || systemLogin ? Self.token : Self.legacy
        let file = cli.appending(path: name)
        if systemLogin, profile == home {
            return Credential(name: name, bytes: try Self.systemLogin(allowPrompt: allowPrompt))
        }
        guard file.exists else { throw Problem("请先在 Antigravity CLI 登录 Google 账号。") }
        return Credential(name: name, bytes: try PrivateFile.read(file))
    }

    private static func systemLogin(allowPrompt: Bool) throws -> Data {
        let context = LAContext()
        context.interactionNotAllowed = !allowPrompt
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: "gemini", kSecAttrAccount as String: "antigravity-unified",
            kSecUseAuthenticationContext as String: context, kSecReturnData as String: true
        ]
        var item: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
              let data = item as? Data else {
            throw Problem("请确认已登录 Antigravity，点刷新授权读取钥匙串。")
        }
        let prefix = Data("go-keyring-base64:".utf8)
        if data.starts(with: prefix), let decoded = Data(base64Encoded: data.dropFirst(prefix.count)) {
            return decoded
        }
        return data
    }

    package func read(allowPrompt: Bool = false) async throws -> [Bucket] {
        try Task.checkCancellation()
        let original = try credential(allowPrompt: allowPrompt)
        // On macOS Foundation can return the user's temp directory even when the launcher supplied a private one.
        let scratch = ProcessInfo.processInfo.environment["TMPDIR"].map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.temporaryDirectory
        let directory = scratch.appending(path: UUID().uuidString)
        try PrivateFile.directory(directory)
        defer { try? FileManager.default.removeItem(at: directory) }
        let base = directory.appending(path: ".gemini")
        let cli = base.appending(path: "antigravity-cli")
        try PrivateFile.directory(base)
        try PrivateFile.directory(cli)
        try PrivateFile.replace(cli.appending(path: original.name), with: original.bytes)
        if original.name == Self.token {
            try PrivateFile.replace(cli.appending(path: Self.marker), with: Data())
            try PrivateFile.replace(base.appending(path: "antigravity-unified-session"), with: Data())
        }
        var env = ["HOME": directory.path, "USERPROFILE": directory.path, "TMPDIR": directory.path,
                   "PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "AGY_CLI_FORCE_FILE_TOKEN_STORAGE": "1",
                   "AGY_ACP_FORCE_FILE_STORAGE": "1", "AGY_CLI_DISABLE_AUTO_UPDATE": "true",
                   "AGY_UNIFIED_LOGIN": original.name == Self.token ? "1" : "0",
                   "SSH_CONNECTION": "127.0.0.1 0 127.0.0.1 0"]
        for key in ["HTTP_PROXY", "HTTPS_PROXY", "NO_PROXY", "SSL_CERT_FILE", "SSL_CERT_DIR"] {
            env[key] = ProcessInfo.processInfo.environment[key]
        }
        let output: Data
        do {
            output = try await LocalCommand.run([executable.path, "usage", "--json"], input: Data(),
                                                profile: profile, directory: directory,
                                                environment: env, timeout: .seconds(30))
        } catch {
            try Task.checkCancellation()
            throw Problem("无法读取 Antigravity 额度，请检查登录和 agy 版本。")
        }
        guard try credential(allowPrompt: allowPrompt) == original else {
            throw Problem("查询期间登录已变化，请重新刷新额度。")
        }
        return try Self.parse(output)
    }

    static func parse(_ data: Data) throws -> [Bucket] {
        typealias Row = [String: Any]
        guard let result = object(data), result.text("status") == "SUCCESS",
              let command = result["command"] as? Row, command.text("name") == "usage",
              let info = command["data"] as? Row, let groups = info["groups"] as? [Row]
        else { throw Problem("Antigravity 暂未返回额度。") }
        let clock = ISO8601DateFormatter()
        let precise = ISO8601DateFormatter()
        precise.formatOptions.insert(.withFractionalSeconds)
        var readings = [Bucket]()
        for group in groups {
            let name = group.text("name").replacingOccurrences(of: #"(?i)\s+models$"#, with: "", options: .regularExpression)
            for entry in group["buckets"] as? [Row] ?? [] {
                let id = entry.text("id"), window = entry.text("window")
                guard !id.isEmpty, let fraction = entry["remaining_fraction"] as? Double else { continue }
                let stamp = entry.text("reset_time")
                let date = clock.date(from: stamp) ?? precise.date(from: stamp)
                let reset = date.flatMap { $0.timeIntervalSince1970 > 0 ? $0 : nil }
                if window.isEmpty && reset == nil && fraction >= 1 { continue }
                let family = name.isEmpty ? (id.hasPrefix("gemini-") ? "Gemini" : id.hasPrefix("3p-") ? "Claude and GPT" : id) : name
                let label = ["5h": "5 小时", "weekly": "7 天"][window] ?? (entry.text("name").isEmpty ? id : entry.text("name"))
                readings.append(Bucket(id: id, family: family, window: label,
                                       remaining: min(100, max(0, fraction * 100)), reset: reset))
            }
        }
        guard !readings.isEmpty else { throw Problem("当前账号未提供分时段额度。") }
        return readings
    }
}
