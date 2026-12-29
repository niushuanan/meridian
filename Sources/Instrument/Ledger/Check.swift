import Foundation

public enum Check {
    public static func replay(_ source:URL) throws {
        let clock = DispatchTime.now().uptimeNanoseconds
        let data = try Data(contentsOf:source.appending(path:"index.bin"),options:.alwaysMapped)
        var checkpoint = try LedgerIndex.read(data)
        let ms = Double(DispatchTime.now().uptimeNanoseconds-clock)/1e6
        let end = checkpoint.logEnd, seq = checkpoint.seq
        let begin = DispatchTime.now().uptimeNanoseconds
        let log = try Data(contentsOf:source.appending(path:"usage.log"),options:.alwaysMapped)
        try checkpoint.replay(log)
        let tailMS = Double(DispatchTime.now().uptimeNanoseconds-begin)/1e6
        let history = try History(Data(contentsOf:source.appending(path:"history.bin"),options:.alwaysMapped))
        var rebuilt = LedgerIndex(days:history.days)
        var records = [(key:(String,String),off:Int)]()
        let collect: (Fact,Int)->Void = { records.append(($0.key,$1)) }
        try rebuilt.replay(log,identity:collect)
        records.sort { $0.key < $1.key }
        let indexed = records.lazy.filter { $0.off < end }.map(\.off)
        try require(checkpoint.days == rebuilt.days && checkpoint.cursors == rebuilt.cursors
                    && checkpoint.logEnd == rebuilt.logEnd && checkpoint.seq == rebuilt.seq
                    && checkpoint.offsets.elementsEqual(indexed),"Ledger replay diverged")
        try report(history)
        print("tail_bytes=\(checkpoint.logEnd-end) batches=\(checkpoint.seq-seq) tail_ms=\(tailMS) seq=\(checkpoint.seq)")
        print("replay total=\(checkpoint.total) events=\(records.count) index=\(data.count) cold_ms=\(ms) drift=0")
    }
    // Independent verification: decode complete Facts through the exact frame observed by the dashboard.
    package static func responses(_ root: URL, snapshot: TokenSnapshot, day: Int) throws -> UInt64 {
        let url = root.appending(path: "usage.log")
        if !url.exists && snapshot.log.offset == 0 { return 0 }
        var b = Bytes(data: try Data(contentsOf: url, options: .alwaysMapped))
        let rows = snapshot.increments.filter { $0.day == day }
        let through = snapshot.days.first { $0.date == snapshot.today }?.observedThrough ?? 0
        var count = 0, ignored: UInt64 = 0
        while b.pos < snapshot.log.offset, let frame = try b.header(2) {
            for _ in 0..<frame.rows {
                let fact = try Fact.read(&b)
                guard try b.read(UInt8.self) != 0 else { continue }
                let billed = try Usage(from: &b)
                guard Int(fact.ms / 1000 + 28800) / 86400 == day, fact.ms > through else { continue }
                if fact.isFallback { ignored += billed.processed; continue }
                let client = fact.isAG ? "antigravity-extension" : "codex"
                try require(count < rows.count && rows[count].ms == fact.ms && rows[count].model == fact.model &&
                            rows[count].client == client && rows[count].usage == billed, "真实响应与增量记录不一致")
                count += 1
            }
            b.pos = frame.end + 16
        }
        try require(count == rows.count && b.pos == snapshot.log.offset, "增量记录数量或读取位置不一致")
        return ignored
    }

    static func report(_ h: History) throws {
        var names = [String](), dates = [String](), locked = [String]()
        for d in h.days {
            if !names.contains(d.client) { names.append(d.client) }
            if dates.last != d.date { dates.append(d.date) }
            if d.locked && locked.last != d.date { locked.append(d.date) }
        }
        print("days=\(dates.count) locked=\(locked.count) clients=\(names.count) receipts=\(h.receiptCount) cutoff_ms=\(h.cutoff)")
        for name in names {
            print(name,h.days.filter { $0.client == name }.reduce(UInt64(0)) { $0+$1.tokens })
        }
        let total = h.days.reduce(UInt64(0)) { $0+$1.tokens }
        print("history=\(total) calls=\(h.days.reduce(UInt64(0)) { $0+$1.calls }) bytes=\(h.image.count)")
    }
    public static func history() throws {
        let a = try History(History.build()), b = try History(History.build())
        try require(a.days == b.days && a.image.elementsEqual(b.image),"Repeat migration differs")
        try report(a)
        print("Repeat import · exact bytes")
    }
}
