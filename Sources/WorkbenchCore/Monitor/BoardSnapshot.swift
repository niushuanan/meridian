import Foundation
import Instrument

package struct BoardPinEntry: Equatable, Sendable, Identifiable {
    package var id: String { pin.id }
    package var pin: BoardPin
    package var progress: Int?
    package var workState: WorkState?
    package var status: BoardPinStatus { pin.reviewStatus(workState) }

    package var deliveryLabel: String? {
        guard !pin.linkedTaskID.isEmpty else { return nil }
        if status == .verifying { return "已交付 · 待复检" }
        if status == .done { return status.label }
        guard status == .active else { return nil }
        if let workState, workState != .working { return workState.label }
        return progress.map { "处理中 \($0)%" } ?? "处理中"
    }

    // Keep source values and units intact. A short summary can supply missing metrics.
    package func labels(limit: Int) -> [String] {
        var result = [String]()
        func include(_ value: String) {
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty, !result.contains(trimmed) { result.append(trimmed) }
        }
        include(pin.environment)
        for metric in pin.metrics where result.count < limit {
            let label = metric.value + " " + metric.label
            include(label.count <= 18 || limit > 3 ? label : metric.value)
        }
        if result.count < limit {
            for part in pin.summary.split(whereSeparator: { "·，；\n".contains($0) }) where result.count < limit {
                let label = part.trimmingCharacters(in: .whitespacesAndNewlines)
                if label.count <= 18, !pin.metrics.contains(where: { label.contains($0.value) }) { include(label) }
            }
        }
        return result
    }
}

package struct BoardSnapshot: Equatable, Sendable {
    package let today, weekStart, earliestDay: String
    package var entries: [BoardPinEntry]
    package var runs: [BoardRun]
    package var seenWelcomeDay: String
    package var configuredEnvironments: [String]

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
        for entry in entries where !entry.pin.environment.isEmpty && !list.contains(entry.pin.environment) {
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

    package func verifiedCount(day: String?, environment: String) -> Int {
        entries.count { entry in
            let pin = entry.pin
            return pin.status == .done && (environment.isEmpty || pin.environment == environment)
                && includes(pin.verifiedDay.isEmpty ? pin.day : pin.verifiedDay, day: day)
        }
    }

    package func canvasEntries(day: String?, environment: String, includeDeclined: Bool = false) -> [BoardPinEntry] {
        entries.filter { entry in
            let pin = entry.pin
            return (includeDeclined || entry.status != .declined) && (environment.isEmpty || pin.environment == environment)
                && includes(pin.day, day: day)
        }
    }

    package func inspection(day: String?, environment: String, now: Date = Date()) -> BoardRun? {
        var latest: BoardRun?
        var failure: BoardRun?
        var completed = [String: [String]]()
        // A retry only supersedes earlier runs for the environments it covered on that day.
        for run in runs where includes(run.day, day: day) {
            guard environment.isEmpty || run.environments.contains(environment) else { continue }
            let targets = environment.isEmpty ? run.environments : [environment]
            if run.status == "done" {
                completed[run.day, default: []].append(contentsOf: run.environments)
            } else {
                guard targets.isEmpty || targets.contains(where: { completed[run.day]?.contains($0) != true }) else { continue }
                if run.status == "running" {
                    guard now.timeIntervalSince(run.startedAt) <= 4 * 3600 else { continue }
                    return failure ?? run
                }
                if run.status == "failed", failure == nil { failure = run }
            }
            if latest == nil { latest = run }
        }
        return failure ?? latest
    }
}
