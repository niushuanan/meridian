import Foundation
import Instrument

@MainActor private final class InboxObservers {
    private var tokens = [NSObjectProtocol]()

    func register(factory: FactoryLedger, onFactory: @escaping @Sendable () -> Void,
                  onApproval: @escaping @Sendable () -> Void) {
        stop()
        tokens.append(factory.observe(FactoryLedger.changed) { onFactory() })
        tokens.append(factory.observe(FactoryLedger.approvalRequested) { onApproval() })
    }

    func stop() {
        for token in tokens { DistributedNotificationCenter.default().removeObserver(token) }
        tokens.removeAll()
    }
}

actor CoordinatorInboxWorker {
    typealias TurnBusyCheck = @Sendable () async -> Bool
    typealias WakeHandler = @Sendable (_ reasons: [String], _ summary: String,
                                       _ items: [CoordinatorInboxItem]) async -> Bool
    typealias ChangeHandler = @Sendable () async -> Void

    private let ledger: CoordinatorLedger
    private let factory: FactoryLedger
    private let isTurnActive: TurnBusyCheck
    private let onWake: WakeHandler
    private let onChange: ChangeHandler
    private var observers: InboxObservers?
    private var timer: Task<Void, Never>?
    private var draining = false
    private var started = false
    private var lastMaintainMs: Int64 = 0

    init(ledger: CoordinatorLedger, factory: FactoryLedger,
         isTurnActive: @escaping TurnBusyCheck, onWake: @escaping WakeHandler,
         onChange: @escaping ChangeHandler = {}) {
        self.ledger = ledger
        self.factory = factory
        self.isTurnActive = isTurnActive
        self.onWake = onWake
        self.onChange = onChange
    }

    func start() async {
        guard !started else { return }
        started = true
        _ = try? ledger.recoverStaleClaims()
        let box = await MainActor.run { InboxObservers() }
        observers = box
        await MainActor.run {
            box.register(factory: factory, onFactory: { [weak self] in
                Task { await self?.handleFactoryNotification() }
            }, onApproval: { [weak self] in
                Task { await self?.handleApprovalNotification() }
            })
        }
        await ingestNow()
        await scheduleNextTimer()
    }

    func stop() async {
        started = false
        timer?.cancel()
        timer = nil
        if let box = observers {
            await MainActor.run { box.stop() }
            observers = nil
        }
    }

    // Event wakeup: FactoryLedger.changed -> ingest monotonically by seq, coalesce under 2s beat.
    @discardableResult
    func ingestNow(nowMs: Int64 = CoordinatorLedger.nowMs()) async -> FactoryIngestResult? {
        let busy = await isTurnActive()
        guard let result = try? ledger.ingestFactoryEvents(from: factory, isTurnActive: busy,
                                                           publishCards: true, nowMs: nowMs) else {
            return nil
        }
        if !result.publishedCards.isEmpty || !result.silentEvents.isEmpty {
            await onChange()
        }
        await scheduleNextTimer(nowMs: nowMs)
        return result
    }

    // Event wakeup: approvalRequested -> enqueue coalesced approval_event.
    func enqueueApprovalNotice(dedupeKey: String? = nil, summary: String = "有待处理的工具授权请求。",
                                       nowMs: Int64 = CoordinatorLedger.nowMs()) async {
        let busy = await isTurnActive()
        let key = dedupeKey ?? "approval:\(nowMs / 2_000)"
        let data = (try? JSONSerialization.data(withJSONObject: ["summary": summary])) ?? Data("{}".utf8)
        let payload = String(decoding: data, as: UTF8.self)
        _ = try? ledger.enqueueInbox(type: .approvalEvent, source: "runtime", payloadJSON: payload,
                                     dedupeKey: key, awaitingIdle: busy, coalesceBeat: true, nowMs: nowMs)
        await onChange()
        await scheduleNextTimer(nowMs: nowMs)
    }

    // Event wakeup: user submitted a turn -> clear stale timer until turn finishes.
    func wakeFromUserSubmit() {
        timer?.cancel()
        timer = nil
    }

    // Event wakeup: main_turn_ended -> release awaiting_idle events, drain, and maintain when idle.
    func wakeFromTurnEnded(nowMs: Int64 = CoordinatorLedger.nowMs()) async {
        _ = try? ledger.releaseAwaitingIdle(nowMs: nowMs)
        await ingestNow(nowMs: nowMs)
        await drainIfIdle(nowMs: nowMs)
        if nowMs - lastMaintainMs >= 600_000 {
            lastMaintainMs = nowMs
            _ = try? ledger.maintain(nowMs: nowMs)
        }
    }

    // Drain due inbox items without preempting an active turn, honoring the 3/60s auto-wake cap.
    @discardableResult
    func drainIfIdle(nowMs: Int64 = CoordinatorLedger.nowMs()) async -> Bool {
        guard !draining else { return false }
        draining = true
        defer { draining = false }
        guard !(await isTurnActive()) else { return false }
        let claimed = (try? ledger.claimDueInbox(isTurnActive: false, nowMs: nowMs)) ?? []
        guard !claimed.isEmpty else {
            await scheduleNextTimer(nowMs: nowMs)
            return false
        }
        let seqs = claimed.map(\.seq)
        let autoItems = claimed.filter { $0.type != .userMessage }
        if !autoItems.isEmpty {
            let slot: (allowed: Bool, retryAtMs: Int64?) = (try? ledger.tryConsumeAutoWakeSlot(nowMs: nowMs)) ?? (true, nil)
            if !slot.allowed {
                let retry = slot.retryAtMs ?? (nowMs + 15_000)
                try? ledger.deferInbox(seqs: seqs, notBeforeMs: retry, awaitingIdle: false, nowMs: nowMs)
                await scheduleNextTimer(nowMs: nowMs)
                return false
            }
        }
        let reasons = Self.wakeReasons(for: claimed)
        let summary = Self.formatWakeSummary(claimed)
        let ok = await onWake(reasons, summary, claimed)
        if ok {
            try? ledger.finishInbox(seqs: seqs, status: .done, nowMs: CoordinatorLedger.nowMs())
        } else {
            let busy = await isTurnActive()
            let retry = CoordinatorLedger.nowMs() + CoordinatorLedger.reportBeatMs
            try? ledger.deferInbox(seqs: seqs, notBeforeMs: retry, awaitingIdle: busy, nowMs: CoordinatorLedger.nowMs())
        }
        await scheduleNextTimer()
        return ok
    }

    private func handleFactoryNotification() async {
        _ = await ingestNow()
    }

    private func handleApprovalNotification() async {
        await enqueueApprovalNotice()
    }

    // Single timer for earliest not_before_ms — zero polling!
    private func scheduleNextTimer(nowMs: Int64 = CoordinatorLedger.nowMs()) async {
        timer?.cancel()
        timer = nil
        guard started else { return }
        let busy = await isTurnActive()
        guard started, !busy else { return }
        guard let dueMs = try? ledger.nextInboxDueMs(isTurnActive: false) else { return }
        let waitMs = max(0, dueMs - nowMs)
        timer = Task { [weak self] in
            if waitMs > 0 {
                do { try await Task.sleep(for: .milliseconds(waitMs)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            await self?.drainIfIdle()
        }
    }

    static func wakeReasons(for items: [CoordinatorInboxItem]) -> [String] {
        var reasons = [String]()
        for item in items {
            let tag = switch item.type {
            case .userMessage: "user"
            case .taskEvent: "task_report"
            case .approvalEvent: "approval"
            case .mainTurnEnded: "schedule"
            }
            if !reasons.contains(tag) { reasons.append(tag) }
        }
        return reasons.isEmpty ? ["task_report"] : reasons
    }

    static func formatWakeSummary(_ items: [CoordinatorInboxItem]) -> String {
        var lines = [String]()
        for item in items {
            let data = Data(item.payloadJSON.utf8)
            let row = object(data) ?? [:]
            if item.type == .taskEvent {
                let id = row.text("task_id").isEmpty ? (item.taskID ?? "") : row.text("task_id")
                let title = row.text("title"), state = row.text("state"), project = row.text("project")
                let summary = CoordinatorPrompt.truncateReport(row.text("summary"), taskID: id)
                lines.append("- [\(id)] \(project) · \(title)（\(state)）：\(summary)")
            } else {
                let text = row.text("summary").isEmpty ? item.payloadJSON : row.text("summary")
                lines.append("- \(CoordinatorPrompt.stripStateEnvelope(text))")
            }
        }
        return "后台任务有新状态更新，请简洁汇总并说明下一步需要用户确认或关注的事项：\n" + lines.joined(separator: "\n")
    }
}
