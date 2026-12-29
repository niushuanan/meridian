import Darwin
import Foundation

struct Cursor: Equatable {
    var path = ""
    var device: UInt64 = 0, inode: UInt64 = 0, generation: UInt64 = 0, offset: UInt64 = 0
    var lastIndex: Int64 = -1
    var anchor = Data()
    var counter = Counter()
    func encode(_ b: inout Bytes) {
        b.put(path); b.put(device); b.put(inode); b.put(generation); b.put(offset); b.put(lastIndex)
        b.put(UInt32(anchor.count)); b.data.append(anchor)
        counter.sum.store(&b)
    }
    static func read(_ b: inout Bytes) throws -> Self {
        var c = try Self(path:b.string(),device:b.read(),inode:b.read(),generation:b.read(),offset:b.read(),lastIndex:b.read())
        let n = try b.count()
        guard n <= b.data.count-b.pos else { throw Problem("Invalid cursor") }
        c.anchor = Data(b.data[b.pos..<b.pos+n]); b.pos += n
        c.counter = try Counter(sum:Usage(from:&b))
        return c
    }
}

struct Fact: Equatable {
    var thread: String, id: String, model: String, turn: String, ms: UInt64, usage: Usage
    var cumulative: UInt64 = 0
    var key: (String,String) { (thread,id) }
    var isAG: Bool { id.hasPrefix("ag/") }
    var isFallback: Bool { id.hasPrefix("total/") }
    func encode(_ b: inout Bytes) {
        b.put(thread); b.put(id); b.put(model); b.put(turn); b.put(ms); usage.store(&b); b.put(cumulative)
    }
    static func read(_ b: inout Bytes) throws -> Self {
        try Self(thread:b.string(),id:b.string(),model:b.string(),turn:b.string(),ms:b.read(),usage:Usage(from:&b),cumulative:b.read())
    }
}

private struct Line: Decodable {
    struct Tokens: Decodable {
        let input_tokens, output_tokens: UInt64
        let cached_input_tokens, cache_write_input_tokens, reasoning_output_tokens: UInt64?
        var usage: Usage { .raw(input_tokens,output_tokens,cached_input_tokens ?? 0,cache_write_input_tokens ?? 0,reasoning_output_tokens ?? 0) }
    }
    struct Body: Decodable {
        struct Info: Decodable {
            var total_token_usage: Tokens?
        }
        let type, thread_id, response_id, model, turn_id: String?
        let info: Info?
        let usage, thread_token_usage: Tokens?
    }
    let timestamp, type: String
    let payload: Body
}

