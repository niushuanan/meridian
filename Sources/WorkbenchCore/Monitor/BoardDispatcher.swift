import Foundation
import Instrument
import Synchronization

extension BoardSchedule {
    // The private file writer lives in WorkbenchCore. Instrument owns the schedule format.
    package init(profile: URL = home) {
        self.init(profile: profile) { try PrivateFile.replace($0, with: $1) }
    }
}

package struct BoardDispatchReceipt: Sendable, Equatable {
    package let mode, title, taskID, runID: String
    package let route: BoardRoutePlan
    package let action: String
    package let fellBackToNew: Bool
    package var previewIssue: String?
    package var conversationID: String { mode == "dry-run" ? "" : route.conversationID }

    package var summary: String {
        if let previewIssue { return "仅预览，\(previewIssue)" }
        if mode == "dry-run" { return fellBackToNew ? "仅预览，原对话已失效，将在同一项目新建对话" : "仅预览，任务未发出" }
        return fellBackToNew ? "原对话已失效，已送达同一项目的新对话" : "已送达 Antigravity 桌面对话"
    }
}

package struct BoardDispatcher: Sendable {
    package let profile, root: URL
    private let workspacePath: String
    private var bridge: URL { profile.appending(path: ".gemini/config/meridian-monitor") }

    package init(profile: URL = home, root: URL? = nil, workspace: String = "") {
        self.profile = profile
        self.root = root ?? profile.appending(path: "Library/Application Support/BigBrother")
        workspacePath = workspace.isEmpty ? Self.configuredWorkspace(profile: profile) : workspace
    }

    private static func configuration(_ profile: URL) -> [String: Any]? {
        let file = profile.appending(path: ".gemini/config/meridian-monitor/targets.json")
        return (try? Data(contentsOf: file)).flatMap(object)
    }

    package static func configuredWorkspace(profile: URL = home) -> String {
        if let path = configuration(profile)?.text("workspace"), !path.isEmpty { return path }
        return profile.appending(path: "AGI/limix-mono").path
    }

    package static func configuredEnvironments(profile: URL = home) -> [String] {
        guard let targets = configuration(profile)?["targets"] as? [[String: Any]] else { return ["线上主站", "客户集群"] }
        return targets.compactMap {
            let name = $0.text("name")
            return $0["enabled"] as? Bool == false || name.isEmpty ? nil : name
        }
    }

    private func destination(_ plan: BoardRoutePlan, dryRun: Bool) throws -> BoardResolvedRoute {
        if !dryRun {
            guard let stamp = FileStamp(bridge.appending(path: "dispatch-bridge.alive")),
                  Date().timeIntervalSince1970 - Double(stamp.seconds) < 90 else {
                throw Problem("任务未发出，请先在 Antigravity 启用桌面派发桥。")
            }
        }
        let route = BoardRouting(profile: profile).resolve(plan, defaultWorkspace: workspacePath)
        if !dryRun, let error = route.error { throw Problem(error) }
        return route
    }

    package func dispatchExecuteVerified(pin: BoardPin, userNote: String = "", routeOverride: BoardRoutePlan? = nil,
                                         codeOnly: Bool = true, receiptTimeout: Duration = .seconds(10),
                                         dryRun: Bool = false) async throws -> BoardDispatchReceipt {
        let target = try destination(routeOverride ?? pin.route, dryRun: dryRun)
        let project = WorkProject(target.plan.workspace).displayName
        let title = project + " · " + pin.title
        if dryRun {
            return BoardDispatchReceipt(mode: "dry-run", title: title, taskID: pin.linkedTaskID, runID: "",
                                        route: target.plan, action: target.action, fellBackToNew: target.fellBackToNew,
                                        previewIssue: target.error)
        }
        let board = BoardLedger(root: root)
        guard let current = try board.pin(id: pin.id), current.status == .unread else {
            throw Problem("这条发现已处理或已移除，请刷新画板。")
        }
        let note = userNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let taskID = pin.linkedTaskID.isEmpty ? BoardLedger.shortID() : pin.linkedTaskID
        let prompt = executePrompt(pin: pin, userNote: note, plan: target.plan, taskID: taskID, codeOnly: codeOnly)
        let receipt = try await deliver(target, title: title, prompt: prompt, taskID: taskID,
                                        pinID: pin.id, media: pin.media, timeout: receiptTimeout)

        // Reserve only an ID before delivery. The factory transaction rolls back if the board write fails.
        var update = WorkUpdate()
        update.id = taskID
        update.project = project
        update.title = String(pin.title.prefix(22))
        update.client = .antigravity
        update.conversation = receipt.conversationID
        update.conversationTitle = receipt.route.conversationTitle
        update.workspace = receipt.route.workspace
        update.stage = .code
        update.state = .working
        update.step = "监控画板立项"
        update.note = note.isEmpty ? receipt.summary : "画板补充意见：\(note)"
        update.media = pin.media
        do {
            try FactoryLedger(root: root).append(update) { id in
                try board.update(pin.id) {
                    $0.status = .active
                    $0.linkedTaskID = id
                    $0.conversationID = receipt.conversationID
                    $0.route = receipt.route
                    $0.userNote = note
                }
            }
        } catch {
            throw Problem("已送达对话 \(receipt.conversationID)，任务关联失败，请勿重复派发。\(error.localizedDescription)")
        }
        return receipt
    }

    package func dispatchCollectVerified(environments: [String], windows: [String],
                                         receiptTimeout: Duration = .seconds(10),
                                         dryRun: Bool = false) async throws -> BoardDispatchReceipt {
        let envs = environments.isEmpty ? Self.configuredEnvironments(profile: profile) : environments
        guard !envs.isEmpty else { throw Problem("请先在监控配置中启用采集环境。") }
        let title = "监控画板采集 · " + envs.joined(separator: "、")
        let target = try destination(BoardRoutePlan(workspace: workspacePath), dryRun: dryRun)
        if dryRun {
            return BoardDispatchReceipt(mode: "dry-run", title: title, taskID: "", runID: "dryrun",
                                        route: target.plan, action: target.action, fellBackToNew: false, previewIssue: target.error)
        }
        let board = BoardLedger(root: root)
        let run = try board.startRun(environments: envs, windows: windows, note: "等待 Antigravity 确认接收巡检任务")
        let prompt = """
        按 meridian 技能的 references/monitor-board.md 执行一次只读巡检。禁止任何生产写操作。
        沿用批次 \(run.id)，检查 \(envs.joined(separator: "、"))，时段为 \(run.windows.joined(separator: "、"))。
        先查 meridian board memories 和 meridian board list --status verifying，结合脱敏日志和 \(target.plan.workspace) 的源码核对根因。
        复检用 meridian board verify --id <编号> --result cleared 或 recurred 记录结果。新发现用 board add，填稳定的 --issue-key、--severity、--origin 和可执行的 --step。
        详细证据写入本地研究包并用 --dossier 归档。无新发现可报 0 条。
        结束后执行 meridian board run-finish --id \(run.id) --status done --count <条数> --json，失败请填 failed 并说明原因。
        """
        let receipt: BoardDispatchReceipt
        do {
            receipt = try await deliver(target, title: title, prompt: prompt, runID: run.id, timeout: receiptTimeout)
        } catch {
            try board.finishRun(id: run.id, status: "failed", note: error.localizedDescription)
            throw error
        }
        try board.finishRun(id: run.id, status: nil, conversationID: receipt.conversationID, note: receipt.summary)
        return receipt
    }

    private func deliver(_ target: BoardResolvedRoute, title: String, prompt: String, taskID: String = "",
                         pinID: String = "", runID: String = "", media: [WorkMedia] = [],
                         timeout: Duration) async throws -> BoardDispatchReceipt {
        let id = UUID().uuidString.lowercased()
        let queue = bridge.appending(path: "queue")
        let request = queue.appending(path: id + ".json")
        let receipt = bridge.appending(path: "receipts/\(id).json")
        let plan = target.plan
        let payload: [String: Any] = [
            "version": 2, "id": id, "kind": "board", "action": target.action, "workspace": plan.workspace,
            "projectId": plan.projectID, "conversationId": plan.conversationID, "model": "pro", "title": title,
            "prompt": prompt, "attachments": media.map(Self.attachment), "taskId": taskID,
            "pinId": pinID, "runId": runID, "createdAt": Date().formatted(.iso8601)
        ]
        do {
            try FileManager.default.createDirectory(at: queue, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            try PrivateFile.replace(request, with: JSONSerialization.data(withJSONObject: payload))
        } catch { throw Problem("无法写入派发队列，请检查目录权限和磁盘空间。") }

        let end = ContinuousClock.now + timeout
        defer { if request.exists { try? FileManager.default.removeItem(at: request) } }
        while true {
            if receipt.exists {
                guard let row = object(try Data(contentsOf: receipt)) else { throw Problem("派发回执无法解析，请核对桌面对话。") }
                let conversation = row.text("conversationId").trimmingCharacters(in: .whitespacesAndNewlines)
                guard row["ok"] as? Bool == true, !conversation.isEmpty,
                      plan.isNewConversation || plan.conversationID == conversation else {
                    let reason = Evidence.redact(row.text("error"))
                    throw Problem(reason.isEmpty ? "回执未确认目标对话，请先在 Antigravity 核对。" : reason)
                }
                var actual = plan
                actual.conversationID = conversation
                if plan.isNewConversation { actual.conversationTitle = title }
                if !row.text("projectId").isEmpty { actual.projectID = row.text("projectId") }
                return BoardDispatchReceipt(mode: "desktop-bridge", title: title, taskID: taskID, runID: runID,
                                            route: actual, action: target.action, fellBackToNew: target.fellBackToNew)
            }
            let remaining = ContinuousClock.now.duration(to: end)
            guard remaining > .zero else { throw Problem("等待桌面派发回执超时，请先核对 Antigravity 对话，避免重复派发。") }
            try await Task.sleep(for: min(remaining, .milliseconds(100)))
        }
    }

    private static func attachment(_ media: WorkMedia) -> [String: String] {
        let url = URL(fileURLWithPath: media.path)
        let ext = url.pathExtension.lowercased()
        let mime = "image/" + (ext == "jpg" ? "jpeg" : ext)
        return RouterAttachment(url: url, name: url.lastPathComponent, mimeType: mime, bytes: FileStamp(url)?.size ?? 0).record
    }

    private func executePrompt(pin: BoardPin, userNote: String, plan: BoardRoutePlan, taskID: String, codeOnly: Bool) -> String {
        let boundary = codeOnly || pin.prodAction.isEmpty
            ? "只改代码并验证，禁止任何生产写操作，包括发布、重启和修改线上配置或数据。"
            : "用户仅确认以下生产动作，禁止超出范围：\(pin.prodAction)"
        let workflow = plan.collab == .agCodex
            ? "由 Antigravity 统筹，Codex 在隔离工作区开发，另开独立只读复审，按真实路径实测验收，最后串行合入 main。"
            : "由 Antigravity 独立执行，完成开发和实测验收，不向 Codex 派单。"
        var lines = [
            "Meridian 任务 ID：\(taskID)。按 meridian 技能沿用 --id \(taskID) 打卡，不重复开单。",
            "生产边界：\(boundary)",
            "用户补充意见（生产边界内最高优先级）：\(userNote.isEmpty ? "按画板方案执行" : userNote)"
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
        lines.append(workflow)
        return lines.joined(separator: "\n")
    }

    // Compatibility for the synchronous board and CLI entry points. Both use the same verified delivery.
    package func dispatchExecute(pin: BoardPin, userNote: String = "", codeOnly: Bool = true,
                                 dryRun: Bool = false) throws -> BoardDispatchReceipt {
        try Self.wait { try await dispatchExecuteVerified(pin: pin, userNote: userNote, codeOnly: codeOnly, dryRun: dryRun) }
    }

    package func dispatchCollect(environments: [String], windows: [String], dryRun: Bool = false) throws -> BoardDispatchReceipt {
        try Self.wait { try await dispatchCollectVerified(environments: environments, windows: windows, dryRun: dryRun) }
    }

    static func wait<T: Sendable>(_ operation: @escaping @Sendable () async throws -> T) throws -> T {
        let signal = DispatchSemaphore(value: 0)
        let outcome = Mutex<Result<T, Error>?>(nil)
        Task.detached {
            let result: Result<T, Error>
            do { result = .success(try await operation()) }
            catch { result = .failure(error) }
            outcome.withLock { $0 = result }
            signal.signal()
        }
        signal.wait()
        return try outcome.withLock { try $0!.get() }
    }
}
