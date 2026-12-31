import AppKit
import ImageIO
@testable import Instrument

enum Screens {
    static let names = [
        "agent-home", "agent-commander", "agent-info", "agent-scope", "agent-scope-edit", "agent-scope-compact",
        "agent-listening", "agent-confirm", "agent-top3", "agent-dispatch", "agent-flight", "agent-delivered",
        "agent-confirm-compact", "hud-listening", "hud-locating", "hud-streaming", "hud-rerouting",
        "hud-plain", "hud-confirm", "hud-top3",
        "hud-unconfirmed", "hud-queued",
        "v8-lightbox-wide", "v8-lightbox-compact",
        "v8-timeline-wide", "v8-launch-wide", "v8-codex-wide", "v8-factory-wide", "v8-drawer-wide",
        "v8-drawer-more-wide", "v8-status-wide", "v8-stages-wide", "v8-stages-compact",
        "v8-stages-late-wide", "v8-stages-filtered-wide", "v8-stages-launch-wide", "v8-history-wide", "v8-summary-wide",
        "v8-summary-24h-wide", "v8-empty-wide",
        "v8-idle-timeline-wide", "v8-expanded-wide", "v8-idle-stages-wide", "v8-idle-workshop-wide", "v8-stages-done-wide",
        "v8-timeline", "v8-project", "v8-timeline-compact", "v8-feed-compact", "v8-factory-compact",
        "v8-drawer-compact", "v8-summary-compact", "v8-command-wide", "v8-command-compact",
        "01-token-monitor", "01b-token-history", "01c-cumulative-cny",
        "01d-dropdown-client-open", "01e-dropdown-model-open", "01f-dropdown-vendor-open",
        "01g-forecast-hourly", "01h-cny-input", "01i-token-filters", "01j-token-analysis", "01k-token-applied",
        "01l-forecast-3h", "01m-client-table", "01n-cumulative-7d", "01o-cumulative-30d", "01p-cumulative-all",
        "01q-token-modular-forecast", "01r-token-module-expanded",
        "02g-accounts-cards-relay", "02h-accounts-list-relay-confirm", "02i-accounts-compact",
        "02j-accounts-relay-remove-confirm", "02k-accounts-list-relay", "02l-accounts-card-remove-confirm",
        "02m-auto-switch-wide", "02n-auto-panel-wide", "02o-auto-off-wide",
        "02p-auto-switch-compact", "02q-auto-panel-compact",
        "02-codex-accounts", "02a-account-cards", "02b-account-confirm",
        "02c-account-policy", "02d-account-more", "02e-account-hover", "02f-account-sparse",
        "04-memory-board",
        "04b-memory-apps", "05-menubar-popover", "05b-menubar-sparse", "06-cmdk-focused-ai",
        "07-compact-960x640", "07b-compact-accounts",
        "07d-compact-memory", "07e-compact-history",
        "07g-compact-lenses", "07h-compact-details", "07j-compact-filters",
        "08-rhythm-platforms", "08a-rhythm-usage",
        "08b-rhythm-cache", "08c-rhythm-calls", "09-ranking-drill",
        "09b-ranking-week", "09c-ranking-month", "09d-ranking-day", "10-vendors-cost",
        "10b-types-calls", "10c-pareto-output", "10d-costs-heatmap",
        "10e-heatmap-cost", "10f-platform-migration", "10g-model-lifecycle",
        "10h-heatmap-tokens", "10i-cumulative-cost", "10j-cumulative-calls", "10k-cumulative-output",
        "11-model-summary", "11b-model-monthly", "11c-model-daily"
    ]

