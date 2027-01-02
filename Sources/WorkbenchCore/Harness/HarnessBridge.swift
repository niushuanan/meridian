import Foundation
import Instrument

package actor HarnessBridge {
    package typealias Listener = @MainActor @Sendable (ProviderEvent) -> Void
    package typealias Purpose = RuntimePurpose
    private let installation: HarnessInstallation
    private let idleDelay: Duration
    private let override: String?
    private var drivers = [String: ACPDriver]()
    private var sessions = [String: Session]()

    private struct Session {
        let provider: RuntimeProvider
        let purpose: Purpose
        let driver: ACPDriver?
        let remoteID: String
        var messages = [[String: String]]()
        var request: Task<String, Error>?
    }

    package init(home: URL, cli: URL? = nil, idleDelay: Duration = .seconds(300), provider: String? = nil) {
        installation = HarnessInstallation(home, cli: cli)
        self.idleDelay = idleDelay
        override = provider
    }

    package nonisolated var workspace: URL { installation.workspace }
    package var memory: UInt64? {
        get async {
            var total: UInt64 = 0
            for driver in drivers.values { total += await driver.memory ?? 0 }
            return total == 0 ? nil : total
        }
    }

    private func provider(_ purpose: Purpose) throws -> RuntimeProvider {
        let runtime = try ConfigFile(profile: installation.profile).read()?.runtime
        if runtime == nil, override == nil, ConfigDetect(profile: installation.profile).executable(ConfigDetect.agy.command[0]) != nil {
            return ConfigDetect.agy
        }
        let value = if let override { runtime?.providers.first { $0.id == override } }
                    else { runtime?.provider(for: purpose) }
        guard let value else { throw Problem("请先为这项操作选择可用的 AI 基座。") }
        try value.validate()
        return value
    }

    private func acp(_ provider: RuntimeProvider, purpose: Purpose, profile: MCPProfile? = nil,
                     idleDelay: Duration? = nil) async -> ACPDriver {
        let resolved = profile ?? MCPProfile(purpose)
        let key = resolved.rawValue + ":" + provider.id
        if let existing = drivers[key] {
            if existing.provider == provider { return existing }
            await existing.shutdown()
        }
        let driver = ACPDriver(installation, provider: provider, profile: resolved, idleDelay: idleDelay ?? self.idleDelay)
        drivers[key] = driver
        return driver
    }

    package func list() async throws -> [String] {
        let value = try provider(.interactive)
        if value.driver == .acp { return try await acp(value, purpose: .interactive).list() }
        return sessions.keys.filter { sessions[$0]?.provider == value }
    }

    func isOpen(_ id: String) async -> Bool {
        guard let entry = sessions[id], (try? provider(entry.purpose)) == entry.provider else { return false }
        if let driver = entry.driver { return await driver.isOpen(entry.remoteID) }
        return true
    }

    func remoteID(for id: String) -> String? { sessions[id]?.remoteID }

    func activeProviderID(_ purpose: Purpose = .interactive) -> String? {
        try? provider(purpose).id
    }

    package func open(resuming id: String? = nil, purpose: Purpose = .interactive,
                      instruction: String = "") async throws -> HarnessSession {
        try await open(resuming: id, purpose: purpose, instruction: instruction, profile: nil, idleDelay: nil)
    }

    func open(resuming id: String? = nil, purpose: Purpose = .interactive,
              instruction: String = "", profile: MCPProfile?,
              idleDelay: Duration? = nil) async throws -> HarnessSession {
        let value = try provider(purpose)
        if value.driver == .acp {
            let driver = await acp(value, purpose: purpose, profile: profile, idleDelay: idleDelay)
            let previous = id.flatMap { sessions[$0] }
            let key = previous?.driver === driver ? previous?.remoteID : id
            var session = try await driver.open(resuming: key, purpose: purpose, instruction: instruction)
            let remote = session.id
            if let id, previous?.driver === driver { session.id = id }
            else if let previous = sessions[remote], previous.driver !== driver { session.id = UUID().uuidString }
            sessions[session.id] = Session(provider: value, purpose: purpose, driver: driver, remoteID: remote)
            return session
        }
        let key = id ?? UUID().uuidString.lowercased()
        if id != nil && sessions[key]?.provider != value {
            throw Problem("这个基座只能继续当前窗口内的会话，请新建会话。")
        }
        if id == nil {
            try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            var entry = Session(provider: value, purpose: purpose, driver: nil, remoteID: key)
            if !instruction.isEmpty { entry.messages.append(["role": "system", "content": instruction]) }
            sessions[key] = entry
        }
        var session = HarnessSession(key, [])
        let name = value.supportsModel ? value.model : ""
        session.model = HarnessModel(id: name, provider: value.name, model: name)
        if !name.isEmpty { session.models = [session.model] }
        if value.supportsEffort, !value.effort.isEmpty {
            session.effort = value.effort
            session.efforts = [value.effort]
        }
        return session
    }

    package func configure(_ id: String, _ option: String, _ value: String) async throws -> HarnessSession {
        guard let entry = sessions[id] else { throw Problem("请先打开会话。") }
        guard let driver = entry.driver else {
            let session = try await open(resuming: id, purpose: entry.purpose)
            guard (option == "model" && session.model.id == value) || (option == "thought_level" && session.effort == value)
            else { throw Problem("请在基座配置中修改模型和思考强度。") }
            return session
        }
        var session = try await driver.configure(entry.remoteID, option, value)
        session.id = id
        return session
    }

    @discardableResult
    package func prompt(_ id: String, _ text: String, access: AgentAccess = .confirm, audio: VoiceAudio? = nil,
                        timeout: Duration? = nil, receive: @escaping Listener = { _ in }) async throws -> String {
        try Task.checkCancellation()
        guard let entry = sessions[id], try provider(entry.purpose) == entry.provider else {
            throw Problem("会话已关闭或基座已变更，请重新打开会话。")
        }
        if let driver = entry.driver {
            return try await driver.prompt(entry.remoteID, text, access: access, audio: audio, timeout: timeout) { event in
                if case .configuration(var session) = event {
                    session.id = id
                    receive(.configuration(session))
                } else { receive(event) }
            }
        }
        guard audio == nil else { throw Problem("这个基座只接受文字，请改用文字输入或支持语音的基座。") }
        guard entry.request == nil else { throw Problem("此会话正在执行任务。") }
        let messages = entry.messages + [["role": "user", "content": text]]
        let policy: AgentAccess = switch entry.purpose {
        case .interactive: access
        case .route: .routerOnly
        case .polish, .summarize: .noTools
        }
        let request = Task { try await entry.provider.respond(messages: messages, installation: installation, access: policy) }
        sessions[id]?.request = request
        let deadline = timeout.map { duration in Task { try await Task.sleep(for: duration); request.cancel() } }
        defer { deadline?.cancel(); sessions[id]?.request = nil }
        let reply = try await withTaskCancellationHandler { try await request.value } onCancel: { request.cancel() }
        try Task.checkCancellation()
        guard sessions[id] != nil else { throw CancellationError() }
        guard !reply.isEmpty else { throw Problem("基座没有返回正文。") }
        sessions[id]?.messages = messages + [["role": "assistant", "content": reply]]
        await receive(.text(reply))
        return reply
    }

    package func steer(_ id: String, _ text: String) async throws {
        guard let entry = sessions[id], let driver = entry.driver, try provider(entry.purpose) == entry.provider else {
            throw Problem("当前基座不支持运行中追加指令。")
        }
        try await driver.steer(entry.remoteID, text)
    }

    package func answer(_ id: String, _ request: ApprovalRequest, _ decision: Approval) async throws {
        guard let entry = sessions[id], entry.remoteID == request.session, let driver = entry.driver else {
            throw ApprovalRequest.expired
        }
        try await driver.answer(request, decision)
    }

    package func cancel(_ id: String) async {
        guard let entry = sessions[id] else { return }
        entry.request?.cancel()
        await entry.driver?.cancel(entry.remoteID)
    }

    package func close(_ id: String, releaseDriver: Bool = false) async {
        guard let entry = sessions.removeValue(forKey: id) else { return }
        entry.request?.cancel()
        guard let driver = entry.driver else { return }
        await driver.close(entry.remoteID)
        if releaseDriver && !sessions.values.contains(where: { $0.driver === driver }) {
            let key = driver.profile.rawValue + ":" + driver.provider.id
            if drivers[key] === driver { drivers.removeValue(forKey: key) }
            await driver.shutdown()
        }
    }

    package func shutdown() async {
        let running = drivers
        drivers.removeAll()
        for session in sessions.values { session.request?.cancel() }
        sessions.removeAll()
        for driver in running.values { await driver.shutdown() }
    }
}
