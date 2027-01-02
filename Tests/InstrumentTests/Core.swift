import Foundation
@testable import Instrument

@main struct Core: Sendable {
    static let scratch = URL(fileURLWithPath:FileManager.default.currentDirectoryPath,isDirectory:true)
    static let checkpoint = scratch.appending(path: "checkpoint")

    static func main() async {
        do { try await run() }
        catch {
            FileHandle.standardError.write(Data(("FAIL · " + error.localizedDescription + "\n").utf8))
            exit(1)
        }
    }

    static func run() async throws {
        try require(scratch.lastPathComponent == "work" &&
                    scratch.deletingLastPathComponent().lastPathComponent.hasPrefix("meridian-checks."),
                    "Run the isolated suite with zsh Tests/run.zsh")
        let suite = Self()
        if CommandLine.arguments.contains("--phone") { return try await suite.testRemoteApprovals() }
        if CommandLine.arguments.contains("--audit-ingestion") { return try await suite.auditIngestion() }
        if CommandLine.arguments.contains("--audit-writes") { return try suite.measureWrites() }
        if CommandLine.arguments.contains("--relay") { return try await suite.testRelaySwitch() }
        if CommandLine.arguments.contains("--cli") {
            try await withThrowingTaskGroup(of: Void.self) { group in
                group.addTask { try suite.testCLI() }
                group.addTask { try suite.testConfigCLI() }
                try await group.waitForAll()
            }
            return
        }
        suite.testBilling()
        try suite.testPartialLineAndLargePayload()
        suite.testSourceBoundary()
        try suite.testAtomicReplay()
        try suite.testLiveTail()
        try suite.testSegment()
        try suite.testCalendarMath()
        try suite.testReceiptIndex()
        try suite.testResponseCheckpoint()
        try await suite.testFactory()
        try suite.testFactoryDelta()
        try suite.testParallelWork()
        try await suite.testExecutionStore()
        try await suite.testWorkspaceBinding()
        try suite.testHandoff()
        try await suite.testCodexSession()
        try await suite.testCollaboration()
        try await suite.testCollaborationMCP()
        try await suite.testCollaborationHost()
        try await suite.testApprovals()
        try await suite.testBoardCollaboration()
        try await suite.testCollaborationRecovery()
        try await suite.testAccounts()
        try await suite.testAntigravityQuota()
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask {
                try suite.testEngine()
                try await suite.testChannel()
                print("PASS Ledger · billing, scanner, paths, atomic replay, live tail, segments")
                try suite.testLedgerDetail()
                suite.testPricing()
                suite.testHourlyGroups()
                try suite.testForecastAndRanks()
                try suite.testTodayViews()
                try suite.testTokenDimensions()
                try suite.testMilestones()
                try suite.testGenerationModels()
                try await suite.testDSH()
                try await suite.testMemory()
                print("PASS Analytics · rates, forecasts, milestones, models, Shanghai day boundaries")
            }
            group.addTask {
                try await suite.testConfig()
                try suite.testEfficiencyReport()
                try await suite.testGitActivity()
                try await suite.testEfficiencyCI()
            }
            group.addTask {
                try await suite.testBoard()
                try await suite.testConversations()
                try await suite.testRelaySwitch()
            }
            group.addTask { try suite.testCLI() }
            group.addTask {
                try suite.testConfigCLI()
                try await suite.testQuotaPolicy()
                try await suite.testQuotaTransport()
                try await suite.testServices()
                try await suite.testContext()
                try suite.testTurnPreview()
            }
            group.addTask { try suite.testWorkspaceProbe() }
            group.addTask {
                try await suite.testProjectRouting()
                try await suite.testRouterMap()
                try await suite.testIncrementalSummaries()
                try await suite.testRoutingDecisions()
                try await suite.testRouter()
                try await suite.testAgentControl()
                try suite.testCoordinatorLedger()
                try await suite.testCoordinatorBrain()
            }
            try await group.waitForAll()
        }
    }
    func equal<T: Equatable>(_ a:T, _ b:T, line:UInt = #line, file:StaticString = #fileID) {
        precondition(a == b, "Unexpected result at line \(line)",file:file, line:line)
    }
    func testPartialLineAndLargePayload() throws {
        let url = Self.scratch.appending(path:"rollout-"+UUID().uuidString+".jsonl")
        let large = "{\"type\":\"response_item\",\"payload\":{\"type\":\"message\",\"data\":\""+String(repeating:"x",count:600_000)+"\"}}\n"
        let record = "{\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\"}}"
        try Data((large+record).utf8).write(to:url)
        let fd = try Rollout.openFile(url)
        defer { close(fd) }
        var cursor = Cursor(), lines = [Data]()
        try Rollout.scan(fd:fd,cursor:&cursor) { lines.append($0) }
        precondition(lines.isEmpty)
        equal(cursor.offset,UInt64(large.utf8.count))
        let file = try FileHandle(forWritingTo:url)
        try file.seekToEnd(); try file.write(contentsOf:Data([10])); try file.close()
        try Rollout.scan(fd:fd,cursor:&cursor) { lines.append($0) }
        equal(lines,[Data(record.utf8)])
        try FileManager.default.removeItem(at:url)
    }
    func testSourceBoundary() {
        precondition(!Rollout.allowed(URL(fileURLWithPath:"rollout-x.jsonl.zst")))
        precondition(!Rollout.allowed(URL(fileURLWithPath:"thread_history_1.sqlite")))
    }

    func testAtomicReplay() throws {
        let folder = Self.scratch.appending(path:UUID().uuidString)
        var base = Bytes()
        base.put("2026-12-15"); base.put(UInt32(0)); base.put(UInt32(0))
        let fact = Fact(thread:"T",id:"R",model:"M",turn:"1",ms:1_800_000_000_000,
                        usage:Usage(10,4,20,0,1),cumulative:34)
        var fallback = fact
        fallback.id = "total/34"
        var reversed = Counter()
        equal(reversed.apply(fallback).processed,34)
        equal(reversed.apply(fact).processed,0)
        var next = fact
        next.id = "next"; next.cumulative = 50
        equal(reversed.apply(next).processed,16)
        do {
            let j = try Journal(folder) { base.frame(1,1,0) }
            try j.append([fact,fallback,fact],Cursor(path:"T",offset:80))
            equal(j.index.total,34)
            try j.materialize()
            try j.append([fact],Cursor(path:"T",offset:100))
            try j.file.write(contentsOf:Data([0,1,2]))
        }
        do {
            let j = try Journal(folder)
            equal(j.index.cursor("T").offset,100)
            equal(j.index.total,34)
            try j.append([fact],Cursor(path:"T",offset:120))
            equal(j.index.total,34)
            try j.append([next],j.index.cursor("T"))
            try j.materialize()
            equal(j.index.offsets.count,3)
        }
        do {
            let j = try Journal(folder)
            equal(j.index.offsets.count,3)
            equal(j.index.total,50)
            equal(j.index.days.first?.hourly(16),50)
        }
        try FileManager.default.removeItem(at:folder)
    }
    func testLiveTail() throws {
        let folder = Self.scratch.appending(path:UUID().uuidString)
        let idx = folder.appending(path:"index.bin")
        var base = Bytes()
        base.put("2026-12-15"); base.put(UInt32(0)); base.put(UInt32(0))
        let fact = Fact(thread:"T",id:"R",model:"M",turn:"",ms:1_800_000_000_000,usage:Usage(10,4,20))
        do {
            let j = try Journal(folder) { base.frame(1,1,0) }
            try j.materialize()
            let original = try Data(contentsOf:idx)
            for n in 1...30 {
                var next = fact
                next.id += String(n)
                try j.append([next],Cursor(path:"T",offset:UInt64(n)))
                let wake = try j.persistDue()
                precondition(wake != nil)
                let shot = j.index.snapshot()
                equal(j.index.total,UInt64(34*n))
                equal(shot.sequence,UInt64(n))
                equal(try Data(contentsOf:idx),original)
            }
            precondition(j.indexDeadline! > Date())
            try j.file.write(contentsOf:Data([1,2,3]))
            var view = try LedgerIndex.read(Data(contentsOf:idx))
            try view.replay(Data(contentsOf:folder.appending(path:"usage.log")))
            equal(view.seq,30)
            equal(view.total,1020)
            equal(try j.file.seekToEnd(),j.index.logEnd+3)
        }
        try FileManager.default.setAttributes([.modificationDate:Date().addingTimeInterval(-901)],ofItemAtPath:idx.path)
        do {
            let j = try Journal(folder)
            precondition(j.indexDeadline! <= Date())
            equal(try j.persistDue(),nil)
            equal(j.index.seq,30)
            equal(j.index.cursor("T").offset,30)
            var duplicate = fact
            duplicate.id = "R30"
            try j.append([duplicate],Cursor(path:"T",offset:31))
            equal(j.index.total,1020)
            try j.materialize()
            equal(j.indexDeadline,nil)
            equal(j.index.offsets.count,30)
            let more = (1...2400).map { i in
                var next = fact; next.id = "extra\(i)"; return next
            }
            try j.append(more,Cursor(path:"T",offset:32))
            equal(j.indexDeadline,.distantPast)
            equal(try j.persistDue(),nil)
            equal(try LedgerIndex.read(Data(contentsOf:idx)).total,82620)
        }
        try FileManager.default.removeItem(at:folder)
    }
    func testSegment() throws {
        let thread = UUID().uuidString
        let name = "rollout-2026-12-16-"+thread+"_"+UUID().uuidString+".jsonl"
        equal(Rollout.thread(URL(fileURLWithPath:name)),thread)
        var idx = LedgerIndex()
        idx.set(Cursor(path:"part/"+name,lastIndex:960,counter:Counter(sum:Usage(1000))))
        idx.set(Cursor(path:"codex/"+thread,lastIndex:-2))
        equal(idx.checkpoint(thread),960)
        idx.set(Cursor(path:"codex/"+thread,lastIndex:850))
        equal(idx.checkpoint(thread),850)
        var c = idx.highWater(thread,initial:Counter())
        let raw = #"{"timestamp":"2026-12-16T01:02:03Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":1050,"output_tokens":10}}}}"#
        let f = try Rollout.parse(Data(raw.utf8),thread:thread)!
        equal(c.apply(f).processed,60)
        equal(c.apply(f).processed,0)
        let url = Self.scratch.appending(path:name)
        try Data((raw+"\n").utf8).write(to:url)
        let fd = try Rollout.openFile(url)
        defer { close(fd) }
        equal(try Rollout.latest(fd,thread,before:lseek(fd,0,SEEK_END))?.processed,1060)
        try FileManager.default.removeItem(at:url)
    }
    func testBilling() {
        let u = Usage.raw(1000,90,760,15,40)
        equal(u.input,240)
        equal(u.processed,1105)
    }
}
