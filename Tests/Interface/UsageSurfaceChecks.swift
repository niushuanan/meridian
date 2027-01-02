import AppKit
@testable import Instrument

// Read the raw 2× sRGB samples. NSColor conversions would transform the PNG a second time.
struct UsageSurfaceChecks {
    static func handles(_ name: String) -> Bool {
        ["01", "02", "04", "05", "07-", "07b", "07d", "07g", "07h", "07j", "08", "09", "10", "11"]
            .contains { name.hasPrefix($0) }
    }

    let name: String
    private let image: NSBitmapImageRep
    private let bytes: UnsafeMutablePointer<UInt8>
    private let width, height, stride, channels: Int

    init(_ image: NSBitmapImageRep, _ name: String) throws {
        guard image.bitsPerSample == 8, image.samplesPerPixel >= 3, !image.isPlanar,
              let bytes = image.bitmapData else { throw Problem("Invalid RGB capture \(name)") }
        self.name = name
        self.image = image
        self.bytes = bytes
        width = image.pixelsWide
        height = image.pixelsHigh
        stride = image.bytesPerRow
        channels = image.samplesPerPixel
    }

    private func color(_ x: Int, _ y: Int) -> Int {
        let i = y * stride + x * channels
        return Int(bytes[i]) * 65536 + Int(bytes[i + 1]) * 256 + Int(bytes[i + 2])
    }

    private func flat(_ xs: Range<Int>, _ ys: Range<Int>, _ expected: Int) throws {
        for y in ys {
            for x in xs where color(x, y) != expected {
                throw Problem("\(name) \(x),\(y) px · " + String(format: "%06X ≠ %06X", color(x, y), expected))
            }
        }
    }

    private func ink(_ xs: Range<Int>, _ ys: Range<Int>) -> Int {
        var total = 0
        for y in ys {
            for x in xs where color(x, y) >> 16 < 135 { total += 1 }
        }
        return total
    }

    // Check every scanline, including the command overlay. Only continuous pale surfaces
    // are subject to the neutral-background rule. Text, artwork and editorial colors vary.
    func coolSurfaces() throws {
        // Only the V8 decision chip and the pure white → amber card highlight (and its scrimmed/thumbnail tint) are intentional.
        let factory = name.hasPrefix("v8-") || name.hasPrefix("agent-") || name == "07e-compact-history"
        let hudThumb = name == "hud-confirm" || name == "hud-unconfirmed"
        for y in 0..<height {
            var warm = 0
            for x in 0..<width {
                let off = stride * y + x * channels
                let red = bytes[off], green = bytes[off + 1], blue = bytes[off + 2]
                if red > blue && blue >= 212 && green >= 215 && red - blue <= 32 {
                    let warmTint = red >= 238 && Int(red) - Int(blue) <= 10 &&
                        abs(5 * (Int(red) - Int(green)) - 2 * (Int(red) - Int(blue))) <= 4
                    if factory && x > 424 && ((red == 255 && ((green >= 251 && blue >= 245 && warmTint) || (green == 242 && blue == 218))) ||
                        (name.hasPrefix("agent-") && warmTint)) { warm = 0; continue }
                    if hudThumb && y < 280 && warmTint { warm = 0; continue }
                    warm += 1
                    if warm >= 64 { throw Problem("\(name) warm background at \(x),\(y) px") }
                } else { warm = 0 }
            }
        }
    }

