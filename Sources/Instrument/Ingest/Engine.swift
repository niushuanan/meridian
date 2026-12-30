import Foundation
import CoreServices
import Darwin

private final class Watch: @unchecked Sendable {
    let queue: DispatchQueue
    let consume: ([String]) -> Void
    var stream: FSEventStreamRef?
    init(queue:DispatchQueue, consume:@escaping ([String])->Void) {
        self.queue = queue; self.consume = consume
    }
    func start(_ dirs: [String]) throws {
        var context = FSEventStreamContext(version:0,info:Unmanaged.passUnretained(self).toOpaque(),retain:nil,release:nil,copyDescription:nil)
        let flags = FSEventStreamCreateFlags(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer | kFSEventStreamCreateFlagIgnoreSelf)
        guard let s = FSEventStreamCreate(nil,{ _,ptr,n,paths,flags,_ in
            let host = Unmanaged<Watch>.fromOpaque(ptr!).takeUnretainedValue()
            let names = paths.assumingMemoryBound(to:UnsafePointer<CChar>.self)
            for i in 0..<n where flags[i] & UInt32(kFSEventStreamEventFlagMustScanSubDirs) != 0 {
                host.consume(["rescan"]); return
            }
            let changes = (0..<n).map { String(cString:names[$0]) }.filter {
                $0.hasSuffix(".db") || $0.hasSuffix(".db-wal") || $0.hasSuffix(".jsonl")
            }
            if !changes.isEmpty { host.consume(changes) }
        },&context,dirs as CFArray,FSEventStreamEventId(kFSEventStreamEventIdSinceNow),0.08,flags)
        else { throw Problem("Cannot create file event stream") }
        stream = s
        FSEventStreamSetDispatchQueue(s,queue)
        try require(FSEventStreamStart(s),"Cannot start file event stream")
    }
    private var hot = [(String,DispatchSourceFileSystemObject)]()
    func setHot(_ paths: [String]) throws {
        hot.removeAll { pair in
            if paths.contains(pair.0) { return false }
            pair.1.cancel(); return true
        }
        for path in paths where !hot.contains(where: { $0.0 == path }) {
            let url = URL(fileURLWithPath:path)
            if url.exists { try add(url,path) }
        }
    }
    private func add(_ url: URL,_ key: String) throws {
        let fd = open(url.path,O_EVTONLY | O_CLOEXEC | O_NOFOLLOW)
        guard fd >= 0 else {
            if errno == ENOENT { return }
            throw Problem("Cannot watch \(url.lastPathComponent)")
        }
        let src = DispatchSource.makeFileSystemObjectSource(fileDescriptor:fd,eventMask:[.write,.extend,.rename,.delete,.revoke],queue:queue)
        src.setCancelHandler { close(fd) }
        src.setEventHandler { [weak self] in
            guard let self else { return }
            if let i = self.hot.firstIndex(where: { $0.0 == key }),
               !self.hot[i].1.data.intersection([.delete,.rename,.revoke]).isEmpty {
                self.hot.remove(at:i).1.cancel()
            }
            self.consume([key])
        }
        hot.append((key,src))
        src.resume()
    }
    deinit {
        if let s = stream { FSEventStreamStop(s); FSEventStreamInvalidate(s); FSEventStreamRelease(s) }
        for (_,s) in hot { s.cancel() }
    }
}

