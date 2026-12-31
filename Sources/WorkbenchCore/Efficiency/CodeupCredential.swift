import Foundation
import Instrument
import Security
import LocalAuthentication

extension CIRemoteReader {
    func codeupCredential() throws -> String {
        let context = LAContext()
        context.interactionNotAllowed = true
        let query: [String: Any] = [
            kSecUseAuthenticationContext as String: context,
            kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
            kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data,
           let token = String(data: data, encoding: .utf8), !token.isEmpty { return token }

        // Git HTTPS logins are Internet Passwords. Only consult the explicitly named Codeup host.
        if status == errSecItemNotFound, let host = codeupLoginHost {
            let accounts = Self.httpsAccounts(host, context: context)
            let git = EfficiencyProcess("git", profile: command.profile, seconds: min(8, command.remaining))
            if let token = try Self.gitToken(host, accounts: accounts, read: { query in
                try git.output(["credential-osxkeychain", "get"], stdin: query)
            }) { return token }
            throw Problem("未找到云效个人访问令牌，请检查 HTTPS 登录或指定独立的钥匙串服务名。")
        }
        throw Problem("无法读取云效凭据，请检查钥匙串服务名和访问权限。")
    }

    var codeupLoginHost: String? {
        let host = service.lowercased()
        guard remote.adapter == .codeup, host == remote.host, RepositoryRemote.isCodeupHost(host) else { return nil }
        return host
    }

    private static func httpsAccounts(_ host: String, context: LAContext) -> [String] {
        let query: [String: Any] = [
            kSecUseAuthenticationContext as String: context,
            kSecClass as String: kSecClassInternetPassword, kSecAttrServer as String: host,
            kSecAttrProtocol as String: kSecAttrProtocolHTTPS,
            kSecMatchLimit as String: kSecMatchLimitAll, kSecReturnAttributes as String: true
        ]
        var items: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &items) == errSecSuccess,
              let rows = items as? [Row] else { return [] }
        return rows.compactMap { $0[kSecAttrAccount as String] as? String }
    }

    // A host can have both an ordinary Git password and a personal access token. Only the
    // latter is valid for the read-only OpenAPI. Never put the response in arguments or logs.
    static func gitToken(_ host: String, accounts: [String], read: (Data) throws -> Data) throws -> String? {
        for name in accounts where !name.isEmpty && !name.contains(where: \.isNewline) {
            let query = "protocol=https\nhost=\(host)\nusername=\(name)\n\n"
            let reply = try read(Data(query.utf8))
            for line in reply.split(separator: 10) where line.starts(with: "password=pt-".utf8) {
                return String(decoding: line.dropFirst("password=".utf8.count), as: UTF8.self)
            }
        }
        return nil
    }
}
