import Foundation
import Instrument

package struct BoardFlowLink: Equatable, Sendable {
    package let taskID, stageLabel, statusLine: String
    package let progress: Int
    package let done: Bool
    package let sources: [WorkSource]
}

package struct BoardDayTab: Equatable, Sendable, Identifiable {
    package var id: String { day }
    package let day, label: String
    package let unreadCount, totalCount: Int
}

package struct BoardPinEntry: Equatable, Sendable, Identifiable {
    package var id: String { pin.id }
    package let pin: BoardPin
    package let ageDays: Int
    package let flow: BoardFlowLink?
    package var faded: Bool { pin.status == .unread && ageDays >= 2 }
    package var settled: Bool { pin.status == .unread && ageDays >= 7 }
    package var effectiveStatus: BoardPinStatus {
        if let flow, flow.done { return .done }
        return pin.status
    }
}

package struct BoardSnapshot: Equatable, Sendable {
    package let today: String
    package let entries: [BoardPinEntry]
    package let runs: [BoardRun]
    package let seenWelcomeDay: String
    package let configuredEnvironments: [String]
    package let unreadCount: Int

    package init(pins: [BoardPin], runs: [BoardRun], workItems: [WorkItem],
                 seenWelcomeDay: String = "", configuredEnvironments: [String] = ["线上主站", "客户集群"],
                 now: Date = Date()) {
        let day = BoardClock.dayKey(now)
        today = day
        self.runs = runs
        self.seenWelcomeDay = seenWelcomeDay
        self.configuredEnvironments = configuredEnvironments
        let built: [BoardPinEntry] = pins.map { pin in
            let age = BoardClock.daysBetween(pin.day, and: day)
            let linked = pin.linkedTaskID.isEmpty ? nil : workItems.first { $0.id == pin.linkedTaskID }
            let flow = linked.map { item in
                let latest = item.latest
                let line: String
                if item.state == .done { line = "已合入上线" }
                else if latest.stage == .verify { line = "测试站实测 \(latest.progress)%" }
                else if latest.client == .codex { line = "Codex 开发中 \(latest.progress)%" }
                else { line = "\(latest.client.name) · \(latest.stage.label) \(latest.progress)%" }
                return BoardFlowLink(taskID: item.id, stageLabel: latest.stage.label, statusLine: line,
                                     progress: latest.progress, done: item.state == .done, sources: item.sources)
            }
            return BoardPinEntry(pin: pin, ageDays: age, flow: flow)
        }
        entries = built
        unreadCount = built.count { $0.effectiveStatus == .unread && !$0.settled }
    }

    package var unreadToday: [BoardPinEntry] {
        entries.filter { $0.pin.day == today && $0.effectiveStatus == .unread }
    }

    package var shouldShowWelcome: Bool {
        !unreadToday.isEmpty && seenWelcomeDay != today
    }

    package var activeRuns: [BoardRun] {
        runs.filter { $0.status == "running" }
    }

    package var environments: [String] {
        var list = configuredEnvironments
        for entry in entries where !list.contains(entry.pin.environment) {
            list.append(entry.pin.environment)
        }
        return list
    }

    package func recentDays(count: Int = 5, now: Date = Date()) -> [BoardDayTab] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = BoardClock.zone
        return (0..<count).reversed().compactMap { offset in
            guard let date = cal.date(byAdding: .day, value: -offset, to: now) else { return nil }
            let day = BoardClock.dayKey(date)
            let dayEntries = entries.filter { $0.pin.day == day }
            let unread = dayEntries.count { $0.effectiveStatus == .unread }
            return BoardDayTab(day: day, label: BoardClock.shortLabel(day, today: today),
                               unreadCount: unread, totalCount: dayEntries.count)
        }
    }

    package func canvasEntries(day: String?, panorama: Bool, kind: BoardPinKind?, environment: String?) -> [BoardPinEntry] {
        entries.filter { item in
            if let kind, item.pin.kind != kind { return false }
            if let environment, !environment.isEmpty, item.pin.environment != environment { return false }
            if panorama {
                return item.ageDays <= 6 && (item.effectiveStatus != .done || item.ageDays <= 1)
            }
            let target = day ?? today
            return item.pin.day == target
        }
    }

    package var completedArchive: [BoardPinEntry] {
        entries.filter { $0.effectiveStatus == .done }
    }

    package var fadedArchive: [BoardPinEntry] {
        entries.filter { $0.effectiveStatus == .unread && $0.ageDays >= 2 }
    }

    package var declinedArchive: [BoardPinEntry] {
        entries.filter { $0.effectiveStatus == .declined }
    }

    package var lastCompletedRun: BoardRun? {
        runs.first { $0.status == "done" }
    }
}
