import Foundation

package struct Locked: Decodable, Sendable {
    package struct Recovery: Decodable { package let estimatedDates, affectedDates: [String]? }
    package struct Day: Decodable {
        package struct Totals: Decodable { package let processedTokens: UInt64 }
        package struct Line: Decodable {
            package struct Counts: Decodable {
                package let input, output, cacheRead, cacheWrite: UInt64
                package let reasoning: UInt64?
                package var usage: Usage { Usage(input, output, cacheRead, cacheWrite, reasoning ?? 0) }
            }
            package let client, modelId: String
            package let providerId: String?
            package let tokens: Counts
            package let messages: UInt64
            package let cost: Decimal?
        }
        package let date: String, totals: Totals, clients: [Line]
    }
    package let lockedThrough: String, contributions: [Day]
    package let builtinRecoveries: [Recovery]?
}
package typealias HourKey = Hourly.Key
package struct Hourly: Decodable, Sendable {
    package struct Stat: Decodable {
        package let tokens: UInt64, calls: UInt64?
        package let cacheTokens, outputTokens: UInt64?
        package let cost: Double?
        package var usage: Usage {
            let cache = min(tokens, cacheTokens ?? 0)
            let output = min(tokens - cache, outputTokens ?? 0)
            return Usage(tokens - cache - output, output, cache)
        }
        func store(_ b: inout Bytes) {
            b.put(tokens); b.put(calls ?? UInt64.max); b.put(cacheTokens ?? UInt64.max); b.put(outputTokens ?? UInt64.max)
            b.put((cost ?? 0).bitPattern)
        }
    }
    package struct Key: CodingKey {
        package let stringValue: String
        package var intValue: Int? { nil }
        package init?(intValue: Int) { return nil }
        package init(stringValue: String) { self.stringValue = stringValue }
    }
    package struct Day: Decodable {
        package struct Client {
            package let name: String, sum: Stat, hours: [Stat]
        }
        package let date: String, clients: [Client], estimated: Bool
        package let complete: [String: Bool]?, observedThrough: UInt64?
        package init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: Key.self)
            date = try c.decode(String.self, forKey: Key(stringValue: "date"))
            estimated = try c.decodeIfPresent(Bool.self, forKey: Key(stringValue: "estimated")) ?? false
            complete = try c.decodeIfPresent([String: Bool].self, forKey: Key(stringValue:"complete"))
            observedThrough = try c.decodeIfPresent(UInt64.self, forKey: Key(stringValue:"observedThrough"))
            let sums = try c.nestedContainer(keyedBy: Key.self, forKey: Key(stringValue:"totals"))
            let bins = try c.nestedContainer(keyedBy: Key.self, forKey: Key(stringValue:"hours"))
            clients = try bins.allKeys.sorted { $0.stringValue < $1.stringValue }.map { k in
                let hours = try bins.decode([Stat].self,forKey:k)
                let total = try sums.decodeIfPresent(Stat.self,forKey:k)
                let sum = total ?? Stat(tokens:hours.reduce(0){$0+$1.tokens},calls:hours.reduce(0){$0+($1.calls ?? 0)},
                                         cacheTokens:hours.reduce(0){$0+($1.cacheTokens ?? 0)},
                                         outputTokens:hours.reduce(0){$0+($1.outputTokens ?? 0)},cost:nil)
                return Client(name:k.stringValue,sum:sum,hours:hours)
            }
        }
    }
    package let timeZone: String, updatedAt: UInt64, days: [Day], clients: [String]
}

package struct DayTotal: Equatable {
    package var date: String, client: String
    package var tokens: UInt64 = 0, calls: UInt64 = 0, cached: UInt64 = 0
    package var locked = false, estimated = false
    // Keep historical buckets as slices of the mapped index. Data detaches on mutation.
    private static let empty = Data(count:24*8)
    var hours = DayTotal.empty
    func hourly(_ hour:Int) -> UInt64 {
        hours.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:hour*8,as:UInt64.self) }
    }
    var order: (String,String) { (date,client) }
    var key: String { date + "/" + client }
    mutating func add(_ u: Usage, hour: Int) {
        tokens += u.processed; calls += 1; cached += u.cache
        let count = hourly(hour)+u.processed
        hours.withUnsafeMutableBytes { $0.storeBytes(of:count,toByteOffset:hour*8,as:UInt64.self) }
    }
    func encode(_ b: inout Bytes) {
        b.put(date); b.put(client); b.put(tokens); b.put(calls); b.put(cached)
        b.put(UInt8(locked ? 1:0)); b.put(UInt8(estimated ? 1:0))
        b.data.append(hours)
    }
    static func read(_ b: inout Bytes) throws -> Self {
        var r = try Self(date:b.string(),client:b.string(),tokens:b.read(),calls:b.read(),cached:b.read(),
                         locked:b.read(UInt8.self) != 0,estimated:b.read(UInt8.self) != 0)
        let end = b.pos+24*8
        try require(end <= b.data.count,"Incomplete hourly buckets")
        r.hours = b.data[b.pos..<end]
        b.pos = end
        return r
    }
}

