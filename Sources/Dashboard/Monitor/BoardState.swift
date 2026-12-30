import AppKit
import Observation
import Instrument
import WorkbenchCore

@Observable @MainActor final class BoardState {
    enum Tool { case collector, memories, schedule }
    enum Mode: Int { case brief, carousel }
    enum Editor { case note, reason }

    let profile: URL?
    let ledger: BoardLedger?
    private let factory: FactoryLedger?
    private let scheduler: BoardSchedule?
    private(set) var workspacePath: String
    @ObservationIgnored private var observers = [NSObjectProtocol]()
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var requestedPin: String?
    @ObservationIgnored private var scheduleStamp: FileStamp?
    private(set) var visible = false
    private var initialBadge: Int?
    var snapshot: BoardSnapshot {
        didSet {
            if let day = selectedDay, day < snapshot.earliestDay || day > snapshot.today {
                selectedDay = snapshot.today
            } else if selectedDay == nil && !snapshot.hasHistory {
                selectedDay = snapshot.today
            }
            let available = snapshot.configuredEnvironments
            if available != oldValue.configuredEnvironments {
                let kept = collectEnvs.filter(available.contains)
                collectEnvs = kept.isEmpty ? available : kept
            }
        }
    }
    var selectedDay: String?
    var environment = "" {
        didSet { if environment != oldValue { resetReview() } }
    }
    var tool: Tool?
    var mode = Mode.carousel
    var selection: String?
    var position = 0
    var deferred = [String]()
    var editor: Editor?
    var notes = [String: String]()
    var reasons = [String: String]()
    var routes = [String: BoardRoutePlan]()
    var dossierOpen = false
    var preview: WorkMedia?
    var production: Request?
    var pendingDispatches = [String: BoardPendingDispatch]()
    var sending = false
    var collecting = false
    private(set) var schedule: BoardScheduleState?
    private(set) var scheduleIssue = ""
    var notice = ""
    var noticeError = false
    var collectEnvs: [String]
    var collectWindows = [BoardRun.yesterday]
    var customWindow = ""

    init(root: URL?, profile: URL?, now: Date = Date()) {
        self.profile = profile
        ledger = root.map(BoardLedger.init)
        factory = root.map(FactoryLedger.init)
        scheduler = profile.map { BoardSchedule(profile: $0) }
        workspacePath = profile.map { BoardDispatcher.configuredWorkspace(profile: $0) } ?? "Limix"
        if profile == nil { schedule = BoardSample.schedule }
        let envs = profile.map { BoardDispatcher.configuredEnvironments(profile: $0) } ?? BoardSample.environments
        collectEnvs = envs
        selectedDay = BoardClock.dayKey(now)
        snapshot = BoardSnapshot(pins: [], runs: [], configuredEnvironments: envs, now: now)
    }

    var badgeText: String {
        let n = initialBadge ?? snapshot.unreadCount
        return n > 0 ? String(n) : ""
    }

    var scoped: [BoardPinEntry] {
        snapshot.canvasEntries(day: selectedDay, environment: environment, includeDeclined: true)
    }

    // Move skipped discoveries behind the remaining work, keeping delivered cards reachable.
    var cards: [BoardPinEntry] {
        let entries = scoped
        var pending = entries.filter { $0.status == .unread }
        for id in deferred {
            if let i = pending.firstIndex(where: { $0.id == id }) { pending.append(pending.remove(at: i)) }
        }
        return pending + entries.filter { $0.status != .declined && $0.status != .unread }
    }

    var current: BoardPinEntry? {
        let entries = cards
        return entries.first { $0.id == selection } ?? entries.first
    }

    var briefOpen: Bool { mode == .brief && cards.first?.status == .unread }

    func setVisible(_ active: Bool) {
        guard visible != active else { return }
        visible = active
        guard active else { stop(); return }
        if !notice.isEmpty { flash(notice, isError: noticeError) }
        guard let ledger, let factory else { return }
        observers = [ledger.observe { [weak self] in self?.reload() },
                     factory.observe { [weak self] in
                         guard let self, snapshot.entries.contains(where: { !$0.pin.linkedTaskID.isEmpty }) else { return }
                         reload()
                     }]
        refreshSchedule()
        reload()
    }

    func stop() {
        for token in observers { DistributedNotificationCenter.default().removeObserver(token) }
        observers.removeAll()
        refreshTask?.cancel()
        refreshTask = nil
        noticeTask?.cancel()
        notice = ""
        visible = false
    }

