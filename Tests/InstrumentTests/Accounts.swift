import Foundation
@testable import Instrument
@testable import WorkbenchCore

private actor MockUsage {
    var count = 0
    func perform(_ request:URLRequest) -> QuotaResponse {
        precondition(request.url?.host == "chatgpt.com" && request.httpMethod == "GET")
        count += 1
        return QuotaResponse(Data(),403)
    }
}

extension Core {
    func expectFailure(_ action: () throws -> Void) {
        do { try action(); preconditionFailure("Expected failure") } catch {}
    }

    @MainActor func testAccounts() async throws {
        let manager = FileManager.default
        let folder = Self.scratch.appending(path:"accounts-test-"+UUID().uuidString)
        try PrivateFile.directory(folder)
        defer { try? manager.removeItem(at:folder) }
        let online = folder.appending(path:"mock-codex"), vault = folder.appending(path:"vault")
        try PrivateFile.directory(online)
        let store = AccountStore(codexHome:online,vault:vault)
        let alice = try fakeLogin("alice"), bob = try fakeLogin("bob"), updated = try fakeLogin("alice",rotation:2)
        let aliceID = try Credential(alice).identity
        try PrivateFile.replace(store.auth,with:alice)
        let config = online.appending(path:"config.toml")
        let bytes = Data("model = \"sample\"\n".utf8)
        try bytes.write(to:config)
        let original = FileStamp(store.auth)
        let initial = store.discover()
        equal(initial.current?.email,"alice@example.invalid")
        equal(initial.saved.count,0)
        precondition(!manager.fileExists(atPath:vault.path))
        let saved = try store.storeCurrent()
        equal(FileStamp(store.auth),original)
        let importSource = folder.appending(path:"fake-source")
        try PrivateFile.replace(importSource,with:bob)
        let executable = folder.appending(path:"fake-login")
        try Data().write(to: executable)
        chmod(executable.path, 0o700)
        func login(status: Int32) -> IsolatedLogin {
            IsolatedLogin(store, binary: executable, parent: folder) { child in
                guard let directory = child.currentDirectoryURL else { throw Problem("Missing login home") }
                self.equal(child.executableURL, executable)
                self.equal(child.arguments, ["-c", "cli_auth_credentials_store=\"file\"", "login"])
                self.equal(child.environment?["CODEX_HOME"], directory.path)
                self.equal(child.environment?["HOME"], directory.path)
                self.equal(directory.deletingLastPathComponent().path, folder.path)
                precondition(directory.lastPathComponent.hasPrefix("meridian-login-"))
                if status == 0 { try PrivateFile.replace(directory.appending(path: "auth.json"), with: bob) }
                return status
            }
        }
        let beforeLogin = FileStamp(URL(fileURLWithPath:manager.currentDirectoryPath))
        let parent = folder
        let children = try manager.contentsOfDirectory(atPath:parent.path).filter { $0.hasPrefix("meridian-login-") }
        try await login(status: 0).start()
        equal(FileStamp(URL(fileURLWithPath:manager.currentDirectoryPath)),beforeLogin)
        equal(try manager.contentsOfDirectory(atPath:parent.path).filter { $0.hasPrefix("meridian-login-") }.sorted(),children.sorted())
        equal(store.discover().saved.count,2)
        equal(FileStamp(store.auth),original)
        do {
            try await login(status: 9).start()
            preconditionFailure("Failed login should not import")
        } catch {}
        equal(FileStamp(URL(fileURLWithPath:manager.currentDirectoryPath)),beforeLogin)
        equal(try manager.contentsOfDirectory(atPath:parent.path).filter { $0.hasPrefix("meridian-login-") }.sorted(),children.sorted())
        equal(FileStamp(store.auth),original)
        let target = try store.importLogin(from:importSource)
        equal(store.discover().saved.count,2)
        let waiting = SwitchCoordinator(store,running:{ true })
        equal(try await waiting.request(target),.needsChoice)
        try await waiting.schedule(target,reopen:true)
        equal(try await waiting.resumeIfReady(),.queued)
        equal(try await waiting.cancel(),.cancelled)
        equal(try PrivateFile.read(store.auth),alice)
        try await waiting.schedule(target,reopen:true)
        try PrivateFile.replace(store.auth,with:updated)
        let ready = SwitchCoordinator(store,running:{ false })
        equal(try await ready.resumeIfReady(),.replaced(reopen:true))
        equal(try PrivateFile.read(store.auth),bob)
        equal(try store.credentials(saved).raw,updated)
        let backups = try manager.contentsOfDirectory(at:store.backups,includingPropertiesForKeys:nil)
        equal(backups.count,1)
        equal(try PrivateFile.read(backups[0]),updated)
        precondition(backups[0].lastPathComponent.contains("T"))
        for url in [vault,store.backups,try store.folder(saved)] {
            let mode = try manager.attributesOfItem(atPath:url.path)[.posixPermissions] as? NSNumber
            equal(mode?.intValue,0o700)
        }
        equal(try await ready.request(saved),.replaced(reopen:false))
        equal(try PrivateFile.read(store.auth),updated)
        expectFailure {
            try store.switchLogin(to:target,expected:aliceID,ready:{true},validate:{ _ in throw Problem("injected error") })
        }
        equal(try PrivateFile.read(store.auth),updated)
        let concurrent = try fakeLogin("bob",rotation:5)
        expectFailure {
            try store.switchLogin(to:target,expected:aliceID,ready:{true},validate:{ _ in
                try PrivateFile.replace(store.auth,with:concurrent)
                throw Problem("concurrent update")
            })
        }
        equal(try PrivateFile.read(store.auth),concurrent)
        try PrivateFile.replace(store.auth,with:updated)
        try PrivateFile.lock(online.appending(path:"auth.lock")) {
            expectFailure { try store.switchLogin(to:target,expected:aliceID,ready:{true}) }
        }
        equal(try Data(contentsOf:config),bytes)
        try Data("cli_auth_credentials_store = 'keyring'\n".utf8).write(to:config)
        expectFailure { try store.switchLogin(to:target,expected:aliceID,ready:{true}) }
        equal(try PrivateFile.read(store.auth),updated)
        expectFailure { try Credential(fakeLogin("alice",multiple:true)).requireSingleLogin() }
        let quota = try Quota.parse(Data(#"{"rate_limit":{"primary_window":{"used_percent":71,"limit_window_seconds":604800},"secondary_window":null}}"#.utf8))
        equal(quota.windows.count,1); equal(quota.windows.first?.label,"7d")
        equal(quota.windows.first?.remaining,29)
        let expiry = Date(timeIntervalSince1970:1_800_000_000)
        let mixed = Data(#"{"rate_limits":{"primary":{"used_percent":42,"window_minutes":10080},"secondary":{"used_percent":0,"limit_window_seconds":18000,"reset_after_seconds":90}}}"#.utf8)
        let parsed = try Quota.parse(mixed,at:expiry)
        equal(parsed.windows.map(\.label),["5h","7d"])
        equal(parsed.windows.first?.reset,expiry.addingTimeInterval(90))
        equal(parsed.windows.last?.remaining,58)
        let originalBearer = try Credential(updated).bearer
        let rotated = try fakeLogin("alice",rotation:3)
        let newer = try Credential(rotated).bearer
        let rereading = QuotaReader(store,transport:{ request in
            precondition(request.httpMethod == "GET" && request.url?.host == "chatgpt.com")
            let header = request.value(forHTTPHeaderField:"Authorization")
            if header == "Bearer "+originalBearer {
                // The official client rotated its credentials during the first GET, simulated in the fixture.
                try PrivateFile.replace(store.auth,with:rotated)
                return QuotaResponse(Data(),401)
            }
            precondition(header == "Bearer "+newer)
            return QuotaResponse(mixed,200)
        })
        equal(try await rereading.refresh(saved).windows.map(\.remaining),[100,58])
        equal(try PrivateFile.read(store.auth),rotated)
        let mock = MockUsage()
        let reader = QuotaReader(store,transport:{ await mock.perform($0) })
        let stamp = FileStamp(store.auth)
        for _ in 0..<2 {
            do { _ = try await reader.refresh(target, current: false); preconditionFailure("403 must not succeed") } catch {}
        }
        equal(await mock.count,1)
        equal(FileStamp(store.auth),stamp)
        try store.cache(parsed,for:target)
        equal(store.cached(target)?.windows,parsed.windows)
        let cache = try store.folder(target).appending(path:"quota.json")
        let permissions = try manager.attributesOfItem(atPath:cache.path)[.posixPermissions] as? NSNumber
        equal(permissions?.intValue,0o600)
        expectFailure { try store.backupSaved(saved,remove:true) }
        try store.backupSaved(target,remove:true)
        equal(store.discover().saved.map(\.id),[saved])
        equal(store.cached(target)?.windows,nil)
        equal(FileStamp(store.auth),stamp)
        print("PASS Accounts · private temp root, JWT, isolated CLI, queue, cancel, rotation, backup, rollback, conflict, 401 re-read, 403, quota")
    }
}