package struct History {
    package let days: [DayTotal], cutoff: UInt64, receiptCount: Int, lockedThrough: String
    package let image: Data
    private let receipts: [String: [Int]]
    package let details:Range<Int>
    private let file:URL?

    package static func empty() -> Data {
        var bytes = Bytes()
        bytes.put("1970-01-01")
        bytes.put(UInt32(0))
        bytes.put(UInt32(0))
        return bytes.frame(1, 0, 0)
    }

    static func build() throws -> Data {
        let report = home.appending(path: ".codex/tokscale-token-report/locked-history.json")
        let hours = home.appending(path: ".dsh/token-overview/hourly-history.json")
        guard report.exists, hours.exists, Input.receipts.url.exists else { return empty() }
        let locked = try report.decode(Locked.self)
        let old = try hours.decode(Hourly.self)
        try require(old.timeZone == "Asia/Shanghai", "Expected Asia/Shanghai")
        let baseline = locked.contributions.sorted { $0.date < $1.date }
        let estimated = locked.builtinRecoveries?.flatMap { $0.estimatedDates ?? [] } ?? []
        var b = Bytes(), details = Bytes(), count = 0, matched = 0
        b.put(locked.lockedThrough)
        var previous = ""
        for d in old.days.sorted(by: { $0.date < $1.date }) {
            try require(previous < d.date, "Duplicate day \(d.date)")
            previous = d.date
            let i = baseline.lower { $0.date < d.date }
            let lock = i < baseline.count && baseline[i].date == d.date ? baseline[i] : nil
            if let lock {
                matched += 1
                try require(lock.date <= locked.lockedThrough && lock.clients.reduce(UInt64(0)) { $0+$1.tokens.usage.processed } == lock.totals.processedTokens,
                            "Locked breakdown differs on \(d.date)")
            }
            try require(d.clients.count == old.clients.count, "Incomplete clients \(d.date)")
            for c in d.clients {
                let lines = lock?.clients.filter { $0.client == c.name } ?? []
                let tok = lines.reduce(UInt64(0)) { $0 + $1.tokens.usage.processed }
                try require(lock == nil || tok == c.sum.tokens, "Coverage mismatch \(d.date) · \(c.name) · \(tok) / \(c.sum.tokens)")
                let h = c.hours.map(\.tokens)
                try require(h.count == 24 || (h.isEmpty && c.sum.tokens == 0), "Invalid hours \(d.date) · \(c.name)")
                let r = DayTotal(date:d.date,client:c.name,tokens:lock != nil ? tok : c.sum.tokens,
                                 calls:lock != nil ? lines.reduce(0) { $0+$1.messages } : c.sum.calls ?? 0,cached:c.sum.cacheTokens ?? 0,locked:lock != nil,
                                 estimated:d.estimated || estimated.contains(d.date),
                                 hours:h.isEmpty ? Data(count:24*8) : h.withUnsafeBytes { Data($0) })
                r.encode(&b); count += 1
                details.put(UInt32(lines.count))
                for l in lines {
                    details.put(l.modelId); details.put(l.providerId ?? ""); l.tokens.usage.store(&details)
                    details.put(l.messages); details.put(NSDecimalNumber(decimal: l.cost ?? 0).doubleValue.bitPattern)
                }
                c.sum.store(&details)
                details.put(UInt32(c.hours.count))
                for hour in c.hours { hour.store(&details) }
            }
        }
        try require(baseline.count == matched, "Missing locked days")
        b.put(UInt32(details.data.count)); b.data.append(details.data)
        var receipts = Bytes(), n: UInt32 = 0
        try Database(.receipts).query("""
            SELECT thread,response,parent,stamp,day,model,input,cache_read,output,reasoning,pre_context_compaction
            FROM receipts ORDER BY thread,response
            """) { s in
            for i: Int32 in 0...5 { receipts.put(s.text(i)) }
            for i: Int32 in 6...10 { receipts.put(s.number(i)) }
            n += 1
        }
        b.put(n); b.data.append(receipts.data)
        return b.frame(1,old.updatedAt,count)
    }

    package init(_ image: Data,readDays:Bool = true,file:URL? = nil) throws {
        self.file = file
        self.image = file == nil ? image:Data()
        var b = Bytes(data:image)
        guard let header = try b.header(1), header.end+16 == image.count else { throw Problem("Invalid history") }
        cutoff = header.seq; lockedThrough = try b.string()
        if readDays {
            days = try (0..<header.rows).map { _ in try DayTotal.read(&b) }
        } else {
            days = []
            for _ in 0..<header.rows {
                for _ in 0..<2 { let n = try b.count(); b.pos += n }
                b.pos += (3+24)*8+2
            }
        }
        let length = try b.count()
        details = b.pos..<(b.pos+length)
        b.pos += length
        receiptCount = try b.count()
        // Receipts are ordered by thread, then response. New threads never need a second mapping.
        var receipts = [String: [Int]]()
        for _ in 0..<receiptCount {
            let thread = try b.string()
            receipts[thread, default: []].append(b.pos)
            for _ in 0..<5 { let n = try b.count(); b.pos += n }
            b.pos += 40
        }
        self.receipts = receipts
        try require(b.pos == header.end, "Invalid receipt range")
    }
    func received(_ thread: String, _ id: String, in batch:inout Data?) throws -> Bool {
        guard let offsets = receipts[thread] else { return false }
        if batch == nil {
            batch = try file.map { try Data(contentsOf:$0,options:.alwaysMapped) } ?? image
        }
        guard let batch else { throw Problem("Missing receipts") }
        var lo = 0, hi = offsets.count
        while lo < hi {
            let m = (lo+hi)/2
            var b = Bytes(data:batch,pos:offsets[m])
            let response = try b.string()
            if response == id { return true }
            if response < id { lo = m+1 } else { hi = m }
        }
        return false
    }
}
