import Foundation
import Instrument

package struct BoardPinEntry: Equatable, Sendable, Identifiable {
    package var id: String { pin.id }
    package var pin: BoardPin
    package var progress: Int?
    package var workState: WorkState?
    package var recovery: BoardRecovery?
    package var status: BoardPinStatus { pin.reviewStatus(workState) }

    package var deliveryLabel: String? {
        if let recovery { return recovery.label }
        guard !pin.linkedTaskID.isEmpty else { return nil }
        if status == .verifying { return "已交付 · 待复检" }
        if status == .done { return status.label }
        guard status == .active else { return nil }
        if let workState, workState != .working { return workState.label }
        return progress.map { "处理中 \($0)%" } ?? "处理中"
    }

    package func signal(limit: Int) -> String {
        let values = pin.metrics.prefix(limit).map { $0.value + " " + $0.label }
        return values.isEmpty ? (pin.summary.isEmpty ? pin.evidence : pin.summary) : values.joined(separator: " · ")
    }
}

package struct BoardSnapshot: Equatable, Sendable {
    package let today, weekStart, earliestDay: String
    package var entries: [BoardPinEntry]
    package var runs: [BoardRun]
    package var seenWelcomeDay: String
    package var configuredEnvironments: [String]
    private var workers = [pid_t]()

    package var workerExited: Bool { workers.contains { kill($0, 0) != 0 && errno == ESRCH } }

    package mutating func loadRecovery(from ledger: FactoryLedger) throws {
        let linked = entries.indices.filter {
            !entries[$0].pin.linkedTaskID.isEmpty && (entries[$0].status == .active || entries[$0].status == .unread)
        }
        guard !linked.isEmpty else { return }
        try ledger.inspect { db in
            for i in linked {
                let pin = entries[i].pin
                guard let run = try db.boardRun(pin.id, task: pin.linkedTaskID), run.status.active else { continue }
                if let pid = try db.liveHost(run.id) { workers.append(pid) }
                else {
                    let job = try DispatchOutbox.interrupted(db, rootID: run.id)
                    entries[i].recovery = try BoardRecovery(db, root: run, job: job)
                }
            }
        }
    }

    package init(pins: [BoardPin], runs: [BoardRun], latest: [WorkEvent] = [],
                 seenWelcomeDay: String = "", configuredEnvironments: [String] = WorkbenchConfig.current.monitor.environments,
                 earliestDay: String? = nil, now: Date = Date()) {
        let current = BoardClock.dayKey(now)
        today = current
        weekStart = BoardClock.shifted(current, by: -6)
        let first = ([earliestDay].compactMap { $0 } + pins.map(\.day) + runs.map(\.day))
            .filter { !$0.isEmpty }.min()
        self.earliestDay = first.map { min($0, current) } ?? current
        self.runs = runs.sorted { $0.startedAt > $1.startedAt }
        self.seenWelcomeDay = seenWelcomeDay
        self.configuredEnvironments = configuredEnvironments
        // Delivery updates must not reorder a review in progress.
        entries = pins.sorted {
            if $0.day != $1.day { return $0.day > $1.day }
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id < $1.id
        }.map { pin in
            let event = pin.linkedTaskID.isEmpty ? nil : latest.first { $0.taskID == pin.linkedTaskID }
            return BoardPinEntry(pin: pin, progress: event?.progress, workState: event?.state)
        }
    }

    package var unreadCount: Int {
        entries.count { $0.status == .unread && $0.pin.day >= weekStart }
    }

    package var shouldShowWelcome: Bool {
        seenWelcomeDay != today && entries.contains { $0.pin.day == today && $0.status == .unread }
    }

    package var environments: [String] {
        var list = configuredEnvironments
        for entry in entries where entry.status != .declined && !entry.pin.environment.isEmpty && !list.contains(entry.pin.environment) {
            list.append(entry.pin.environment)
        }
        return list
    }

    package var hasHistory: Bool { earliestDay < today }

    package var historyDays: [String] {
        var result = [today]
        var cursor = today
        while cursor > earliestDay, result.count < 366 {
            let previous = BoardClock.shifted(cursor, by: -1)
            if previous >= cursor { break }
            result.append(previous)
            cursor = previous
        }
        return result
    }

    private func includes(_ date: String, day: String?) -> Bool {
        if let day { return date == day }
        return date >= weekStart && date <= today
    }

    package func coverage(day: String?, environment: String) -> Int {
        var names = [String]()
        for run in runs where run.status == "done" && includes(run.day, day: day) {
            for name in run.environments where !names.contains(name) { names.append(name) }
        }
        for entry in entries where includes(entry.pin.day, day: day) && !entry.pin.environment.isEmpty {
            if !names.contains(entry.pin.environment) { names.append(entry.pin.environment) }
        }
        return environment.isEmpty ? names.count : (names.contains(environment) ? 1 : 0)
    }

    package func verifiedCount(day: String?, environment: String) -> Int {
        entries.count { entry in
            let pin = entry.pin
            return pin.status == .done && (environment.isEmpty || pin.environment == environment)
                && includes(pin.verifiedDay.isEmpty ? pin.day : pin.verifiedDay, day: day)
        }
    }

    package func canvasEntries(day: String?, environment: String) -> [BoardPinEntry] {
        entries.filter { entry in
            let pin = entry.pin
            return entry.status != .declined && (environment.isEmpty || pin.environment == environment)
                && includes(pin.day, day: day)
        }
    }

    package func inspection(day: String?, environment: String, now: Date = Date()) -> BoardRun? {
        var latest: BoardRun?
        var failure: BoardRun?
        var completed = [String: [String: [String]]]()
        // A retry supersedes only the time windows it covered for each environment on that day.
        for run in runs where includes(run.day, day: day) {
            guard environment.isEmpty || run.environments.contains(environment) else { continue }
            let targets = environment.isEmpty ? run.environments : [environment]
            let windows = run.windows.isEmpty ? [BoardRun.yesterday] : run.windows
            if run.status == "done" {
                for name in targets { completed[run.day, default: [:]][name, default: []].append(contentsOf: windows) }
            } else {
                let pending = targets.filter { name in
                    let covered = completed[run.day]?[name] ?? []
                    return !windows.allSatisfy(covered.contains)
                }
                guard targets.isEmpty || !pending.isEmpty else { continue }
                var remaining = run
                remaining.environments = pending
                if run.status == "running" {
                    guard now.timeIntervalSince(run.startedAt) <= 4 * 3600 else { continue }
                    return failure ?? remaining
                }
                if run.status == "failed", failure == nil { failure = remaining }
            }
            if latest == nil { latest = run }
        }
        return failure ?? latest
    }
}