    func check() throws {
        if ["02j-accounts-relay-remove-confirm", "02l-accounts-card-remove-confirm",
            "02h-accounts-list-relay-confirm", "02b-account-confirm"].contains(name) {
            return try confirmDialog()
        }
        if name.hasPrefix("05") { return try menu(sparse: name.hasPrefix("05b")) }
        try flat(5..<16, 100..<(height - 100), 0xF4F4F6)
        try flat(423..<424, 40..<150, 0xE3E3E8)
        try flat(423..<424, (height - 180)..<(height - 40), 0xE3E3E8)
        try flat(424..<442, 12..<87, 0xFFFFFF)
        try flat(424..<442, 87..<88, 0xECECF0)
        if name == "07b-compact-accounts" || name == "02i-accounts-compact" {
            try flat(424..<1920, 1192..<1193, 0xECECF0)
            for x in [472..<720, 958..<1370, 1490..<1860] {
                try require(ink(x, 1218..<1254) > 450, "\(name) missing single-row policy controls at \(x)")
            }
        }
        switch name {
        case "01-token-monitor": try tokenDashboard()
        case "01c-cumulative-cny", "01n-cumulative-7d", "01o-cumulative-30d", "01p-cumulative-all":
            try flat(510..<2270, 665..<666, 0xECECF0)
            if name == "01o-cumulative-30d" {
                let key = (431..<448).contains { y in
                    (1900..<2050).contains { x in (0..<6).allSatisfy { color(x + $0, y) == 0xB4B4BC } }
                }
                try require(key, "Missing dashed comparison legend")
            }
            let rows = Swift.stride(from: 530, to: 2260, by: 32).compactMap { x in
                (474..<667).first { color(x, $0) == 0x45474E }
            }
            try require(rows.count >= 48 && (rows.first ?? 0) > (rows.last ?? 0) + 80,
                        "\(name) needs a rising cumulative line across the plot")
        case "01i-token-filters":
            try flat(893..<894, 234..<624, 0xE3E3E8)
            try flat(1556..<1557, 234..<624, 0xE3E3E8)
            try flat(945..<1505, 184..<185, 0xE3E3E8)
            try flat(506..<860, 368..<371, 0x45474E)
        case "01h-cny-input":
            try flat(1040..<1051, 740..<748, 0xF9F9FB)
            try flat(1052..<1053, 740..<748, 0x63636B)
            try flat(1053..<1071, 740..<748, 0xFFFFFF)
            try flat(506..<860, 368..<371, 0x45474E)
        case "01d-dropdown-client-open", "01e-dropdown-model-open", "01f-dropdown-vendor-open":
            let y = name == "01d-dropdown-client-open" ? 400 : name == "01f-dropdown-vendor-open" ? 476 : 552
            guard let left = (1305..<1525).first(where: { x in
                (x..<(x + 12)).allSatisfy { color($0, y) == 0xECECEF }
            }) else {
                throw Problem("Missing active filter")
            }
            try flat(left..<(left + 1), (y - 5)..<(y + 5), 0xECECEF)
            try flat(901..<902, (y + 80)..<(y + 110), 0xE3E3E8)
            try flat(1540..<1541, (y + 80)..<(y + 110), 0xE3E3E8)
            try flat(1065..<1305, (y + 138)..<(y + 158), 0xECECEF)
        case "01l-forecast-3h":
            for i in 0..<8 {
                let x = 610 + i * 223
                try flat(x..<(x + 8), 637..<643, i < 4 ? 0xC3C4C6 : 0xEDEDEE)
            }
        case "01b-token-history", "01q-token-modular-forecast":
            // A missing x-domain squeezes months of history against the right edge.
            let columns = Swift.stride(from: 620, to: 2080, by: 32).filter { x in
                (686..<902).contains { color(x, $0) == 0x45474E }
            }
            try require(columns.count >= 38, "\(name) cumulative chart squeezed or absent")
            if name.hasPrefix("01q") {
                let pin = (2219...2227).contains { x in
                    (735..<895).allSatisfy { (0xE3...0xFA).contains(color(x, $0) >> 16) }
                }
                try require(pin && ink(2218..<2230, 702..<714) >= 50, "Missing forecast rule or 5pt anchor")
                try require(ink(520..<1206, 970..<1012) > 550, "Missing forecast date or interval")
                try flat(510..<2260, 1144..<1145, 0xE3E3E8)
            }
        case "02-codex-accounts", "07b-compact-accounts":
            let x = width - (width == 1920 ? 948 : 1116)
            let first = width == 1920 ? 236 : 246, last = width == 1920 ? 624 : 650
            try quotaTick(x + 139, first)
            try flat(x + 8..<x + 132, first - 3..<first + 3, 0x45474E)
            try flat(x + 214..<x + 246, first - 3..<first + 3, 0xF1F1F4)
            try flat(x..<x + 252, last - 4..<last + 4, 0xFFFFFF)
        case "02a-account-cards", "02g-accounts-cards-relay":
            let relay = name.hasPrefix("02g")
            try pairedCards(rows: relay ? 3 : 2)
            if relay { try relayButtons(top: 1102) }
            for x in [720, 1181, 1464, 2064] { try quotaTick(x, 276) }
            try flat(512..<690, 273..<279, 0x45474E)
        case "02i-accounts-compact":
            try relayTable(top: 683)
            try relayButtons(top: 868)
            try flat(516..<1820, 1036..<1037, 0xE3E3E8)
            try flat(474..<1860, 1038..<1063, 0xFFFFFF)
        case "02k-accounts-list-relay":
            try relayTable(top: 624)
            try relayButtons(top: 809)
            try flat(2044..<2045, 728..<746, 0xE3E3E8)
            try require((708..<728).contains { y in (646..<732).contains { color($0, y) == 0x5B8A74 } },
                        "Missing active relay next to name")
        case "02f-account-sparse":
            for y in [246, 448] { try flat(1244..<1904, y - 4..<y + 4, 0xFFFFFF) }
            try flat(1244..<1496, 343..<351, 0xFFFFFF)
            try flat(1660..<1820, 344..<350, 0x45474E)
        case "07d-compact-memory":
            try require(ink(1740..<1860, 648..<676) > 200, "Missing Finder label")
            try flat(520..<1820, 1226..<1227, 0xECECF0)
        case "04-memory-board", "04b-memory-apps":
            for x in [472, 970] { try flat(x..<(x + 1), 270..<730, 0xB4B4BC) }
            for y in [220, 769] { try flat(509..<938, y..<(y + 1), 0xB4B4BC) }
            try flat(480..<967, 518..<732, 0xF4F4F6)
            try flat(980..<1336, 518..<732, 0xFFFFFF)
            try flat(1345..<1346, 250..<743, 0xE3E3E8)
            try flat(1512..<1772, 421..<485, 0xF9F9FB)
        case "09d-ranking-day": try alignedRows(10)
        case "11-model-summary", "07h-compact-details": try alignedRows(9)
        default: break
        }
    }

