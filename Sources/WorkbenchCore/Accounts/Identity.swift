import Foundation
import Instrument

struct Identity: Equatable, Codable, Sendable {
    let user, workspace: String
}

package struct LoginCard: Identifiable, Sendable {
    package var id, email, plan, workspace: String
    package var current: Bool, saved: Bool
    package var quota: Quota?
    package var name: String { String(email.prefix { $0 != "@" }) }
    package var summary: QuickAccount {
        let meters = quota?.windows.map { QuickAccount.Meter($0.label,$0.remaining,reset:$0.reset) } ?? []
        let label = email.contains("@") ? String(name.prefix(1))+"•••" : "未提供邮箱"
        return QuickAccount(id,label,plan,current,meters,stamp:quota?.updated)
    }
    package init(id:String, email:String, plan:String, workspace:String,
                 current:Bool, saved:Bool, quota:Quota? = nil) {
        self.id = id; self.email = email; self.plan = plan; self.workspace = workspace
        self.current = current; self.saved = saved; self.quota = quota
    }
}

// Unverified JWT claims are only labels and consistency checks. Keep the original document intact.
struct Credential: Sendable {
    let raw: Data, identity: Identity
    let email, plan, workspace: String, bearer: String
    let expires: Date?
    let multiple: Bool
    var hasRefresh: Bool
    init(_ raw: Data) throws {
        guard let auth = object(raw), ["","chatgpt"].contains(auth.text("auth_mode")),
              auth.text("OPENAI_API_KEY").isEmpty, let tokens = auth["tokens"] as? [String:Any],
              !tokens.text("access_token").isEmpty else { throw Problem("仅支持已登录的 ChatGPT 账号。") }
        let id = Self.claims(tokens.text("id_token"))
        let access = Self.claims(tokens.text("access_token"))
        let provider = "https://api.openai.com/auth"
        let sections = [id,access].compactMap { $0[provider] as? [String:Any] }
        let users = sections.map { $0.text("chatgpt_user_id").isEmpty ? $0.text("user_id") : $0.text("chatgpt_user_id") }
        let workspaces = [tokens.text("account_id")] + sections.map { $0.text("chatgpt_account_id") }
        guard let user = users.first(where:{ !$0.isEmpty }),
              let workspaceID = workspaces.first(where:{ !$0.isEmpty }),
              users.allSatisfy({ $0.isEmpty || $0 == user }),
              workspaces.allSatisfy({ $0.isEmpty || $0 == workspaceID }) else {
            throw Problem("无法确认账号与工作区的一致性，已保留原登录。")
        }
        self.raw = raw
        identity = Identity(user:user,workspace:workspaceID)
        let profile = access["https://api.openai.com/profile"] as? [String:Any]
        let address = [id.text("email"), profile?.text("email") ?? "", access.text("email")].first { !$0.isEmpty }
        email = address ?? "未提供邮箱"
        let type = sections.map { $0.text("chatgpt_plan_type") }.first { !$0.isEmpty } ?? ""
        plan = type.isEmpty ? "ChatGPT" : type.capitalized
        let orgs = sections.compactMap { $0["organizations"] as? [[String:Any]] }.first ?? []
        let label = orgs.first { $0.text("id") == workspaceID }?.text("title") ?? ""
        workspace = label.isEmpty ? (["team","business","enterprise"].contains(type) ? "团队工作区" : "工作区 · \(workspaceID.suffix(4))") : label
        bearer = tokens.text("access_token")
        expires = access.number("exp").map { Date(timeIntervalSince1970:TimeInterval($0)) }
        hasRefresh = !tokens.text("refresh_token").isEmpty
        multiple = (auth["other_sessions"].map { ($0 as? [Any])?.isEmpty != true && !($0 is NSNull) } ?? false)
    }
    static func claims(_ token: String) -> [String:Any] {
        let parts = token.split(separator:".",omittingEmptySubsequences:false)
        guard parts.count == 3 else { return [:] }
        var payload = String(parts[1]).replacingOccurrences(of:"-",with:"+").replacingOccurrences(of:"_",with:"/")
        payload += String(repeating:"=", count:(4-payload.count%4)%4)
        guard let bytes = Data(base64Encoded:payload) else { return [:] }
        return object(bytes) ?? [:]
    }
    func requireSingleLogin() throws {
        guard !multiple else { throw Problem("检测到官方多登录记录。请在 Codex 内管理账号，Meridian 不会覆盖它。") }
        guard hasRefresh else { throw Problem("登录信息不完整，请重新登录该账号。") }
    }
    func card(_ id: String, current: Bool, saved: Bool) -> LoginCard {
        LoginCard(id:id,email:email,plan:plan,workspace:workspace,current:current,saved:saved)
    }
}

package struct Accounts: Sendable {
    package var current: LoginCard?
    package var saved = [LoginCard]()
    package var relays = [RelayCard]()
    package var activeRelayID: String?
    package var activeRelayHost: String?
    package var legacyLogin = false
    package var cards: [LoginCard] {
        if let current, !current.saved { return [current] + saved }
        return saved
    }
    package var issue = ""
    package var lastBackup: Date?
    package init() {}
}
