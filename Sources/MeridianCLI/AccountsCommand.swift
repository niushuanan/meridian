import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    private func official(_ card: LoginCard, quota: Quota? = nil) -> Record {
        let quota = quota ?? store.cached(card.id)
        let windows = quota?.windows.filter { ($0.reset ?? .distantFuture) > Date() } ?? []
        var item: Record = ["mode": "official", "id": card.id, "label": card.summary.title,
                            "plan": Output.safe(card.plan), "current": card.current, "saved": card.saved]
        item["windows"] = windows.map { slot -> Record in
            var result: Record = ["window": slot.label, "remaining": slot.remaining]
            result["reset"] = slot.reset?.formatted(.iso8601)
            return result
        }
        item["updatedAt"] = quota?.updated.formatted(.iso8601)
        return item
    }

    private func attachResume(_ report: ResumeReport, to record: inout Record) {
        guard !report.resumed.isEmpty || !report.failed.isEmpty else { return }
        record["resumedThreads"] = report.resumed
        record["failedThreads"] = report.failed
    }

    func currentAccount(_ list: Accounts) -> Record {
        if let active = list.activeRelayID {
            return ["mode": "relay", "id": active, "host": list.activeRelayHost ?? "", "requiresNewThread": true]
        }
        if let card = list.current { return official(card) }
        return ["mode": list.legacyLogin ? "legacy" : "none"]
    }

    private func policy() throws -> Record {
        func on(_ value: String) throws -> Bool {
            guard ["on", "off"].contains(value) else { throw Failure.usage }
            return value == "on"
        }
        func percent(_ value: String) throws -> Int {
            guard value.utf8.allSatisfy({ (48...57).contains($0) }),
                  let number = Int(value), number < 100 else { throw Failure.usage }
            return number
        }
        let policy: SwitchSettings
        if args.hasOptions {
            policy = try store.updateSettings { p in
                if let mode = args["switch-mode"] {
                    guard let value = SwitchSettings.Mode(rawValue: mode) else { throw Failure.usage }
                    p.switchMode = value
                }
                if let auto = args["auto-switch"] { p.autoSwitchOnLimit = try on(auto) }
                if let threshold = args["threshold"] { p.switchThresholdPercent = try percent(threshold) }
                if let floor = args["account-floor"] {
                    let parts = floor.components(separatedBy: ":")
                    guard parts.count == 2, !parts[0].isEmpty else { throw Failure.usage }
                    let value = try percent(parts[1])
                    guard store.discover().saved.contains(where: { $0.id == parts[0] }) else { throw Failure.missing }
                    p.accountQuotaFloors[parts[0]] = value
                }
                if let fallback = args["relay-fallback"] { p.fallbackToRelay = try on(fallback) }
                if let id = args["preferred-relay"] {
                    let routes = store.discover().relays
                    guard id == "none" || routes.contains(where: { $0.id == id && !$0.needsProxy }) else { throw Failure.missing }
                    p.preferredRelayID = id == "none" ? "" : id
                }
            }
        } else { policy = try store.settings() }
        return ["switchMode": policy.switchMode.rawValue, "autoSwitchOnLimit": policy.autoSwitchOnLimit,
                "switchThresholdPercent": policy.switchThresholdPercent, "accountQuotaFloors": policy.accountQuotaFloors,
                "fallbackToRelay": policy.fallbackToRelay, "preferredRelayID": Output.safe(policy.preferredRelayID)]
    }

    private func refresh(_ cards: [LoginCard], using reader: QuotaReader) async throws -> Record {
        let targets = cards.filter { args.target == nil || args.target == $0.id || args.target == $0.email }
        guard !targets.isEmpty, args.target == nil || targets.count == 1 else { throw Failure.missing }
        var result = [Record]()
        for (i, card) in targets.enumerated() {
            if i > 0 { try await Task.sleep(for: .milliseconds(500)) }
            do {
                let fresh = try await reader.refresh(card.id, current: card.current)
                try store.cache(fresh, for: card.id)
                result.append(official(card, quota: fresh))
            } catch { continue }
        }
        guard !result.isEmpty else {
            throw Failure(1, "quota_unavailable", "本次未取得新额度。", "请检查登录和查询冷却时间，原读数已保留。")
        }
        return ["updated": result, "failed": targets.count - result.count]
    }

    private func change(_ list: Accounts, coordinator: SwitchCoordinator) async throws -> Record {
        let restore = args.has("restore-official")
        let name = args.target ?? (restore ? list.current?.id : nil)
        guard let name else { throw Failure.usage }
        let accounts = list.cards.filter { $0.id == name || $0.email == name }
        let relays = list.relays.filter { !restore && ($0.id == name || $0.name == name) }
        guard accounts.count + relays.count == 1 else { throw Failure.missing }
        let relay = relays.first
        if let relay {
            guard !relay.needsProxy else {
                throw Failure(4, "needs_proxy", "该渠道需要协议转换。", "请使用 cc-switch 路由。")
            }
            guard args.has("confirm-new-thread") || args.has("dry-run") else {
                throw Failure(4, "confirmation_required", "旧对话不能在该中转站续聊。", "确认新开对话后加 --confirm-new-thread。")
            }
        }
        let id = relay?.id ?? accounts[0].id
        var result: Record = ["kind": relay == nil ? "official" : "relay", "target": id, "switched": false,
                              "requiresNewThread": relay != nil, "canResumeSameThread": relay == nil]
        if args.has("dry-run") { return result }
        var mode = try store.settings().switchMode
        if args.has("restart") { mode = .restart }
        if args.has("later") { mode = .later }
        if args.has("no-restart") { mode = .confirm }
        switch try await coordinator.change(id, relay: relay != nil, mode: mode) {
        case .needsChoice:
            throw Failure(4, "client_busy", "Codex 仍在运行，未写入。", "请正常退出客户端，或从外部预约 --later。")
        case .queued:
            result["queued"] = true
            do { _ = try await open("accounts") }
            catch { try await coordinator.cancel(); throw error }
        case .replaced:
            result["switched"] = true
            attachResume(await coordinator.lastResume, to: &result)
        case .cancelled: throw Failure.missing
        }
        return result
    }

    func accounts() async throws -> Record {
        if args.action == "policy" { return try policy() }
        let coordinator = isolated ? SwitchCoordinator(store, running: { false }) : SwitchCoordinator(store)
        let reader = isolated ? QuotaReader(store, transport: { _ in throw Problem("隔离模式不联网。") }) : QuotaReader(store)
        let engine = AutoSwitcher(store, coordinator: coordinator, reader: reader)
        switch args.action {
        case "check-limit":
            guard let id = args["thread"] else { throw Failure.usage }
            let check = try engine.checkLimit(threadID: id)
            return ["limitExceeded": check.limitExceeded, "status": check.status, "source": check.source,
                    "thresholdReached": check.thresholdReached, "effectiveThreshold": check.effectiveThreshold,
                    "triggerReason": check.triggerReason, "needsQuotaCheck": check.needsQuotaCheck]
        case "auto-switch":
            let value = try await engine.autoSwitch(threadID: args["thread"], force: args.has("force"),
                dryRun: args.has("dry-run"), allowRelayOverride: args.has("allow-relay"), noRestart: args.has("no-restart"))
            var payload: Record = ["kind": value.kind, "target": value.target, "switched": value.switched,
                    "canResumeSameThread": value.canResumeSameThread, "requiresNewThread": value.requiresNewThread,
                    "limitExceeded": value.check.limitExceeded, "thresholdReached": value.check.thresholdReached,
                    "effectiveThreshold": value.check.effectiveThreshold, "triggerReason": value.check.triggerReason,
                    "nextAction": value.nextAction]
            attachResume(value.resume, to: &payload)
            return payload
        case "add":
            guard !isolated else { throw Failure(4, "isolated", "隔离测试不启动浏览器。", "请从外部使用官方登录。") }
            try await IsolatedLogin(store).start()
            return ["saved": true]
        case "refresh": return try await refresh(store.discover().cards, using: reader)
        case "switch": return try await change(store.discover(), coordinator: coordinator)
        case "current":
            var result = currentAccount(store.discover())
            result["desktopReady"] = !isolated && CodexClient.desktop?.isFinishedLaunching == true
            return result
        default:
            let list = store.discover(), settings = try store.settings()
            let relays = list.relays.map { card -> Record in
                ["id": card.id, "name": card.name, "host": card.host, "model": card.model,
                 "modelCount": card.models.count, "needsProxy": card.needsProxy, "current": card.id == list.activeRelayID]
            }
            let cards = list.cards.map { card in
                var item = official(card)
                item["quotaFloor"] = settings.floor(for: card.id)
                item["effectiveThreshold"] = settings.effectiveThreshold(for: card.id)
                return item
            }
            return ["official": cards, "relays": relays,
                    "activeMode": currentAccount(list)["mode"] ?? "none"]
        }
    }
}
