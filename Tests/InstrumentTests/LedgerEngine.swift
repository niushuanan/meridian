import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testCalendarMath() throws {
        for (date, span) in [("1969-12-31", 31), ("2000-01-31", 29), ("2024-02-29", 29),
                             ("2026-04-30", 30), ("2026-12-29", 31), ("2100-01-31", 28)] {
            let day = try LedgerAnalytics.number(date)
            equal(LocalDay.string(day), date)
            equal(LocalDay.monthSpan(day), span)
        }
        let start = try LocalDay.milliseconds("2024-03-01T00:00:00Z")
        equal(start, 1_709_251_200_000)
        equal(try LocalDay.milliseconds("2024-03-01T08:00:00.125+08:00"), start + 125)
        equal(try LocalDay.milliseconds("2024-02-29T18:30:00.125678-05:30"), start + 126)
        equal(try LocalDay.milliseconds("2024-02-29T23:59:59.9999Z"), start)
        do { _ = try LocalDay.milliseconds("2026-02-29T08:00:00Z"); preconditionFailure() } catch is Problem {}
    }
}
