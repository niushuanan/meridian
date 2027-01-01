import AppKit
import Observation
import MenuPanel
import Instrument
import WorkbenchCore

@Observable @MainActor final class MemoryState {
    enum Sort: String, CaseIterable { case bytes = "内存占用", name = "名称 / 归属", pid = "PID / 启动时刻" }
    let live: Bool
    private let ledger: FactoryLedger?
    @ObservationIgnored private var owners = [pid_t: ApplicationUsage]()
    private(set) var pressure = MemoryPressure()
    private(set) var apps = [ApplicationUsage]()
    var dimension = MemoryDimension.application {
        didSet {
            guard dimension != oldValue else { return }
            cancelConfirmation()
            table = 0
            query = ""
            selection = ""
            regroup()
        }
    }
    @ObservationIgnored var active = true
    @ObservationIgnored private var lastBadge = Date.distantPast
    private(set) var used: UInt64?
    var snapshot: MemorySample? {
        didSet {
            used = snapshot?.system.used
            owners.removeAll(keepingCapacity: true)
            if let snapshot {
                lastBadge = snapshot.system.generatedAt
                pressure.update(snapshot.system.pressureLevel)
                for app in snapshot.apps {
                    for process in app.processes { owners[process.pid] = app }
                }
            }
            regroup()
            if let target = quitting, let process = target.process ?? target.app.mainProcess,
               owners[process.pid]?.processes.contains(where: { $0.id == process.id }) != true {
                cancelConfirmation()
            }
        }
    }
    var selection = ""
    var query = ""
    var table = 0
    var order = Sort.bytes
    var descending = true
    private(set) var quitting: Detail?
    private(set) var message = ""
    private(set) var pending = false
    private(set) var sampling = false
    private(set) var failure = ""
    var current: ApplicationUsage? { apps.first { $0.id == selection } }
    init(live: Bool, root: URL? = nil) {
        self.live = live
        ledger = root.map(FactoryLedger.init)
    }

    private func regroup() {
        apps = snapshot?.groups(by: dimension) ?? []
        if current == nil {
            let preferred = apps.first {
                switch $0.group {
                case .agent, .task: true
                default: false
                }
            }
            selection = (preferred ?? apps.first(where: { !$0.background }) ?? apps.first)?.id ?? ""
        }
    }

    var pressureText: String {
        var names = [String]()
        var bytes: UInt64 = 0
        for app in snapshot?.apps ?? [] {
            for process in app.processes {
                guard let client = process.attribution?.client else { continue }
                bytes += process.bytes
                if !names.contains(client.name) { names.append(client.name) }
            }
        }
        let detail = names.isEmpty ? "" : names.joined(separator: " 与 ") + " 合计占用 " + Self.size(bytes) + " · "
        return "内存压力预警 · " + detail + "建议先结束闲置任务"
    }

    func ignorePressure() { pressure.ignore() }

    func readBadge() {
        guard live, Date().timeIntervalSince(lastBadge) >= 15, let system = try? PhysicalMemory.read() else { return }
        lastBadge = system.generatedAt
        if used != system.used { used = system.used }
    }

    func sample() {
        guard active, live, !sampling else { return }
        Task { await load() }
    }

    func load() async {
        guard active, live, !sampling else { return }
        sampling = true
        defer { sampling = false }
        do {
            let next = try await MemorySample.read(ledger: ledger, previous: snapshot)
            guard active else { return }
            MemoryArtwork.shared.retainIcons(for: next.apps)
            failure = next.taskIssue
            snapshot = next
        } catch {
            if active { failure = error.localizedDescription }
        }
    }

    func select(_ item: ApplicationUsage) {
        cancelConfirmation()
        selection = item.id
        table = 0
        query = ""
        if !pending { message = "" }
    }

    func sort(_ key: Sort) {
        if key == order { descending.toggle() }
        else { order = key; descending = key == .bytes }
    }

    struct Detail: Identifiable {
        let app: ApplicationUsage
        var process: MemoryProcess?
        var id: String { process?.id ?? app.id }
        var pid: pid_t { process?.pid ?? app.pid }
        var bytes: UInt64 { process?.bytes ?? app.bytes }
        var name: String { process?.name ?? app.name }
        var owner: AgentAttribution? { (process ?? app.mainProcess)?.attribution }
        var started: String {
            guard let start = (process ?? app.mainProcess)?.startMicros, start > 0 else { return "" }
            return Display.date(Date(timeIntervalSince1970: Double(start) / 1_000_000), "HH:mm")
        }
        var relation: String {
            if let process {
                if let owner = process.attribution { return owner.task?.title ?? "shared:" + owner.client.rawValue }
                return app.background ? "系统与后台" : "外部应用"
            }
            let tasks = app.processes.compactMap { $0.attribution?.task }
            if let first = tasks.first {
                return tasks.allSatisfy { $0.id == first.id } ? first.title : "多个任务"
            }
            return app.processes.contains(where: { $0.attribution != nil }) ? "共享组件" : "—"
        }
    }

    var rows: [Detail] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let items: [Detail]
        if table == 1 {
            items = (snapshot?.apps ?? []).map { Detail(app: $0) }
        } else if let current {
            items = current.processes.map { Detail(app: owners[$0.pid] ?? current, process: $0) }
        } else { return [] }
        let candidates = term.isEmpty ? items : items.filter {
            $0.name.localizedCaseInsensitiveContains(term) || $0.app.name.localizedCaseInsensitiveContains(term) ||
                String($0.pid).contains(term) || $0.relation.localizedCaseInsensitiveContains(term)
        }
        if order == .bytes && descending { return candidates }
        return candidates.sorted { a, b in
            let (a, b) = descending ? (b, a) : (a, b)
            switch order {
            case .name: return a.name.localizedStandardCompare(b.name) == .orderedAscending
            case .pid: return a.pid < b.pid
            case .bytes: return a.bytes < b.bytes
            }
        }
    }

    func cancelConfirmation() {
        if quitting != nil { quitting = nil }
    }
    func clearMessage() {
        if !message.isEmpty { message = "" }
        if !failure.isEmpty { failure = "" }
    }
    func requestForce(_ row: Detail? = nil) {
        guard live, !pending, let target = row ?? current.map({ Detail(app: $0) }), target.app.canQuit else { return }
        quitting = target
    }

    func quit(_ row: Detail? = nil, force: Bool = false) {
        guard live, !pending, let target = force ? quitting : row ?? current.map({ Detail(app: $0) }) else { return }
        pending = true
        message = "正在退出 \(target.name)"
        Task {
            defer { pending = false; sample() }
            do {
                let result = try await ApplicationActions.quit(target.app, process: target.process, force: force) { _ in
                    guard self.quitting?.id == target.id else { return false }
                    self.quitting = nil
                    return true
                }
                message = result?.message(for: target.name) ?? ""
            } catch { message = error.localizedDescription }
        }
    }

    static func size(_ bytes: UInt64, digits: Int = 1) -> String {
        let gb = Double(bytes) / 1_073_741_824
        if gb >= 1 { return String(format: "%.*f GB", digits, gb) }
        if bytes == 0 { return "0 MB" }
        return gb * 1024 < 1 ? "<1 MB" : "\(Int((gb * 1024).rounded())) MB"
    }
}
