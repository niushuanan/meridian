import AppKit
import Observation
import Instrument
import WorkbenchCore
import MenuPanel

@Observable @MainActor final class CommandState {
    let client: HarnessBridge?
    private(set) var provider: RuntimeProvider?
    var providerName: String { provider?.name ?? "AI 引擎" }
    private var previewIssue: String { "当前预览无法连接 \(providerName)。" }
    var options = [HarnessModel.neon]
    var option = HarnessModel.neon
    var efforts = ["low", "medium", "high", "xhigh"]
    var effort = "high"
    var access = AgentAccess.confirm
    var visible = false
    var query = "" {
        didSet {
            if oldValue != query && !canSteer {
                if !hasFollowUp || trimmedQuery.isEmpty { resetAnswer() }
                index = 0
            }
        }
    }
    var trimmedQuery: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private(set) var hasFollowUp = false
    var index = 0
    var busy = false
    var loading = false
    var ready = false
    var thinking = false
    var answer: String?
    var recommendation = ""
    var steps = [HarnessCall]()
    var approvals = [HarnessCall]()
    var issue = ""
    private var sessionID: String?
    private var answering: String?
    var canSteer: Bool {
        busy && answering != nil && provider?.isAntigravityACP == true
    }
    @ObservationIgnored private var request: Task<Void, Never>?
    @ObservationIgnored private var opening: Task<HarnessSession, Error>?

    init(profile: URL?) { client = profile.map { HarnessBridge(home: $0) } }

    private func install(_ session: HarnessSession) {
        sessionID = session.id
        options = session.models
        option = session.model
        efforts = session.efforts
        effort = session.effort
        ready = true
    }

    private func connection() async throws -> HarnessSession {
        guard let client else { throw Problem(previewIssue) }
        if let opening { return try await opening.value }
        let job = Task { [sessionID] in
            defer { if !Task.isCancelled { opening = nil; loading = false } }
            do {
                let session = try await client.open(resuming: sessionID)
                if Task.isCancelled {
                    await client.close(session.id)
                    throw CancellationError()
                }
                install(session)
                return session
            } catch {
                guard !Task.isCancelled else { throw error }
                ready = false
                self.sessionID = nil
                throw error
            }
        }
        opening = job
        loading = true
        return try await job.value
    }

    func open() {
        query = ""
        index = 0
        visible = true
    }

    func connect(to next: RuntimeProvider?) {
        if provider != next {
            resetAnswer()
            opening?.cancel()
            opening = nil
            if let sessionID { Task { [client] in await client?.close(sessionID) } }
            sessionID = nil
            loading = false
            ready = false
            provider = next
            access = next?.driver == .acp ? .confirm : .verify
        }
        guard visible, client != nil, next != nil, opening == nil else { return }
        Task {
            do { _ = try await connection() }
            catch { if provider == next && visible && !busy { issue = error.localizedDescription } }
        }
    }

    func configure(_ key: String, value: String) {
        guard let client, !busy && !loading else { return }
        resetAnswer()
        loading = true
        Task { [provider] in
            defer { if self.provider == provider { loading = false } }
            do {
                let session = try await connection()
                loading = true
                let updated = try await client.configure(session.id, key, value)
                if self.provider == provider { install(updated) }
            } catch { if self.provider == provider { issue = error.localizedDescription } }
        }
    }

    func resetAnswer() {
        request?.cancel()
        answering = nil
        hasFollowUp = false
        busy = false
        thinking = false
        answer = nil
        recommendation = ""
        steps = []
        approvals = []
        issue = ""
    }

    func steer() {
        let text = trimmedQuery
        guard canSteer, let id = answering, let client, !text.isEmpty else { return }
        query = ""
        issue = ""
        Task {
            do { try await client.steer(id, Evidence.redact(text)) }
            catch is CancellationError { return }
            catch {
                guard answering == id else { return }
                if query.isEmpty { query = text }
                issue = error.localizedDescription
            }
        }
    }

    func escape() {
        if busy { resetAnswer(); query = ""; return }
        if query.isEmpty && !busy && answer == nil && issue.isEmpty { close(); return }
        if query.isEmpty { resetAnswer() } else { query = "" }
    }

    func close() {
        visible = false
        resetAnswer()
    }

    func move(_ delta: Int, count: Int) {
        if count > 0 { index = (index + delta + count) % count }
    }

    func approve(_ decision: Approval, call: HarnessCall) {
        guard let sessionID = answering, approvals.contains(call), let client else { return }
        if decision == .copy {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(call.copyText, forType: .string)
        }
        approvals.removeAll { $0.id == call.id }
        Task { await client.answer(sessionID, call: call.id, decision) }
    }

    func ask(page: Page, task: String) {
        guard !busy else { return }
        guard let client else { issue = previewIssue; return }
        let question = trimmedQuery
        guard !question.isEmpty else { return }
        resetAnswer()
        busy = true
        let prompt = """
        你正在 Meridian 命令栏回答问题。当前页面是\(page.title)，所选任务 ID 为 \(task.isEmpty ? "无" : task)。
        交付进度只查 meridian_work_list、meridian_work_inspect 和 meridian_digest，未打卡就说明没有记录。实时数据以本次查证为准。用自然中文回答，先讲结论，再给数字、依据和建议。
        纯文本，不附链接。问哪个账号可用时，调用 meridian_accounts_status 核查两个窗口，在结尾另起一行写
        [[account:建议的账号ID]]。如果建议查看具体任务，结尾写 [[work:任务ID]]。其他情况不用标记。
        除非用户明确要求执行，建议操作只列出来。不要复述隐私信息或内部 ID。
        用户问题：\(Evidence.redact(question))
        """
        // Escape cancels asynchronously. Finish the old turn before reusing its session and event listener.
        request = Task { [previous = request] in
            await previous?.value
            defer {
                if !Task.isCancelled {
                    if canSteer {
                        hasFollowUp = !trimmedQuery.isEmpty
                        if !hasFollowUp { query = question }
                    }
                    answering = nil
                    request = nil
                    busy = false
                    thinking = false
                    approvals = []
                    index = 0
                }
            }
            do {
                try Task.checkCancellation()
                let session = try await connection()
                try Task.checkCancellation()
                answering = session.id
                if canSteer { query = "" }
                try await client.prompt(session.id, prompt, access: access) { [weak self] event in
                    guard let self, self.answering == session.id else { return }
                    self.receive(event)
                }
                try Task.checkCancellation()
                if answer?.isEmpty != false { issue = "没有收到结论，请重新提问。" }
            } catch {
                let connected = await client.memory != nil
                guard !Task.isCancelled else { return }
                issue = error.localizedDescription
                ready = connected
            }
        }
    }

    private func receive(_ event: ProviderEvent) {
        switch event {
        case .thought: thinking = true
        case .configuration(let session): install(session)
        case .permission(let call): approvals.append(call)
        case .text(let chunk):
            thinking = false
            var text = (answer ?? "") + chunk
            if let start = text.range(of: "[[", options: .backwards),
               let end = text.range(of: "]]", range: start.upperBound..<text.endIndex) {
                let value = String(text[start.upperBound..<end.lowerBound])
                if value.hasPrefix("account:") || value.hasPrefix("work:") {
                    recommendation = value
                    text.removeSubrange(start.lowerBound..<end.upperBound)
                    text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
            answer = text
        case .tool(var call):
            thinking = false
            // Keep the proof trail small even when a tool returned an entire conversation.
            call.output = ""
            if let i = steps.firstIndex(where: { $0.id == call.id }) { steps[i] = call }
            else { steps.append(call) }
        }
    }
}
