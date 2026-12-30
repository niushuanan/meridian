import Foundation
import Synchronization
@testable import Dashboard
@testable import Instrument
@testable import MenuPanel
@testable import WorkbenchCore

private actor RefreshTrace {
    var rooms = [String](), starts = [Int](), delays = [Int]()
    var peak = 0, running = 0, elapsed = 0
    var status = 200, usedPercent = 12

    func configure(status: Int = 200, usedPercent: Int = 12) {
        self.status = status
        self.usedPercent = usedPercent
    }

    func sleep(_ ms: Int) {
        delays.append(ms)
        elapsed += ms
    }

    func serve(_ request: URLRequest) async throws -> QuotaResponse {
        running += 1
        peak = max(running, peak)
        defer { running -= 1 }
        rooms.append(request.value(forHTTPHeaderField: "ChatGPT-Account-Id") ?? "")
        starts.append(elapsed)
        try await Task.sleep(for: .milliseconds(10))
        elapsed += 10
        guard status == 200 else { return QuotaResponse(Data(), status) }
        return QuotaResponse(Data(#"{"rate_limit":{"primary_window":{"used_percent":\#(usedPercent),"limit_window_seconds":18000}}}"#.utf8), 200)
    }
}

private final class MutableClock: Sendable {
    private let current: Mutex<Date>
    init(_ date: Date) { current = Mutex(date) }
    func set(_ date: Date) { current.withLock { $0 = date } }
    func now() -> Date { current.withLock { $0 } }
}

extension InterfaceChecks {
    func testQuotaRefresh(_ work: URL) async throws {
        let root = work.appending(path: UUID().uuidString)
        try PrivateFile.directory(root)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = AccountStore(codexHome: root, vault: root.appending(path: "vault"))
        try PrivateFile.replace(store.auth, with: fakeLogin("z"))
        let active = try store.storeCurrent()
        let temp = root.appending(path: "mock")
        func add(_ name: String) throws -> String {
            try PrivateFile.replace(temp, with: fakeLogin(name))
            return try store.importLogin(from: temp)
        }
        let one = try add("a"), two = try add("b")
        let first = RefreshTrace(), second = RefreshTrace()
        let start = Date()
        let clock = MutableClock(start)
        func state(_ service: RefreshTrace, _ at: Date) -> AccountState {
            clock.set(at)
            let reader = QuotaReader(store, now: { clock.now() }, transport: { try await service.serve($0) })
            return AccountState(store: store, online: store.auth, now: at, preferences: nil,
                                coordinator: SwitchCoordinator(store, running: { false }),
                                quotaReader: reader, wait: { await service.sleep($0) })
        }
        let model = state(first, start)
        await model.load()
        model.list.saved.reverse()
        model.refresh()
        model.refreshAccount(id: one)
        try require(model.refreshing && model.refreshingID == nil, "A bulk request marked a single card")
        await model.finish()
        let rooms = await first.rooms, delays = await first.delays, times = await first.starts, peak = await first.peak
        try require(rooms.count == 3 && rooms.first == "room-z" && rooms.sorted() == ["room-a", "room-b", "room-z"],
                    "Bulk refresh did not query exactly the three accounts, active first")
        try require(peak == 1 && delays.count == 2 && delays.allSatisfy { (400...650).contains($0) } &&
                    zip(times.dropFirst(), times).map { $0 - $1 - 10 } == delays, "Quota requests overlapped or missed jitter")
        try require(!model.refreshing && model.cards.allSatisfy { $0.quota?.windows.first?.remaining == 88 }, "Stale card")
        let untouched = try [active, two].map { FileStamp(try store.folder($0).appending(path: "cooldown.json")) }
        let reopened = state(second, start.addingTimeInterval(46))
        await reopened.load()
        reopened.refreshAccount(id: one)
        try require(reopened.refreshing && reopened.refreshingID == one, "Missing single-account refresh feedback")
        await reopened.finish()
        try require(!reopened.refreshing && reopened.refreshingID == nil, "The single-account indicator did not stop")
        await reopened.tick(start.addingTimeInterval(299), autoRefresh: true)
        let chosen = await second.rooms, waits = await second.delays
        let after = try [active, two].map { FileStamp(try store.folder($0).appending(path: "cooldown.json")) }
        try require(chosen == ["room-a"] && waits.isEmpty && untouched == after, "Single refresh or <5m tick touched another account")
        reopened.refreshAccount(id: two)
        reopened.stopRefreshing()
        await reopened.finish()
        try require(!reopened.refreshing && reopened.refreshingID == nil, "Cancel left a spinning card")

        // 5-minute auto-refresh updates only stale accounts (active & two), skipping recently refreshed one.
        let auto = RefreshTrace()
        await auto.configure(status: 200, usedPercent: 25)
        let bg = state(auto, start.addingTimeInterval(299))
        var published = [Message]()
        bg.onUpdate = { published.append($0) }
        await bg.load()
        bg.refreshIfStale(at: start.addingTimeInterval(279), grace: AccountState.autoRefreshGrace)
        await bg.finish()
        try require(await auto.rooms.isEmpty, "Auto-refresh ran before the 5-minute threshold")
        clock.set(start.addingTimeInterval(300))
        await bg.tick(start.addingTimeInterval(300), autoRefresh: true)
        await bg.finish()
        let autoRooms = await auto.rooms
        try require(autoRooms == ["room-z", "room-b"], "5m auto-refresh did not target stale accounts active-first: \(autoRooms)")
        try require(bg.cards.first { $0.id == active }?.quota?.windows.first?.remaining == 75 &&
                    bg.cards.first { $0.id == two }?.quota?.windows.first?.remaining == 75 &&
                    bg.cards.first { $0.id == one }?.quota?.windows.first?.remaining == 88 &&
                    published.last?.accounts?.first?.windows.first?.left == 75,
                    "Auto-refresh did not update stale cards or notify the menu bar")

        // External CLI refresh written to disk is synced without another network request.
        try store.cache(Quota([UsageWindow(18000, remaining: 64)], updated: start.addingTimeInterval(310)), for: one)
        clock.set(start.addingTimeInterval(346))
        bg.refreshIfStale(at: start.addingTimeInterval(346))
        await bg.finish()
        try require(await auto.rooms == ["room-z", "room-b"] &&
                    bg.cards.first { $0.id == one }?.quota?.windows.first?.remaining == 64,
                    "Fresh disk cache triggered a redundant request or was ignored")

        // Auto-refresh failures preserve existing note, keep cached readings, and back off for 5 minutes.
        let failing = RefreshTrace()
        await failing.configure(status: 503)
        let silent = state(failing, start.addingTimeInterval(650))
        await silent.load()
        silent.note = "已有提示"
        clock.set(start.addingTimeInterval(650))
        silent.refreshIfStale(at: start.addingTimeInterval(650))
        await silent.finish()
        let failedCount = await failing.rooms.count
        try require(failedCount == 3 && silent.note == "已有提示" &&
                    silent.cards.first { $0.id == active }?.quota?.windows.first?.remaining == 75,
                    "Auto-refresh error overwrote note or cleared cached readings")
        clock.set(start.addingTimeInterval(700))
        silent.refreshIfStale(at: start.addingTimeInterval(700))
        await silent.finish()
        try require(await failing.rooms.count == failedCount, "Failed auto-refresh retried before 5 minutes")

        // Menu bar background scheduler enforces 5-minute cadence, grace window, and expiry.
        var schedule = MenuQuota()
        let t0 = start
        try require(schedule.shouldRefresh(accounts: [], loaded: false, now: t0), "Unloaded menu must trigger initial fetch")
        try require(!schedule.shouldRefresh(accounts: [], loaded: false, now: t0.addingTimeInterval(60)), "Initial fetch did not back off")
        let freshCard = QuickAccount(active, "z***", "Pro", true, [.init("5h", 80, reset: t0.addingTimeInterval(3600))], stamp: t0.addingTimeInterval(2))
        try require(!schedule.shouldRefresh(accounts: [], loaded: true, now: t0.addingTimeInterval(400)), "Empty roster should not poll")
        try require(!schedule.shouldRefresh(accounts: [freshCard], loaded: true, now: t0.addingTimeInterval(240)), "Fresh menu card refreshed early")
        try require(schedule.shouldRefresh(accounts: [freshCard], loaded: true, now: t0.addingTimeInterval(300)), "5m menu tick missed grace window")
        try require(!schedule.shouldRefresh(accounts: [freshCard], loaded: true, now: t0.addingTimeInterval(360)), "Menu scheduler repeated inside 5m")
        schedule.noteRequested(t0.addingTimeInterval(400))
        try require(!schedule.shouldRefresh(accounts: [freshCard], loaded: true, now: t0.addingTimeInterval(600)), "Manual refresh did not delay auto-refresh")
        let expiredCard = QuickAccount(active, "z***", "Pro", true, [.init("5h", 80, reset: t0.addingTimeInterval(650))], stamp: t0.addingTimeInterval(640))
        try require(schedule.shouldRefresh(accounts: [expiredCard], loaded: true, now: t0.addingTimeInterval(680)), "Expired menu quota did not trigger refresh")
        print("PASS Account refresh · active first, peak \(peak), gaps \(delays) ms, single target, 5m auto-refresh, disk sync, silent backoff, menu schedule")
    }
}
