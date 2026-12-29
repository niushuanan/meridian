import Foundation
import Instrument

package struct LastSwitch: Codable, Sendable, Equatable {
    package let at: Date
    package let kind: String
    package let from: String
    package let to: String
}

extension AccountStore {
    struct DiskLogin {
        let raw: Data?
        let credential: Credential?
        var legacy: Bool { raw != nil && credential == nil }
    }
    func diskLogin() throws -> DiskLogin {
        guard auth.exists else { return DiskLogin(raw: nil, credential: nil) }
        let raw = try PrivateFile.read(auth)
        if let doc = object(raw), !doc.text("OPENAI_API_KEY").isEmpty, doc["tokens"] == nil || doc["tokens"] is NSNull {
            return DiskLogin(raw: raw, credential: nil)
        }
        return DiskLogin(raw: raw, credential: try Credential(raw))
    }

    var restoreFile: URL { vault.appending(path: "official-config-restore.json") }
    var lastSwitchFile: URL { vault.appending(path: "last-switch.json") }

    package func lastSwitch() -> LastSwitch? {
        guard lastSwitchFile.exists, let data = try? PrivateFile.read(lastSwitchFile) else { return nil }
        return try? JSONDecoder().decode(LastSwitch.self, from: data)
    }

    private func recordSwitch(kind: String, from: String, to: String) {
        let item = LastSwitch(at: Date(), kind: kind, from: from, to: to)
        if let data = try? JSONEncoder().encode(item) {
            try? PrivateFile.replace(lastSwitchFile, with: data)
        }
    }

    func activeRoute(_ doc: TomlDocument, routes: [RelayRoute]) -> (id: String, host: String)? {
        guard !doc.provider.isEmpty, let host = RelayCatalog.host(doc.baseURL) else { return nil }
        let matches = routes.filter { $0.base == doc.baseURL }
        if let route = matches.first(where: { $0.card.name == doc.value("name", in: doc.route) }) ?? matches.first {
            return (route.card.id, host)
        }
        return doc.provider == TomlPatcher.provider ? (doc.provider, host) : nil
    }

    private func transaction(expected: Identity?, ready: () -> Bool, work: (DiskLogin) throws -> Void) throws {
        try locked {
            try PrivateFile.lock(codexHome.appending(path: "auth.lock")) {
                try requireFileStorage()
                guard ready() else { throw Problem("仍有 Codex 进程，保留当前账号。") }
                let login = try diskLogin()
                try login.credential?.requireSingleLogin()
                guard login.credential?.identity == expected else { throw Problem("当前账号已变化，原预约未执行。") }
                try work(login)
            }
        }
    }

    // The snapshot and the backup never receive a copy of a Meridian relay key.
    func switchRelay(to id: String, expected: Identity?, ready: () -> Bool,
                     validate: (Data) throws -> Void = { _ in }) throws {
        try transaction(expected: expected, ready: ready) { login in
            let prior = discover()
            var previous = prior.activeRelayID ?? prior.current?.id ?? ""
            let route = try catalog.direct(id)
            let old = config.exists ? try PrivateFile.read(config) : nil
            let patch = try TomlPatcher(old)
            let replacement = try patch.entering(route, official: login.credential != nil)
            let first = patch.document.provider != TomlPatcher.provider
            if first {
                guard !restoreFile.exists else { throw Problem("有待还原的官方配置，请先切回官方。") }
                try PrivateFile.directory(backups)
                if let old {
                    let file = backups.appending(path: "\(Int(Date().timeIntervalSince1970))-\(UUID().uuidString)-config.toml")
                    try PrivateFile.replace(file, with: old)
                    try require(try PrivateFile.read(file) == old, "配置备份校验未通过。")
                }
                if let current = login.credential {
                    let savedID = try save(current)
                    if prior.activeRelayID == nil { previous = savedID }
                }
                try PrivateFile.replace(restoreFile, with: JSONEncoder().encode(patch.snapshot))
            }
            do {
                guard ready(), try diskLogin().raw == login.raw else { throw Problem("进程或登录发生变化，未切换。") }
                try replace(config, from: old, to: replacement) { try validate(replacement) }
                recordSwitch(kind: "relay", from: previous, to: id)
            } catch {
                if first && (try? PrivateFile.read(config)) == old { try FileManager.default.removeItem(at: restoreFile) }
                throw error
            }
        }
    }

    private func restoreOfficial() throws {
        guard config.exists || restoreFile.exists else { return }
        if !restoreFile.exists {
            let doc = try TomlDocument(String(contentsOf: config, encoding: .utf8))
            guard !doc.provider.isEmpty else { return }
        }
        let old = try PrivateFile.read(config)
        let patch = try TomlPatcher(old)
        let saved = restoreFile.exists
            ? try JSONDecoder().decode(TomlPatcher.Snapshot.self, from: PrivateFile.read(restoreFile)) : nil
        if saved == nil && patch.document.provider != TomlPatcher.provider {
            guard !patch.document.provider.isEmpty, activeRoute(patch.document, routes: try catalog.read()) != nil else { return }
        }
        let next = try patch.restoring(saved)
        try replace(config, from: old, to: next) {
            if saved != nil { try FileManager.default.removeItem(at: restoreFile) }
        }
    }

    func switchLogin(to target: String, expected: Identity?, ready: () -> Bool,
                     validate: (Data) throws -> Void = { _ in }) throws {
        try transaction(expected: expected, ready: ready) { login in
            let prior = discover()
            var previous = prior.activeRelayID ?? prior.current?.id ?? ""
            let home = target == "current" ? codexHome : try folder(target)
            func install() throws {
                let next = try credentials(target)
                try next.requireSingleLogin()
                if next.identity == login.credential?.identity {
                    guard ready(), try diskLogin().raw == login.raw, prior.activeRelayID != nil else {
                        throw Problem("该账号已在使用中。")
                    }
                    try restoreOfficial()
                    recordSwitch(kind: "official", from: previous, to: target == "current" ? (prior.current?.id ?? "current") : target)
                    return
                }
                guard next.identity.user != login.credential?.identity.user else {
                    throw Problem("请在官方客户端切换同一账号的工作区。")
                }
                if let current = login.credential {
                    let savedID = try save(current)
                    if prior.activeRelayID == nil { previous = savedID }
                }
                if let raw = login.raw { try backup(raw) }
                guard ready() else { throw Problem("进程状态发生变化，未替换账号。") }
                try replace(auth, from: login.raw, to: next.raw) {
                    try validate(next.raw)
                    try restoreOfficial()
                }
                recordSwitch(kind: "official", from: previous, to: target)
            }
            if target == "current" { try install() }
            else { try PrivateFile.lock(home.appending(path: "auth.lock"), install) }
        }
    }

    // On any failure, roll back only our own bytes. Never overwrite a concurrent login.
    private func replace(_ url: URL, from old: Data?, to next: Data?, then validate: () throws -> Void) throws {
        func write(_ data: Data?, expecting prior: Data?) throws {
            if prior == nil && url.exists { throw Problem("配置已变化，请刷新后重试。") }
            if let data { try PrivateFile.replace(url, with: data, expecting: prior) }
            else if let prior {
                guard try PrivateFile.read(url) == prior else { throw Problem("配置已变化，请刷新后重试。") }
                try FileManager.default.removeItem(at: url)
            }
        }
        try write(next, expecting: old)
        do {
            let readback = url.exists ? try PrivateFile.read(url) : nil
            guard readback == next else { throw Problem("写入后校验未通过。") }
            try validate()
        } catch {
            try write(old, expecting: next)
            throw Problem("切换未完成，已恢复切换前的文件。")
        }
    }
}