    private func confirmDialog() throws {
        // The overlay dims both the sidebar and the page. Its 368 pt pure-white sheet stays centered with zero grey boxes.
        try flat(5..<16, 100..<(height - 100), 0xD9D9DC)
        try flat(424..<442, 12..<87, 0xE3E3E4)
        let top = name == "02b-account-confirm" ? 553 : 573
        let bottom = name == "02b-account-confirm" ? 927 : 907
        for x in [width / 2 - 368, width / 2 + 367] { try flat(x..<(x + 1), (top + 42)..<(bottom - 42), 0xE3E3E8) }
        for y in [top, bottom] { try flat(864..<1496, y..<(y + 1), 0xE3E3E8) }
        try flat(854..<1506, (top + 2)..<(top + 32), 0xFFFFFF)
        try flat(854..<1140, (bottom - 28)..<(bottom - 4), 0xFFFFFF)
        for y in (top + 40)..<(bottom - 40) {
            try require(color(844, y) == 0xFFFFFF && color(1516, y) == 0xFFFFFF, "\(name) unexpected grey inset at y=\(y)")
        }
        try require(ink(850..<1300, (top + 32)..<(top + 88)) > 600 &&
                    ink(850..<1500, (top + 96)..<(bottom - 110)) > 900, "\(name) missing dialog title or body")
        let tone = name.contains("-remove-") ? 0xA9605A : 0x1C1C21
        try flat(1390..<1475, (bottom - 86)..<(bottom - 80), tone)
        print("PASS \(name) · full backdrop, 368 pt pure-white minimal dialog, zero grey boxes")
    }

    private func relayTable(top: Int) throws {
        let edge = width - 76, usage = edge - (width == 1920 ? 560 : 632)
        let middle = top + 209
        try flat(516..<(edge - 24), top..<(top + 1), 0xE3E3E8)
        try flat(516..<(edge - 24), (top + 63)..<(top + 64), 0xECECF0)
        try flat(usage..<(usage + 290), (middle - 26)..<(middle - 14), 0xFFFFFF)
        try flat(usage..<(usage + 290), (middle + 14)..<(middle + 26), 0xFFFFFF)
        try require(ink(usage..<(usage + 285), (middle - 13)..<(middle + 13)) > 650 &&
                    ink((usage + 267)..<(usage + 288), (middle - 13)..<(middle + 13)) > 30,
                    "\(name) relay instruction clipped or off center")
        try require(((middle + 85)..<(middle + 110)).contains { y in
            (usage..<(usage + 190)).contains { color($0, y) == 0xAE7D53 }
        }, "\(name) missing proxy instruction")
    }

    private func relayButtons(top: Int) throws {
        let edge = width - 76
        for (right, line) in [(edge - 104, 0xE3E3E8), (edge, 0xECECF0)] {
            for y in [top, top + 47] { try flat((right - 68)..<(right - 20), y..<(y + 1), line) }
            for x in [right - 88, right - 1] { try flat(x..<(x + 1), (top + 18)..<(top + 30), line) }
            try require(ink((right - 70)..<(right - 18), (top + 8)..<(top + 40)) > 160, "\(name) missing action")
        }
        try flat((edge - 104)..<(edge - 88), (top + 12)..<(top + 36), 0xFFFFFF)
    }

    // Detect complete horizontal runs inside each column, independent of the row height.
    private func pairedCards(rows: Int) throws {
        for (x, span) in [(556, 130..<172), (500, 330..<384)] {
            let bands = [x, x + 932].map { start in span.filter { y in ink(start..<(start + 280), y..<(y + 1)) > 0 } }
            try require(!bands[0].isEmpty && bands[0] == bands[1], "\(name) first-row text shifted in \(span)")
        }
        func lines(x: Int, rgb: Int) -> [Int] {
            (100..<(height - 100)).filter { y in
                color(x, y) == rgb && (0..<780).allSatisfy { color(x + $0, y) == rgb }
            }
        }
        let left = lines(x: 536, rgb: 0xE3E3E8), right = lines(x: 1468, rgb: 0xE3E3E8)
        let dividers = lines(x: 536, rgb: 0xECECF0), other = lines(x: 1468, rgb: 0xECECF0)
        try require(right.count == rows * 2 && left.prefix(rows * 2).elementsEqual(right) &&
                    other.count == rows && dividers.prefix(rows).elementsEqual(other),
                    "\(name) unaligned outer frames or inner rules · \(left) / \(right) · \(dividers) / \(other)")
        for i in 0..<rows {
            try require(other[i] > right[2 * i] && right[2 * i + 1] - other[i] == 92,
                        "\(name) footer moved relative to the horizontal rule")
        }
        print("PASS \(name) · \(rows) paired rows · edges \(right) px · rules \(other) px · delta 0.0 pt")
    }

