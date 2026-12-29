import AppKit
import Instrument
import MenuPanel

@MainActor final class ResidentApp: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var status: NSStatusItem!
    private(set) var menuWindow: MenuWindow?
    private var panel: StatusPanel?
    var data = PanelContent()
    private var root = LedgerPulse.root
    private var engine: Engine?
    private lazy var feed = MenuFeed(root: root) { [weak self] result in self?.display(result) }
    private var forecastSequence: UInt64?
    let link = WindowLink()
    private(set) var control: Channel?
    var terminating = false
    private var checking: Timer?
    private var refresh: Timer?
    private var panelTimer: Timer?
    private var accountRead = Date.distantPast
    var sampled = false
    private var reports: NSObjectProtocol?
    private var errors = ""

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        sampled = args.contains("--sample")
        var fixture: URL?
        if let i = args.firstIndex(of: "--measure-root") {
            guard args.indices.contains(i + 1) else { exit(2) }
            root = URL(fileURLWithPath: args[i + 1]).resolvingSymlinksInPath()
            guard root.lastPathComponent.hasPrefix("meridian-measure."),
                  root.path.hasPrefix(FileManager.default.temporaryDirectory.resolvingSymlinksInPath().path + "/")
            else { exit(2) }
            link.arguments = ["--measure-root", root.path]
            if args.contains("--controlled") { fixture = root }
        } else if sampled { link.arguments = ["--sample"] }
        configureMenu()
        configureLink()
        if !link.arguments.isEmpty {
            control = Channel(.standardOutput)
            Channel.receive(.standardInput) { [weak self] message in self?.receiveControl(message) }
        } else { data.unit = Display.savedUnit(.standard) }
        if sampled {
            control?.send(Message(.ready))
            return
        }
        installAppMenu()
        engine = Engine(root: root, fixture: fixture) { [weak self] result in
            Task { @MainActor in self?.accept(result) }
        }
        engine?.start()
        refresh = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.feed.renew() }
        }
        refresh?.tolerance = 5
        if control == nil && root.appending(path: "Accounts/pending.json").exists { link.request(.check) }
        if args.contains("--commands") { link.open(Message(.assistant)) }
        else if control == nil && !args.contains("--background") { link.open(Message(.open)) }
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let url = urls.last, url.scheme == "meridian", let name = url.host,
              let message = Message.destination(url) else { return }
        if name == "accounts" { link.request(.check) }
        link.open(message)
    }

    private func configureMenu() {
        status = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        status.button?.image = BrandArt.menuMark
        status.button?.imagePosition = .imageLeading
        status.button?.target = self
        status.button?.action = #selector(togglePanel)
        status.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        status.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        status.button?.title = " —"
        status.button?.toolTip = "Meridian"
    }

    private func configureLink() {
        link.receive = { [weak self] message in
            guard let self else { return }
            switch message.action {
            case .status:
                if let values = message.accounts {
                    data.accounts = values
                    accountRead = Date()
                }
                data.pending = message.id
                if message.status == .failed { errors = "预约未完成，请到账号台核对登录。" }
                if message.status == .changed || message.status == .cancelled { errors = "" }
                watchReservation()
                render()
            case .batch:
                if let raw = message.unit, let unit = TokenUnit(rawValue: raw), unit != data.unit {
                    data.unit = unit
                    if data.pulse.isReady { status.button?.title = " " + data.reading }
                }
                if let forecast = message.forecast {
                    data.remaining = forecast
                    data.cost = message.cost
                    forecastSequence = message.sequence
                }
                if message.unit != nil || message.forecast != nil { render() }
            case .quit:
                control?.send(Message(.quit, sequence: UInt64(link.pid ?? 0)))
                quit()
            case .ready:
                var reply = message
                reply.sequence = UInt64(link.pid ?? 0)
                control?.send(reply)
            default: break
            }
        }
        link.failed = { [weak self] text in
            self?.errors = text
            self?.render()
            self?.control?.send(Message(.status, id: "failed"))
        }
        link.exited = { [weak self] pid, status in
            guard let self else { return }
            control?.send(Message(.close, id: "\(status)", sequence: UInt64(pid)))
            if terminating {
                Task {
                    await self.control?.finish()
                    self.finishTermination()
                }
            }
        }
    }

    private func accept(_ result: Result<LedgerPulse, Error>) {
        switch result {
        case .failure(let error):
            errors = "账本同步中断，请重新打开 Meridian。"
            NSLog("Meridian · %@", error.localizedDescription)
            render()
            control?.send(Message(.status, id: "failure"))
        case .success(let pulse):
            if pulse.isReady {
                if errors.hasPrefix("账本") { errors = "" }
                link.notify(Message(.batch, sequence: pulse.sequence))
            }
            feed.accept(pulse, panelOpen: panel != nil)
        }
    }

    private func display(_ result: Result<LedgerPulse, Error>) {
        guard case .success(let mixed) = result else {
            errors = "账本同步中断，已保留上次读数。"
            render()
            control?.send(Message(.status, id: "failure"))
            return
        }
        let previous = data.pulse
        if errors.hasPrefix("账本同步中断，已保留") { errors = "" }
        if previous.isReady && previous.day != mixed.day {
            data.remaining = []
            data.cost = nil
            forecastSequence = nil
            link.notify(Message(.batch))
        }
        data.pulse = mixed
        if previous.today != mixed.today || previous.isReady != mixed.isReady || previous.day != mixed.day {
            let title = " " + data.reading
            if status.button?.title != title { status.button?.title = title }
            status.button?.toolTip = "Meridian · 今日 \(mixed.today.formatted()) Token"
        }
        render()
        if !previous.isReady && mixed.isReady {
            releaseScratch()
            control?.send(Message(.ready, sequence: mixed.sequence))
        }
    }

    private func watchReservation() {
        if data.pending.isEmpty {
            checking?.invalidate()
            checking = nil
        } else if checking == nil && control == nil {
            checking = Timer.scheduledTimer(withTimeInterval: 6, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.link.running else { return }
                    if NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").isEmpty {
                        self.link.request(.check)
                    }
                }
            }
        }
    }

    private func render() {
        guard let panel else { return }
        data.now = Date()
        data.footprint = ProcessSample().map { Int(($0.footprint + 500_000) / 1_000_000) } ?? 0
        data.error = errors
        panel.content = data
        menuWindow?.fit()
    }

    // The first catch-up and presentation allocate short-lived file and drawing buffers.
    // Return unused pages after those operations, never in the live ingestion loop.
    private func releaseScratch() {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 0.25) {
            _ = malloc_zone_pressure_relief(nil, 0)
        }
    }

    @objc private func togglePanel() {
        if let menuWindow, menuWindow.isVisible { menuWindow.close(); return }
        guard let button = status.button else { return }
        let panel = StatusPanel(data)
        panel.activate = { [weak self] in self?.perform($0) }
        self.panel = panel
        render()
        let menu = MenuWindow(panel)
        menuWindow = menu
        menu.delegate = self
        menu.present(at: button)
        if !sampled {
            reports = FactoryLedger(root: root).observe { [weak self] in self?.loadTasks() }
            reloadPanel(force: false)
            // Only the open panel needs a ticking countdown. Quotas are never fetched here.
            panelTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.panel != nil else { return }
                    let tick = Int(Date().timeIntervalSince1970)
                    if tick.isMultiple(of: 3) { self.readMemory() }
                    else { self.render() }
                }
            }
        }
    }

    private func readMemory() {
        guard panel != nil else { return }
        data.memory = try? PhysicalMemory.read()
        render()
    }

    private func reloadPanel(force: Bool) {
        readMemory()
        feed.renew()
        let current = forecastSequence.map { $0 >= feed.sequence } ?? false
        if force || !current || Date().timeIntervalSince(accountRead) > 60 {
            link.request(.refresh, quota: force && control == nil)
        }
        loadTasks()
    }

    private func loadTasks() {
        Task {
            do {
                let tasks = try await Task.detached(priority: .utility) { [root] in try FactoryLedger(root: root).active() }.value
                guard panel != nil else { return }
                data.tasks = tasks
                data.activityIssue = ""
            } catch { data.activityIssue = "打卡记录暂时读不了，点刷新再试试。" }
            render()
        }
    }

    func windowDidResignKey(_ notification: Notification) {
        if menuWindow?.isVisible == true { menuWindow?.close() }
    }

    func windowWillClose(_ notification: Notification) {
        if let reports { DistributedNotificationCenter.default().removeObserver(reports); self.reports = nil }
        menuWindow?.delegate = nil
        menuWindow = nil
        panelTimer?.invalidate()
        panelTimer = nil
        panel = nil
        releaseScratch()
    }

    private func perform(_ action: PanelAction) {
        switch action {
        case .about:
            menuWindow?.close()
            if control == nil { showAbout() }
        case .refresh: reloadPanel(force: true)
        case .finish(let id):
            Task {
                do { try await FactoryLedger(root: root).finish(id) }
                catch {
                    data.activityIssue = error.localizedDescription
                    render()
                }
            }
        case .cancel: link.request(.cancel)
        case .conversation(let id): openConversation(id, fallback: action.message)
        case .quit: quit()
        default:
            menuWindow?.close()
            if let message = action.message { link.open(message) }
        }
    }

    // Available only to the isolated process tests and measurement run.
    private func receiveControl(_ message: Message?) {
        guard let message else { quit(); return }
        switch message.action {
        case .open, .account, .assistant:
            menuWindow?.close()
            link.open(message)
        case .activity:
            togglePanel()
            control?.send(Message(.activity, id: menuWindow?.isVisible == true ? "visible" : "hidden"))
        case .close: link.close()
        case .quit where link.running: link.notify(message)
        case .quit: quit()
        default: break
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        refresh?.invalidate()
        panelTimer?.invalidate()
        checking?.invalidate()
        link.close()
        do { _ = try engine?.finish() }
        catch { NSLog("账本写入未完成 · %@", error.localizedDescription) }
        NSStatusBar.system.removeStatusItem(status)
    }
}
