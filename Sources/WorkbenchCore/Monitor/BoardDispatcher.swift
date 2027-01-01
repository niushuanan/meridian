import Foundation
import Instrument

extension BoardSchedule {
    @discardableResult
    package func updateTime(hour: Int, minute: Int) throws -> BoardScheduleState {
        guard (0..<24).contains(hour), (0..<60).contains(minute) else {
            throw Problem("请填写 00:00 到 23:59 之间的时间。")
        }
        let paused = isPaused
        let time = MonitorScheduleConfig(hour: hour, minute: minute, timeZone: try read(paused: paused).timeZone)
        let store = ConfigStore(profile: profile)
        if !paused && store.file.exists {
            try store.update(syncSchedule: true) { $0.monitor.schedule = time }
        } else {
            try PrivateFile.replace(paused ? pausedFile : file, with: updatedData(time, paused: paused))
        }
        return try read(paused: paused)
    }
}

package struct BoardDispatchReceipt: Sendable, Equatable {
    package let mode, title, taskID, runID: String
    package let route: BoardRoutePlan
    package let action: String
    package let fellBackToNew: Bool
    package var previewIssue: String?
    var queued = false
    package var conversationID: String { mode == "dry-run" ? "" : route.conversationID }

    package func link(_ pin: inout BoardPin, note: String) {
        pin.status = queued ? .unread : .active
        pin.linkedTaskID = taskID
        pin.conversationID = conversationID
        pin.route = route
        pin.userNote = note
    }

    package var summary: String {
        if mode == "collaboration" { return "Meridian 已接手协作，请在交付流水线查看进度。" }
        if queued { return "消息已在目标对话排队，等待接收端确认。" }
        if let previewIssue { return "仅预览，\(previewIssue)" }
        if mode == "dry-run" { return fellBackToNew ? "仅预览，原对话已失效，将在同一项目新建对话" : "仅预览，任务未发出" }
        return fellBackToNew ? "原对话已失效，已送达同一项目的新对话" : "已送达目标对话"
    }
}

package struct BoardPendingDispatch: LocalizedError {
    package let requestID = UUID()
    fileprivate let startedAt = Date()
    package let taskID, note: String
    package fileprivate(set) var target: BoardResolvedRoute
    fileprivate let pinID, title, taskTitle: String
    fileprivate let media: [WorkMedia]
    fileprivate var delivery: BoardDispatchReceipt?
    package var queued: Bool { delivery?.queued == true }
    package fileprivate(set) var errorDescription: String?

    // Keep the original target across process restarts and changes to the default agent.
    package static func queued(_ pin: BoardPin, config: WorkbenchConfig, profile: URL) -> Self? {
        guard pin.awaitingReceipt, let id = pin.route.agentID else { return nil }
        let project = WorkProject.assigned(pin.route.workspace, in: config, profile: profile)
            ?? WorkProject(pin.route.workspace, rules: config.projects).displayName
        let target = BoardResolvedRoute(plan: pin.route, fellBackToNew: false, error: nil,
                                        agent: config.agent(id), projectName: project)
        let title = project + " · " + pin.title
        let receipt = BoardDispatchReceipt(mode: "desktop_queue", title: title, taskID: pin.linkedTaskID, runID: "",
                                           route: pin.route, action: "send", fellBackToNew: false, queued: true)
        return Self(taskID: pin.linkedTaskID, note: pin.userNote, target: target, pinID: pin.id, title: title,
                    taskTitle: String(pin.title.prefix(22)), media: pin.media, delivery: receipt, errorDescription: receipt.summary)
    }
}

