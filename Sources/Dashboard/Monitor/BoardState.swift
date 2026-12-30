import AppKit
import Observation
import Instrument
import WorkbenchCore

@Observable @MainActor final class BoardState {
    enum Tool { case collector, memories }
    struct Review: Identifiable, Equatable {
        let id: String
        let slot: Int
    }

    private let profile: URL?
    private let ledger: BoardLedger?
    private let factory: FactoryLedger?
    private let dispatcher: BoardDispatcher?
    @ObservationIgnored private var observers = [NSObjectProtocol]()
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var positionWrite: Task<Void, Never>?
    @ObservationIgnored private var requestedPin: String?
    @ObservationIgnored private var visible = false
    private var initialBadge: Int?
    var snapshot: BoardSnapshot {
        didSet {
            if let day = selectedDay, day < snapshot.earliestDay || day > snapshot.today {
                selectedDay = snapshot.today
            } else if selectedDay == nil && !snapshot.hasHistory {
                selectedDay = snapshot.today
            }
            let available = snapshot.configuredEnvironments
            guard available != oldValue.configuredEnvironments else { return }
            let kept = collectEnvs.filter(available.contains)
            collectEnvs = kept.isEmpty ? available : kept
        }
    }
    var selectedDay: String?
    var environment = "" {
        didSet {
            if environment != oldValue { reviews.removeAll(); tool = nil }
        }
    }
    var tool: Tool?
    private var wantsBrief = false
    var briefOpen: Bool { wantsBrief && selectedDay == snapshot.today }
    private(set) var reviews = [Review]()
    var notice = ""
    var noticeError = false
    var collectEnvs: [String]
    var collectWindows = [BoardRun.yesterday]
    var customWindow = ""

    init(root: URL?, profile: URL?, now: Date = Date()) {
        self.profile = profile
        ledger = root.map(BoardLedger.init)
        factory = root.map(FactoryLedger.init)
        if let root, let profile { dispatcher = BoardDispatcher(profile: profile, root: root) }
        else { dispatcher = nil }
        let envs = profile.map { BoardDispatcher.configuredEnvironments(profile: $0) } ?? BoardSample.environments
        collectEnvs = envs
        selectedDay = BoardClock.dayKey(now)
        snapshot = BoardSnapshot(pins: [], runs: [], configuredEnvironments: envs, now: now)
    }

    var badgeText: String {
        let n = initialBadge ?? snapshot.unreadCount
        return n > 0 ? String(n) : ""
    }

    var canvasEntries: [BoardPinEntry] {
        snapshot.canvasEntries(day: selectedDay, environment: environment)
    }

    var briefEntries: [BoardPinEntry] {
        snapshot.canvasEntries(day: snapshot.today, environment: environment)
    }

    func setVisible(_ active: Bool) {
        guard visible != active else { return }
        visible = active
        guard active else { stop(); return }
        guard let ledger, let factory else { return }
        observers = [ledger.observe { [weak self] in self?.reload() },
                     factory.observe { [weak self] in
                         guard let self, snapshot.entries.contains(where: { !$0.pin.linkedTaskID.isEmpty }) else { return }
                         reload()
                     }]
        reload()
    }

    func stop() {
        for token in observers { DistributedNotificationCenter.default().removeObserver(token) }
        observers.removeAll()
        refreshTask?.cancel()
        noticeTask?.cancel()
        notice = ""
        visible = false
    }

    // The sidebar needs a count, not the board bodies or the delivery history.
    func refreshBadgeIfNeeded() {
        guard !visible, refreshTask == nil, let ledger else { return }
        let start = snapshot.weekStart
        refreshTask = Task {
            let count = await Task.detached(priority: .utility) { try? ledger.unreadCount(since: start) }.value
            if !Task.isCancelled { initialBadge = count }
        }
    }

