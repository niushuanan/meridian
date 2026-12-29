import AppKit
import SwiftUI
import Instrument
import WorkbenchCore

enum BoardPalette {
    static let canvasBg = Color(nsColor: NSColor(rgb: 0xFAFAFC))
    static let gridMark = Color(nsColor: NSColor(rgb: 0xD4D8DF))
    static let amber = Color(nsColor: NSColor(rgb: 0xE5A33A))
    static let indigo = Color(nsColor: NSColor(rgb: 0x6272D8))
    static let indigoInk = Color(nsColor: NSColor(rgb: 0x4552B0))
    static let indigoWash = Color(nsColor: NSColor(rgb: 0xEEF1FD))
    static let teal = Color(nsColor: NSColor(rgb: 0x47B49B))
    static let roseInk = Color(nsColor: NSColor(rgb: 0xB84A4A))
    static let roseWash = Color(nsColor: NSColor(rgb: 0xFDF2F2))
    static let roseEdge = Color(nsColor: NSColor(rgb: 0xEBC4C4))
    static let quietMist = Color(nsColor: NSColor(rgb: 0xA4A9B4))
}

@Observable @MainActor final class BoardState {
    let sample: Bool
    private let root, profile: URL?
    private let ledger: BoardLedger?
    private let factory: FactoryLedger?
    private let dispatcher: BoardDispatcher?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var workObserver: NSObjectProtocol?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    @ObservationIgnored private var visible = false
    @ObservationIgnored private var loadedOnce = false
    var now: Date
    var tab = 0
    var kindFilter: BoardPinKind?
    var envFilter = ""
    var selectedDay: String
    var panorama = false
    var selectedPinID: String?
    var collectorOpen = false
    var welcomeHidden = false
    var notice = ""
    var noticeError = false
    var snapshot: BoardSnapshot

    var collectEnvs = ["线上主站", "客户集群"]
    var collectWindows = ["昨晚全天（00:00–24:00）"]
    var customWindow = ""

    init(root: URL?, profile: URL?, now: Date = Date()) {
        self.root = root
        self.profile = profile
        sample = root == nil
        self.now = now
        selectedDay = BoardClock.dayKey(now)
        ledger = root.map(BoardLedger.init)
        factory = root.map(FactoryLedger.init)
        dispatcher = (root != nil && profile != nil) ? BoardDispatcher(profile: profile!, root: root!) : nil
        let envs = sample ? ["客户集群", "线上主站"] : BoardDispatcher.configuredEnvironments(profile: profile ?? home)
        collectEnvs = envs
        snapshot = sample ? BoardSample.snapshot(now: now)
            : BoardSnapshot(pins: [], runs: [], workItems: [], configuredEnvironments: envs, now: now)
    }

    var badgeText: String {
        let n = snapshot.unreadCount
        return n > 0 ? String(n) : ""
    }

    var showingWelcome: Bool {
        tab == 0 && !panorama && selectedDay == snapshot.today && snapshot.shouldShowWelcome && !welcomeHidden
    }

    var selectedEntry: BoardPinEntry? {
        guard let id = selectedPinID else { return nil }
        return snapshot.entries.first { $0.id == id }
    }

    var visibleCanvasEntries: [BoardPinEntry] {
        snapshot.canvasEntries(day: selectedDay, panorama: panorama, kind: kindFilter,
                               environment: envFilter.isEmpty ? nil : envFilter)
    }

    func setVisible(_ active: Bool) {
        guard visible != active else { return }
        visible = active
        guard !sample else { return }
        if active {
            startObserving()
            reload()
        } else {
            stopObserving()
            refreshTask?.cancel()
            refreshTask = nil
        }
    }

    func refreshBadgeIfNeeded() {
        guard !sample, !loadedOnce else { return }
        loadedOnce = true
        reload()
    }

    func stop() {
        stopObserving()
        refreshTask?.cancel()
        noticeTask?.cancel()
    }

    func reload() {
        guard !sample, let ledger, let factory else { return }
        refreshTask?.cancel()
        let stamp = Date()
        let currentProfile = profile ?? home
        refreshTask = Task {
            let loaded = await Task.detached(priority: .utility) { () -> BoardSnapshot in
                let pins = (try? ledger.pins(limit: 240)) ?? []
                let runs = (try? ledger.runs(limit: 24)) ?? []
                let seen = (try? ledger.meta("welcomeSeenDay")) ?? ""
                let histories = (try? factory.histories()) ?? []
                let items = FactorySnapshot(histories).items(project: "")
                let envs = BoardDispatcher.configuredEnvironments(profile: currentProfile)
                return BoardSnapshot(pins: pins, runs: runs, workItems: items,
                                     seenWelcomeDay: seen, configuredEnvironments: envs, now: stamp)
            }.value
            guard !Task.isCancelled else { return }
            now = stamp
            snapshot = loaded
            if let id = selectedPinID, !loaded.entries.contains(where: { $0.id == id }) {
                selectedPinID = nil
            }
        }
    }

    func dismissWelcome() {
        welcomeHidden = true
        guard !sample, let ledger else { return }
        let day = snapshot.today
        try? ledger.setMeta("welcomeSeenDay", value: day)
    }

    func selectDay(_ day: String) {
        panorama = false
        selectedDay = day
        selectedPinID = nil
    }

