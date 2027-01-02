import AppKit
import Instrument
import Observation
import WorkbenchCore

@MainActor @Observable final class CoordinatorState {
    struct Quote: Equatable { let taskID, project, title, ask: String }

    let profile, root: URL?
    let ledger: CoordinatorLedger?
    let engine: CoordinatorEngine?
    let store: RouterAttachmentStore?
    let stream = StreamBuffer()
    private let preferences: UserDefaults?
    private static let dockKey = "superadminDockOpen"

    @ObservationIgnored weak var workspace: Workspace?
    @ObservationIgnored weak var editor: PromptText?
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored var fileBatches = [(urls: [URL], image: Data?, convert: Bool)]()
    @ObservationIgnored private var turnTask: Task<Void, Never>?
    @ObservationIgnored private var steerTask: Task<Void, Never>?
    @ObservationIgnored private var reloadTask: Task<Void, Never>?
    @ObservationIgnored private var maintenanceTask: Task<Void, Never>?
    @ObservationIgnored private var lastMaintenance = Date.distantPast
    @ObservationIgnored private var running = false
    @ObservationIgnored private var dirty = false
    @ObservationIgnored private var liveTools = [String]()
    @ObservationIgnored var editing = false
    @ObservationIgnored var visible = false

    var messages = [CoordinatorMessage]()
    var workingState = [WorkingStateEntry]()
    var attachments = [RouterAttachment]()
    var presets = [RouterPreset]()
    var pendingApprovals = [ApprovalRequest]()
    var importing: Task<Void, Never>?
    var quoted: Quote?
    var selectedPresetID: String?
    var streamingMessageID: String?
    var statusText = "就绪"
    var issue = ""
    var draft = ""
    var hasOlder = false
    var loadingOlder = false
    var preferencesOpen = false
    var focusRequested = false
    var dragging = false
    var awaitingCapture = false
    var needsMicrophone = false
    var dockOpen: Bool { didSet { preferences?.set(dockOpen, forKey: Self.dockKey) } }

