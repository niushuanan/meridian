import AppKit
import Observation
import Instrument
import WorkbenchCore

@Observable @MainActor final class BoardState {
    enum Tool { case collector, environments, schedule }
    enum Mode: Int { case brief, review }
    enum Layout { case carousel, grid }

    let profile: URL?
    let ledger: BoardLedger?
    private let factory: FactoryLedger?
    @ObservationIgnored weak var workspace: Workspace?
    private(set) var config: WorkbenchConfig
    var workspacePath: String { config.monitor.defaultWorkspace }
    @ObservationIgnored private var observers = [NSObjectProtocol]()
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var requestedPin: String?
    @ObservationIgnored var scheduleStamp: FileStamp?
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
    var demoConnections = [String: MonitorConnection]()
    var mode = Mode.review
    var layout = Layout.carousel
    var fromGrid = false
    var gridFilter = BoardGridFilter.all
    var hoveredGridCard: String?
    var selection: String?
    var position = 0
    var deferred = [String]()
    var editingNote = false
    var ignored: Ignored?
    @ObservationIgnored var undoTimer: Task<Void, Never>?
    var notes = [String: String]()
    var routes = [String: BoardRoutePlan]()
    var dossierOpen = false
    var preview: WorkMedia?
    var production: Request?
    var pendingDispatches = [String: BoardPendingDispatch]()
    @ObservationIgnored var checkingReceipt: UUID?
    var sending = false
    var collecting = false
    var schedule: BoardScheduleState?
    var pausedSchedule: BoardScheduleState?
    var scheduleIssue = ""
    var notice = ""
    var noticeError = false
    var collectEnvs: [String]
    var collectWindows = [BoardRun.yesterday]
    var customWindow: BoardRange?

    init(root: URL?, profile: URL?, now: Date = Date()) {
        self.profile = profile
        ledger = root.map(BoardLedger.init)
        factory = root.map(FactoryLedger.init)
        let value = root.map { ConfigFile(root: $0).value } ?? WorkbenchConfig()
        config = value
        collectEnvs = value.monitor.environments
        let day = BoardClock.dayKey(now, zone: value.monitor.zone)
        selectedDay = day
        snapshot = BoardSnapshot(pins: [], runs: [], configuredEnvironments: value.monitor.environments,
                                 now: BoardClock.date(from: day) ?? now)
        refreshSchedule()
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
        if previous.monitor.schedule != monitor.schedule { refreshSchedule(ifChanged: false) }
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
        snapshot.canvasEntries(day: selectedDay, environment: environment)
    }

    // Move skipped discoveries behind the remaining work, keeping delivered cards reachable.
    var cards: [BoardPinEntry] {
        let entries = scoped
        var pending = entries.filter { $0.status == .unread }
        for id in deferred {
            if let i = pending.firstIndex(where: { $0.id == id }) { pending.append(pending.remove(at: i)) }
        }
        return pending + entries.filter { $0.status != .unread }
    }

    var current: BoardPinEntry? {
        let entries = cards
        return entries.first { $0.id == selection } ?? entries.first
    }

    var briefOpen: Bool { mode == .brief && !cards.isEmpty }

