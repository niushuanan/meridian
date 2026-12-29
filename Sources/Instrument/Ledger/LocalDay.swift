import Foundation

// Day zero is 1970-01-01. Starting each 400-year cycle in March puts leap day last.
package enum LocalDay {
    private static func components(_ index: Int) -> (year: Int, month: Int, day: Int) {
        let z = index + 719468
        let era = (z >= 0 ? z : z - 146096) / 146097
        let d = z - era * 146097
        let y = (d - d / 1460 + d / 36524 - d / 146096) / 365
        let ordinal = d - (365 * y + y / 4 - y / 100)
        let m = (5 * ordinal + 2) / 153
        let month = m < 10 ? m + 3 : m - 9
        return (era * 400 + y + (month < 3 ? 1 : 0), month, ordinal - (153 * m + 2) / 5 + 1)
    }

    private static func length(_ year: Int, _ month: Int) -> Int {
        switch month {
        case 2: year % 4 == 0 && (year % 100 != 0 || year % 400 == 0) ? 29 : 28
        case 4, 6, 9, 11: 30
        default: 31
        }
    }

    package static func monthSpan(_ index: Int) -> Int {
        let (year, month, day) = components(index)
        let next = month == 12 ? 31 : length(year, month + 1)
        return length(year, month) - max(0, day - next)
    }

    package static func string(_ index: Int) -> String {
        let (year, month, day) = components(index)
        let prefix = (0...9999).contains(year) ? "" : String(year)
        return String(unsafeUninitializedCapacity: prefix.utf8.count + 10) { bytes in
            func pair(_ offset: Int, _ n: Int) {
                bytes[offset] = 48 + UInt8(n / 10)
                bytes[offset + 1] = 48 + UInt8(n % 10)
            }
            let end: Int
            if prefix.isEmpty {
                pair(0, year / 100)
                pair(2, year % 100)
                end = 4
            } else {
                for (i, byte) in prefix.utf8.enumerated() { bytes[i] = byte }
                end = prefix.utf8.count
            }
            bytes[end] = 45
            pair(end + 1, month)
            bytes[end + 3] = 45
            pair(end + 4, day)
            return end + 6
        }
    }

    package static func index(_ date: String) -> Int? {
        var text = date
        return text.withUTF8 { $0.count == 10 ? index($0) : nil }
    }

    private static func digits(_ bytes: UnsafeBufferPointer<UInt8>, _ start: Int, _ length: Int = 2) -> Int? {
        var value = 0
        for i in start..<(start + length) {
            let n = bytes[i] &- 48
            guard n < 10 else { return nil }
            value = value * 10 + Int(n)
        }
        return value
    }

    private static func index(_ bytes: UnsafeBufferPointer<UInt8>) -> Int? {
        guard bytes[4] == 45, bytes[7] == 45, let year = digits(bytes, 0, 4),
              let month = digits(bytes, 5), (1...12).contains(month),
              let day = digits(bytes, 8), (1...length(year, month)).contains(day) else { return nil }
        let y = month < 3 ? year - 1 : year
        let era = (y >= 0 ? y : y - 399) / 400
        let rem = y - era * 400
        let m = month < 3 ? month + 9 : month - 3
        let ordinal = (153 * m + 2) / 5 + day - 1
        return era * 146097 + 365 * rem + rem / 4 - rem / 100 + ordinal - 719468
    }

    static func milliseconds(_ timestamp: String) throws -> UInt64 {
        var text = timestamp
        guard let value = text.withUTF8(parse) else { throw Problem("Invalid timestamp · \(timestamp)") }
        return value
    }

    private static func parse(_ bytes: UnsafeBufferPointer<UInt8>) -> UInt64? {
        guard bytes.count >= 20, let day = index(bytes), bytes[10] == 84, bytes[13] == 58, bytes[16] == 58,
              let hour = digits(bytes, 11), hour < 24, let minute = digits(bytes, 14), minute < 60,
              let second = digits(bytes, 17), second < 60 else { return nil }
        var i = 19, fraction = 0
        if bytes[i] == 46 {
            i += 1
            let start = i
            while i < bytes.count, bytes[i] &- 48 < 10 {
                if i - start < 4 { fraction = fraction * 10 + Int(bytes[i] - 48) }
                i += 1
            }
            guard i > start, i < bytes.count else { return nil }
            for _ in min(i - start, 4)..<4 { fraction *= 10 }
        }
        var minutes = day * 1440 + hour * 60 + minute
        if bytes[i] == 90 {
            guard i + 1 == bytes.count else { return nil }
        } else {
            guard bytes[i] == 43 || bytes[i] == 45, bytes.count == i + 6, bytes[i + 3] == 58,
                  let h = digits(bytes, i + 1), h < 24, let m = digits(bytes, i + 4), m < 60 else { return nil }
            minutes += (bytes[i] == 43 ? -1 : 1) * (h * 60 + m)
        }
        return UInt64(exactly: (minutes * 60 + second) * 1000 + (fraction + 5) / 10)
    }
}
