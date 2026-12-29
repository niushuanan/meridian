import Foundation
import Instrument

// The dashboard and CLI share one vault. Tests inject all roots.
package struct AccountStore: Sendable {
    package let codexHome, vault: URL
    var catalog: RelayCatalog { RelayCatalog(database: codexHome.deletingLastPathComponent().appending(path: ".cc-switch/cc-switch.db")) }
    package var config: URL { codexHome.appending(path: "config.toml") }
    var auth: URL { codexHome.appending(path:"auth.json") }
    var backups: URL { vault.appending(path:"backups") }
    private var fm: FileManager { .default }

    package init(codexHome:URL, vault:URL) {
        self.codexHome = codexHome
        self.vault = vault
    }
    func requireFileStorage() throws {
        guard config.exists else { return }
        let doc = try TomlDocument(String(contentsOf: config, encoding: .utf8))
        guard doc.field("cli_auth_credentials_store") == nil || doc.value("cli_auth_credentials_store") == "file" else {
            throw Problem("Codex 的登录存储方式不是明确的文件模式，暂不替换。")
        }
    }
    private func list() -> [(id:String,credential:Credential)] {
        let dirs = (try? fm.contentsOfDirectory(at:vault,includingPropertiesForKeys:nil)) ?? []
        return dirs.compactMap { url -> (String,Credential)? in
            guard UUID(uuidString:url.lastPathComponent) != nil,
                  (try? url.resourceValues(forKeys:[.isSymbolicLinkKey]).isSymbolicLink) == false,
                  let item = try? Credential(PrivateFile.read(url.appending(path:"auth.json"))) else { return nil }
            return (url.lastPathComponent,item)
        }.sorted { $0.1.email.localizedStandardCompare($1.1.email) == .orderedAscending }
    }
    func folder(_ id: String) throws -> URL {
        guard UUID(uuidString:id) != nil else { throw Problem("请重新选择目标账号。") }
        let folder = vault.appending(path:id)
        try PrivateFile.directory(folder)
        return folder
    }
    func credentials(_ id: String, checkActive: Bool = true) throws -> Credential {
        if id == "current" { return try Credential(PrivateFile.read(auth)) }
        let live = checkActive ? try? Credential(PrivateFile.read(auth)) : nil
        let saved = try Credential(PrivateFile.read(folder(id).appending(path:"auth.json")))
        if let live, live.identity == saved.identity { return live }
        return saved
    }
    func currentIdentity() throws -> Identity { try Credential(PrivateFile.read(auth)).identity }
    package func discover() -> Accounts {
        var accounts = Accounts()
        let routes = (try? catalog.read()) ?? []
        accounts.relays = routes.map(\.card)
        if let doc = try? TomlDocument(String(contentsOf: config, encoding: .utf8)),
           let active = activeRoute(doc, routes: routes) {
            accounts.activeRelayID = active.id
            accounts.activeRelayHost = active.host
        }
        let entries = list()
        do {
            try requireFileStorage()
            let login = try diskLogin()
            accounts.legacyLogin = login.legacy
            if let current = login.credential {
                let id = entries.first { $0.credential.identity == current.identity }?.id
                accounts.current = current.card(id ?? "current", current: accounts.activeRelayID == nil, saved: id != nil)
                try current.requireSingleLogin()
            } else if !login.legacy && accounts.activeRelayID == nil {
                accounts.issue = "请先登录 Codex 或添加账号。"
            }
        } catch { accounts.issue = error.localizedDescription }
        accounts.saved = entries.map { item in
            if let current = accounts.current, item.id == current.id { return current }
            return item.credential.card(item.id,current:false,saved:true)
        }.sorted { $0.current && !$1.current }
        let files = try? fm.contentsOfDirectory(at:backups,includingPropertiesForKeys:[.contentModificationDateKey])
        accounts.lastBackup = files?.filter { ["json", "toml"].contains($0.pathExtension) }
            .compactMap { try? $0.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate }.max()
        return accounts
    }

    func locked<T>(_ work: () throws -> T) throws -> T {
        try PrivateFile.directory(vault)
        return try PrivateFile.lock(vault.appending(path:"vault.lock"),work)
    }

    package func removeRelay(_ id: String) throws {
        try locked {
            if config.exists {
                let doc = try TomlDocument(String(contentsOf: config, encoding: .utf8))
                if !doc.provider.isEmpty, try activeRoute(doc, routes: catalog.read())?.id == id {
                    throw Problem("当前正在使用此中转站，请先切回官方账号后再移除")
                }
            }
            if let item = try reservation(), item.relay == true, item.target == id {
                throw Problem("该中转站正在预约切换中，请先取消预约后再移除")
            }
            try catalog.remove(id)
            var policy = try settings()
            if policy.preferredRelayID == id {
                policy.preferredRelayID = ""
                try writeSettings(policy)
            }
        }
    }

    func save(_ credential: Credential) throws -> String {
        try credential.requireSingleLogin()
        let entries = list()
        let existing = entries.first { $0.credential.identity == credential.identity }
        if existing == nil && entries.contains(where:{ $0.credential.identity.user == credential.identity.user }) {
            throw Problem("该登录已保存其他工作区，请在 Codex 内切换工作区。")
        }
        let id = existing?.id ?? UUID().uuidString
        let url = try folder(id).appending(path:"auth.json")
        try inheritCooldown(credential.identity, into: id)
        try PrivateFile.replace(url,with:credential.raw)
        return id
    }
    @discardableResult package func storeCurrent() throws -> String {
        try requireFileStorage()
        return try locked {
            let current = try Credential(PrivateFile.read(auth))
            return try save(current)
        }
    }
    @discardableResult func importLogin(from source: URL) throws -> String {
        let imported = try Credential(PrivateFile.read(source))
        return try locked {
            if let current = try? currentIdentity(), current.user == imported.identity.user {
                throw Problem("这是当前正在使用的登录，请从主卡保存或重新选择账号。")
            }
            return try save(imported)
        }
    }

    package func cache(_ quota: Quota, for id: String) throws {
        guard id != "current" else { return }
        try locked {
            let file = try folder(id).appending(path:"quota.json")
            try PrivateFile.replace(file,with:JSONEncoder().encode(quota))
        }
    }

    package func cached(_ id: String) -> Quota? {
        guard UUID(uuidString:id) != nil,
              let data = try? PrivateFile.read(vault.appending(path:id+"/quota.json")) else { return nil }
        return try? JSONDecoder().decode(Quota.self,from:data)
    }

    func backup(_ raw: Data) throws {
        try PrivateFile.directory(backups)
        let date = Date().formatted(Date.ISO8601FormatStyle(includingFractionalSeconds:true)).replacingOccurrences(of:":",with:"-")
        let file = backups.appending(path:"\(date)-\(UUID().uuidString).json")
        try PrivateFile.replace(file,with:raw)
        try require(try PrivateFile.read(file) == raw,"备份校验失败，原登录保持不变。")
    }

    package func backupSaved(_ id: String, remove: Bool) throws {
        try locked {
            let directory = try folder(id)
            let file = directory.appending(path:"auth.json")
            try PrivateFile.lock(directory.appending(path:"auth.lock")) {
                let account = try credentials(id)
                try backup(account.raw)
                if remove {
                    guard (try? currentIdentity()) != account.identity, try PrivateFile.read(file) == account.raw else {
                        throw Problem("当前登录已变化，请刷新后再移除。")
                    }
                    var policy = try settings()
                    try fm.removeItem(at:file)
                    if policy.accountQuotaFloors.removeValue(forKey: id) != nil {
                        do { try writeSettings(policy) }
                        catch {
                            try PrivateFile.replace(file, with: account.raw)
                            throw error
                        }
                    }
                    try? fm.removeItem(at:directory.appending(path:"quota.json"))
                }
            }
        }
    }
}