    var streaming: Bool { streamingMessageID != nil }
    var activeConstraints: [WorkingStateEntry] { workingState.filter { $0.status == .active } }
    var savingFiles: Bool { importing != nil || awaitingCapture }
    var canAttach: Bool { true }
    var activePreset: RouterPreset? { selectedPresetID.flatMap { id in presets.first { $0.id == id } } }
    var canSend: Bool { !savingFiles && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty) }

    init(profile: URL?, root: URL?, bridge: HarnessBridge? = nil, preferences: UserDefaults?) {
        self.profile = profile; self.root = root
        self.preferences = root == nil ? nil : preferences
        ledger = root.map(CoordinatorLedger.init)
        store = root.map { RouterAttachmentStore(root: $0) }
        engine = profile.flatMap { p in root.map { CoordinatorEngine(profile: p, root: $0, bridge: bridge) } }
        dockOpen = root == nil ? true : (preferences?.object(forKey: Self.dockKey) as? Bool ?? true)
        if root == nil { loadSample() } else if let root { configure(ConfigFile(root: root).value) }
    }

    func configure(_ next: WorkbenchConfig) {
        if presets != next.routing.presets {
            presets = next.routing.presets
            if selectedPresetID != nil, activePreset == nil { selectedPresetID = nil }
        }
    }

    func start() {
        guard !running, let ledger else { return }
        running = true
        observer = ledger.observe { [weak self] in
            guard let self else { return }
            if visible { reload() } else { dirty = true }
        }
        if let engine {
            Task { [weak self] in
                await engine.setListener { [weak self] event in self?.receive(event) }
                await engine.start()
            }
        }
        if visible { reload() } else { dirty = true }
    }

    func setVisible(_ shown: Bool) {
        guard visible != shown else { return }
        visible = shown
        if shown {
            if running && (dirty || messages.isEmpty) { reload() }
        } else {
            reloadTask?.cancel(); reloadTask = nil
            if !streaming && messages.count > CoordinatorLedger.hotWindowLimit {
                messages = Array(messages.suffix(CoordinatorLedger.hotWindowLimit))
                hasOlder = true
            }
        }
    }

    func scheduleMaintenance() {
        guard ledger != nil || store != nil, Date().timeIntervalSince(lastMaintenance) >= 600 else { return }
        lastMaintenance = Date()
        maintenanceTask?.cancel()
        let ledger = ledger, store = store
        maintenanceTask = Task.detached(priority: .utility) {
            _ = try? ledger?.maintain()
            store?.prune()
        }
    }

    func stop() {
        running = false
        turnTask?.cancel(); turnTask = nil; steerTask?.cancel(); steerTask = nil
        reloadTask?.cancel(); reloadTask = nil; importing?.cancel(); importing = nil
        maintenanceTask?.cancel(); maintenanceTask = nil; fileBatches.removeAll()
        if let observer { DistributedNotificationCenter.default().removeObserver(observer); self.observer = nil }
        if let engine { Task { await engine.stop() } }
        streamingMessageID = nil; stream.reset(); pendingApprovals = []; setStatus("就绪")
    }

    func finish() async {
        await engine?.stop(); await turnTask?.value; await steerTask?.value
        await reloadTask?.value; await importing?.value; await maintenanceTask?.value
    }

    private func setStatus(_ next: String) { if statusText != next { statusText = next } }

    private func receive(_ event: CoordinatorEvent) {
        switch event {
        case .turnStarted(let messageID, _):
            streamingMessageID = messageID.isEmpty ? "live" : messageID; liveTools = []
            stream.reset(); stream.trace = CoordinatorTrace(inProgress: true)
            setStatus("思考中"); issue = ""
            if visible { reload() } else { dirty = true }
        case .textDelta(_, let chunk):
            stream.append(chunk); setStatus("正在回复")
        case .thoughtDelta:
            if stream.text.isEmpty { setStatus("思考中") }
        case .toolUpdate(_, let call):
            if !liveTools.contains(call.id) { liveTools.append(call.id) }
            let label = call.title.isEmpty ? "正在查证" : call.title
            stream.trace = CoordinatorTrace(summary: "\(label) · 已调用 \(liveTools.count) 项", toolCount: liveTools.count, inProgress: true)
            setStatus(label)
        case .permission(let req):
            if !pendingApprovals.contains(where: { $0.id == req.id }) { pendingApprovals.append(req) }
        case .permissionReceipt(let id, _): pendingApprovals.removeAll { $0.id == id }
        case .turnFinished:
            stream.flushNow(); streamingMessageID = nil; stream.reset(); setStatus("就绪")
            if visible { reload() } else { dirty = true }
        case .turnFailed(_, let error):
            stream.flushNow(); streamingMessageID = nil; stream.reset(); setStatus("就绪"); issue = error
            if visible { reload() } else { dirty = true }
        case .compacted, .ledgerUpdated:
            if visible { reload() } else { dirty = true }
        case .sessionConfigured: break
        }
    }

    func answerApproval(_ request: ApprovalRequest, decision: Approval) {
        pendingApprovals.removeAll { $0.id == request.id }
        guard let engine else { return }
        Task {
            do { try await engine.answerApproval(request, decision: decision) }
            catch { issue = error.localizedDescription }
        }
    }

    func reload() {
        guard let ledger else { return }
        dirty = false
        reloadTask?.cancel()
        reloadTask = Task { [weak self] in
            let snap = await Task.detached(priority: .userInitiated) {
                try? ledger.hotSnapshot(limit: CoordinatorLedger.hotWindowLimit)
            }.value
            guard !Task.isCancelled, let self, let snap else { return }
            if messages.count <= CoordinatorLedger.hotWindowLimit || snap.messages.isEmpty {
                messages = snap.messages; hasOlder = snap.hasOlder
            } else if let firstSeq = messages.first?.seq {
                let cutoff = snap.messages.first?.seq ?? firstSeq
                messages = messages.filter { $0.seq < cutoff } + snap.messages
            }
            workingState = snap.workingState
        }
    }

    func loadOlder() {
        guard !loadingOlder, hasOlder, let ledger, let firstSeq = messages.first?.seq else { return }
        loadingOlder = true
        Task {
            defer { loadingOlder = false }
            let page = await Task.detached(priority: .userInitiated) {
                try? ledger.olderMessagesPage(beforeSeq: firstSeq, limit: CoordinatorLedger.pageLimit)
            }.value
            guard let page else { return }
            let currentFirst = messages.first?.seq ?? firstSeq
            let unique = page.messages.filter { $0.seq < currentFirst }
            guard !unique.isEmpty else { hasOlder = false; return }
            messages.insert(contentsOf: unique, at: 0); hasOlder = page.hasMore
        }
    }

    func addConstraint(_ raw: String, kind: WorkingStateKind = .constraint, scope: String = "global") {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        if let ledger {
            let input = WorkingStateInput(kind: kind, scope: scope, text: text, author: .user)
            Task {
                do { _ = try await Task.detached(priority: .userInitiated) { try ledger.addWorkingState(input) }.value; reload() }
                catch { issue = error.localizedDescription }
            }
        } else {
            let now = CoordinatorLedger.nowMs()
            workingState.insert(WorkingStateEntry(id: "ws-" + UUID().uuidString.prefix(8), kind: kind, scope: scope,
                                                  text: text, author: .user, createdAtMs: now, updatedAtMs: now), at: 0)
        }
    }

    func dismissConstraint(_ id: String) {
        if let ledger {
            Task {
                do {
                    _ = try await Task.detached(priority: .userInitiated) {
                        try ledger.closeWorkingState(id: id, reason: .withdrawn, note: "用户在偏好栏移除", actor: .user)
                    }.value; reload()
                } catch { issue = error.localizedDescription }
            }
        } else { workingState.removeAll { $0.id == id } }
    }

    func quoteTask(_ item: WorkItem) { quoted = Quote(taskID: item.id, project: item.project, title: item.title, ask: item.latest.headline); focusEditor() }
    func quoteCard(_ card: CoordinatorCard) { quoted = Quote(taskID: card.taskID, project: card.project, title: card.title, ask: card.summary); focusEditor() }
    func clearQuote() { quoted = nil }
    func focusEditor() { focusRequested = true }
    func selectPreset(_ id: String?) { selectedPresetID = id }
    func editPresets() { workspace?.navigate(.settings, id: "section:routing") }
    func captureWindow() { workspace?.agent.attachWindow() }
    func toggleVoice() { workspace?.agent.listen() }
    func appendDictated(_ text: String, prefix: String) { draft = prefix.isEmpty ? text : prefix + "\n" + text; issue = ""; needsMicrophone = false }
    func appendAttachments(_ files: [RouterAttachment]) { guard !files.isEmpty else { return }; attachments.append(contentsOf: files); issue = "" }
    func removeAttachment(_ id: String) { attachments.removeAll { $0.id == id } }

    func send() {
        guard canSend else { return }
        let savedDraft = draft, savedFiles = attachments, savedQuote = quoted
        var body = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let quoteID = quoted?.taskID
        if let quoted {
            let head = quoted.project.isEmpty ? quoted.title : "\(quoted.project) · \(quoted.title)"
            body = body.isEmpty ? "关于「\(head)」" : "关于「\(head)」：\(body)"
        }
        let preset = activePreset
        let sentFiles = attachments.map { CoordinatorAttachment(path: $0.url.path, name: $0.name, sizeBytes: Int64($0.bytes), isImage: $0.isImage) }
        draft = ""; attachments = []; quoted = nil; issue = ""
        if let engine {
            let steering = streaming
            let task = Task { [weak self] in
                do { _ = try await engine.sendUserMessage(body, attachments: sentFiles, preset: preset, quotedTaskID: quoteID) }
                catch {
                    guard !Task.isCancelled, let self else { return }
                    if draft.isEmpty && attachments.isEmpty { draft = savedDraft; attachments = savedFiles; quoted = savedQuote }
                    issue = error.localizedDescription
                }
            }
            if steering { steerTask = task } else { turnTask = task }
        } else {
            let composed = RouterPresetStore.compose(prompt: body, preset: preset)
            messages.append(CoordinatorMessage(seq: (messages.last?.seq ?? 0) + 1, id: "msg-" + UUID().uuidString.prefix(8),
                                               segmentID: "sample", role: .user, text: composed, attachments: sentFiles, createdAtMs: CoordinatorLedger.nowMs()))
        }
    }

    func stopTurn() {
        if let engine { Task { await engine.cancelCurrentTurn() } }
        turnTask?.cancel(); turnTask = nil; steerTask?.cancel(); steerTask = nil
        streamingMessageID = nil; stream.reset(); setStatus("就绪")
    }

    func startNewConversation() {
        stopTurn(); draft = ""; attachments = []; quoted = nil; issue = ""
        if let engine {
            Task { [weak self] in
                do { _ = try await engine.startNewConversation(); self?.reload() }
                catch { self?.issue = error.localizedDescription }
            }
        } else { messages = []; hasOlder = false }
    }

    func shortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if flags == [.command, .shift], event.charactersIgnoringModifiers?.lowercased() == "d" { dockOpen.toggle(); return true }
        if flags == .command, event.keyCode == 9, editor?.window?.firstResponder !== editor, attach(.general) { return true }
        if event.keyCode == 53, flags.isEmpty {
            if preferencesOpen { preferencesOpen = false; return true }
            if streaming { stopTurn(); return true }
        }
        return false
    }

    private func loadSample() {
        let now = CoordinatorLedger.nowMs(), seg = "sample-seg"
        workingState = [
            WorkingStateEntry(id: "ws-1", kind: .constraint, scope: "global", text: "回复保持精炼，直接给结论与下一步", author: .user, createdAtMs: now - 7_200_000, updatedAtMs: now - 3_600_000),
            WorkingStateEntry(id: "ws-2", kind: .correction, scope: "project:Meridian", text: "主对话与左侧交付栏禁止额外描边与阴影，仅靠明度层次区分", replaces: "灰色边框卡片", author: .user, createdAtMs: now - 3_600_000, updatedAtMs: now - 1_800_000)
        ]
        let trace = CoordinatorTrace(summary: "已派发 2 项并行 · 查证 3 项", toolCount: 3, legs: [
            CoordinatorDispatchLeg(id: "leg-1", client: "codex", target: "Meridian · Superadmin", taskID: "work-0", summary: "实现 SQLite 对话账本与 FTS5 召回", status: "done"),
            CoordinatorDispatchLeg(id: "leg-2", client: "antigravity", target: "Limix · 发布流", taskID: "work-1", summary: "核对多端卡片排版并补齐验收截图", status: "running")
        ])
        messages = [
            CoordinatorMessage(seq: 1, id: "msg-c", segmentID: seg, role: .compaction, text: "更早对话已归档摘要 · 生效偏好已保留", createdAtMs: now - 2_400_000),
            CoordinatorMessage(seq: 2, id: "msg-1", segmentID: seg, role: .user, text: "帮我看下今天各项目的交付进展，顺便把待拍板的两件事整理成一句话。", createdAtMs: now - 900_000),
            CoordinatorMessage(seq: 3, id: "msg-2", segmentID: seg, role: .assistant, text: "目前共有 3 项任务在推进，其中 **1 项已完成交付**、**1 项等你拍板**：\n\n1. **Meridian Superadmin**：长对话账本与增量状态注入已落地，单测全部通过。\n2. **Limix 发布流**：等待确认是否沿用无边框纯白底部输入区。\n\n```zsh\nzsh -f Tests/run.zsh --fast\n```", trace: trace, createdAtMs: now - 840_000),
            CoordinatorMessage(seq: 4, id: "msg-3", segmentID: seg, role: .event, text: "", card: CoordinatorCard(kind: .milestone, taskID: "work-5", project: "Meridian", title: "SQLite 长期记忆账本与 FTS5 召回", summary: "已完成 WAL 账本、虚拟过期与 500 Token 下发裁剪。", state: "done", client: "codex"), createdAtMs: now - 420_000),
            CoordinatorMessage(seq: 5, id: "msg-4", segmentID: seg, role: .event, text: "", card: CoordinatorCard(kind: .decision, taskID: "work-0", project: "Limix", title: "确认新版主对话无边框排版方案", summary: "左侧交付栏默认常驻，顶部栏移除重复入口，是否直接按此方案推进？", state: "needs_you", client: "antigravity"), createdAtMs: now - 180_000)
        ]
    }
}
