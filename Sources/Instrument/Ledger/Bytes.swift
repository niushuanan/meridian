import Foundation

public struct Problem: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ text: String) { errorDescription = text }
}
package func require(_ valid: Bool, _ why: String) throws {
    if !valid { throw Problem(why) }
}

package let home = FileManager.default.homeDirectoryForCurrentUser
extension URL {
    package var exists: Bool { FileManager.default.fileExists(atPath: path) }
    package func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(type, from: Data(contentsOf: self, options: .mappedIfSafe))
    }
}

package struct Bytes {
    package var data = Data()
    package var pos = 0
    package init(data: Data = Data(), pos: Int = 0) {
        self.data = data
        self.pos = pos
    }
    mutating func put<T: FixedWidthInteger>(_ x: T) {
        withUnsafeBytes(of: x.littleEndian) { data.append(contentsOf: $0) }
    }
    mutating func put(_ s: String) {
        put(UInt32(s.utf8.count)); data.append(contentsOf: s.utf8)
    }
    package mutating func read<T: FixedWidthInteger>(_ t: T.Type = T.self) throws -> T {
        let n = MemoryLayout<T>.size
        guard pos+n <= data.count else { throw Problem("Incomplete integer at \(pos)") }
        defer { pos += n }
        return T(littleEndian: data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: pos, as: t) })
    }
    package mutating func string() throws -> String {
        let n = Int(try read(UInt32.self))
        guard pos+n <= data.count else { throw Problem("Incomplete string at \(pos)") }
        defer { pos += n }
        return data.withUnsafeBytes { bytes in
            String(decoding: UnsafeRawBufferPointer(rebasing: bytes[pos..<pos+n]), as: UTF8.self)
        }
    }
    package mutating func count() throws -> Int { Int(try read(UInt32.self)) }
    func frame(_ kind: UInt16, _ seq: UInt64, _ count: Int) -> Data {
        var b = Bytes()
        b.put(UInt32(0x31424258)); b.put(UInt16(1)); b.put(kind)
        b.put(UInt64(data.count)); b.put(seq); b.put(UInt32(count)); b.put(UInt32(0))
        b.data.append(data)
        b.put(UInt64(data.count)); b.put(seq)
        return b.data
    }

    // A short tail can only be discarded in the append log.
    package mutating func header(_ kind: UInt16) throws -> (end: Int, seq: UInt64, rows: Int)? {
        guard data.count - pos >= 32 else { return nil }
        guard try read(UInt32.self) == 0x31424258, try read(UInt16.self) == 1,
              try read(UInt16.self) == kind else { throw Problem("Invalid ledger header") }
        let n = try read(UInt64.self), seq = try read(UInt64.self), rows = try count()
        pos += 4
        guard data.count - pos >= 16, n <= UInt64(data.count-pos-16) else { return nil }
        let end = pos + Int(n)
        var tail = Bytes(data: data, pos: end)
        guard try tail.read(UInt64.self) == n, try tail.read(UInt64.self) == seq else {
            throw Problem("Invalid commit at \(end)")
        }
        return (end,seq,rows)
    }
}

package struct Usage: Equatable, Sendable {
    package var input, output, cache, write, reasoning: UInt64
    package var processed: UInt64 { input + cache + write + output }
    package init(_ fresh: UInt64 = 0, _ out: UInt64 = 0, _ read: UInt64 = 0, _ written: UInt64 = 0, _ reason: UInt64 = 0) {
        (input, output, cache, write, reasoning) = (fresh, out, read, written, reason)
    }
    static func raw(_ input: UInt64, _ output: UInt64, _ cache: UInt64, _ write: UInt64, _ reasoning: UInt64) -> Self {
        .init(input - min(input,cache),output,min(input,cache),write,reasoning)
    }
    func store(_ b: inout Bytes) {
        b.put(input); b.put(output); b.put(cache); b.put(write); b.put(reasoning)
    }
    package init(from b: inout Bytes) throws {
        try self.init(b.read(),b.read(),b.read(),b.read(),b.read())
    }
}
extension Array {
    package func lower(_ before: (Element) -> Bool) -> Int {
        var a = 0, b = count
        while a < b {
            let m = (a+b)/2
            if before(self[m]) { a = m+1 } else { b = m }
        }
        return a
    }
}
