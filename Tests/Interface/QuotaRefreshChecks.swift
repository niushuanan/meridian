import Foundation
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

private actor RefreshTrace {
    var rooms = [String](), starts = [Int](), delays = [Int]()
    var peak = 0, running = 0, elapsed = 0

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
        return QuotaResponse(Data(#"{"rate_limit":{"primary_window":{"used_percent":12,"limit_window_seconds":18000}}}"#.utf8), 200)
    }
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
        func state(_ service: RefreshTrace, _ at: Date) -> AccountState {
            let reader = QuotaReader(store, now: { at }, transport: { try await service.serve($0) })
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
        await reopened.tick(start.addingTimeInterval(600))
        let chosen = await second.rooms, waits = await second.delays
        let after = try [active, two].map { FileStamp(try store.folder($0).appending(path: "cooldown.json")) }
        try require(chosen == ["room-a"] && waits.isEmpty && untouched == after, "Single refresh touched another account")
        reopened.refreshAccount(id: two)
        reopened.stopRefreshing()
        await reopened.finish()
        try require(!reopened.refreshing && reopened.refreshingID == nil, "Cancel left a spinning card")
        print("PASS Account refresh · active first, peak \(peak), gaps \(delays) ms, single target, no polling")
    }
}
