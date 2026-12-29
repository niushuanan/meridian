import Foundation

struct OffsetView: RandomAccessCollection {
    let bytes: Data
    let startIndex = 0
    var endIndex: Int { bytes.count/8 }
    init(_ bytes: Data = Data()) { self.bytes = bytes }
    subscript(i: Int) -> Int {
        bytes.withUnsafeBytes { $0.loadUnaligned(fromByteOffset:8*i,as:Int.self) }
    }
}

struct LedgerIndex {
    var logEnd: UInt64 = 0, seq: UInt64 = 0
    var offsets = OffsetView()
    var cursors = [Cursor]()
    var days = [DayTotal]()
    var codexCount = 0
    var total: UInt64 { days.reduce(0){$0+$1.tokens} }
    func checkpoint(_ thread:String) -> Int64 {
        let value = cursor("codex/"+thread).lastIndex
        guard value < 0 else { return value }
        // A continuation can contain only session metadata. Filenames sort by start time.
        let start = cursors.lower { $0.path < "part/" }
        for c in cursors[start...].reversed() where c.path.hasPrefix("part/") && c.lastIndex >= 0 {
            if Rollout.thread(URL(fileURLWithPath:c.path)) == thread { return c.lastIndex }
        }
        return value
    }
    func highWater(_ thread:String,initial:Counter) -> Counter {
        var highest = initial
        let current = cursor("codex/"+thread).counter
        if current.sum.processed > highest.sum.processed { highest = current }
        let start = cursors.lower { $0.path < "part/" }
        for c in cursors[start...] {
            if !c.path.hasPrefix("part/") { break }
            if c.counter.sum.processed > highest.sum.processed && Rollout.thread(URL(fileURLWithPath:c.path)) == thread {
                highest = c.counter
            }
        }
        return highest
    }
    func cursor(_ path: String) -> Cursor {
        let i = cursors.lower { $0.path < path }
        return i < cursors.count && cursors[i].path == path ? cursors[i] : Cursor(path:path)
    }
    mutating func set(_ cursor: Cursor) {
        let i = cursors.lower { $0.path < cursor.path }
        if i < cursors.count && cursors[i].path == cursor.path { cursors[i] = cursor }
        else { cursors.insert(cursor,at:i) }
    }
    func metadata() -> Data {
        var b = Bytes()
        b.put(logEnd); b.put(UInt32(codexCount))
        b.put(UInt32(days.count)); for d in days { d.encode(&b) }
        b.put(UInt32(cursors.count)); for c in cursors { c.encode(&b) }
        // The two reserved tables remain empty in the v1 index format.
        b.put(UInt32(0)); b.put(UInt32(0))
        return b.data
    }
    static func read(_ data: Data) throws -> Self {
        var b = Bytes(data:data)
        guard let h = try b.header(3), h.end+16 == data.count else { throw Problem("Invalid index") }
        var x = Self(logEnd:try b.read(),seq:h.seq)
        x.codexCount = try b.count()
        let days = try b.count()
        x.days.reserveCapacity(days)
        for _ in 0..<days { x.days.append(try DayTotal.read(&b)) }
        let cursors = try b.count()
        x.cursors.reserveCapacity(cursors)
        for _ in 0..<cursors { x.cursors.append(try Cursor.read(&b)) }
        let start = h.end-h.rows*8
        try require(start >= b.pos,"Invalid identity index")
        x.offsets = OffsetView(data[start..<h.end])
        return x
    }

    // Both processes consume the billed deltas in committed frames. Only the writer needs new identity offsets.
    mutating func replay(_ log:Data, through sequence:UInt64 = .max, identity:((Fact,Int)->Void)? = nil) throws {
        try require(logEnd <= log.count,"Missing ledger records")
        var b = Bytes(data:log,pos:Int(logEnd))
        var lastDay = -1, day = "", row = -1
        while seq < sequence, let h = try b.header(2) {
            try require(h.seq == seq+1,"Invalid batch order")
            for _ in 0..<h.rows {
                let pos = b.pos, f = try Fact.read(&b)
                identity?(f,pos)
                guard try b.read(UInt8.self) != 0 else { continue }
                let u = try Usage(from:&b)
                let time = Int(f.ms/1000)+28800
                let client = f.isAG ? "antigravity-extension" : "codex"
                if lastDay != time/86400 || days[row].client != client {
                    lastDay = time/86400
                    day = LocalDay.string(lastDay)
                    row = days.lower { $0.order < (day,client) }
                    if row == days.count || days[row].order != (day,client) {
                        days.insert(DayTotal(date:day,client:client),at:row)
                    }
                }
                if !days[row].locked { days[row].add(u,hour:(time/3600)%24) }
            }
            set(try Cursor.read(&b))
            try require(b.pos == h.end,"Inconsistent batch size")
            b.pos += 16; seq = h.seq; logEnd = UInt64(b.pos)
        }
    }
    func snapshot(now: Date = Date()) -> LedgerPulse {
        let day = LocalDay.string(Int(now.timeIntervalSince1970 + 28800) / 86400)
        var pulse = LedgerPulse()
        pulse.isReady = true
        pulse.day = day
        pulse.sequence = seq
        pulse.lastDate = days.last?.date ?? ""
        for item in days.reversed() {
            if item.date < day { break }
            if item.date == day { pulse.add(item) }
        }
        return pulse
    }
}

package enum LocalDay {
    package static func string(_ index: Int) -> String {
        Date(timeIntervalSince1970:TimeInterval(index*86400)).formatted(.iso8601.year().month().day())
    }
}