    private func tokenDashboard() throws {
        try flat(476..<495, 246..<334, 0xFFFFFF)
        for x in [981, 1491, 2001] { try flat(x..<(x + 1), 209..<362, 0xECECF0) }
        try flat(506..<976, 368..<371, 0x45474E)
        try flat(500..<2484, 653..<654, 0xECECF0)
        var stacked = 0
        for i in 0..<30 {
            let x = 533 + 66 * i
            let cap = (478..<636).contains { color(x, $0) == 0x45474E }
            if cap && color(x, 634) == 0xC3C4C6 { stacked += 1 }
        }
        try require(stacked >= 27, "\(name) missing two-tone daily bars")
        try alignedRows(6)
    }

    // Measure the tracks themselves, then check both trailing numeric columns per track.
    private func alignedRows(_ count: Int) throws {
        let edge = width - 76, x = edge - 475
        let rows = (120..<(height - 8)).filter { y in
            color(x, y) == 0xF1F1F4 && color(x, y - 1) != 0xF1F1F4 && color(x, y + 7) == 0xF1F1F4 &&
                color(1042, y + 4) != 0xFFFFFF && color(x, y + 8) != 0xF1F1F4
        }
        try require(rows.count == count, "\(name) expected \(count) aligned tracks, got \(rows.count)")
        for y in rows {
            let region = y - 14..<y + 22
            try require(ink(edge - 404..<edge - 211, region) > 30 && ink(edge - 183..<edge, region) > 30,
                        "\(name) missing usage or cost at \(y)")
        }
    }

    private func quotaTick(_ x: Int, _ y: Int) throws {
        try flat(x..<(x + 1), y - 8..<y + 8, 0x68686F)
        for side in [x - 1, x + 1] {
            try require(color(side, y) != 0x68686F && color(side, y - 6) != 0x68686F,
                        "\(name) elapsed mark wider than 1 px")
        }
    }

    private func menu(sparse: Bool) throws {
        try require(ink(728..<760, 30..<62) > 100 && (30..<62).contains { y in
            (728..<760).contains { x in color(x, y) == 0x595959 }
        }, "Missing or faded refresh glyph at 364,15 pt")
        try flat(0..<1, 45..<(height - 45), 0xE3E3E8)
        let shift = sparse ? 192 : 0
        var start = 32
        for y in [92, 328, 812 - shift, 1116 - shift, 1228 - shift] {
            try flat(5..<32, start..<y, 0xFFFFFF)
            try flat(4..<860, y..<(y + 1), 0xECECF0)
            start = y + 1
        }
        try flat(5..<32, start..<(height - 32), 0xFFFFFF)
        for i in 0..<8 {
            let x = 81 + 99 * i
            try flat(x..<(x + 6), 296..<299, i < 4 ? 0x45474E : 0xECECED)
        }
        try flat(52..<812, 302..<327, 0xFFFFFF)
        if sparse {
            try flat(484..<810, 452..<490, 0xFFFFFF)
            try flat(36..<824, 484..<494, 0xFFFFFF)
            try flat(228..<494, 571..<577, 0x5B8A74)
            try flat(504..<603, 571..<577, 0x5B8A74)
            try quotaTick(498, 574)
            try flat(36..<824, 587..<614, 0xFFFFFF)
        } else {
            try quotaTick(248, 504)
            try quotaTick(674, 504)
            for (y, first, second) in [(504, 0x45474E, 0xAE7D53), (636, 0x5B8A74, 0x45474E), (768, 0xA9605A, 0xAE7D53)] {
                try flat(44..<62, y - 3..<y + 3, first)
                try flat(453..<480, y - 3..<y + 3, second)
            }
        }
        let y = 897 - shift
        try require(ink(84..<526, y..<(y + 22)) > 300 && ink(84..<400, y + 31..<y + 56) > 200,
                    "\(name) the decision text must occupy both lines")
        let filled = (84..<828).filter { color($0, 973 - shift) == 0x45474E }
        try require(abs(Double(filled.count) / 744 - 0.80) < 0.015, "\(name) incorrect segmented progress")
    }
}
