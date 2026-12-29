import AppKit
import Observation
import Instrument
import WorkbenchCore

@Observable @MainActor final class MemoryState {
    enum Sort: String, CaseIterable { case bytes = "占用", name = "名称", pid = "PID" }
    let live: Bool
    @ObservationIgnored var active = true
    @ObservationIgnored private var lastBadge = Date.distantPast
    private(set) var used: UInt64?
    var snapshot: MemorySample? {
        didSet {
            used = snapshot?.system.used
            if let snapshot { lastBadge = snapshot.system.generatedAt }
        }
    }
    var selection = ""
    var query = ""
    var table = 0
    var order = Sort.bytes
    var descending = true
    private(set) var quitting: ApplicationUsage?
    private(set) var message = ""
    private(set) var pending = false
    private(set) var sampling = false
    private(set) var failure = ""
    var apps: [ApplicationUsage] { snapshot?.apps ?? [] }
    var current: ApplicationUsage? {
        apps.first { $0.path == selection } ?? apps.first { !$0.background } ?? apps.first
    }
    init(live: Bool) { self.live = live }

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
            let next = try await MemorySample.read()
            guard active else { return }
            MemoryArtwork.shared.retainIcons(for: next.apps)
            failure = ""
            snapshot = next
            if selection.isEmpty || !next.apps.contains(where: { $0.path == selection }) {
                selection = current?.path ?? ""
            }
            if let target = quitting, target.pid != current?.pid { cancelConfirmation() }
        } catch {
            if active { failure = error.localizedDescription }
        }
    }

    func select(_ item: ApplicationUsage) {
        cancelConfirmation()
        selection = item.path
        table = 0
        query = ""
        if !pending { message = "" }
    }

    func sort(_ key: Sort) {
        if key == order { descending.toggle() }
        else { order = key; descending = key == .bytes }
    }

    struct Detail: Identifiable {
        let id, name: String
        let pid: pid_t
        let bytes: UInt64
        let app: ApplicationUsage
    }
    var rows: [Detail] {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines)
        func matches(_ name: String, _ pid: pid_t) -> Bool {
            term.isEmpty || name.localizedCaseInsensitiveContains(term) || String(pid).contains(term)
        }
        let candidates: [Detail]
        if table == 1 {
            candidates = apps.filter { matches($0.name, $0.pid) }.map {
                Detail(id: $0.path, name: $0.name, pid: $0.pid, bytes: $0.bytes, app: $0)
            }
        } else if let current {
            candidates = current.processes.filter { matches($0.name, $0.pid) }.map {
                Detail(id: String($0.pid), name: $0.name, pid: $0.pid, bytes: $0.bytes, app: current)
            }
        } else { return [] }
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
    func requestForce() {
        guard live, !pending, let app = current, app.canQuit else { return }
        quitting = app
    }

    func quit(force: Bool = false) {
        guard live, !pending, let target = force ? quitting : current else { return }
        pending = true
        message = "正在退出 \(target.name)"
        Task {
            defer { pending = false; sample() }
            do {
                let result = try await ApplicationActions.quit(target, force: force) { candidate in
                    guard candidate.pid == self.quitting?.pid, candidate.path == self.quitting?.path else { return false }
                    self.quitting = nil
                    return true
                }
                message = result?.message ?? ""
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
