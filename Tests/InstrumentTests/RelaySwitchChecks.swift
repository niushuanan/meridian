import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testRelaySwitch() async throws {
        let f = try RelayFixture(), store = f.store
        defer { try? FileManager.default.removeItem(at: f.root) }
        let detector = LimitDetector(home: store.codexHome)
        let file = try f.desktopLimit()
        let limit = try detector.check("desktop")
        equal(limit.status, "failed")
        equal(limit.source, "rollout")
        equal(limit.limitExceeded, true)
        for (code, message, expected) in [
            ("usage_limit_exceeded", "", true), ("", "You’ve hit your usage limit.", true),
            ("server_overloaded", "usage limit reached", false),
            ("misalignment_policy_violation", "You’ve hit your usage limit.", false)
        ] {
            let event = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"latest","error":{"codex_error_info":"\#(code)","message":"\#(message)"}}}"#
            try Data(event.utf8).write(to: file)
            equal(try detector.check("desktop").limitExceeded, expected)
        }
        let withoutID = #"{"type":"event_msg","payload":{"type":"task_complete","error":{"codex_error_info":"usage_limit_exceeded"}}}"#
        try Data(withoutID.utf8).write(to: file)
        equal(try detector.check("desktop").limitExceeded, true)
        let success = #"{"type":"event_msg","payload":{"type":"task_complete","turn_id":"later","error":null}}"#
        try Data(success.utf8).write(to: file)
        equal(try detector.check("desktop").status, "completed")
        print("PASS Desktop · task_complete.error, snake_case, message, overload, safety and normal completion")
        let coordinator = SwitchCoordinator(store, running: { false })
        let identity = try store.currentIdentity()
        let db = FileStamp(store.catalog.database)
        let before = FileStamp(store.auth)
        let cards = store.discover()
        equal(cards.relays.map(\.id), ["other", "limix", "chat"])
        equal(cards.relays.last?.needsProxy, true)
        expectFailure { try store.switchRelay(to: "chat", expected: identity, ready: { true }) }
        let route = try store.catalog.direct("limix")
        try require(route.token == f.key && route.token != f.legacy, "表内凭据应优先。")
        equal(route.card.host, "limix.invalid")
        let blank = RelayRoute(card: route.card, base: route.base, token: "")
        let patch = try TomlPatcher(f.original)
        try verifyConfigRoundTrip(route)
        let empty = try patch.entering(blank, official: true)
        precondition(String(decoding: empty, as: UTF8.self).contains("requires_openai_auth = false"))
        expectFailure {
            try store.switchRelay(to: "limix", expected: identity, ready: { true }) { _ in throw Problem("injected") }
        }
        try require(try PrivateFile.read(store.config) == f.original, "未能回滚配置。")
        precondition(!store.restoreFile.exists)
        equal(try await coordinator.request("other", relay: true), .replaced(reopen: false))
        let snapshot = try PrivateFile.read(store.restoreFile)
        let first = try TomlDocument(String(contentsOf: store.config, encoding: .utf8))
        equal(first.value("model"), "alternate")
        try require(first.value("experimental_bearer_token", in: first.route) == f.legacy, "旧格式读取失败。")
        equal(try await coordinator.request("limix", relay: true), .replaced(reopen: false))
        let mid = store.discover()
        equal(mid.issue, "")
        equal(mid.activeRelayID, "limix")
        equal(mid.activeRelayHost, "limix.invalid")
        try refusedRemoval(store, "limix", "请先切回官方账号")
        equal(mid.current?.current, false)
        equal(FileStamp(store.auth), before)
        try require(try PrivateFile.read(store.auth) == f.alice, "中转期间官方登录被改动。")
        try require(try PrivateFile.read(store.restoreFile) == snapshot, "重复覆盖了首次快照。")
        let active = try PrivateFile.read(store.config)
        let text = String(decoding: active, as: UTF8.self)
        let doc = try TomlDocument(text)
        equal(doc.provider, "meridian_relay")
        equal(doc.value("model"), "native")
        equal(doc.field("openai_base_url") == nil, true)
        precondition(text.contains("requires_openai_auth = true") && text.contains("# 默认"))
        precondition(text.contains(f.key) && !text.contains(f.legacy))
        let backups = try FileManager.default.contentsOfDirectory(at: store.backups, includingPropertiesForKeys: nil)
        for url in backups where url.pathExtension == "toml" {
            try require(try PrivateFile.read(url) == f.original, "备份内容不一致。")
        }
        // Break restore after a login replacement. Both live files must survive.
        try PrivateFile.replace(store.restoreFile, with: Data("invalid".utf8))
        expectFailure { try store.switchLogin(to: f.bobID, expected: identity, ready: { true }) }
        try require(try PrivateFile.read(store.auth) == f.alice, "登录恢复失败。")
        try require(try PrivateFile.read(store.config) == active, "中转配置恢复失败。")
        try PrivateFile.replace(store.restoreFile, with: snapshot)
        equal(try await coordinator.request(f.bobID), .replaced(reopen: false))
        try require(try PrivateFile.read(store.auth) == f.bob, "未切回目标账号。")
        try require(try PrivateFile.read(store.config) == f.original, "544 行配置往返有差异。")
        precondition(!store.restoreFile.exists && store.discover().activeRelayID == nil)
        try FileManager.default.removeItem(at: store.auth)
        equal(try await coordinator.request("limix", relay: true), .replaced(reopen: false))
        precondition(!store.auth.exists)
        let noLogin = try String(contentsOf: store.config, encoding: .utf8)
        precondition(noLogin.contains("requires_openai_auth = false"))
        let legacy = try JSONSerialization.data(withJSONObject: ["OPENAI_API_KEY": f.legacy])
        try PrivateFile.replace(store.auth, with: legacy)
        equal(store.discover().issue, "")
        equal(store.discover().legacyLogin, true)
        equal(try await coordinator.request(f.bobID), .replaced(reopen: false))
        try require(try PrivateFile.read(store.config) == f.original, "旧格式切回配置有差异。")
        equal(FileStamp(store.catalog.database), db)
        print("PASS Relay · 544 lines byte-exact, private backup, table precedence, auth untouched, proxy disabled, rollback both ways")
        try await testRelayRemoval()
        try await testAutoSwitch()
        try await testQuotaSelection()
        try await testAutoSwitchThresholds()
    }

    private func refusedRemoval(_ store: AccountStore, _ id: String, _ reason: String) throws {
        do { try store.removeRelay(id) }
        catch let error as Problem {
            try require(error.localizedDescription.contains(reason), "拒绝移除 \(id) 时未说明原因。")
            return
        }
        throw Problem("不应移除 \(id)。")
    }

    private func testRelayRemoval() async throws {
        let f = try RelayFixture(), store = f.store
        defer { try? FileManager.default.removeItem(at: f.root) }
        try f.removalSamples()
        let coordinator = SwitchCoordinator(store, running: { true })
        var policy = try store.updateSettings {
            $0.autoSwitchOnLimit = true
            $0.fallbackToRelay = true
            $0.preferredRelayID = "limix"
        }
        let before = FileStamp(store.catalog.database)
        try refusedRemoval(store, "codex-official", "官方渠道")
        try refusedRemoval(store, "official", "官方渠道")
        try refusedRemoval(store, "other", "cc-switch 中仍为当前启用渠道")
        try await coordinator.schedule("limix", reopen: false, relay: true)
        try refusedRemoval(store, "limix", "请先取消预约")
        equal(try store.settings(), policy)
        equal(try await coordinator.cancel(), .cancelled)
        equal(FileStamp(store.catalog.database), before)
        try store.removeRelay("limix")
        policy.preferredRelayID = ""
        equal(try store.settings(), policy)
        equal(store.discover().relays.map(\.id), ["other", "chat"])
        try refusedRemoval(store, "limix", "找不到该中转站")
        try Database.readSQLite(.file(store.catalog.database)) { db in
            for table in ["providers", "provider_endpoints", "provider_health", "request_logs"] {
                var apps = [String]()
                let column = table == "providers" ? "id" : "provider_id"
                try db.query("SELECT app_type FROM \(table) WHERE \(column) = 'limix' ORDER BY app_type") {
                    apps.append($0.text(0))
                }
                equal(apps, table == "request_logs" ? ["claude", "codex"] : ["claude"])
            }
        }
        try require(try PrivateFile.read(store.auth) == f.alice && PrivateFile.read(store.config) == f.original,
                    "移除中转站改动了登录或配置。")
        print("PASS Relay removal · protected routes, reservation, preference, cascades, other apps, logs and official login")
    }

    private func verifyConfigRoundTrip(_ route: RelayRoute) throws {
        // Existing installations vary in their newline style and whether a default model is set.
        let sample = "openai_base_url = 'https://original.invalid' # provider note\n[plugins.demo]\nenabled = true"
        for input in [sample, sample + "\n\n", sample.replacingOccurrences(of: "\n", with: "\r\n") + "\r\n", ""] {
            let bytes = Data(input.utf8), patcher = try TomlPatcher(bytes)
            let modified = try patcher.entering(route, official: true)
            let restored = try TomlPatcher(modified).restoring(patcher.snapshot)
            try require(restored == bytes, "配置空行、换行符或原字段有变化。")
            if !input.isEmpty {
                try require(String(decoding: modified, as: UTF8.self).contains("# provider note"), "切换中丢失行尾注释。")
            }
        }
        let absent = try TomlPatcher(nil)
        let created = try absent.entering(route, official: false)
        try require(try TomlPatcher(created).restoring(absent.snapshot) == nil, "不应保留临时创建的配置。")
    }

    private func testQuotaSelection() async throws {
        let f = try RelayFixture(), store = f.store
        defer { try? FileManager.default.removeItem(at: f.root) }
        let coordinator = SwitchCoordinator(store, running: { false })
        let engine = AutoSwitcher(store, coordinator: coordinator)
        try store.updateSettings { $0.autoSwitchOnLimit = true }
        try store.cache(Quota([.init(18000, remaining: 81), .init(604800, remaining: 5)]), for: f.bobID)
        let files = [store.auth, store.config, store.policyFile, store.vault, store.backups, store.restoreFile]
        let before = files.map(FileStamp.init)
        do { _ = try await engine.autoSwitch(threadID: f.thread); preconditionFailure() }
        catch let error as SwitchFailure { equal(error.code, "no_available_quota"); equal(error.exit, 3) }
        equal(files.map(FileStamp.init), before)
        let allowed = try await engine.autoSwitch(threadID: f.thread, dryRun: true, allowRelayOverride: true)
        equal(allowed.target, "limix")
        equal(files.map(FileStamp.init), before)

        let candidate = f.root.appending(path: "third")
        try PrivateFile.replace(candidate, with: fakeLogin("charlie"))
        let third = try store.importLogin(from: candidate)
        try store.cache(Quota([.init(18000, remaining: 100), .init(604800, remaining: 6)]), for: third)
        try store.cache(Quota([.init(18000, remaining: 0)], updated: .distantPast), for: f.bobID)
        let reader = QuotaReader(store, transport: { _ in
            let data = #"{"rate_limit":{"primary_window":{"limit_window_seconds":18000,"used_percent":25},"secondary_window":{"limit_window_seconds":604800,"used_percent":28}}}"#
            return QuotaResponse(Data(data.utf8), 200)
        })
        let refreshed = AutoSwitcher(store, coordinator: coordinator, reader: reader)
        let result = try await refreshed.autoSwitch(threadID: f.thread)
        equal(result.target, f.bobID)
        equal(store.cached(f.bobID)?.windows.last?.remaining, 72)
        print("PASS Selection · both windows, stale quota refresh, largest minimum, no channel leaves files untouched")
    }

    private func testAutoSwitch() async throws {
        let f = try RelayFixture(), store = f.store
        defer { try? FileManager.default.removeItem(at: f.root) }
        let engine = AutoSwitcher(store, coordinator: SwitchCoordinator(store, running: { false }))
        let before = [store.auth, store.config, store.policyFile].map(FileStamp.init)
        do { _ = try await engine.autoSwitch(threadID: f.thread); preconditionFailure() }
        catch let error as SwitchFailure { equal(error.code, "policy_disabled") }
        equal([store.auth, store.config, store.policyFile].map(FileStamp.init), before)
        try store.updateSettings { $0.autoSwitchOnLimit = true; $0.fallbackToRelay = true }
        let check = try engine.checkLimit(threadID: f.thread)
        equal(check.limitExceeded, true)
        let plan = try await engine.autoSwitch(threadID: f.thread, dryRun: true)
        equal(plan.kind, "official"); equal(plan.switched, false)
        equal(FileStamp(store.auth), before.first!)
        let result = try await engine.autoSwitch(threadID: f.thread, noRestart: true)
        equal(result.target, f.bobID); equal(result.nextAction, "resume_same_thread")
        equal(result.canResumeSameThread, true)
        let alice = store.discover().saved.first { !$0.current }!
        try store.cache(Quota([.init(18000, remaining: 5), .init(604800, remaining: 74)]), for: alice.id)
        let fallback = try await engine.autoSwitch(threadID: f.thread, dryRun: true)
        equal(fallback.target, "limix")
        try store.updateSettings { $0.preferredRelayID = "other" }
        let relay = try await engine.autoSwitch(threadID: f.thread, noRestart: true)
        equal(relay.target, "other"); equal(relay.requiresNewThread, true)
        equal(relay.nextAction, "start_new_thread_with_handoff")
        equal(store.discover().activeRelayID, "other")
        try f.sql(f.history, """
            INSERT INTO thread_turns VALUES ('\(f.thread)', 'last', 2, 'failed', '{"message":"servers are currently overloaded"}');
            INSERT INTO thread_turns VALUES ('safe', 't', 1, 'failed', '{"codexErrorInfo":"misalignmentPolicyViolation","message":"usage limit reached"}');
            INSERT INTO thread_turns VALUES ('busy', 't', 1, 'failed', '{"codexErrorInfo":"serverOverloaded","message":"usage_limit_exceeded"}');
            INSERT INTO thread_turns VALUES ('done', 't', 1, 'completed', '{"message":"usage limit reached"}');
            """)
        for id in [f.thread, "done", "safe", "busy"] {
            equal(try engine.checkLimit(threadID: id).limitExceeded, false)
        }
        do { _ = try await engine.autoSwitch(threadID: f.thread, force: true); preconditionFailure() }
        catch let error as SwitchFailure { equal(error.code, "not_limited") }
        let rollout = store.codexHome.appending(path: "recent.jsonl")
        let event = #"{"type":"event_msg","payload":{"type":"turn_failed","turn_id":"new","error":{"message":"insufficient_quota"}}}"#
        try Data(event.utf8).write(to: rollout)
        try f.sql(store.codexHome.appending(path: "state_5.sqlite"), """
            CREATE TABLE threads (id TEXT, rollout_path TEXT);
            INSERT INTO threads VALUES ('live', '\(rollout.path)');
            """)
        equal(try engine.checkLimit(threadID: "live").limitExceeded, true)
        let expired = Quota([.init(18000, remaining: 0, reset: .distantPast), .init(604800, remaining: 81)])
        equal(AutoSwitcher.score(expired, now: Date())?.0, 81)
        print("PASS Recovery · failed turn only, live tail, policy, dry run, official before relay, threshold, preferred relay")
    }
}
