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
    @ObservationIgnored weak var workspace: Workspace?
    private(set) var config: WorkbenchConfig
    var workspacePath: String { config.monitor.defaultWorkspace }
    @ObservationIgnored private var observers = [NSObjectProtocol]()
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var requestedPin: String?
    @ObservationIgnored private var scheduleStamp: FileStamp?
    @ObservationIgnored private var badgeStamp: FileStamp?
    @ObservationIgnored private var badgeStart = ""
    private(set) var visible = false
    private var initialBadge: Int?
    var snapshot: BoardSnapshot {
        didSet {
            if let day = selectedDay, day < snapshot.earliestDay || day > snapshot.today {
                selectedDay = snapshot.today
            } else if selectedDay == nil && !snapshot.hasHistory {
                selectedDay = snapshot.today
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
    var schedule: BoardScheduleState?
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
        let value = root.map { ConfigFile(root: $0).value } ?? WorkbenchConfig()
        config = value
        collectEnvs = value.monitor.environments
        if let time = value.monitor.schedule {
            schedule = BoardScheduleState(hour: time.hour, minute: time.minute, timeZone: time.timeZone, slots: [])
        }
        let day = BoardClock.dayKey(now, zone: value.monitor.zone)
        selectedDay = day
        snapshot = BoardSnapshot(pins: [], runs: [], configuredEnvironments: value.monitor.environments,
                                 now: BoardClock.date(from: day) ?? now)
    }

    func configure(_ next: WorkbenchConfig) {
        let previous = config
        guard previous.monitor != next.monitor || previous.collaboration != next.collaboration ||
              previous.agents != next.agents || previous.routing.defaultAgentID != next.routing.defaultAgentID ||
              previous.projects != next.projects || previous.workspaces != next.workspaces else { return }
        config = next
        let monitor = next.monitor
        if snapshot.configuredEnvironments != monitor.environments {
            let selected = previous.monitor.targets.filter { collectEnvs.contains($0.name) }.map(\.id)
            let kept = monitor.targets.filter { $0.enabled && selected.contains($0.id) }.map(\.name)
            let all = collectEnvs == previous.monitor.environments
            collectEnvs = all || kept.isEmpty || !monitor.enabled ? monitor.environments : kept
            snapshot.configuredEnvironments = monitor.environments
            // An archived pin keeps its recorded environment and its place in the review.
            if !environment.isEmpty, !snapshot.environments.contains(environment) { environment = "" }
        }
        if previous.dispatchAgent?.id != next.dispatchAgent?.id { routes.removeAll() }
        if previous.monitor.schedule != monitor.schedule {
            if let time = monitor.schedule {
                schedule = BoardScheduleState(hour: time.hour, minute: time.minute, timeZone: time.timeZone,
                                              slots: schedule?.slots ?? [])
                scheduleIssue = ""
            } else {
                schedule = nil
                scheduleIssue = "请先在系统设置中启用定时巡检。"
            }
        }
        if previous.monitor.timeZone != monitor.timeZone {
            badgeStamp = nil
            if visible { reload() }
        }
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
        let stamp = FileStamp(ledger.file)
        let start = BoardClock.shifted(BoardClock.dayKey(zone: config.monitor.zone), by: -6)
        guard initialBadge == nil || badgeStamp != stamp || badgeStart != start else { return }
        refreshTask = Task {
            let count = await Task.detached(priority: .utility) { try? ledger.unreadCount(since: start) }.value
            guard !Task.isCancelled else { return }
            refreshTask = nil
            initialBadge = count
            badgeStamp = stamp
            badgeStart = start
        }
    }

    func reload() {
        guard visible, let ledger, let factory else { return }
        refreshTask?.cancel()
        let day = selectedDay ?? snapshot.today
        let memories = tool == .memories
        let requested = requestedPin
        let zone = config.monitor.zone
        refreshTask = Task {
            defer { if !Task.isCancelled { refreshTask = nil } }
            do {
                var loaded = try await Self.read(ledger, factory, zone, day, memories, requested)
                guard !Task.isCancelled else { return }
                loaded.configuredEnvironments = config.monitor.environments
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

    nonisolated private static func read(_ ledger: BoardLedger, _ factory: FactoryLedger, _ zone: TimeZone,
                                        _ day: String, _ memories: Bool, _ requested: String?) async throws -> BoardSnapshot {
        let today = BoardClock.dayKey(zone: zone)
        let week = BoardClock.shifted(today, by: -6)
        let selected = try requested.flatMap { try ledger.pin(id: $0)?.day } ?? day
        let pins = try ledger.canvasPins(since: week, day: selected, memories: memories)
        let ids = pins.map(\.linkedTaskID).filter { !$0.isEmpty }
        return try BoardSnapshot(pins: pins, runs: ledger.canvasRuns(since: week, day: selected),
                                 latest: factory.latest(for: ids),
                                 seenWelcomeDay: ledger.meta("welcomeSeenDay") ?? "",
                                 configuredEnvironments: [], earliestDay: ledger.earliestDay(),
                                 now: BoardClock.date(from: today) ?? Date())
    }

    func showBrief() {
        closePanels()
        selection = nil
        let first = cards.first
        mode = first == nil || first?.status == .unread ? .brief : .carousel
    }

    func markBriefSeen(duringTour tourActive: Bool) {
        guard visible, !tourActive, briefOpen, snapshot.shouldShowWelcome,
              selectedDay == snapshot.today else { return }
        do {
            try ledger?.setMeta("welcomeSeenDay", value: snapshot.today)
            snapshot.seenWelcomeDay = snapshot.today
        } catch { flash(error.localizedDescription, isError: true) }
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
        if tool == .schedule { refreshSchedule() }
    }

    func refreshSchedule(ifChanged: Bool = true) {
        guard let scheduler else { return }
        let stamp = FileStamp(scheduler.file)
        if ifChanged && stamp == scheduleStamp, schedule != nil || !scheduleIssue.isEmpty { return }
        scheduleStamp = stamp
        guard let time = config.monitor.schedule else {
            schedule = nil
            scheduleIssue = "请先在系统设置中启用定时巡检。"
            return
        }
        do {
            let slots = stamp == nil ? [] : try scheduler.read().slots
            schedule = BoardScheduleState(hour: time.hour, minute: time.minute, timeZone: time.timeZone, slots: slots)
            scheduleIssue = ""
        } catch {
            schedule = nil
            scheduleIssue = error.localizedDescription
        }
    }

    func saveSchedule(hour: Int, minute: Int) {
        guard let workspace, let schedule else { return }
        let saved = workspace.config.save {
            $0.monitor.schedule = .init(hour: hour, minute: minute, timeZone: schedule.timeZone)
        }
        guard saved else { flash(workspace.config.error, isError: true); return }
        configure(workspace.config.value)
        if let scheduler { scheduleStamp = FileStamp(scheduler.file) }
        tool = nil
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