enum Rollout {
    static let block = 256*1024
    private static let decoder = JSONDecoder()
    // A suffix after "_" identifies a rollout segment. The thread precedes it.
    static func thread(_ url: URL) -> String? {
        let stem = url.deletingPathExtension().lastPathComponent
        let id = String(stem.prefix { $0 != "_" }.suffix(36))
        return UUID(uuidString:id) == nil ? nil : id
    }
    static func allowed(_ url: URL) -> Bool {
        url.lastPathComponent.hasPrefix("rollout-") && url.pathExtension == "jsonl"
    }
    static func openFile(_ url: URL) throws -> Int32 {
        try require(allowed(url),"Only plain rollout JSONL is supported")
        let fd = Darwin.open(url.path,O_RDONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else { throw POSIXError(POSIXErrorCode(rawValue:errno) ?? .EIO) }
        return fd
    }

    // Test the bounded prefix in place. Ordinary conversation lines never need a String or Data copy.
    private static func relevant(_ bytes: UnsafeRawPointer, _ count: Int) -> Bool {
        func contains(_ marker: StaticString) -> Bool {
            memmem(bytes, count, marker.utf8Start, marker.utf8CodeUnitCount) != nil
        }
        return contains(#""token_usage_record""#) || contains(#""token_count""#)
    }

    static func scan(fd: Int32, cursor: inout Cursor, line: (Data) throws -> Void) throws {
        var st = stat()
        guard fstat(fd,&st) == 0 else { throw Problem("Cannot stat \(cursor.path)") }
        let dev = UInt64(UInt32(bitPattern:st.st_dev)), ino = UInt64(st.st_ino)
        func boundary(_ off: UInt64) throws -> Data {
            let n = Int(min(off,64))
            if n == 0 { return Data() }
            var a = Data(count:n)
            let got = a.withUnsafeMutableBytes { pread(fd,$0.baseAddress,n,off_t(off)-off_t(n)) }
            try require(got == n, "File changed during read")
            return a
        }
        if cursor.device != dev || cursor.inode != ino || cursor.offset > st.st_size {
            cursor.offset = 0; cursor.generation += 1
        } else if try boundary(cursor.offset) != cursor.anchor {
            cursor.offset = 0; cursor.generation += 1
        }
        cursor.device = dev; cursor.inode = ino
        guard cursor.offset < st.st_size else { cursor.anchor = try boundary(cursor.offset); return }
        var partial = Data(), skip = false
        let buffer = UnsafeMutableRawBufferPointer.allocate(byteCount:block,alignment:16)
        defer { buffer.deallocate() }
        var off = Int64(cursor.offset)
        while off < st.st_size {
            let n = pread(fd,buffer.baseAddress,min(block,Int(st.st_size-off)),off)
            guard n > 0 else { throw Problem("Read interrupted at \(off) · \(cursor.path)") }
            do {
                let base = UnsafeRawPointer(buffer.baseAddress!)
                var start = 0
                while start < n {
                    let newline = memchr(base+start,10,n-start)
                    let end = newline.map { base.distance(to:$0) } ?? n
                    if !skip {
                        var rest = start
                        if partial.isEmpty && (newline != nil || end - start >= 512) {
                            skip = !relevant(base + start, min(end - start, 512))
                        } else if partial.count < 512 {
                            let size = min(end - start, 512 - partial.count)
                            partial.append((base + start).assumingMemoryBound(to: UInt8.self), count: size)
                            rest += size
                            if partial.count == 512 || newline != nil {
                                skip = !partial.withUnsafeBytes { relevant($0.baseAddress!, $0.count) }
                            }
                        }
                        if !skip && rest < end {
                            partial.append((base + rest).assumingMemoryBound(to: UInt8.self), count: end - rest)
                        }
                    }
                    if newline != nil {
                        if !skip && !partial.isEmpty { try line(partial) }
                        cursor.offset = UInt64(off)+UInt64(end)+1
                        partial.removeAll(keepingCapacity:true); skip = false
                    }
                    start = end+1
                }
            }
            off += Int64(n)
        }
        cursor.anchor = try boundary(cursor.offset)
    }

    static func parse(_ data: Data, thread: String) throws -> Fact? {
        let record = try decoder.decode(Line.self, from:data)
        let p = record.payload
        let kind = p.type ?? record.type
        let isCount = kind == "token_count"
        guard isCount || record.type == "token_usage_record" else { return nil }
        guard let u = isCount ? p.info?.total_token_usage : p.usage else {
            if isCount && p.info == nil { return nil }
            throw Problem("Missing usage · \(record.timestamp)")
        }
        let end = isCount ? u.usage.processed : p.thread_token_usage?.usage.processed ?? 0
        guard let id = isCount ? "total/\(end)" : p.response_id, !id.isEmpty else { throw Problem("Missing response ID") }
        return Fact(thread:p.thread_id ?? thread,id:id,model:p.model ?? "",turn:p.turn_id ?? "",
                    ms:try LocalDay.milliseconds(record.timestamp),usage:u.usage,cumulative:end)
    }
    static func latest(_ fd:Int32,_ id:String,before end:off_t) throws -> Usage? {
        // A cursor always points one byte beyond a committed newline.
        var high = end, tail = Data()
        while high > 0 {
            let low = max(0,high-off_t(Rollout.block))
            var data = Data(count:Int(high-low))
            let n = data.withUnsafeMutableBytes { pread(fd,$0.baseAddress,$0.count,low) }
            try require(n == high-low,"Cannot read context counter")
            data.append(tail)
            var right = data.endIndex
            while let i = data[..<right].lastIndex(of:10) {
                let line = data[(i+1)..<right]
                if line.prefix(150).contains(Data("\"token_count\"".utf8)),
                   let f = try Rollout.parse(Data(line),thread:id),f.isFallback {
                    return f.usage
                }
                right = i
            }
            if low == 0 && data.prefix(150).contains(Data("\"token_count\"".utf8)) {
                return try Rollout.parse(Data(data[..<right]),thread:id)?.usage
            }
            tail = data.prefix(min(512*1024,right))
            high = low
        }
        return nil
    }
}
