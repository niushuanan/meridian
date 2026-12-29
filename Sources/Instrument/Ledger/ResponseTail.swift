import Foundation

// The append log is also used by low-level recovery. Only this read-only projection
// discards cumulative counters. Neither the frames nor the writer's index is edited.
package struct ResponseTail: Sendable {
    package struct Response: Sendable {
        package let ms: UInt64
        package let client, model: String
        package let usage: Usage
        package var time: Int { Int(ms / 1000) + 28800 }
        package var day: Int { time / 86400 }
        package var hour: Int { time / 3600 % 24 }
    }
    package private(set) var sequence: UInt64 = 0
    package private(set) var offset = 0
    package private(set) var rows = [Response]()
    private var cutoff: UInt64 = 0
    private var file: FileStamp?
    package init() {}

    package mutating func update(_ url: URL, after ms: UInt64) throws {
        guard let stamp = FileStamp(url) else { self = Self(); return }
        if ms < cutoff || stamp.inode != file?.inode || stamp.device != file?.device || stamp.size < offset {
            self = Self()
        }
        if ms > cutoff { rows.removeAll { $0.ms <= ms } }
        cutoff = ms
        guard stamp != file else { return }
        let bytes = try Data(contentsOf: url, options: .alwaysMapped)
        var added = [Response]()
        try consume(bytes, after: ms) { added.append($0) }
        rows += added
        file = stamp
    }

    // Skip variable-length strings in older frames without materializing conversation identifiers.
    package mutating func consume(_ data: Data, after ms: UInt64, visit: (Response) -> Void) throws {
        var b = Bytes(data: data, pos: offset)
        while let frame = try b.header(2) {
            try require(frame.seq == sequence + 1, "Ledger batch sequence")
            for _ in 0..<frame.rows {
                let threadLength = try b.count()
                b.pos += threadLength
                let identity = b.pos
                for _ in 0..<3 { let length = try b.count(); b.pos += length }
                let timestamp: UInt64 = try b.read()
                b.pos += 48
                guard try b.read(UInt8.self) != 0 else { continue }
                let usage = try Usage(from: &b)
                guard timestamp > ms else { continue }
                var fields = Bytes(data: data, pos: identity)
                let rid = try fields.string()
                guard !rid.hasPrefix("total/") else { continue }
                let client = rid.hasPrefix("ag/") ? "antigravity-extension" : "codex"
                visit(Response(ms: timestamp, client: client, model: try fields.string(), usage: usage))
            }
            try require(b.pos <= frame.end, "Ledger frame length")
            offset = frame.end + 16
            b.pos = offset
            sequence = frame.seq
        }
    }
}
