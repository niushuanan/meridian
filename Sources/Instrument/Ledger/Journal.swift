import Foundation
import Darwin

struct Counter: Equatable {
    var sum = Usage()
    mutating func apply(_ fact: Fact) -> Usage {
        let u = fact.usage
        if fact.isAG { return u }
        let before = sum.processed
        if fact.isFallback {
            guard u.processed > before else { return Usage() }
            let n = u.processed - before
            let output = min(n,u.output-min(u.output,sum.output))
            let cache = min(n-output,u.cache-min(u.cache,sum.cache))
            let write = min(n-output-cache,u.write-min(u.write,sum.write))
            let reason = min(output,u.reasoning-min(u.reasoning,sum.reasoning))
            sum = u
            return Usage(n-cache-write-output,output,cache,write,reason)
        }
        guard fact.cumulative == 0 || fact.cumulative > before else { return Usage() }
        if fact.cumulative > before && fact.cumulative - before < u.processed {
            let n = fact.cumulative - before
            let output = min(n,u.output)
            let cached = min(n-output,u.cache)
            let write = min(n-output-cached,u.write)
            let reason = min(output,u.reasoning)
            let fresh = n-output-cached-write
            sum.input += fresh; sum.cache += cached; sum.output += output
            sum.write += write; sum.reasoning += reason
            return Usage(fresh,output,cached,write,reason)
        }
        sum.input += u.input; sum.cache += u.cache; sum.output += u.output
        sum.reasoning += u.reasoning; sum.write += u.write
        return u
    }
}

final class Journal {
    let root: URL, history: History, file: FileHandle
    var index: LedgerIndex
    private static let window = 256 * 1024
    private var map: Data
    private var recent = Data()
    private var extra = [Int]()
    private var indexedEnd: UInt64
    private var indexedAt: Date?
    private var syncDeadline: Date?
    var indexDeadline: Date? {
        guard let indexedAt else { return .distantPast }
        let tail = index.logEnd - indexedEnd
        guard tail > 0 else { return nil }
        return tail >= Self.window ? .distantPast : indexedAt.addingTimeInterval(15 * 60)
    }

    init(_ root: URL, verifying:Bool = false, baseline: (() throws -> Data) = History.build) throws {
        self.root = root
        try FileManager.default.createDirectory(at:root,withIntermediateDirectories:true,attributes:[.posixPermissions:0o700])
        let hist = root.appending(path:"history.bin"), log = root.appending(path:"usage.log"), idx = root.appending(path:"index.bin")
        let fd = open(log.path,O_RDWR | O_CREAT | O_EXLOCK | O_NONBLOCK | O_CLOEXEC,0o600)
        guard fd >= 0 else { throw Problem("Ledger unavailable · \(String(cString:strerror(errno)))") }
        file = FileHandle(fileDescriptor:fd,closeOnDealloc:true)
        let fresh = !hist.exists
        if fresh { try baseline().write(to:hist,options:.atomic) }
        history = try History(Data(contentsOf:hist,options:.alwaysMapped),readDays:verifying || !idx.exists,
                              file:verifying || !idx.exists ? nil:hist)
        map = try Data(contentsOf:log,options:.alwaysMapped)
        index = try idx.exists ? LedgerIndex.read(Data(contentsOf:idx,options:.alwaysMapped)) : LedgerIndex(days:history.days)
        indexedEnd = index.logEnd
        if idx.exists { indexedAt = try idx.resourceValues(forKeys:[.contentModificationDateKey]).contentModificationDate }
        try replay(map)
        if index.logEnd < map.count {
            map = map.prefix(Int(index.logEnd))
            try file.truncate(atOffset:index.logEnd)
            print("Recovered incomplete final batch at \(index.logEnd)")
        }
    }

    private func key(_ offset: Int) throws -> (String,String) {
        var b = offset < map.count ? Bytes(data: map, pos: offset) : Bytes(data: recent, pos: offset - map.count)
        return try (b.string(),b.string())
    }
    private func contains<C: RandomAccessCollection>(_ f: Fact, in list:C) throws -> Bool where C.Element == Int, C.Index == Int {
        var a = 0, b = list.count
        while a < b {
            let m = (a+b)/2
            let k = try key(list[m])
            if k == f.key { return true }
            if k < f.key { a = m+1 } else { b = m }
        }
        return false
    }

