import Foundation
import Darwin
import Instrument

package enum SwitchOutcome: Sendable, Equatable {
    case needsChoice, queued, replaced(reopen: Bool), alreadyActive, cancelled
}

struct SavedThread: Codable, Sendable, Equatable {
    let id: String
    let cwd: String
}

struct Reservation: Codable {
    let from: Identity?
    let target: String
    let reopen: Bool
    let relay: Bool?
    let activeThreads: [SavedThread]?

    init(from: Identity?, target: String, reopen: Bool, relay: Bool?, activeThreads: [SavedThread]? = nil) {
        self.from = from
        self.target = target
        self.reopen = reopen
        self.relay = relay
        self.activeThreads = activeThreads
    }
}

extension AccountStore {
    var ticket: URL { vault.appending(path: "pending.json") }

    func reservation() throws -> Reservation? {
        guard ticket.exists else { return nil }
        return try JSONDecoder().decode(Reservation.self, from: PrivateFile.read(ticket))
    }
}

package actor SwitchCoordinator {
    private let store: AccountStore
    private let running: @Sendable () -> Bool
    private let quit: @MainActor @Sendable () throws -> Void
    private let reopen: @MainActor @Sendable () async throws -> Void
    private let autoResume: Bool
    private let lockTimeout: Duration
    private let detect: (@MainActor @Sendable () -> [ActiveThread])?
    private let resume: (@Sendable ([ActiveThread]) -> ResumeReport)?
    private var timedOutActive = [ActiveThread]()
    private var deferredResume = [ActiveThread]()
    package private(set) var lastResume = ThreadResumer.empty

    package init(_ store: AccountStore) {
        self.store = store
        running = CodexClient.cliRunning
        quit = { try CodexClient.requestQuit() }
        reopen = { try await CodexClient.launchAndWait() }
        autoResume = true; lockTimeout = .seconds(30); detect = nil; resume = nil
    }
    package init(_ store: AccountStore, running: @escaping @Sendable () -> Bool,
         quit: @escaping @MainActor @Sendable () throws -> Void = {},
         reopen: @escaping @MainActor @Sendable () -> Void = {},
         lockTimeout: Duration = .seconds(30),
         detectActive: (@MainActor @Sendable () -> [ActiveThread])? = nil,
         resumeActive: (@Sendable ([ActiveThread]) -> ResumeReport)? = nil) {
        self.store = store; self.running = running; self.quit = quit; self.reopen = reopen
        self.lockTimeout = lockTimeout
        autoResume = false; detect = detectActive; resume = resumeActive
    }

    package var pending: String? { try? store.reservation()?.target }

    private func acquireSwitchLock() async throws -> Int32? {
        try PrivateFile.directory(store.vault)
        let url = store.vault.appending(path: "switch.lock")
        let fd = open(url.path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard fd >= 0 else { throw Problem("无法取得切号串行锁。") }
        let deadline = ContinuousClock.now + lockTimeout
        while true {
            if flock(fd, LOCK_EX | LOCK_NB) == 0 { return fd }
            if errno != EWOULDBLOCK || ContinuousClock.now >= deadline {
                close(fd)
                return nil
            }
            try await Task.sleep(for: .milliseconds(150))
        }
    }

    private func isAlreadyActive(_ id: String, relay: Bool) throws -> Bool {
        let state = store.discover()
        if relay { return state.activeRelayID == id }
        guard state.activeRelayID == nil, let current = try store.diskLogin().credential else { return false }
        let target = try store.credentials(id)
        return target.identity.user == current.identity.user
    }

    private func plan(_ id: String, relay: Bool, reopen: Bool, active: [ActiveThread] = []) throws -> Reservation {
        try store.requireFileStorage()
        let current = try store.diskLogin().credential
        try current?.requireSingleLogin()
        if relay {
            _ = try store.catalog.direct(id)
        } else {
            let target = try store.credentials(id)
            try target.requireSingleLogin()
            if target.identity.user == current?.identity.user && store.discover().activeRelayID == nil {
                throw Problem("该账号已在使用中。")
            }
        }
        let saved = reopen && !relay && !active.isEmpty ? active.map { SavedThread(id: $0.id, cwd: $0.cwd) } : nil
        return Reservation(from: current?.identity, target: id, reopen: reopen, relay: relay, activeThreads: saved)
    }

    private func apply(_ item: Reservation) throws -> SwitchOutcome {
        if item.relay == true {
            try store.switchRelay(to: item.target, expected: item.from, ready: { !running() })
        } else {
            try store.switchLogin(to: item.target, expected: item.from, ready: { !running() })
        }
        try cancel()
        deferredResume = item.reopen && item.relay != true
            ? (item.activeThreads ?? []).map { ($0.id, $0.cwd) }
            : []
        return .replaced(reopen: item.reopen)
    }

    package func request(_ id: String, relay: Bool = false) throws -> SwitchOutcome {
        let item = try plan(id, relay: relay, reopen: false)
        if running() { return .needsChoice }
        return try apply(item)
    }

    package func schedule(_ id: String, reopen: Bool, relay: Bool = false, active: [ActiveThread] = []) throws {
        let batch = !active.isEmpty ? active : timedOutActive
        timedOutActive = []
        try store.locked {
            let item = try plan(id, relay: relay, reopen: reopen, active: batch)
            try PrivateFile.replace(store.ticket, with: JSONEncoder().encode(item))
        }
    }

    // A subprocess must finish the entire switch before the caller resumes the task.
    package func change(_ id: String, relay: Bool, mode: SwitchSettings.Mode) async throws -> SwitchOutcome {
        lastResume = ThreadResumer.empty
        timedOutActive = []
        deferredResume = []
        guard let lock = try await acquireSwitchLock() else { return .needsChoice }
        defer { flock(lock, LOCK_UN); close(lock) }
        if try isAlreadyActive(id, relay: relay) { return .alreadyActive }
        let item = try plan(id, relay: relay, reopen: mode == .restart)
        var active = [ActiveThread]()
        if running() {
            if mode == .later {
                try schedule(id, reopen: false, relay: relay)
                return .queued
            }
            guard mode == .restart else { return .needsChoice }
            if !relay {
                if let detect { active = await detect() }
                else if autoResume { active = ThreadResumer.detectActive(codexHome: store.codexHome, since: await CodexClient.desktopLaunchDate) }
            }
            try await quit()
            let deadline = ContinuousClock.now + .seconds(15)
            while running() && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(200)) }
            guard !running() else { timedOutActive = active; return .needsChoice }
        }
        let outcome = try apply(item)
        if item.reopen {
            do { try await reopen() }
            catch { throw SwitchFailure("reopen_failed", "账号已切换，客户端未能打开。", "请手动打开 Codex，避免重复切换。", exit: 1) }
            if !active.isEmpty, resume != nil || autoResume {
                lastResume = await runResume(active)
            }
        }
        return outcome
    }

    package func deliverDeferredResume() async -> ResumeReport {
        let batch = deferredResume
        deferredResume = []
        guard !batch.isEmpty, resume != nil || autoResume else { return ThreadResumer.empty }
        let report = await runResume(batch)
        lastResume = report
        return report
    }

    private func runResume(_ batch: [ActiveThread]) async -> ResumeReport {
        let custom = resume, home = store.codexHome
        return await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async {
                done.resume(returning: custom?(batch) ?? ThreadResumer.deliverAll(batch, codexHome: home))
            }
        }
    }

    @discardableResult package func cancel() throws -> SwitchOutcome {
        if unlink(store.ticket.path) != 0 && errno != ENOENT { throw Problem("未能取消预约，请重试。") }
        return .cancelled
    }
    package func resumeIfReady() throws -> SwitchOutcome {
        guard let item = try? store.reservation() else { return .cancelled }
        if running() { return .queued }
        do { return try apply(item) }
        catch {
            if running() { return .queued }
            try cancel()
            throw error
        }
    }
}
