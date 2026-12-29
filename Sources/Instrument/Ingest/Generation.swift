import Foundation

struct Generation {
    var model: UInt64 = 0
    private var name: String?
    var modelName: String { name ?? String(model) }
    var tokens = Usage()
    var visible: UInt64 = 0
    var step: UInt64?
    var mirrored = false

    // gen_metadata -> generator metadata -> usage. Never add the copy in 17.2.
    static func parse(_ raw: UnsafeRawBufferPointer) throws -> Self? {
        var g = Self(), found = false
        try fields(raw) { field,_,body in
            if field == 2 {
                var n: UInt64 = 0, shift = 0
                for byte in body {
                    n |= UInt64(byte & 127) << shift
                    if byte < 128 { g.step = n; n = 0; shift = 0 }
                    else { shift += 7 }
                }
            }
            guard field == 1 else { return }
            try fields(body) { n,_,data in
                if n == 19, !data.isEmpty { g.name = String(bytes:data,encoding:.utf8) }
                if n == 4 {
                    found = true
                    try fields(data) { key,amount,_ in
                        switch key {
                        case 1: g.model = amount
                        case 2: g.tokens.input = amount
                        case 3: g.tokens.output = amount
                        case 4: g.tokens.write = amount
                        case 5: g.tokens.cache = amount
                        case 9: g.visible = amount
                        case 10: g.tokens.reasoning = amount
                        default: break
                        }
                    }
                }
                if n == 17 {
                    try fields(data) { id,_,value in
                        if id == 2 { g.mirrored = true }
                        // 17.4 is an opaque 16-byte ID, not a timestamp.
                    }
                }
            }
        }
        guard found && g.tokens.processed > 0 else { return nil }
        return g
    }
    static func timestamp(_ raw: UnsafeRawBufferPointer) throws -> UInt64 {
        var seconds: UInt64 = 0, nanos: UInt64 = 0
        try fields(raw) { n,_,b in
            if n == 1 && !b.isEmpty {
                try fields(b) { key,v,_ in
                    if key == 1 { seconds = v }
                    if key == 2 { nanos = v }
                }
            }
        }
        return seconds == 0 ? 0 : seconds*1000 + nanos/1_000_000
    }
    private static func fields(_ bytes: UnsafeRawBufferPointer,
                               _ body: (Int,UInt64,UnsafeRawBufferPointer) throws -> Void) throws {
        var i = 0
        func number() throws -> UInt64 {
            var value: UInt64 = 0
            for j in stride(from:0,through:63,by:7) {
                guard i < bytes.count else { break }
                let v = bytes[i]; i += 1
                value |= UInt64(v & 127) << j
                if v < 128 { return value }
            }
            throw Problem("Invalid protobuf varint")
        }
        while i < bytes.count {
            let tag = try number()
            let key = Int(tag >> 3)
            switch tag & 7 {
            case 0: try body(key,number(),.init(start:nil,count:0))
            case 1: i += 8
            case 2:
                let count = try number()
                guard count <= bytes.count-i else { throw Problem("Truncated protobuf field \(key)") }
                let end = i+Int(count)
                try body(key,0,UnsafeRawBufferPointer(rebasing:bytes[i..<end]))
                i = end
            case 5: i += 4
            default: throw Problem("Unknown protobuf wire type at \(i)")
            }
            guard i <= bytes.count else { throw Problem("Incomplete protobuf value") }
        }
    }
}
