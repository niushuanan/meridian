import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testWindows(_ request: WorkUpdate) throws {
        let now = Date(timeIntervalSince1970: 1_798_170_120)
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        let day = DigestWindow(.day, now: now, timeZone: zone)
        equal(day.key, "day-2026-12-25")
        equal(day.shifted(by: -1).end, day.start)
        equal(DigestWindow(.week, now: now, timeZone: zone).stamp(
            DigestWindow(.week, now: now, timeZone: zone).start), "12/21")
        equal(DigestWindow(.month, now: now, offset: -1, timeZone: zone).key, "month-2026-11")
        let firstDay = Calendar(identifier: .iso8601).date(byAdding: .day, value: -2, to: now)!
        equal(DigestWindow.minimumOffset(.day, now: now, earliest: nil, timeZone: zone), 0)
        equal(DigestWindow.minimumOffset(.day, now: now, earliest: firstDay, timeZone: zone), -2)
        equal(DigestWindow.minimumOffset(.week, now: now, earliest: firstDay, timeZone: zone), 0)
        equal(DigestWindow.minimumOffset(.month, now: now, earliest: firstDay, timeZone: zone), 0)
        equal(day.canRetreat(earliest: nil), false)
        equal(day.canRetreat(earliest: firstDay), true)
        equal(day.shifted(by: -2).canRetreat(earliest: firstDay), false)
        var question = request
        question.state = .needsYou
        question.ask = "试点门店定下来了吗？"
        let before = try question.event(after: [], at: day.start.addingTimeInterval(-600))
        var done = WorkUpdate()
        done.state = .done
        done.client = .codex
        done.conversation = "C-22"
        done.rework = true
        done.deliverable = "试点清单"
        let after = try done.event(after: [before], at: day.start)
        let older = try done.event(after: [request.event(after: [], at: now.addingTimeInterval(-9 * 86400))],
                                   at: now.addingTimeInterval(-8 * 86400))
        let other = try request.event(after: [], at: now.addingTimeInterval(-4200))
        done.rework = false
        let book = FactorySnapshot([[before, after], [older], [other, try done.event(after: [other], at: now)]])
        let yesterday = book.summary(day.shifted(by: -1), project: "")
        equal(yesterday.first?.state, .needsYou)
        equal(yesterday.first?.deliverable, "")
        equal(yesterday.first?.visits.last?.seconds(at: day.shifted(by: -1).end), 600)
        equal(yesterday.first?.sources.map(\.client), [.antigravity])
        let today = book.summary(day, project: request.project!)
        equal(today.count, 2)
        equal(today.last?.sources.map(\.client), [.codex, .antigravity])
        equal(today.last?.events.count, 1)
        equal(today.last?.started, before.date)
        equal(today.last?.elapsed, 600)
        equal(book.recent(.rolling(hours: 1, now: now), project: "").count, 1)
        equal(book.recent(.rolling(hours: 3, now: now), project: "").count, 2)
        let stats = FactoryStats(book.tasks, now: now)
        equal(stats.completed, 2)
        equal(stats.previous, 1)
        equal(stats.change, 1)
        equal(stats.reworkRate, 0.5)
        equal(stats.averageSeconds, 2400)
        equal(stats.needsYou, 0)
    }
}
