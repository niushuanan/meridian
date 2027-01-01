import AppKit
import Instrument

@MainActor final class WindowSession {
    static var helper: URL {
        let bin = Bundle.main.executableURL!.deletingLastPathComponent()
        if bin.lastPathComponent == "MacOS" {
            return bin.deletingLastPathComponent().appending(path: "Helpers/MeridianDashboard")
        }
        return bin.appending(path: "MeridianDashboard")
    }

    static func capture(_ directory: String) throws -> Int32 {
        let launch = Process()
        launch.executableURL = helper
        launch.arguments = ["--capture-qa", directory]
        try launch.run()
        launch.waitUntilExit()
        return launch.terminationStatus
    }

    private let child = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let channel: Channel
    private(set) var closing = false
    var running: Bool { child.isRunning }
    var pid: pid_t { child.processIdentifier }

    init(arguments: [String], receive: @escaping @MainActor (Message) -> Void,
         finished: @escaping @MainActor (pid_t, Int32) -> Void) throws {
        channel = Channel(input.fileHandleForWriting)
        child.executableURL = Self.helper
        child.arguments = arguments + (arguments.contains("--sample") || arguments.contains("--measure-root") ? [] : ["--menu-labels"])
        child.standardInput = input
        child.standardOutput = output
        try child.run()
        Channel.receive(output.fileHandleForReading) { [weak self] message in
            guard let self else { return }
            if let message {
                if message.action == .close { closing = true }
                receive(message)
            } else {
                let process = child
                Task {
                    await Task.detached { process.waitUntilExit() }.value
                    finished(process.processIdentifier, process.terminationStatus)
                }
            }
        }
    }

    func send(_ message: Message) {
        guard running && !closing else { return }
        if message.action == .close { closing = true }
        channel.send(message)
    }
}

@MainActor final class WindowLink {
    private var live: WindowSession?
    private var quick: WindowSession?
    private var pendingOpen: Message?
    private var nextQuick: Message?
    private var approvalObserver: NSObjectProtocol?
    var arguments = [String]()
    var receive: (Message) -> Void = { _ in }
    var failed: (String) -> Void = { _ in }
    var exited: (pid_t, Int32) -> Void = { _, _ in }
    var running: Bool { live != nil }
    var canRefreshSummary: Bool { quick == nil }
    var closing: Bool { live?.closing == true || live?.running == false }
    var pid: pid_t? { live?.pid }

    func watchApprovals() {
        approvalObserver = FactoryLedger(root: LedgerPulse.root).observe(FactoryLedger.approvalRequested) { [weak self] in
            guard let self, !running || closing else { return }
            open(Message(.open, .pipeline, id: "approval"))
        }
    }

    func open(_ message: Message) {
        if let live {
            if live.closing || !live.running { pendingOpen = message }
            else { live.send(message) }
            return
        }
        do {
            live = try WindowSession(arguments: ["--paired"] + arguments) { [weak self] value in
                self?.receive(value)
            } finished: { [weak self] pid, status in
                guard let self else { return }
                live = nil
                if status != 0 { failed("Meridian 已退出，请重新打开。") }
                exited(pid, status)
                if let next = pendingOpen { pendingOpen = nil; open(next) }
            }
            live?.send(message)
        } catch { failed("无法打开 Meridian，请检查应用包。") }
    }

    func notify(_ message: Message) { live?.send(message) }

    func request(_ action: Message.Action, page: Page? = nil, id: String = "") {
        guard arguments.isEmpty || (action == .refresh && arguments.contains("--measure-root")) else { return }
        let request = Message(action, page, id: id)
        if let live, !live.closing { live.send(request); return }
        let quota = page == .accounts
        let auto = quota && id == "auto"
        if quick != nil {
            if action == .cancel || (quota && !auto && nextQuick?.action != .cancel) || (auto && nextQuick == nil) {
                nextQuick = request
            }
            return
        }
        do {
            var flags = ["--panel", action.rawValue]
            if quota { flags.append("--quota") }
            if auto { flags.append("--auto") }
            quick = try WindowSession(arguments: flags + arguments) { [weak self] value in
                self?.receive(value)
            } finished: { [weak self] pid, status in
                guard let self else { return }
                quick = nil
                if status != 0 && !auto { failed("账号摘要暂时不可用，请重试。") }
                if let next = nextQuick { nextQuick = nil; self.request(next.action, page: next.page, id: next.id) }
            }
        } catch { if !auto { failed("无法读取账号摘要。") } }
    }

    func close() {
        if let approvalObserver { DistributedNotificationCenter.default().removeObserver(approvalObserver) }
        pendingOpen = nil
        nextQuick = nil
        live?.send(Message(.close))
    }
}

extension ResidentApp {
    func configureLink() {
        if link.arguments.isEmpty {
            hotkey.start(link)
            link.watchApprovals()
        }
        link.receive = { [weak self] message in
            guard let self else { return }
            switch message.action {
            case .keyCapture, .keyResume: hotkey.capture(message.action == .keyCapture)
            case .status: updateAccounts(message)
            case .batch: updateSummary(message)
            case .quit:
                control?.send(Message(.quit, sequence: UInt64(link.pid ?? 0)))
                quit()
            case .ready:
                hotkey.report()
                var reply = message
                reply.sequence = UInt64(link.pid ?? 0)
                control?.send(reply)
            default: break
            }
        }
        link.failed = { [weak self] in self?.connectionFailed($0) }
        link.exited = { [weak self] pid, status in
            guard let self else { return }
            if control == nil && !link.running { hotkey.capture(false) }
            control?.send(Message(.close, id: "\(status)", sequence: UInt64(pid)))
            if terminating {
                Task {
                    await self.control?.finish()
                    self.finishTermination()
                }
            }
        }
    }
}