    func setVisible(_ active: Bool) {
        guard visible != active else { return }
        visible = active
        guard active else { stop(); return }
        if !notice.isEmpty { flash(notice, isError: noticeError) }
        guard let ledger, let factory else { return }
        observers = [ledger.observe { [weak self] in self?.reload() },
                     factory.observe { [weak self] in
                         guard let self, !pendingDispatches.isEmpty ||
                             snapshot.entries.contains(where: { !$0.pin.linkedTaskID.isEmpty }) else { return }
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
        finishIgnore()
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
            let result = await Task.detached(priority: .utility) { try ledger.unreadCount(since: start) }.result
            guard !Task.isCancelled else { return }
            refreshTask = nil
            switch result {
            case .success(let count):
                initialBadge = count
                badgeStamp = stamp
                badgeStart = start
            case .failure(let error):
                NSLog("无法刷新监控看板待审数量，保留上次结果。%@", error.localizedDescription)
            }
        }
    }

    func reload() {
        guard visible, let ledger, let factory else { return }
        refreshTask?.cancel()
        let day = selectedDay ?? snapshot.today
        let requested = requestedPin
        let zone = config.monitor.zone
        refreshTask = Task {
            defer { if !Task.isCancelled { refreshTask = nil } }
            do {
                var loaded = try await Self.read(ledger, factory, zone, day, requested)
                guard !Task.isCancelled else { return }
                loaded.configuredEnvironments = config.monitor.environments
                if snapshot.today != loaded.today, selectedDay == snapshot.today {
                    selectedDay = loaded.today
                    resetReview()
                }
                initialBadge = nil
                if let profile, !sending {
                    for entry in loaded.entries {
                        let pin = entry.pin
                        if pin.awaitingReceipt, pendingDispatches[pin.id] == nil {
                            pendingDispatches[pin.id] = BoardPendingDispatch.queued(pin, config: config, profile: profile)
                        } else if pin.status != .unread { pendingDispatches[pin.id] = nil }
                    }
                }
                if snapshot != loaded { snapshot = loaded }
                if let requested {
                    requestedPin = nil
                    if loaded.entries.contains(where: { $0.id == requested }) { openPin(requested) }
                    else { flash("找不到这条发现", isError: true) }
                } else if loaded.shouldShowWelcome, selectedDay == loaded.today, selection == nil, tool == nil, !sending {
                    showBrief()
                } else if let selection, !sending, !cards.contains(where: { $0.id == selection }) {
                    resetReview()
                }
                await checkPendingReceipts()
            } catch {
                if !Task.isCancelled { flash(error.localizedDescription, isError: true) }
            }
        }
    }

    nonisolated private static func read(_ ledger: BoardLedger, _ factory: FactoryLedger, _ zone: TimeZone,
                                        _ day: String, _ requested: String?) async throws -> BoardSnapshot {
        let today = BoardClock.dayKey(zone: zone)
        let week = BoardClock.shifted(today, by: -6)
        let selected = try requested.flatMap { try ledger.pin(id: $0)?.day } ?? day
        let pins = try ledger.canvasPins(since: week, day: selected)
        let ids = pins.map(\.linkedTaskID).filter { !$0.isEmpty }
        var snapshot = try BoardSnapshot(pins: pins, runs: ledger.canvasRuns(since: week, day: selected),
                                         latest: factory.latest(for: ids),
                                         seenWelcomeDay: ledger.meta("welcomeSeenDay") ?? "",
                                         configuredEnvironments: [], earliestDay: ledger.earliestDay(),
                                         now: BoardClock.date(from: today) ?? Date())
        try snapshot.loadRecovery(from: factory)
        return snapshot
    }

    func showBrief() {
        closePanels()
        selection = nil
        mode = .brief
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
        if tool != nil { tool = nil }
        if editingNote { editingNote = false }
        if production != nil { production = nil }
        if preview != nil { preview = nil }
        if dossierOpen { dossierOpen = false }
    }

    private func resetReview() {
        closePanels()
        selection = nil
        deferred.removeAll()
        gridFilter = .all
        fromGrid = false
    }

    func toggle(_ next: Tool) {
        tool = tool == next ? nil : next
        if tool == .schedule { refreshSchedule(ifChanged: false) }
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

    func showGrid() {
        closePanels()
        mode = .review
        layout = .grid
        fromGrid = false
    }

    func openPin(_ id: String, fromGrid: Bool = false) {
        guard let entry = snapshot.entries.first(where: { $0.id == id }) else {
            requestedPin = id
            reload()
            return
        }
        guard entry.status != .declined else {
            flash("这条发现已忽略")
            return
        }
        if !environment.isEmpty && environment != entry.pin.environment { environment = "" }
        if !scoped.contains(where: { $0.id == id }) { selectDay(entry.pin.day) }
        closePanels()
        mode = .review
        layout = .carousel
        self.fromGrid = fromGrid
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
