import Foundation
import Synchronization
import SQLite3
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testEngine() throws {
        let root = Self.scratch.appending(path:"engine-\(UUID().uuidString)")
        let source = root.appending(path:"sessions")
        let fm = FileManager.default
        try fm.createDirectory(at:source,withIntermediateDirectories:true)
        defer { try? fm.removeItem(at:root) }
        var empty = Bytes()
        empty.put("2026-12-15")
        empty.put(UInt32(0))
        empty.put(UInt32(0))
        try empty.frame(1,1,0).write(to:root.appending(path:"history.bin"))
        let name = "rollout-\(UUID().uuidString).jsonl"
        let log = source.appending(path:name)
        let stamp = Date().formatted(.iso8601)
        func line(_ count: Int) -> Data {
            Data("""
            {"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\(count),"output_tokens":5}}}}

            """.utf8)
        }
        try line(25).write(to:log)
        let gate = DispatchSemaphore(value:0)
        let latest = Mutex<Result<LedgerPulse,Error>?>(nil)
        let engine = Engine(root:root,fixture:source) { result in
            latest.withLock { $0 = result }
            gate.signal()
        }
        func next() throws -> LedgerPulse {
            try require(gate.wait(timeout:.now()+8) == .success,"Engine did not publish the next batch")
            return try latest.withLock { try $0!.get() }
        }
        engine.start()
        let initial = try next()
        equal(initial.isReady,true)
        equal(initial.today,30)
        equal(initial.sequence,1)
        expectFailure { _ = try Journal(root) }
        let writer = try FileHandle(forWritingTo:log)
        try writer.seekToEnd()
        try writer.write(contentsOf:line(39))
        try writer.close()
        let second = try next()
        equal(second.today,44)
        equal(second.sequence,2)
        equal(try engine.finish()?.today,44)
        let ready = Mutex<[Bool]>([])
        let restarted = Engine(root:root,fixture:source) { result in
            if case .success(let snapshot) = result { ready.withLock { $0.append(snapshot.isReady) } }
        }
        restarted.start()
        let end = try restarted.finish()
        equal(ready.withLock { $0 },[false,true])
        equal(end?.today,44)
        equal(end?.sequence,2)
        let names = try fm.contentsOfDirectory(atPath:root.path).sorted()
        equal(names,["history.bin","index.bin","sessions","usage.log"])
        try testThreadPaths(root.appending(path: "threads.sqlite"))
        print("PASS Engine · isolated startup, one writer, monitored append, live path changes and restart")
    }

    private func testThreadPaths(_ file: URL) throws {
        var db: OpaquePointer?
        equal(sqlite3_open(file.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        equal(sqlite3_exec(db, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE threads(id TEXT PRIMARY KEY, rollout_path TEXT, updated_at_ms INTEGER);
            INSERT INTO threads VALUES ('live', '/rollout-first.jsonl', 1);
            """, nil, nil, nil), SQLITE_OK)
        let catalog = Catalog(try Database(.file(file)))
        try catalog.refresh()
        let snapshot = try catalog.threadPaths()
        equal(catalog.recentFiles, ["/rollout-first.jsonl"])
        equal(sqlite3_exec(db, "UPDATE threads SET rollout_path='/rollout-next.jsonl'", nil, nil, nil), SQLITE_OK)
        equal(try catalog.path("live", in: snapshot), "/rollout-first.jsonl")
        equal(try catalog.path("live"), "/rollout-next.jsonl")
        try catalog.refresh()
        equal(catalog.recentFiles, ["/rollout-next.jsonl"])
    }

    @MainActor func testChannel() async throws {
        let pipe = Pipe()
        let channel = Channel(pipe.fileHandleForWriting)
        let (stream,buffer) = AsyncStream<Message>.makeStream()
        Channel.receive(pipe.fileHandleForReading) { msg in
            if let msg { buffer.yield(msg) }
            else { buffer.finish() }
        }
        channel.send(Message(.open,.pipeline))
        for i in 1...2000 { channel.send(Message(.batch,sequence:UInt64(i))) }
        let slot = UUID().uuidString
        channel.send(Message(.account,id:slot))
        let card = LoginCard(id:slot,email:"masked@example.invalid",plan:"Plus",workspace:"work",
                             current:false,saved:true,quota:Quota([UsageWindow(604800,remaining:83)]))
        var status = Message(.status,.accounts)
        status.status = .queued
        status.accounts = [card.summary]
        let text = String(decoding:try JSONEncoder().encode(status),as:UTF8.self)
        precondition(!text.contains("@") && !text.contains(card.email) && !text.contains("workspace"))
        channel.send(status)
        await channel.finish()
        try pipe.fileHandleForWriting.close()
        var received = [Message]()
        for await msg in stream { received.append(msg) }
        equal(received.filter { $0.action != .batch }.map(\.action),[.open,.account,.status])
        equal(received.first?.page,.pipeline)
        equal(received.last { $0.action == .batch }?.sequence,2000)
        equal(received.last?.accounts?.first?.windows.first?.left,83)
        equal(received.last?.status,.queued)
        equal(received.first { $0.action == .account }?.id,slot)
        let disconnected = Pipe()
        let peer = Channel(disconnected.fileHandleForWriting)
        try disconnected.fileHandleForReading.close()
        peer.send(Message(.close))
        await peer.finish()
        try disconnected.fileHandleForWriting.close()
        print("PASS Channel · real pipes, 2000 updates, ordering, masked account, peer exit")
    }

    // Optional real-source smoke test. The writer only sees an independent copy of the three files.
    func auditIngestion() async throws {
        let fm = FileManager.default
        let copy = Self.scratch.appending(path:"catchup-\(UUID().uuidString)")
        let originals = ["history.bin", "index.bin", "usage.log"].map { Self.checkpoint.appending(path: $0) }
        let before = originals.map(FileStamp.init)
        try fm.copyItem(at: Self.checkpoint, to: copy)
        defer { try? fm.removeItem(at:copy) }
        let starting = try LedgerIndex.read(Data(contentsOf:copy.appending(path:"index.bin"),options:.alwaysMapped))
        let caught = Mutex<Result<LedgerPulse,Error>?>(nil)
        let writer = Engine(root:copy) { event in caught.withLock { $0 = event } }
        writer.start()
        let final = try writer.finish()
        let snapshot = try caught.withLock { try $0?.get() }
        try require(snapshot?.isReady == true && final != nil,"No ready checkpoint after catch-up")
        try Check.replay(copy)
        let index = try LedgerIndex.read(Data(contentsOf:copy.appending(path:"index.bin"),options:.alwaysMapped))
        equal(final?.today,index.snapshot().today)
        let source = TokenSource()
        let feed = LedgerFeed(source:source)
        let withSources = try await feed.load(root:copy)
        let snapshotDay = try await source.snapshot(root:copy,after:withSources.lockedThrough)
        let panel = index.snapshot().projected(snapshotDay)
        var filter = AuditFilter()
        filter.range = 0
        let dashboard = AuditReport(withSources,filter)
        equal(panel.today,dashboard.total.tokens)
        equal(panel.cached, dashboard.total.usage.cache + dashboard.total.usage.write)
        if dashboard.hourlyComplete { equal(panel.hours,dashboard.hourly.map(\.sum.tokens)) }
        print("today · panel and dashboard",panel.today,"cached",panel.cached)
        try require(originals.map(FileStamp.init) == before, "Read-only ledger checkpoint changed")
        print("PASS Catch-up · copy",starting.seq,"→",index.seq,"raw",index.total,
              "projected",AuditReport(withSources,AuditFilter()).total.tokens,"sources",withSources.sources.count)
    }
}