    func stepDay(_ delta: Int) {
        guard let base = BoardClock.date(from: selectedDay),
              let moved = Calendar(identifier: .gregorian).date(byAdding: .day, value: delta, to: base) else { return }
        let next = BoardClock.dayKey(moved)
        if next <= snapshot.today { selectDay(next) }
    }

    func openPin(_ id: String) {
        welcomeHidden = true
        collectorOpen = false
        if let entry = snapshot.entries.first(where: { $0.id == id }) {
            if !panorama && entry.pin.day != selectedDay { selectedDay = entry.pin.day }
            selectedPinID = id
        }
    }

    func movePin(_ id: String, x: Double, y: Double) {
        let cx = min(0.84, max(0.14, x)), cy = min(0.80, max(0.16, y))
        if sample {
            let updated = snapshot.entries.map { item -> BoardPin in
                var p = item.pin
                if p.id == id { p.posX = cx; p.posY = cy }
                return p
            }
            snapshot = BoardSnapshot(pins: updated, runs: snapshot.runs, workItems: [],
                                     seenWelcomeDay: snapshot.seenWelcomeDay, now: now)
            return
        }
        _ = try? ledger?.update(id) { $0.posX = cx; $0.posY = cy }
    }

    func execute(_ pin: BoardPin, note: String = "") {
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        if sample {
            let updated = snapshot.entries.map { item -> BoardPin in
                var p = item.pin
                if p.id == pin.id { p.status = .active; p.userNote = trimmed }
                return p
            }
            snapshot = BoardSnapshot(pins: updated, runs: snapshot.runs, workItems: [],
                                     seenWelcomeDay: snapshot.today, now: now)
            selectedPinID = nil
            flash("已发送至新 Antigravity 对话，转入交付流水线")
            return
        }
        guard let dispatcher else { return }
        do {
            let receipt = try dispatcher.dispatchExecute(pin: pin, userNote: trimmed)
            selectedPinID = nil
            flash("\(receipt.summary) · 任务 \(receipt.taskID)")
            reload()
        } catch {
            flash(error.localizedDescription, isError: true)
        }
    }

    func decline(_ pin: BoardPin, reason: String) {
        let trimmed = reason.trimmingCharacters(in: .whitespacesAndNewlines)
        if sample {
            let updated = snapshot.entries.map { item -> BoardPin in
                var p = item.pin
                if p.id == pin.id { p.status = .declined; p.declinedReason = trimmed }
                return p
            }
            snapshot = BoardSnapshot(pins: updated, runs: snapshot.runs, workItems: [],
                                     seenWelcomeDay: snapshot.today, now: now)
            selectedPinID = nil
            flash("已记入「往期沉淀」避坑记忆")
            return
        }
        do {
            _ = try ledger?.update(pin.id) { item in
                item.status = .declined
                item.declinedReason = trimmed
            }
            selectedPinID = nil
            flash("已标记不同意并记入避坑记忆")
            reload()
        } catch {
            flash(error.localizedDescription, isError: true)
        }
    }

    func restore(_ pin: BoardPin) {
        if sample {
            let updated = snapshot.entries.map { item -> BoardPin in
                var p = item.pin
                if p.id == pin.id { p.status = .unread; p.declinedReason = ""; p.day = snapshot.today }
                return p
            }
            snapshot = BoardSnapshot(pins: updated, runs: snapshot.runs, workItems: [],
                                     seenWelcomeDay: snapshot.today, now: now)
            flash("已放回今日画布")
            return
        }
        do {
            _ = try ledger?.update(pin.id) { item in
                item.status = .unread; item.declinedReason = ""; item.day = BoardClock.dayKey()
            }
            flash("已重新放回今日画布")
            reload()
        } catch { flash(error.localizedDescription, isError: true) }
    }

    func triggerCollect() {
        var windows = collectWindows
        let custom = customWindow.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { windows.append(custom) }
        guard !collectEnvs.isEmpty, !windows.isEmpty else {
            flash("请至少选择一个监测环境和时间段", isError: true)
            return
        }
        collectorOpen = false
        if sample {
            let run = BoardRun(id: "sample-run", day: snapshot.today, environments: collectEnvs, windows: windows)
            snapshot = BoardSnapshot(pins: snapshot.entries.map(\.pin), runs: [run] + snapshot.runs,
                                     workItems: [], seenWelcomeDay: snapshot.today, now: now)
            flash("已发给 Antigravity 立即采集上板")
            return
        }
        guard let dispatcher else { return }
        do {
            let receipt = try dispatcher.dispatchCollect(environments: collectEnvs, windows: windows)
            flash(receipt.summary + "，完成后节点会自动贴上画布")
            reload()
        } catch { flash(error.localizedDescription, isError: true) }
    }

    func reveal(_ path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    func shortcut(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53 else { return false }
        if selectedPinID != nil { selectedPinID = nil; return true }
        if collectorOpen { collectorOpen = false; return true }
        if showingWelcome { dismissWelcome(); return true }
        return false
    }

    private func flash(_ text: String, isError: Bool = false) {
        notice = text
        noticeError = isError
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled else { return }
            notice = ""
        }
    }

    private func startObserving() {
        guard observer == nil, let ledger, let factory else { return }
        observer = ledger.observe { [weak self] in self?.reload() }
        workObserver = factory.observe { [weak self] in self?.reload() }
    }

    private func stopObserving() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        if let workObserver { DistributedNotificationCenter.default().removeObserver(workObserver) }
        observer = nil
        workObserver = nil
    }
}