    private func reload() {
        guard visible, let ledger, let factory else { return }
        refreshTask?.cancel()
        let day = selectedDay ?? snapshot.today
        let memories = tool == .memories
        let requested = requestedPin
        let profile = profile
        let saving = positionWrite
        refreshTask = Task {
            await saving?.value
            guard !Task.isCancelled else { return }
            do {
                let loaded = try await Self.read(ledger, factory, profile, day, memories, requested)
                guard !Task.isCancelled else { return }
                if selectedDay == snapshot.today { selectedDay = loaded.today }
                initialBadge = nil
                if snapshot != loaded { snapshot = loaded }
                reviews.removeAll { review in !loaded.entries.contains { $0.id == review.id && $0.status != .declined } }
                if let requested {
                    requestedPin = nil
                    if loaded.entries.contains(where: { $0.id == requested }) { openPin(requested) }
                    else { flash("找不到这条发现", isError: true) }
                } else if loaded.shouldShowWelcome, selectedDay == loaded.today, reviews.isEmpty {
                    wantsBrief = true
                }
            } catch {
                if !Task.isCancelled { flash(error.localizedDescription, isError: true) }
            }
        }
    }

    nonisolated private static func read(_ ledger: BoardLedger, _ factory: FactoryLedger, _ profile: URL?,
                                        _ day: String, _ memories: Bool, _ requested: String?) async throws -> BoardSnapshot {
        let now = Date()
        let week = BoardClock.shifted(BoardClock.dayKey(now), by: -6)
        let selected = try requested.flatMap { try ledger.pin(id: $0)?.day } ?? day
        let pins = try ledger.canvasPins(since: week, day: selected, memories: memories)
        let ids = pins.map(\.linkedTaskID).filter { !$0.isEmpty }
        let envs = profile.map { BoardDispatcher.configuredEnvironments(profile: $0) } ?? BoardSample.environments
        return try BoardSnapshot(pins: pins, runs: ledger.canvasRuns(since: week, day: selected),
                                 latest: factory.latest(for: ids),
                                 seenWelcomeDay: ledger.meta("welcomeSeenDay") ?? "",
                                 configuredEnvironments: envs,
                                 earliestDay: ledger.earliestDay(), now: now)
    }

    func showBrief() {
        tool = nil
        if selectedDay != snapshot.today { selectDay(snapshot.today) }
        wantsBrief = true
    }

    func dismissBrief() {
        wantsBrief = false
        guard snapshot.shouldShowWelcome else { return }
        snapshot.seenWelcomeDay = snapshot.today
        do { try ledger?.setMeta("welcomeSeenDay", value: snapshot.today) }
        catch { flash(error.localizedDescription, isError: true) }
    }

    func toggle(_ next: Tool) {
        tool = tool == next ? nil : next
        if tool == .memories { reload() }
        if tool == .collector { refreshTargets() }
    }

    private func refreshTargets() {
        guard let profile else { return }
        let names = BoardDispatcher.configuredEnvironments(profile: profile)
        if names != snapshot.configuredEnvironments { snapshot.configuredEnvironments = names }
    }

    func selectDay(_ day: String?) {
        if let day, day > snapshot.today || day < snapshot.earliestDay { return }
        if day == nil && !snapshot.hasHistory { return }
        tool = nil
        guard day != selectedDay else { return }
        let wasOlder = selectedDay.map { $0 < snapshot.weekStart } ?? false
        selectedDay = day
        reviews.removeAll()
        if wasOlder || (day ?? snapshot.today) < snapshot.weekStart { reload() }
    }

    func openPin(_ id: String) {
        guard let entry = snapshot.entries.first(where: { $0.id == id }) else {
            requestedPin = id
            reload()
            return
        }
        tool = nil
        if selectedDay != nil && selectedDay != entry.pin.day { selectedDay = entry.pin.day }
        if reviews.contains(where: { $0.id == id }) { focus(id); return }
        let slot = (0...reviews.count).first { slot in !reviews.contains { $0.slot == slot } } ?? reviews.count
        reviews.append(Review(id: id, slot: slot))
    }

