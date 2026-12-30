import Foundation
import Instrument

package struct BoardPinEntry: Equatable, Sendable, Identifiable {
    package var id: String { pin.id }
    package var pin: BoardPin
    package var progress: Int?
    package var completed = false
    package var status: BoardPinStatus { completed ? .done : pin.status }

    package var deliveryLabel: String? {
        guard !pin.linkedTaskID.isEmpty, status == .active || status == .done else { return nil }
        if status == .done { return "已完成" }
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
    package let today, weekStart: String
    package var entries: [BoardPinEntry]
    package var runs: [BoardRun]
    package var seenWelcomeDay: String
    package let configuredEnvironments: [String]

    package init(pins: [BoardPin], runs: [BoardRun], latest: [WorkEvent] = [],
                 seenWelcomeDay: String = "", configuredEnvironments: [String] = [],
                 now: Date = Date()) {
        today = BoardClock.dayKey(now)
        weekStart = BoardClock.shifted(today, by: -6)
        self.runs = runs
        self.seenWelcomeDay = seenWelcomeDay
        self.configuredEnvironments = configuredEnvironments
        // Updating a position changes the ledger timestamp, never the layout order.
        entries = pins.sorted {
            if $0.day != $1.day { return $0.day > $1.day }
            if $0.createdAt != $1.createdAt { return $0.createdAt < $1.createdAt }
            return $0.id < $1.id
        }.map { pin in
            let event = pin.linkedTaskID.isEmpty ? nil : latest.first { $0.taskID == pin.linkedTaskID }
            return BoardPinEntry(pin: pin, progress: event?.progress, completed: event?.state == .done)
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

    package func recentDays(including selected: String) -> [String] {
        let first = min(selected, BoardClock.shifted(today, by: -4))
        return (0..<5).map { BoardClock.shifted(first, by: $0) }
    }

    package func canvasEntries(day: String?, environment: String) -> [BoardPinEntry] {
        entries.filter { entry in
            let pin = entry.pin
            guard entry.status != .declined, environment.isEmpty || pin.environment == environment else { return false }
            if let day { return pin.day == day }
            return pin.day >= weekStart && pin.day <= today
        }
    }
}
