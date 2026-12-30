import AppKit
import QuartzCore
@testable import Instrument
@testable import Dashboard
@testable import WorkbenchCore

/// A real NSHostingView with all pages mounted. Measure work submitted on the main
/// actor up to the Core Animation commit. Settling time and screen refresh are separate.
@MainActor enum TabSwitchBenchmark {
    private static let clock = ContinuousClock()
    private static let targets: [Page] = Page.allCases.filter { $0 != .token } + [.token]

    private struct Timing {
        let target: Page
        let dispatch, layout, display, commit: Double
    }

    static func run() async throws {
        let model = Scenes.make()
        let folder = URL.currentDirectory().appending(path: "benchmark-media")
        let samples = try MediaFixture(folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        model.delivery.data = Scenes.factory(media: [WorkMedia(path: samples.gif.path), WorkMedia(path: samples.png.path)])
        // Default runs keep the sample ledger and never probe the user's Codex directory.
        if CommandLine.arguments.contains("--ledger"),
           let book = try? await LedgerFeed(source: TokenSource(fetch: { nil })).load() {
            model.token.install(book)
        }
        model.accounts.list = Accounts()
        guard let book = model.token.book, let report = model.token.daily,
              let memory = model.memory.snapshot else { throw Problem("无法预热账本和内存样本") }
        try require(report.journey.count > 0 && !book.clients.isEmpty && !memory.apps.isEmpty, "Empty tab benchmark")
        print("TabSwitchBenchmark · isolated · \(book.clients.count) clients · \(report.journey.count) days ·",
              "\(model.accounts.cards.count) mock cards · \(model.delivery.activeCount) sample tasks ·",
              "\(model.delivery.history.count) records · \(memory.apps.count) app groups ·",
              "\(model.commands.options.count) AI options")
        let controller = DashboardWindow(model)
        defer { controller.window.close() }
        controller.window.ignoresMouseEvents = true
        controller.show(activate: false)
        try await Capture.settle(controller.window)
        let maximum = controller.window.screen?.maximumFramesPerSecond ?? 0
        print("TabSwitchBenchmark · screen maximum", maximum, "Hz · 120 Hz target · navigation through CA commit")
        try await measure(controller, label: "隔离样本")
        if model.accounts.cards.count < 5 {
            model.accounts.now = Scenes.now
            model.accounts.list = Scenes.accounts()
            try await Capture.settle(controller.window)
            try require(model.accounts.cards.count == 5, "Expected the five-card account fixture")
            try await measure(controller, label: "隔离样本 + 五账号")
            try await paced(controller)
        }
    }

    private static func measure(_ controller: DashboardWindow, label: String) async throws {
        print("TabSwitchBenchmark ·", label)
        // Prime framework caches, including the first layout of initially transparent tabs.
        for target in targets {
            _ = try switchTo(target, controller)
            try await Capture.settle(controller.window)
        }
        var samples = [Timing]()
        for _ in 0..<20 {
            for page in targets {
                samples.append(try switchTo(page, controller))
                try await Task.sleep(for: .milliseconds(150))
            }
        }
        try require(samples.count == targets.count * 20, "Incomplete tab cycles")
        let dispatch = distribution(samples.map(\.dispatch))
        let commit = distribution(samples.map(\.commit))
        for target in targets {
            let group = samples.filter { $0.target == target }
            try require(group.count == 20, "Incomplete target samples")
            let stats = distribution(group.map(\.commit))
            print("TabSwitchBenchmark · \(target.title) · n=20 ·", describe(stats))
        }
        print("TabSwitchBenchmark · navigate only · n=\(samples.count) ·", describe(dispatch))
        print("TabSwitchBenchmark · through layout ·", describe(distribution(samples.map(\.layout))))
        print("TabSwitchBenchmark · through display ·", describe(distribution(samples.map(\.display))))
        print("TabSwitchBenchmark · MainActor through commit · n=\(samples.count) ·", describe(commit))
        try require(commit.p50 < 8 && commit.p95 < 16, "Tab switch P50 must be <8 ms and P95 <16 ms")
        print("PASS TabSwitchBenchmark ·", label, "· \(targets.count) pages, 20 full cycles, \(samples.count) real page changes")
    }

    // Stress the same mounted pages on an 8.33ms request schedule. This measures
    // main-thread work even on a slower screen, never a claim about scan-out.
    private static func paced(_ controller: DashboardWindow) async throws {
        var samples = [Double]()
        let start = clock.now
        for i in 0..<(targets.count * 20) {
            let target = start.advanced(by: .nanoseconds(1_000_000_000 * i / 120))
            try await clock.sleep(until: target, tolerance: .microseconds(50))
            samples.append(try switchTo(targets[i % targets.count], controller).commit)
        }
        let elapsed = ms(start.duration(to: clock.now))
        let result = distribution(samples)
        print("TabSwitchBenchmark · 120 Hz schedule · n=\(samples.count) ·", describe(result),
              String(format: "· total %.2f ms", elapsed))
        try require(result.p50 < 8 && result.p95 < 16, "120 Hz main-thread budget exceeded")
        print("PASS 120 Hz schedule · \(samples.count) page changes · five fixture accounts")
    }

    private static func switchTo(_ page: Page, _ controller: DashboardWindow) throws -> Timing {
        let model = controller.model
        try require(model.page != page, "No-op navigation would skew the benchmark")
        let start = clock.now
        model.navigate(page)
        let dispatched = clock.now
        controller.host.layoutSubtreeIfNeeded()
        let layout = clock.now
        controller.window.displayIfNeeded()
        let display = clock.now
        CATransaction.flush()
        let end = clock.now
        try require(model.page == page, "Unexpected tab after switch")
        return Timing(target: page, dispatch: ms(start.duration(to: dispatched)), layout: ms(start.duration(to: layout)),
                      display: ms(start.duration(to: display)), commit: ms(start.duration(to: end)))
    }

    private static func ms(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1_000 + Double(parts.attoseconds) / 1e15
    }

    private typealias Stats = (p50: Double, p95: Double, max: Double)
    private static func distribution(_ values: [Double]) -> Stats {
        let ordered = values.sorted()
        func rank(_ p: Double) -> Double { ordered[Int(ceil(Double(ordered.count) * p)) - 1] }
        return (rank(0.5), rank(0.95), ordered.last!)
    }

    private static func describe(_ stats: Stats) -> String {
        String(format: "P50 %.3f ms · P95 %.3f ms · max %.3f ms", stats.p50, stats.p95, stats.max)
    }
}
