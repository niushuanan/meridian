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

    func testReceiptIndex() throws {
        var b = Bytes()
        b.put("2026-12-15")
        b.put(UInt32(0))
        b.put(UInt32(3))
        for (thread, id) in [("alpha", "a"), ("alpha", "b"), ("beta", "c")] {
            for field in [thread, id, "", "", "", ""] { b.put(field) }
            Usage().store(&b)
        }
        let history = try History(b.frame(1, 1, 0))
        var batch: Data?
        equal(try history.received("new", "b", in: &batch), false)
        precondition(batch == nil)
        equal(try history.received("alpha", "b", in: &batch), true)
        equal(try history.received("beta", "b", in: &batch), false)
        equal(try history.received("beta", "c", in: &batch), true)
    }

    func testResponseCheckpoint() throws {
        let folder = Self.scratch.appending(path: UUID().uuidString)
        try PrivateFile.directory(folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = folder.appending(path: "usage.log"), hint = folder.appending(path: "responses.json")
        func frame(_ sequence: UInt64, _ ms: UInt64, _ id: String = "r") -> Data {
            var b = Bytes()
            let usage = Usage(sequence, 5, 3)
            Fact(thread: "thread", id: id, model: "example", turn: "", ms: ms, usage: usage).encode(&b)
            b.put(UInt8(1))
            usage.store(&b)
            Cursor().encode(&b)
            return b.frame(2, sequence, 1)
        }
        let first = frame(1, 100) + frame(2, 150, "total/5")
        let large = frame(3, 121, String(repeating: "r", count: 300_000))
        let data = first + large + frame(4, 80) + frame(5, 110, "ag/2")
        try data.write(to: log)
        var full = ResponseTail()
        try full.update(log, after: 100, checkpoint: hint)
        equal(full.rows.map(\.ms), [121, 110])
        precondition(hint.exists)
        var cold = ResponseTail()
        try cold.update(log, after: 100, checkpoint: hint)
        equal(cold.rows, full.rows)
        equal(cold.offset, data.count)
        equal(cold.sequence, 5)
        try cold.update(log, after: 90, checkpoint: hint)
        equal(cold.rows.map(\.ms), [100, 121, 110])

        let next = frame(6, 123)
        let writer = try FileHandle(forWritingTo: log)
        try writer.seekToEnd()
        try writer.write(contentsOf: next.dropLast(4))
        try cold.update(log, after: 100, checkpoint: hint)
        equal(cold.rows, full.rows)
        equal(cold.sequence, 5)
        try writer.write(contentsOf: next.suffix(4))
        try writer.close()
        try cold.update(log, after: 100, checkpoint: hint)
        equal(cold.rows.map(\.ms), [121, 110, 123])
        try (frame(1, 111) + frame(2, 112)).write(to: log, options: .atomic)
        try cold.update(log, after: 100, checkpoint: hint)
        equal(cold.rows.map(\.ms), [111, 112])
    }
}