    func focus(_ id: String) {
        guard reviews.last?.id != id, let i = reviews.firstIndex(where: { $0.id == id }) else { return }
        var ordered = reviews
        let review = ordered.remove(at: i)
        ordered.append(review)
        reviews = ordered
    }

    func close(_ id: String) { reviews.removeAll { $0.id == id } }

    func shortcut(_ event: NSEvent) -> Bool {
        guard event.keyCode == 53 else { return false }
        if tool != nil { tool = nil; return true }
        if let top = reviews.last { close(top.id); return true }
        return false
    }

    func movePin(_ id: String, to point: CGPoint) {
        guard let i = snapshot.entries.firstIndex(where: { $0.id == id }) else { return }
        var pin = snapshot.entries[i].pin
        pin.posX = point.x
        pin.posY = point.y
        snapshot.entries[i].pin = pin
        guard let ledger else { return }
        refreshTask?.cancel()
        let previous = positionWrite
        positionWrite = Task {
            await previous?.value
            do {
                _ = try await Task.detached(priority: .userInitiated) {
                    try ledger.update(id) { $0.posX = point.x; $0.posY = point.y }
                }.value
            } catch { flash("位置未保存，" + error.localizedDescription, isError: true); reload() }
        }
    }

    func execute(_ pin: BoardPin, note: String = "") {
        guard reviews.last?.id == pin.id else { return }
        let trimmed = note.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            if let dispatcher {
                let receipt = try dispatcher.dispatchExecute(pin: pin, userNote: trimmed)
                flash(receipt.summary)
                reload()
            } else if ledger == nil {
                try update(pin.id) { $0.status = .active; $0.userNote = trimmed }
                flash("已在样本中采纳")
            }
            close(pin.id)
        } catch { flash(error.localizedDescription, isError: true) }
    }

    private func update(_ id: String, _ change: (inout BoardPin) -> Void) throws {
        if let ledger { try ledger.update(id, mutate: change) }
        if let i = snapshot.entries.firstIndex(where: { $0.id == id }) { change(&snapshot.entries[i].pin) }
    }

    func decline(_ pin: BoardPin, reason: String) {
        guard reviews.last?.id == pin.id else { return }
        do {
            try update(pin.id) {
                $0.status = .declined
                $0.declinedReason = reason.trimmingCharacters(in: .whitespacesAndNewlines)
            }
            close(pin.id)
            flash("已加入「已避坑」")
        } catch { flash(error.localizedDescription, isError: true) }
    }

    func restore(_ pin: BoardPin) {
        let today = snapshot.today
        do {
            try update(pin.id) { $0.status = .unread; $0.declinedReason = ""; $0.day = today }
            if environment != pin.environment { environment = "" }
            selectDay(today)
            flash("已放回今日画布")
        } catch { flash(error.localizedDescription, isError: true) }
    }

    func triggerCollect() {
        refreshTargets()
        var windows = collectWindows
        let custom = customWindow.trimmingCharacters(in: .whitespacesAndNewlines)
        if !custom.isEmpty { windows.append(custom) }
        guard !snapshot.configuredEnvironments.isEmpty else {
            flash("请先在监控配置中启用采集环境", isError: true)
            return
        }
        guard !collectEnvs.isEmpty, !windows.isEmpty else {
            flash("请至少选择一个环境和一个时段", isError: true)
            return
        }
        do {
            if let dispatcher {
                _ = try dispatcher.dispatchCollect(environments: collectEnvs, windows: windows)
                reload()
            } else if ledger == nil {
                let run = BoardRun(id: "sample-run", day: snapshot.today, environments: collectEnvs, windows: windows)
                snapshot.runs.insert(run, at: 0)
            }
            tool = nil
        } catch { flash(error.localizedDescription, isError: true) }
    }

    private func flash(_ text: String, isError: Bool = false) {
        notice = text
        noticeError = isError
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(4))
            if !Task.isCancelled { notice = "" }
        }
    }
}
