import Foundation
import Instrument

package struct SwitchFailure: Error, Sendable {
    package let code, message, hint: String
    package let exit: Int32
    init(_ code: String, _ message: String, _ hint: String, exit: Int32 = 4) {
        self.code = code; self.message = message; self.hint = hint; self.exit = exit
    }
}

package struct SwitchResult: Sendable {
    package let kind, target: String
    package let switched: Bool
    package let check: LimitCheck
    package var resume = ThreadResumer.empty
    package var canResumeSameThread: Bool { kind == "official" }
    package var requiresNewThread: Bool { !canResumeSameThread }
    package var nextAction: String {
        if check.thresholdReached { return "ready_for_next_task" }
        return canResumeSameThread ? "resume_same_thread" : "start_new_thread_with_handoff"
    }
}

package struct AutoSwitcher: Sendable {
    private let store: AccountStore
    private let coordinator: SwitchCoordinator
    private let reader: QuotaReader

    package init(_ store: AccountStore, coordinator: SwitchCoordinator? = nil, reader: QuotaReader? = nil) {
        self.store = store
        self.coordinator = coordinator ?? SwitchCoordinator(store)
        self.reader = reader ?? QuotaReader(store)
    }

    package func checkLimit(threadID: String) throws -> LimitCheck {
        try checkLimit(threadID, accounts: store.discover(), settings: store.settings())
    }

    private func checkLimit(_ id: String, accounts: Accounts, settings: SwitchSettings) throws -> LimitCheck {
        var check = try LimitDetector(home: store.codexHome).check(id)
        guard let card = accounts.current, card.current else { return check }
        check.effectiveThreshold = settings.effectiveThreshold(for: card.id)
        if check.canCheckThreshold, let quota = store.cached(card.id) {
            let now = Date()
            check.remaining = Self.readings(quota, now: now).min()
            // A low reading holds until reset. Earlier high readings exclude this turn's final usage.
            let stale = now.timeIntervalSince(quota.updated) > 900 || quota.updated < (check.completedAt ?? .distantPast)
            if stale && !check.thresholdReached { check.remaining = nil }
        }
        return check
    }

    private static func readings(_ quota: Quota, now: Date) -> [Double] {
        quota.windows.filter {
            [18000, 604800].contains($0.seconds) && ($0.reset ?? .distantFuture) > now
        }.map(\.remaining)
    }

    // Prefer the largest remaining bottleneck, then the largest combined headroom.
    static func score(_ quota: Quota, now: Date, threshold: Int = 0) -> (Double, Double)? {
        let values = readings(quota, now: now)
        guard let lowest = values.min(), lowest > Double(max(5, threshold)) else { return nil }
        return (lowest, values.reduce(0, +))
    }

    private func best(_ accounts: Accounts, settings: SwitchSettings, preview: Bool,
                      probed: Bool) async throws -> (id: String, quota: Quota)? {
        var selected: (id: String, quota: Quota)?
        var highest = (0.0, 0.0), queried = probed
        let now = Date()
        for card in accounts.saved where card.id != accounts.current?.id || accounts.activeRelayID != nil {
            guard let login = try? store.credentials(card.id), !login.multiple, login.hasRefresh,
                  (login.expires ?? .distantFuture) > now else { continue }
            var quota = store.cached(card.id)
            let stale = quota.map { now.timeIntervalSince($0.updated) > 900 ||
                $0.windows.allSatisfy { ($0.reset ?? .distantFuture) <= now } } ?? true
            if stale {
                if preview || !store.quotaAllowed(card.id, now: now) { continue }
                if queried { try await Task.sleep(for: .milliseconds(500)) }
                queried = true
                quota = try? await reader.probe(card.id)
            }
            let threshold = settings.effectiveThreshold(for: card.id)
            if let quota, let score = Self.score(quota, now: Date(), threshold: threshold), score > highest {
                selected = (card.id, quota)
                highest = score
            }
        }
        return selected
    }

    package func autoSwitch(threadID: String?, force: Bool = false, dryRun: Bool = false,
                            allowRelayOverride: Bool = false, noRestart: Bool = false) async throws -> SwitchResult {
        let settings = try store.settings()
        guard settings.autoSwitchOnLimit || force else {
            throw SwitchFailure("policy_disabled", "自动切号已关闭。", "在账号台底栏开启自动切号。")
        }
        let accounts = store.discover()
        var check = LimitCheck(status: "unknown", limitExceeded: false, source: "none")
        var probed = false
        if let threadID {
            check = try checkLimit(threadID, accounts: accounts, settings: settings)
            if !dryRun, check.needsQuotaCheck, let card = accounts.current {
                let quota = try await reader.refresh(card.id)
                try store.cache(quota, for: card.id)
                check.remaining = Self.readings(quota, now: Date()).min()
                probed = true
            }
            guard check.limitExceeded || check.thresholdReached else {
                throw SwitchFailure("not_limited", "最近一轮未满足切号条件。", "请核对原对话状态和当前账号额度。")
            }
        } else if !force && !dryRun {
            throw SwitchFailure("thread_required", "缺少待检查的线程。", "请传入 --thread 和完整线程 ID。")
        }
        let official = try await best(accounts, settings: settings, preview: dryRun, probed: probed)
        var result: SwitchResult
        if let official {
            result = SwitchResult(kind: "official", target: official.id, switched: !dryRun, check: check)
        } else {
            guard settings.fallbackToRelay || allowRelayOverride,
                  let relay = settings.preferredRelay(in: accounts.relays, excluding: accounts.activeRelayID) else {
                throw SwitchFailure("no_available_quota", "没有可用的备用账号或已获允许的直连中转站。",
                                    "请刷新官方账号额度，或确认中转站兜底设置。", exit: 3)
            }
            result = SwitchResult(kind: "relay", target: relay.id, switched: !dryRun, check: check)
        }
        guard !dryRun else { return result }
        let outcome = try await coordinator.change(result.target, relay: result.requiresNewThread,
                                                   mode: noRestart ? .confirm : .restart)
        guard case .replaced = outcome else {
            throw SwitchFailure("client_busy", "Codex 仍在运行，保留原账号。", "请先保存任务并正常退出客户端。")
        }
        result.resume = await coordinator.lastResume
        if let official { try? store.cache(official.quota, for: official.id) }
        return result
    }
}