    static func check(_ executor: SampleProcessExecutor, keep: Bool = false) throws {
        let work = executor.work
        let directory = work.appending(component: keep ? "QA" : "QA-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let movie = directory.appending(path: "v8-media-review.gif")
        defer {
            if !keep {
                unlink(movie.path)
                for item in names { unlink(directory.appending(path: item + ".png").path) }
                rmdir(directory.path)
            }
        }
        let process = Process()
        process.executableURL = executor.executable
        process.arguments = ["--capture-qa", directory.path]
        try executor.run(process)
        process.waitUntilExit()
        try require(process.terminationStatus == 0, "Capture command failed")
        let actual = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        try require(actual == (names.map { $0 + ".png" } + [movie.lastPathComponent]).sorted(), "Missing or unexpected acceptance image")
        guard let clip = CGImageSourceCreateWithURL(movie as CFURL, nil),
              CGImageSourceGetCount(clip) == 11, CGImageSourceCreateImageAtIndex(clip, 10, nil) != nil
        else { throw Problem("无法回放灯箱验收动图") }
        final class Collector: @unchecked Sendable {
            let lock = NSLock()
            var lines = 0, pixels = 0
            var failure: Error?
        }
        let collector = Collector()
        DispatchQueue.concurrentPerform(iterations: names.count) { index in
            collector.lock.lock()
            let stopped = collector.failure != nil
            collector.lock.unlock()
            if stopped { return }
            let name = names[index]
            do {
                try autoreleasepool {
                    let url = directory.appending(path: name + ".png")
                    guard let raster = NSBitmapImageRep(data: try Data(contentsOf: url)) else {
                        throw Problem("Unreadable \(name)")
                    }
                    let menu = name.hasPrefix("05"), compact = name.hasPrefix("07") || name.hasSuffix("-compact")
                    let wide = name == "01-token-monitor" || name.hasSuffix("-wide")
                    let expected = name.hasPrefix("hud-") ? (1120, 920) : menu ? (864, name.hasPrefix("05b") ? 1116 : 1308) : compact ? (1920, 1280) : wide ? (2560, 1600) : (2360, 1480)
                    try require((raster.pixelsWide, raster.pixelsHigh) == expected, "Invalid Retina size for \(name)")
                    let surface = try UsageSurfaceChecks(raster, name)
                    try surface.coolSurfaces()
                    if !name.hasPrefix("hud-") && !name.hasPrefix("agent-") {
                        try accountMarks(raster, name)
                        if name.contains("-auto-") { try autoSwitch(raster, name) }
                        if UsageSurfaceChecks.handles(name) { try surface.check() }
                        else { try pipeline(raster, name) }
                    }
                    collector.lock.lock()
                    collector.lines += raster.pixelsHigh
                    collector.pixels += raster.pixelsHigh * raster.pixelsWide
                    collector.lock.unlock()
                }
            } catch {
                collector.lock.lock()
                if collector.failure == nil { collector.failure = error }
                collector.lock.unlock()
            }
        }
        if let error = collector.failure { throw error }
        let lines = collector.lines, pixels = collector.pixels
        print("PASS Capture · \(names.count) native 2× PNGs · \(lines) scanlines · \(pixels) pixels · every scanline checked for warm surfaces, 7 chart scrubs, floating filters, relay cards, auto switch, centered confirm dialogs, digest, compact and empty states, quotas, pipeline and timeline")
    }

    private static func autoSwitch(_ image: NSBitmapImageRep, _ name: String) throws {
        let width = image.pixelsWide, height = image.pixelsHigh
        var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
        func rgb(_ x: Int, _ y: Int) -> Int {
            image.getPixel(&pixel, atX: x, y: y)
            return pixel[0] * 65536 + pixel[1] * 256 + pixel[2]
        }
        for area in [472..<720, (width - 760)..<(width - 510), (width - 355)..<(width - 60)] {
            var ink = 0
            for y in (height - 62)..<(height - 26) {
                for x in area where rgb(x, y) >> 16 < 135 { ink += 1 }
            }
            try require(ink > 450, "\(name) missing backup time or single-line trigger at \(area)")
        }
        let right = (424..<width).last { rgb($0, height - 44) == 0xECECEF }
        if name.contains("-switch-") {
            return try require(right == nil, "\(name) closed trigger still highlighted")
        }
        guard let right, right >= 1152 else { throw Problem("\(name) missing open trigger") }
        let left = right - 727, bottom = height - 85
        let compact = name.hasSuffix("-compact"), off = name.contains("-off-")
        // A 42pt row separates the three-account and four-account layouts.
        let top = bottom - 792 - (compact ? 84 : 0)
        for (x, y) in [(left, top + 100), (right, top + 100), (left + 100, top), (left + 100, bottom)] {
            try require(rgb(x, y) == 0xE3E3E8, "\(name) 364pt panel edge at \(x), \(y)")
        }
        try require(((bottom + 1)..<(bottom + 13)).allSatisfy { rgb(right - 38, $0) == 0xFFFFFF } &&
                    rgb(right - 38, bottom + 13) == 0xECECEF, "\(name) missing 6pt gap")
        try require((rgb(right - 86, top + 49) == 0x1C1C21) == !off &&
                    (rgb(right - 86, height - 172) == 0x1C1C21) == !off, "\(name) switch appearance")
        if !off {
            try require(rgb(left + 48, top + 392) == 0xF9F9FB &&
                        rgb(left + 255, top + 211) == (compact ? 0xF1F1F4 : 0xFFFFFF), "\(name) list or selected preset")
        }
    }

    // Sample the middle gradient stop of the actual 2× icons, clear of the >_ cutout.
    static func accountMarks(_ image: NSBitmapImageRep, _ name: String) throws {
        func codex(_ role: String, _ x: Int, _ y: Int) throws {
            var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
            image.getPixel(&pixel, atX: x, y: y)
            try require(zip(pixel, [0x7A, 0x9D, 0xFF]).allSatisfy { abs($0 - $1) <= 10 },
                        "\(name) · \(role) must show the Codex cloud, got \(pixel)")
        }
        switch name {
        case "02-codex-accounts":
            try codex("sidebar", 51, image.pixelsHigh - 137)
            try codex("header", 490, 44)
            try codex("official account row", 518, 226)
        case "02a-account-cards", "02g-accounts-cards-relay": try codex("official account card", 1450, 170)
        case "02e-account-hover": try codex("hovered account row", 518, 327)
        case "05-menubar-popover", "05b-menubar-sparse": try codex("StatusPanel", 52, 432)
        case "06-cmdk-focused-ai", "v8-command-wide", "v8-command-compact":
            try codex("account switch", image.pixelsWide / 2 - 579, image.pixelsHigh / 2 + 67)
        default: break
        }
    }

    // Scan the original Retina samples. Stay clear of text, brand colors and antialiased corners.
    static func pipeline(_ image: NSBitmapImageRep, _ name: String) throws {
        var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
        func scan(_ xs: Range<Int>, _ ys: Range<Int>, _ rgb: [Int]? = nil) throws {
            for y in ys {
                for x in xs {
                    image.getPixel(&pixel, atX: x, y: y)
                    let valid = rgb.map { pixel.starts(with: $0) } ??
                        (pixel[0] <= pixel[1] && pixel[1] <= pixel[2])
                    if !valid || (pixel.count == 4 && pixel[3] != 255) {
                        throw Problem("\(name) background at \(x), \(y) px · \(pixel)")
                    }
                }
            }
        }
        let white = [255, 255, 255], rule = [236, 236, 240], line = [227, 227, 232]
        let ink = [28, 28, 33]
        let height = image.pixelsHigh
        func lettering(_ xs: Range<Int>, _ ys: Range<Int>, _ color: [Int]) throws {
            for y in ys {
                for x in xs {
                    image.getPixel(&pixel, atX: x, y: y)
                    if pixel.starts(with: color) { return }
                }
            }
            throw Problem("\(name) missing text in \(xs), \(ys) px")
        }
        if name.hasPrefix("v8-lightbox-") {
            let compact = name.hasSuffix("-compact")
            let left = compact ? 58 : 256, top = compact ? 58 : 128
            let right = image.pixelsWide - left, bottom = height - top
            try scan((left + 50)..<(right - 50), (top + 6)..<(top + 12), white)
            try lettering((left + 110)..<(right - 250), (top + 20)..<(top + 80), ink)
            try lettering((right - 280)..<(right - 60), (bottom - 84)..<(bottom - 24), [234, 246, 237])
            return
        }
        if name.hasPrefix("06-") || name.hasPrefix("v8-command-") {
            // The dimmed sidebar sits behind the centered command panel at every window size.
            let x = image.pixelsWide / 2, y = height / 2
            try scan(423..<424, 32..<120, [207, 207, 211])
            try scan((x - 520)..<(x + 520), (y - 290)..<(y - 280), [244, 244, 246])
            try scan((x - 520)..<(x + 520), (y + 38)..<(y + 44), [236, 236, 239])
            try scan((x - 520)..<(x + 520), (y + 320)..<(y + 321), rule)
            try lettering((x - 540)..<x, (y - 155)..<(y - 60), ink)
            return
        }
        try scan(423..<424, 32..<(height - 32), line)
        try scan(5..<16, 100..<(height - 100), [244, 244, 246])
        let drawer = name.hasPrefix("v8-drawer-")
        try scan(424..<442, 4..<87, drawer ? [243, 243, 243] : white)
        try scan(424..<442, 87..<88, drawer ? [225, 225, 229] : rule)
        let width = image.pixelsWide
        if drawer {
            let edge = width - 800
            try scan((edge + 2)..<(edge + 16), 6..<87, white)
            try scan((edge + 2)..<(edge + 16), 87..<88, rule)
            try lettering((edge + 18)..<(width - 44), 124..<225, ink)
        } else if name.hasPrefix("v8-timeline") {
            try lettering(446..<988, 128..<326, ink)
            if !name.hasSuffix("-compact") {
                let division = 424 + Int(floor(Double(width - 424) * 0.29)) * 2
                try lettering((division + 30)..<(width - 60), 130..<208, ink)
            }
        } else if ["v8-stages-wide", "v8-stages-late-wide", "v8-stages-compact"].contains(name) {
            let compact = name.hasSuffix("-compact")
            let stages = WorkflowConfig.v8.stages
            let visible = name == "v8-stages-late-wide" ? stages.suffix(4) : stages.prefix(compact ? 3 : 4)
            for (index, stage) in visible.enumerated() {
                let x = 444 + index * (compact ? 492 : 528)
                let delivered = stage.role == .terminal
                let title = stage.role == .approval ? [153, 96, 16] : delivered ? [57, 121, 85] : ink
                try lettering((x + 24)..<(x + 300), 214..<270, title)
                let empty = compact && index == 2
                try scan((x + 40)..<(x + 240), (height - 100)..<(height - 94),
                         delivered ? [241, 249, 243] : empty ? [249, 249, 251] : [244, 244, 246])
                if !empty { try scan((x + 24)..<(x + 32), 356..<374, white) }
            }
        } else if name == "v8-factory-wide" {
            for index in 0..<4 {
                let start = 456 + index * ((width - 488) / 4)
                try lettering(start..<(start + 440), 128..<340, index == 3 ? [153, 96, 16] : ink)
            }
        } else if name == "v8-empty-wide" {
            try scan(440..<(width - 24), 141..<270, white)
        }
    }
}