// All mutable state, including SQLite connections, belongs to one serial queue.
public final class Engine: @unchecked Sendable {
    private let queue = DispatchQueue(label:"app.meridian.ingest",qos:.utility)
    private var watch: Watch?
    private var ledger: Journal!
    private var catalog: Catalog!
    private let sources: [String]
    private var metadata = [String]()
    private var folders: [URL] {
        if let fixture { return [fixture] }
        guard sources.contains("codex") else { return [] }
        return UsageConfig.codexFolders.map { home.appending(path: $0) }.filter(\.exists)
    }
    private var refreshPending = false
    private var pending = [String]()
    private let root: URL, fixture: URL?
    private let report: @Sendable (Result<LedgerPulse,Error>)->Void
    private var started = false
    private var checkpointPending = false
    private var scheduled: (date:Date, task:DispatchWorkItem)?
    public init(root: URL = LedgerPulse.root, fixture: URL? = nil, sources: [String]? = nil,
                report: @escaping @Sendable (Result<LedgerPulse, Error>) -> Void) {
        self.root = root
        self.fixture = fixture
        self.sources = sources ?? (fixture == nil ? UsageConfig.available(in: home) : [])
        self.report = report
    }
    public func start() {
        queue.async {
            do { try autoreleasepool { try self.boot() } }
            catch { self.report(.failure(error)) }
        }
    }
    private func boot() throws {
        var paths = folders.map(\.path)
        var databases = [String]()
        if fixture == nil {
            if sources.contains("codex") { databases.append(Input.threads.url.path) }
            if sources.contains("antigravity-extension") {
                databases.append(Input.summaries.url.path)
                let folder = home.appending(path: UsageConfig.conversations)
                if folder.exists { paths.append(folder.path) }
            }
        }
        metadata = databases.flatMap { [$0, $0 + "-wal"] }
        if !paths.isEmpty {
            let watcher = Watch(queue: queue) { [weak self] names in self?.notify(names) }
            watch = watcher
            try watcher.start(paths)
        }
        ledger = try Journal(root, baseline: fixture == nil && sources.contains("dsh") ? History.build : History.empty)
        catalog = Catalog(fixture == nil && sources.contains("codex") ? try? Database(.threads) : nil)
        if fixture == nil { try autoreleasepool { try catalog.refresh() } }
        try updateWatch()
        started = true
        if root.appending(path:"index.bin").exists { flush(ready:false) }
        try autoreleasepool { try catchup() }
        try persist()
        flush()
    }
    // One deadline for a dirty tail, including cursor-only batches. Never poll an idle journal.
    private func persist() throws {
        let next = try ledger.persistDue()
        guard next != scheduled?.date else { return }
        scheduled?.task.cancel()
        scheduled = nil
        guard let next else { return }
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.started else { return }
            self.scheduled = nil
            do { try self.persist() }
            catch { self.report(.failure(error)) }
        }
        scheduled = (next,task)
        queue.asyncAfter(wallDeadline:.now()+max(0,next.timeIntervalSinceNow),execute:task)
    }
    public func finish() throws -> LedgerPulse? {
        try queue.sync {
            guard started else { return nil }
            started = false
            watch = nil
            scheduled?.task.cancel()
            scheduled = nil
            defer { ledger = nil; catalog = nil; pending.removeAll() }
            if !pending.isEmpty {
                do { try changed(pending) }
                catch { NSLog("Meridian · %@",error.localizedDescription) }
            }
            try ledger.materialize()
            return ledger.index.snapshot()
        }
    }
    private func notify(_ names: [String]) {
        guard started else { return }
        let schedule = pending.isEmpty
        for name in names {
            if metadata.contains(name) { scheduleRefresh() }
            else if !pending.contains(name) { pending.append(name) }
        }
        if schedule && !pending.isEmpty {
            queue.asyncAfter(deadline:.now()+0.025) {
                guard self.started else { return }
                let paths = self.pending; self.pending.removeAll(keepingCapacity:true)
                do { try autoreleasepool { try self.changed(paths) } } catch { self.report(.failure(error)) }
            }
        }
    }
    // Checkpoint writes can arrive in bursts. Coalesce just the watch list, never the usage events.
    private func scheduleRefresh() {
        guard !refreshPending else { return }
        refreshPending = true
        queue.asyncAfter(deadline: .now() + 2) { [weak self] in
            guard let self, self.started else { return }
            self.refreshPending = false
            do {
                try self.catalog.refresh()
                try self.updateWatch()
            } catch { self.report(.failure(error)) }
        }
    }

    private func updateWatch() throws {
        if let fixture {
            let paths = try FileManager.default.contentsOfDirectory(at:fixture,includingPropertiesForKeys:nil)
            try watch?.setHot(paths.filter(Rollout.allowed).prefix(8).map(\.path))
            return
        }
        try watch?.setHot(metadata + catalog.recentFiles)
    }
    private func flush(ready:Bool = true) {
        var pulse = ledger.index.snapshot()
        pulse.isReady = ready
        report(.success(pulse))
    }
    private func checkpoint() {
        guard !checkpointPending else { return }
        checkpointPending = true
        queue.asyncAfter(deadline:.now()+2) { [weak self] in
            guard let self, self.started else { return }
            self.checkpointPending = false
            autoreleasepool { self.flush() }
        }
    }
    private func changed(_ paths:[String]) throws {
        let before = ledger.index.seq
        defer {
            if started && (ledger.index.seq != before) {
                checkpoint()
                do { try persist() }
                catch { report(.failure(error)) }
            }
        }
        if paths.contains("rescan") {
            if fixture == nil {
                try catalog.refresh()
                try updateWatch()
            }
            try catchup()
            return
        }
        var agentPaths = [String]()
        for path in paths {
            let url = URL(fileURLWithPath:path)
            if Rollout.allowed(url) && url.exists { try readFile(url) }
            if fixture == nil && path.contains("/conversations/") {
                let id = String(url.lastPathComponent.prefix(36))
                if UUID(uuidString:id) != nil && !agentPaths.contains(id) {
                    agentPaths.append(id); try readAG(id)
                }
            }
        }
    }
    private func catchup() throws {
        var list = [(name:String,path:String)]()
        for path in folders {
            if !path.exists { continue }
            try autoreleasepool {
                guard let files = FileManager.default.enumerator(atPath:path.path) else {
                    throw Problem("Cannot enumerate \(path.lastPathComponent)")
                }
                while let entry = autoreleasepool(invoking:{ files.nextObject() as? String }) {
                    guard entry.hasSuffix(".jsonl"), let name = entry.split(separator:"/").last, name.hasPrefix("rollout-") else { continue }
                    list.append((String(name),path.path+"/"+entry))
                }
            }
        }
        list.sort { $0.name < $1.name }
        let files = try catalog.threadPaths()
        for file in list {
            try autoreleasepool { try readFile(URL(fileURLWithPath:file.path), snapshot: files) }
        }
        guard fixture == nil, sources.contains("antigravity-extension") else { return }
        for s in try Catalog.agents() {
            let last = ledger.index.cursor("ag/"+s.id)
            if s.running || (s.updated >= ledger.history.cutoff && s.updated >= last.offset) {
                try autoreleasepool { try readAG(s.id) }
            }
        }
    }
    private func readFile(_ url: URL, snapshot: [String: String]? = nil) throws {
        guard let id = Rollout.thread(url) else { return }
        let fd = try Rollout.openFile(url)
        defer { close(fd) }
        let current = try catalog.path(id, in: snapshot)
        let path = !current.isEmpty && current != url.path ? "part/"+url.lastPathComponent : "codex/"+id
        var c = ledger.index.cursor(path)
        let old = c
        if c.lastIndex == -1 {
            c.lastIndex = -2
            if c.offset > 0 && c.offset <= lseek(fd,0,SEEK_END),
               let last = try Rollout.latest(fd,id,before:off_t(c.offset)) {
                c.lastIndex = Int64(last.processed)
            }
        }
        var facts = [Fact]()
        var cLast = c.lastIndex
        do {
            try Rollout.scan(fd:fd,cursor:&c) { data in
                if let f = try Rollout.parse(data,thread:id) {
                    if f.isFallback { cLast = Int64(f.usage.processed) }
                    if f.thread == id { facts.append(f) }
                }
            }
        } catch { throw Problem("\(url.lastPathComponent) +\(c.offset) · \(error)") }
        c.lastIndex = cLast
        if c != old {
            // Segments have independent byte positions but a single billing high-water mark.
            c.counter = ledger.index.highWater(id,initial:c.counter)
            try ledger.append(facts,c)
        }
    }
    private func readAG(_ id:String) throws {
        let source = Input.conversation(id)
        guard source.url.exists else { return }
        var c = ledger.index.cursor("ag/"+id)
        let before = c.lastIndex
        let batch = try Database.readSQLite(source) { db in
            var facts = [Fact](), last = before
            try db.query("SELECT idx,data FROM gen_metadata WHERE idx > \(before) ORDER BY idx") { r in
                let idx = r.number(0)
                let parsed: Generation?
                do { parsed = try Generation.parse(r.bytes(1)) }
                catch { throw Problem("gen_metadata \(id) · \(idx) · \(error.localizedDescription)") }
                guard let g = parsed else { last = idx; return }
                var stamp: UInt64 = 0
                if let step = g.step {
                    try db.query("SELECT metadata FROM steps WHERE idx=\(step)") { row in
                        stamp = try Generation.timestamp(row.bytes(0))
                    }
                }
                if stamp == 0 {
                    throw Problem("Missing step timestamp · \(id) · \(idx)")
                }
                facts.append(.init(thread:id,id:"ag/\(idx)",model:g.modelName,turn:"",ms:stamp,usage:g.tokens))
                last = idx
            }
            return (facts:facts,last:last)
        }
        if batch.last != before {
            c.lastIndex = batch.last
            c.offset = UInt64(Date().timeIntervalSince1970*1000)
            try ledger.append(batch.facts,c)
        }
    }
}
