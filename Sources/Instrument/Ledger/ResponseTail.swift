import Foundation

// A checkpoint only skips complete frames already proven to have no matching responses.
// Frame timestamps can go backwards, so the last row of a batch cannot establish that fact.
package struct ResponseTail: Sendable {
    package struct Response: Equatable, Sendable {
        package let ms: UInt64
        package let client, model: String
        package let usage: Usage
        package var time: Int { Int(ms / 1000) + 28800 }
        package var day: Int { time / 86400 }
        package var hour: Int { time / 3600 % 24 }
    }

    private struct Position: Codable {
        var offset = 0
        var sequence: UInt64 = 0

        func committed(in data: Data) -> Bool {
            guard offset >= 48, offset <= data.count, sequence > 0 else { return false }
            var tail = Bytes(data: data, pos: offset - 16)
            guard let length = try? tail.read(UInt64.self), length <= offset - 48 else { return false }
            var start = Bytes(data: data, pos: offset - 48 - Int(length))
            guard let frame = try? start.header(2) else { return false }
            return frame.end == offset - 16 && frame.seq == sequence
        }
    }

    private struct Checkpoint: Codable {
        let header: Data
        let cutoff: UInt64
        let prefix: Position
    }

    private var position = Position()
    private var prefix = Position()
    private var cutoff: UInt64 = 0
    private var file: FileStamp?
    private var header = Data()
    package var sequence: UInt64 { position.sequence }
    package var offset: Int { position.offset }
    package private(set) var rows = [Response]()
    package init() {}

    package mutating func update(_ url: URL, after ms: UInt64, checkpoint: URL? = nil) throws {
        guard let stamp = FileStamp(url) else { self = Self(); return }
        if ms < cutoff { self = Self() }
        if ms > cutoff {
            rows.removeAll { $0.ms <= ms }
            if rows.isEmpty { prefix = position }
        }
        cutoff = ms
        guard stamp != file else { return }
        let bytes = try Data(contentsOf: url, options: .alwaysMapped)
        let head = bytes.prefix(32)
        // A live cursor can follow a verified append. A cursor from disk requires the exact file stamp.
        if let file, stamp.device != file.device || stamp.inode != file.inode || stamp.size <= file.size ||
            head != header || !position.committed(in: bytes) {
            self = Self()
            cutoff = ms
        }
        let cold = file == nil
        let cache = checkpoint.map { LedgerCache<Checkpoint>($0, inputs: [stamp]) }
        if cold, bytes.count == stamp.size, let hint = cache?.read(), hint.header == head,
           hint.cutoff <= ms, hint.prefix.committed(in: bytes) {
            position = hint.prefix
            prefix = position
        }
        let start = offset
        var added = [Response]()
        try consume(bytes, after: ms) { added.append($0) }
        if rows.isEmpty { rows = added } else { rows += added }
        header = head.withUnsafeBytes { Data($0) }
        file = stamp
        // The resident can publish the same proven prefix after a verified append.
        if let cache, prefix.offset > 0, !cold || prefix.offset > start, bytes.count == stamp.size, stamp == FileStamp(url) {
            cache.save(Checkpoint(header: header, cutoff: ms, prefix: prefix))
        }
    }

    package mutating func consume(_ data: Data, after ms: UInt64, visit: (Response) -> Void) throws {
        var cursor = position, skipped = prefix
        try data.withUnsafeBytes { bytes in
            var b = FrameReader(bytes: bytes, pos: cursor.offset)
            var skipping = skipped.offset == cursor.offset
            var previous = 0..<0, name = ""
            while let frame = try b.header(2) {
                guard frame.seq == cursor.sequence + 1 else { throw Problem("Ledger batch sequence") }
                for _ in 0..<frame.rows {
                    _ = try b.field()
                    let id = try b.field(), model = try b.field()
                    _ = try b.field()
                    let timestamp: UInt64 = try b.read()
                    b.pos += 48 // Raw usage and cumulative counter.
                    guard try b.read(UInt8.self) != 0 else { continue }
                    guard timestamp > ms, !b.starts(id, with: "total/") else {
                        b.pos += 40
                        continue
                    }
                    let usage = try Usage(b.read(), b.read(), b.read(), b.read(), b.read())
                    let client = b.starts(id, with: "ag/") ? "antigravity-extension" : "codex"
                    if !bytes[model].elementsEqual(bytes[previous]) {
                        name = String(decoding: UnsafeRawBufferPointer(rebasing: bytes[model]), as: UTF8.self)
                        previous = model
                    }
                    skipping = false
                    visit(Response(ms: timestamp, client: client, model: name, usage: usage))
                }
                guard b.pos <= frame.end else { throw Problem("Ledger frame length") }
                b.pos = frame.end + 16
                cursor = Position(offset: b.pos, sequence: frame.seq)
                if skipping { skipped = cursor }
            }
        }
        position = cursor
        prefix = skipped
    }
}

// One borrow spans the entire projection. The writer and all readers use the same frame checks.
struct FrameReader {
    let bytes: UnsafeRawBufferPointer
    var pos: Int

    @inline(__always) mutating func read<T: FixedWidthInteger>(_ type: T.Type = T.self) throws -> T {
        let n = MemoryLayout<T>.size
        guard pos + n <= bytes.count else { throw Problem("Incomplete integer at \(pos)") }
        defer { pos += n }
        return T(littleEndian: bytes.loadUnaligned(fromByteOffset: pos, as: type))
    }

    @inline(__always) mutating func field() throws -> Range<Int> {
        let length = Int(try read(UInt32.self))
        let start = pos
        pos += length
        guard pos <= bytes.count else { throw Problem("Incomplete string at \(start)") }
        return start..<pos
    }

    func starts(_ field: Range<Int>, with prefix: StaticString) -> Bool {
        let count = prefix.utf8CodeUnitCount
        return field.count >= count && memcmp(bytes.baseAddress! + field.lowerBound, prefix.utf8Start, count) == 0
    }

    // A short tail can only be discarded in the append log.
    mutating func header(_ kind: UInt16) throws -> (end: Int, seq: UInt64, rows: Int)? {
        guard bytes.count - pos >= 32 else { return nil }
        guard try read(UInt32.self) == 0x31424258, try read(UInt16.self) == 1,
              try read(UInt16.self) == kind else { throw Problem("Invalid ledger header") }
        let n = try read(UInt64.self), seq = try read(UInt64.self), rows = Int(try read(UInt32.self))
        pos += 4
        guard bytes.count - pos >= 16, n <= UInt64(bytes.count-pos-16) else { return nil }
        let end = pos + Int(n)
        var tail = FrameReader(bytes: bytes, pos: end)
        guard try tail.read(UInt64.self) == n, try tail.read(UInt64.self) == seq else {
            throw Problem("Invalid commit at \(end)")
        }
        return (end,seq,rows)
    }
}
