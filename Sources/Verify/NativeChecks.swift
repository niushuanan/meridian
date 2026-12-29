import AppKit
import Instrument
import WorkbenchCore

enum NativeChecks {
    static func digest() async throws {
        let snapshot = try FactorySnapshot(FactoryLedger(root: LedgerPulse.root).histories())
        for window in [DigestWindow.rolling(hours: 1), .rolling(hours: 3), .init(.day), .init(.week), .init(.month)] {
            let summary = snapshot.summary(window, project: "")
            try require(summary.flatMap(\.events).count == snapshot.recent(window, project: "").count,
                        "Summary diverged from check-ins")
            print("PASS", window.key, summary.count, "tasks")
        }
    }

    @MainActor static func memory() async throws {
        let snapshot = try await MemorySample.read()
        let sample = snapshot.system
        let apps = snapshot.apps
        try require(sample.total == ProcessInfo.processInfo.physicalMemory, "hw.memsize differs")
        try require(sample.used == min(sample.total, sample.appMemory + sample.wired + sample.compressed) &&
                    sample.used + sample.cached + sample.free == sample.total, "Memory accounting differs")
        let pids = apps.flatMap(\.processes).map(\.pid).sorted()
        try require(!pids.isEmpty && !zip(pids, pids.dropFirst()).contains(where: { $0 == $1 }), "Duplicate or missing PID")
        let tiles = MemoryTile.layout(apps, width: 1180, height: 580)
        let total = Double(apps.reduce(UInt64(0)) { $0 + $1.bytes })
        var area = 0.0
        for tile in tiles {
            let app = tile.app
            let part = tile.frame.width * tile.frame.height
            try require(abs(part - Double(app.bytes) / total) < 1e-10, "Tile area differs")
            try require(app.processes.map(\.bytes).sorted(by: >) == app.processes.map(\.bytes), "Child order differs")
            try require(app.bytes == app.processes.reduce(0) { $0 + $1.bytes }, "Child memory differs")
            area += part
        }
        try require(abs(area - 1) < 1e-10, "Treemap gap")
        print("memory", sample.generatedAt.formatted(.iso8601), "bytes total", sample.total, "app", sample.appMemory,
              "wired", sample.wired, "compressed", sample.compressed, "used", sample.used, "cached", sample.cached, "free", sample.free)
        print("swap", sample.swapUsed.map(String.init) ?? "-", sample.swapTotal.map(String.init) ?? "-",
              "pressure", sample.pressureLevel, sample.pressure)
        let densities = [MemoryTile.Density.normal, .small, .tiny].map { type in
            type.rawValue + "=" + String(tiles.filter { $0.density == type }.count)
        }
        print("treemap", tiles.count, "groups", pids.count, "pids", Int(total), "bytes", String(format:"%.12f", area),
              densities.joined(separator: " "))
        let art = MemoryArtwork.shared
        for tile in tiles.prefix(5) {
            let app = tile.app
            let icon = art.icon(for: app)
            try require(icon === art.icon(for: app) && icon.isValid, "Icon cache mismatch")
            let rect = tile.frame
            let coords = [rect.minX, rect.minY, rect.width, rect.height].map { String(format: "%.6f", $0) }
            print("tile", app.name, app.bytes, app.processes.count, coords.joined(separator: ","),
                  tile.density.rawValue, String(format: "#%06X", art.color(for: app)))
        }
        print("PASS Memory · system totals, physical footprint, unique child PIDs, native icons and normalized area")
    }

    static func pipeline() async throws {
        let ledger = FactoryLedger(root: LedgerPulse.root)
        let data = try FactorySnapshot(ledger.histories())
        let active = try ledger.active()
        try require(active == data.tasks.filter { $0.state != .done }.map(\.latest), "Menu and workspace differ")
        print("PASS Factory · \(active.count) active tasks · \(data.feed.count) check-ins")
    }
}