    // The sidebar only needs a count while the board is hidden.
    func refreshBadgeIfNeeded() {
        guard !visible, refreshTask == nil, let ledger else { return }
        let start = snapshot.weekStart
        refreshTask = Task {
            let count = await Task.detached(priority: .utility) { try? ledger.unreadCount(since: start) }.value
            if !Task.isCancelled { initialBadge = count }
        }
    }

    func reload() {
        guard visible, let ledger, let factory else { return }
        refreshTask?.cancel()
        let day = selectedDay ?? snapshot.today
        let memories = tool == .memories
        let requested = requestedPin
        refreshTask = Task {
            do {
                let loaded = try await Self.read(ledger, factory, profile, day, memories, requested)
                guard !Task.isCancelled else { return }
                if snapshot.today != loaded.today, selectedDay == snapshot.today {
                    selectedDay = loaded.today
                    resetReview()
                }
                initialBadge = nil
                if snapshot != loaded { snapshot = loaded }
                if let requested {
                    requestedPin = nil
                    if loaded.entries.contains(where: { $0.id == requested }) { openPin(requested) }
                    else { flash("找不到这条发现", isError: true) }
                } else if loaded.shouldShowWelcome, selectedDay == loaded.today, selection == nil, !sending {
                    showBrief()
                } else if let selection, !sending, !cards.contains(where: { $0.id == selection }) {
                    resetReview()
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
        closePanels()
        selection = nil
        let first = cards.first
        mode = first == nil || first?.status == .unread ? .brief : .carousel
        guard snapshot.shouldShowWelcome, selectedDay == snapshot.today else { return }
        snapshot.seenWelcomeDay = snapshot.today
        do { try ledger?.setMeta("welcomeSeenDay", value: snapshot.today) }
        catch { flash(error.localizedDescription, isError: true) }
    }

    func closePanels() {
        tool = nil
        editor = nil
        production = nil
        preview = nil
        dossierOpen = false
    }

    private func resetReview() {
        closePanels()
        selection = nil
        deferred.removeAll()
    }

    func toggle(_ next: Tool) {
        tool = tool == next ? nil : next
        if tool == .memories { reload() }
        if tool == .collector { refreshTargets() }
        if tool == .schedule { refreshSchedule() }
    }

    func refreshTargets() {
        guard let profile else { return }
        let names = BoardDispatcher.configuredEnvironments(profile: profile)
        if names != snapshot.configuredEnvironments { snapshot.configuredEnvironments = names }
        workspacePath = BoardDispatcher.configuredWorkspace(profile: profile)
    }

    func refreshSchedule(ifChanged: Bool = false) {
        guard let scheduler else { return }
        let stamp = FileStamp(scheduler.file)
        if ifChanged && stamp == scheduleStamp { return }
        scheduleStamp = stamp
        do {
            schedule = try scheduler.read()
            scheduleIssue = ""
        } catch {
            schedule = nil
            scheduleIssue = error.localizedDescription
        }
    }

    func saveSchedule(hour: Int, minute: Int) {
        do {
            if let scheduler {
                schedule = try scheduler.updateTime(hour: hour, minute: minute)
                scheduleStamp = FileStamp(scheduler.file)
            } else {
                schedule = schedule?.preview(hour: hour, minute: minute)
            }
            tool = nil
        } catch { flash(error.localizedDescription, isError: true) }
    }

    func selectDay(_ day: String?) {
        if let day, day > snapshot.today || day < snapshot.earliestDay { return }
        if day == nil && !snapshot.hasHistory { return }
        tool = nil
        guard day != selectedDay else { return }
        let wasOlder = selectedDay.map { $0 < snapshot.weekStart } ?? false
        selectedDay = day
        resetReview()
        if wasOlder || (day ?? snapshot.today) < snapshot.weekStart { reload() }
    }

    func openPin(_ id: String) {
        guard let entry = snapshot.entries.first(where: { $0.id == id }) else {
            requestedPin = id
            reload()
            return
        }
        if !environment.isEmpty && environment != entry.pin.environment { environment = "" }
        if !scoped.contains(where: { $0.id == id }) { selectDay(entry.pin.day) }
        closePanels()
        if entry.status == .declined { toggle(.memories); return }
        mode = .carousel
        selection = id
    }

    func flash(_ text: String, isError: Bool = false) {
        notice = text
        noticeError = isError
        noticeTask?.cancel()
        guard visible else { return }
        noticeTask = Task {
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            notice = ""
        }
    }
}