    // One complete frame holds both the facts and their next source position.
    func append(_ facts: [Fact], _ position: Cursor) throws {
        if facts.isEmpty && index.cursor(position.path) == position { return }
        var b = Bytes(), accepted = [(String,String)]()
        var c = position
        let prior = index.cursor(position.path).counter
        if prior.sum.processed > c.counter.sum.processed { c.counter = prior }
        var receipts:Data?
        var count = 0
        for f in facts {
            let i = accepted.lower { $0 < f.key }
            if i < accepted.count && accepted[i] == f.key { continue }
            if try contains(f,in:index.offsets) || contains(f,in:extra) { continue }
            accepted.insert(f.key,at:i)
            let delta = c.counter.apply(f)
            let eligible = f.ms > history.cutoff && delta.processed != 0
            let receipt = try eligible && !f.isAG && !f.isFallback && history.received(f.thread,f.id,in:&receipts)
            let billed = eligible && !receipt
            f.encode(&b)
            b.put(UInt8(billed ? 1:0))
            if billed { delta.store(&b) }
            count += 1
        }
        c.encode(&b)
        let frame = b.frame(2,index.seq+1,count)
        try file.seek(toOffset:index.logEnd)
        try file.write(contentsOf:frame)
        // Write every complete frame immediately, coalesce only the forced device flush.
        if syncDeadline == nil { syncDeadline = Date().addingTimeInterval(12) }
        // Reuse the bytes just written. Identity offsets remain absolute across both windows.
        if recent.count + frame.count >= Self.window {
            map = try Data(contentsOf: root.appending(path: "usage.log"), options: .alwaysMapped)
            recent = Data()
            try replay(map)
        } else {
            recent.append(frame)
            try replay(recent, base: map.count)
        }
    }
    private func replay(_ data: Data, base: Int = 0) throws {
        var incoming = [(key:(String,String),off:Int)]()
        try index.replay(data, base: base) { incoming.append(($0.key,$1)) }
        if !incoming.isEmpty {
            incoming.sort { $0.key < $1.key }
            extra = try merge(extra, incoming)
        }
    }
    private func merge(_ base: [Int],_ incoming: [(key:(String,String),off:Int)]) throws -> [Int] {
        var merged = [Int](), start = 0
        merged.reserveCapacity(base.count+incoming.count)
        for item in incoming {
            var a = start, z = base.count
            while a < z {
                let mid = (a+z)/2
                if try key(base[mid]) < item.key { a = mid+1 } else { z = mid }
            }
            merged.append(contentsOf:base[start..<a]); merged.append(item.off)
            start = a
        }
        merged.append(contentsOf:base[start...])
        return merged
    }

    private func writeIndex(_ url:URL) throws {
        let base = index.offsets
        let meta = index.metadata(), count = base.count+extra.count
        let length = meta.count+count*8
        let size = 32+length+16
        let temporary = url.appendingPathExtension("new")
        let fd = open(temporary.path,O_RDWR | O_CREAT | O_TRUNC | O_CLOEXEC | O_NOFOLLOW,0o600)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO) }
        defer { close(fd) }
        guard ftruncate(fd,off_t(size)) == 0,let ptr = mmap(nil,size,PROT_READ | PROT_WRITE,MAP_SHARED,fd,0),ptr != MAP_FAILED else {
            throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)
        }
        defer { munmap(ptr,size) }
        var header = Bytes()
        header.put(UInt32(0x31424258)); header.put(UInt16(1)); header.put(UInt16(3))
        header.put(UInt64(length)); header.put(index.seq); header.put(UInt32(count)); header.put(UInt32(0))
        var pos = 0
        func emit(_ data:Data) {
            guard !data.isEmpty else { return }
            data.withUnsafeBytes { ptr.advanced(by:pos).copyMemory(from:$0.baseAddress!,byteCount:$0.count) }
            pos += data.count
        }
        emit(header.data); emit(meta)
        var start = 0
        for off in extra {
            let k = try key(off)
            var a = start, z = base.count
            while a < z {
                let m = (a+z)/2
                if try key(base[m]) < k { a = m+1 } else { z = m }
            }
            let first = base.bytes.startIndex
            emit(base.bytes[first+8*start..<first+8*a])
            ptr.storeBytes(of:off.littleEndian,toByteOffset:pos,as:Int.self)
            pos += 8
            start = a
        }
        emit(base.bytes[(base.bytes.startIndex+8*start)...])
        emit(header.data[8..<24])
        try require(pos == size,"Inconsistent index size")
        guard msync(ptr,size,MS_SYNC) == 0,rename(temporary.path,url.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO)
        }
    }
    func persistDue() throws -> Date? {
        guard let deadline = indexDeadline else { return nil }
        if deadline <= Date() {
            try materialize()
            return nil
        }
        if let syncDeadline, syncDeadline <= Date() {
            try file.synchronize()
            self.syncDeadline = nil
        }
        return min(deadline,syncDeadline ?? deadline)
    }
    func materialize() throws {
        guard indexDeadline != nil else { return }
        // An index must never become durable ahead of the frames its offsets refer to.
        try file.synchronize()
        syncDeadline = nil
        let idx = root.appending(path:"index.bin")
        let count = index.offsets.count+extra.count
        try writeIndex(idx)
        let image = try Data(contentsOf:idx,options:.alwaysMapped)
        index.offsets = OffsetView(image[(image.count-16-count*8)..<(image.count-16)])
        extra.removeAll()
        indexedEnd = index.logEnd
        indexedAt = Date()
    }
}