package struct BoardDispatcher: Sendable {
    package let profile, root: URL
    private let workspace: String
    private var workspacePath: String { workspace.isEmpty ? Self.configuredWorkspace(profile: profile) : workspace }
    private var bridge: DesktopBridge { DesktopBridge(profile: profile) }

    package init(profile: URL = home, root: URL? = nil, workspace: String = "") {
        self.profile = profile
        self.root = root ?? profile.appending(path: "Library/Application Support/BigBrother")
        self.workspace = workspace
    }

    private static func monitor(_ profile: URL) -> MonitorConfig? {
        try? ConfigFile(profile: profile).read()?.monitor ?? MonitorFiles(profile: profile).read()
    }

    package static func configuredWorkspace(profile: URL = home) -> String {
        monitor(profile)?.defaultWorkspace ?? ""
    }

    package static func configuredEnvironments(profile: URL = home) -> [String] {
        monitor(profile)?.environments ?? []
    }

    private func destination(_ plan: BoardRoutePlan, dryRun: Bool, collect: Bool = false) throws -> BoardResolvedRoute {
        let route = BoardRouting(profile: profile).resolve(plan, defaultWorkspace: workspacePath, collect: collect)
        if !dryRun, let error = route.error { throw Problem(error) }
        if !dryRun, route.managed == nil, let agent = route.agent, agent.usesDesktopBridge, !bridge.active {
            throw Problem("任务未发出，请先启用桌面派发桥。")
        }
        return route
    }

    package func dispatchExecuteVerified(pin: BoardPin, userNote: String = "", routeOverride: BoardRoutePlan? = nil,
                                         codeOnly: Bool = true, receiptTimeout: Duration? = nil,
                                         dryRun: Bool = false, check: BoardRecovery.Check? = nil) async throws -> BoardDispatchReceipt {
        let board = BoardLedger(root: root)
        let saved = try board.pin(id: pin.id)
        if let saved, !saved.linkedTaskID.isEmpty,
           let receipt = try await resume(saved, check: check, dryRun: dryRun) { return receipt }
        guard check == nil else { throw Problem("这条发现没有待核实的协作派发。") }
        if !dryRun {
            guard let current = saved, current.status == .unread else {
                throw Problem("这条发现已处理或已移除，请刷新看板。")
            }
            if let waiting = BoardPendingDispatch.queued(current, config: ConfigFile(profile: profile).value, profile: profile) {
                return try await checkReceipt(for: waiting)
            }
        }
        let target = try destination(routeOverride ?? pin.route, dryRun: dryRun)
        let title = target.projectName + " · " + pin.title
        if dryRun {
            return BoardDispatchReceipt(mode: "dry-run", title: title, taskID: pin.linkedTaskID, runID: "",
                                        route: target.plan, action: target.action, fellBackToNew: target.fellBackToNew,
                                        previewIssue: target.error)
        }
        let note = userNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let taskID = pin.linkedTaskID.isEmpty ? BoardLedger.shortID() : pin.linkedTaskID
        let prompt = executePrompt(pin: pin, userNote: note, target: target, taskID: taskID, codeOnly: codeOnly)
        if let loop = target.managed {
            return try await collaborate(loop, target: target, task: taskID, pin: pin, title: title, note: note, brief: prompt)
        }
        var pending = BoardPendingDispatch(taskID: taskID, note: note, target: target, pinID: pin.id, title: title,
                                           taskTitle: String(pin.title.prefix(22)), media: pin.media)
        pending.delivery = try await submit(pending.requestID, target, title: title, prompt: prompt,
                                            taskID: taskID, pinID: pin.id, media: pin.media)
        if let receipt = pending.delivery, receipt.queued {
            pending.target.plan = receipt.route
            pending.errorDescription = receipt.summary
            do { try board.update(pin.id) { receipt.link(&$0, note: note) } }
            catch { pending.errorDescription = receipt.summary + error.localizedDescription }
            throw pending
        }
        let timeout = receiptTimeout ?? .seconds(pin.media.isEmpty ? 10 : 20)
        return try await checkReceipt(for: pending, timeout: timeout)
    }

    // A late reply is authoritative even if the bridge has gone offline or the route has since changed.
    package func checkReceipt(for pending: BoardPendingDispatch, timeout: Duration = .zero) async throws -> BoardDispatchReceipt {
        var waiting = pending
        var delivery = pending.delivery
        if delivery == nil {
            do {
                delivery = try await verified(pending.requestID, pending.target, title: pending.title,
                                              taskID: pending.taskID, timeout: timeout)
            } catch let error as DeliveryPending {
                waiting.errorDescription = error.errorDescription
            }
        }

        let board = BoardLedger(root: root)
        let factory = FactoryLedger(root: root)
        let client = pending.target.plan.agentID.map { WorkClient(rawValue: $0) }
        let expected = delivery?.conversationID ?? pending.target.plan.conversationID
        func matches(_ event: WorkEvent) -> Bool {
            let conversation = event.source.conversation
            return event.client == client && !conversation.allSatisfy(\.isWhitespace) &&
                (expected.isEmpty || conversation == expected) && (delivery != nil || event.date >= pending.startedAt)
        }
        func link(_ receipt: BoardDispatchReceipt) throws {
            let saved = try board.pin(id: pending.pinID)
            if saved?.awaitingReceipt == true || saved?.linkedTaskID != pending.taskID ||
                saved?.conversationID != receipt.conversationID {
                try board.update(pending.pinID) { receipt.link(&$0, note: pending.note) }
            }
        }
        do {
            // Only an unconfirmed delivery needs a read before the writer transaction.
            if delivery == nil || delivery?.queued == true,
               let checkIn = try factory.history(for: pending.taskID).first(where: matches) {
                var receipt = delivery ?? desktopReceipt(pending.target, title: pending.title, taskID: pending.taskID,
                                                         conversation: checkIn.source.conversation)
                receipt.queued = false
                try link(receipt)
                return receipt
            }
            guard var receipt = delivery else { throw waiting }
            if receipt.queued {
                let probe = ContextProbe(profile: profile)
                let marker = "Meridian 任务 ID：\(pending.taskID)。"
                let messages = try? probe.messages(client: client?.rawValue ?? "", conversationId: receipt.conversationID)
                guard messages?.contains(where: { $0["role"] == "user" && $0["text"]?.contains(marker) == true }) == true
                else { throw pending }
                receipt.queued = false
            }
            var update = WorkUpdate()
            update.id = pending.taskID
            update.project = pending.target.projectName
            update.title = pending.taskTitle
            update.client = client
            update.conversation = receipt.conversationID
            update.conversationTitle = receipt.route.conversationTitle
            update.workspace = receipt.route.workspace
            update.state = .working
            update.step = "监控看板立项"
            update.media = pending.media
            update.stage = try ConfigFile(root: root).read()?.workflow.entry
            update.note = pending.note.isEmpty ? receipt.summary : "看板补充意见：\(pending.note)"
            try factory.append(update, skipIf: matches) { _ in try link(receipt) }
            return receipt
        } catch let pending as BoardPendingDispatch { throw pending }
        catch {
            waiting.errorDescription = "未能关联任务，请再查回执。\(error.localizedDescription)"
            throw waiting
        }
    }

    package func abandon(_ pending: BoardPendingDispatch) throws {
        guard !pending.queued else { throw pending }
        let request = bridge.queueFile(pending.requestID)
        if request.exists { try FileManager.default.removeItem(at: request) }
    }

    package func dispatchCollectVerified(environments: [String], windows: [String],
                                         receiptTimeout: Duration = .seconds(10),
                                         dryRun: Bool = false) async throws -> BoardDispatchReceipt {
        let envs = environments.isEmpty ? Self.configuredEnvironments(profile: profile) : environments
        guard !envs.isEmpty else { throw Problem("请先在监控配置中启用采集环境。") }
        let title = "监控看板采集 · " + envs.joined(separator: "、")
        let target = try destination(BoardRoutePlan(workspace: workspacePath), dryRun: dryRun, collect: true)
        if dryRun {
            return BoardDispatchReceipt(mode: "dry-run", title: title, taskID: "", runID: "dryrun",
                                        route: target.plan, action: target.action, fellBackToNew: false, previewIssue: target.error)
        }
        let board = BoardLedger(root: root)
        let run = try board.startRun(environments: envs, windows: windows, note: "等待接收端确认巡检任务")
        let prompt = """
        按 meridian 技能的 references/monitor-board.md 执行一次只读巡检。禁止任何生产写操作。
        沿用批次 \(run.id)，检查 \(envs.joined(separator: "、"))，时段为 \(run.windows.joined(separator: "、"))。
        先查 meridian board memories 和 meridian board list --status verifying，结合脱敏日志和 \(target.plan.workspace) 的源码核对根因。
        复检用 meridian board verify --id <编号> --result cleared 或 recurred 记录结果。新发现用 board add，填稳定的 --issue-key、--severity、--origin 和可执行的 --step。
        详细证据写入本地研究包并用 --dossier 归档。无新发现可报 0 条。
        结束后执行 meridian board run-finish --id \(run.id) --status done --count <条数> --json，失败请填 failed 并说明原因。
        """
        let request = UUID()
        let receipt: BoardDispatchReceipt
        do {
            if let sent = try await submit(request, target, title: title, prompt: prompt, runID: run.id) {
                receipt = sent
            } else {
                receipt = try await verified(request, target, title: title, runID: run.id, timeout: receiptTimeout)
            }
        } catch {
            try? FileManager.default.removeItem(at: bridge.queueFile(request))
            let reason = (error as? DeliveryPending)?.canCheck == true ? "等待桌面派发回执超时，请先核对巡检对话。" : error.localizedDescription
            try board.finishRun(id: run.id, status: "failed", note: reason)
            throw Problem(reason)
        }
        try board.finishRun(id: run.id, status: nil, conversationID: receipt.conversationID, note: receipt.summary)
        return receipt
    }

    private func submit(_ id: UUID, _ target: BoardResolvedRoute, title: String, prompt: String, taskID: String = "",
                        pinID: String = "", runID: String = "", media: [WorkMedia] = []) async throws -> BoardDispatchReceipt? {
        guard let agent = target.agent else { throw Problem("请选择接收任务的 Agent。") }
        var plan = target.plan
        let attachments = media.map(Self.attachment)
        if agent.usesDesktopBridge {
            try bridge.enqueue(id, kind: "board", workspace: plan.workspace, project: plan.projectID,
                               conversation: plan.conversationID, title: title, prompt: prompt,
                               attachments: attachments.map(\.record), taskID: taskID, pinID: pinID, runID: runID)
            return nil
        }
        let row = RouterCandidate(client: agent.client, folderPath: plan.workspace, projectId: plan.projectID,
                                  conversationId: plan.conversationID, meridianTaskId: taskID)
        let result = try await RouterDispatcher(profile: profile, root: root)
            .deliver(agent, row, prompt, attachments, title: title, mode: runID.isEmpty ? "execute" : "plan")
        if plan.isNewConversation { plan.conversationTitle = title }
        plan.conversationID = result.conversation
        plan.projectID = result.project
        return BoardDispatchReceipt(mode: result.method, title: title, taskID: taskID, runID: runID, route: plan,
                                    action: target.action, fellBackToNew: target.fellBackToNew, queued: result.queued)
    }

    private func verified(_ requestID: UUID, _ target: BoardResolvedRoute, title: String, taskID: String = "",
                          runID: String = "", timeout: Duration) async throws -> BoardDispatchReceipt {
        let receipt = try await DesktopReceipt.wait(in: bridge.directory, request: requestID, expected: target.plan.conversationID,
                                                    timeout: timeout)
        return desktopReceipt(target, title: title, taskID: taskID, runID: runID,
                              conversation: receipt.conversation, project: receipt.project)
    }

    private func desktopReceipt(_ target: BoardResolvedRoute, title: String, taskID: String, runID: String = "",
                                conversation: String, project: String = "") -> BoardDispatchReceipt {
        var actual = target.plan
        if actual.isNewConversation { actual.conversationTitle = title }
        actual.conversationID = conversation
        if !project.isEmpty { actual.projectID = project }
        return BoardDispatchReceipt(mode: "desktop-bridge", title: title, taskID: taskID, runID: runID,
                                    route: actual, action: target.action, fellBackToNew: target.fellBackToNew)
    }

    private static func attachment(_ media: WorkMedia) -> RouterAttachment {
        let url = URL(fileURLWithPath: media.path)
        let ext = url.pathExtension.lowercased()
        let mime = "image/" + (ext == "jpg" ? "jpeg" : ext)
        return RouterAttachment(url: url, name: url.lastPathComponent, mimeType: mime, bytes: FileStamp(url)?.size ?? 0)
    }

    private func executePrompt(pin: BoardPin, userNote: String, target: BoardResolvedRoute, taskID: String, codeOnly: Bool) -> String {
        let boundary = codeOnly || pin.prodAction.isEmpty
            ? "只改代码并验证，禁止任何生产写操作，包括发布、重启和修改线上配置或数据。"
            : "用户仅确认以下生产动作，禁止超出范围：\(pin.prodAction)"
        let plan = target.plan
        var lines = [
            "Meridian 任务 ID：\(taskID)。按 meridian 技能沿用 --id \(taskID) 打卡，不重复开单。" +
                "首次打卡时若尚未立项，须同时带上 --project、--title、--client 和 --conversation（当前对话 ID）。",
            "生产边界：\(boundary)",
            "用户补充意见（生产边界内最高优先级）：\(userNote.isEmpty ? "按看板方案执行" : userNote)"
        ]
        if !pin.dossierPath.isEmpty { lines.append("先用 read_file 读取研究包 \(pin.dossierPath)，再对照源码核实。") }
        lines.append("\(pin.title) · \(pin.severity.label) · \(pin.environment) · \(pin.day) · \(plan.workspace)")
        let metrics = pin.metrics.map { "\($0.label) \($0.value)" }.joined(separator: " · ")
        for (label, value) in [("现状", pin.summary), ("指标", metrics), ("证据", pin.evidence), ("溯源", pin.origin),
                               ("涉及模块", pin.modules), ("方案", pin.steps.isEmpty ? "" : pin.proposal)] where !value.isEmpty {
            lines.append(label + "：" + value)
        }
        for (i, step) in pin.resolvedSteps.enumerated() { lines.append("\(i + 1). \(step)") }
        for image in pin.media { lines.append("用 read_file 查看已有基准图 \(image.path)（\(image.caption)），无需重复出图。") }
        if target.managed == nil { lines.append(target.instructions) }
        else { lines[0] = "Meridian 任务 ID 为 \(taskID)。只执行当前步骤，由宿主协调后续工作。" }
        return lines.joined(separator: "\n")
    }
}
