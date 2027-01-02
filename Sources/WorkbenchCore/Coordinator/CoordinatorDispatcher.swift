import Foundation
import Instrument
import UniformTypeIdentifiers

package struct CoordinatorDispatchSpec: Sendable {
    var client, action, conversationId, projectId, folderPath, projectName: String
    var title, instruction, userWords, mode, presetId, taskId: String
    var attachments: [String]

    init(client: String, action: String = "", conversationId: String = "",
         projectId: String = "", folderPath: String = "", projectName: String = "",
         title: String = "", instruction: String, userWords: String = "",
         mode: String = "execute", presetId: String = "", taskId: String = "",
         attachments: [String] = []) {
        self.client = client; self.action = action; self.conversationId = conversationId
        self.projectId = projectId; self.folderPath = folderPath; self.projectName = projectName
        self.title = title; self.instruction = instruction; self.userWords = userWords
        self.mode = mode; self.presetId = presetId; self.taskId = taskId; self.attachments = attachments
    }

    static func parse(_ raw: [String: Any], defaultUserWords: String = "") -> Self? {
        let client = raw.text("client").trimmingCharacters(in: .whitespacesAndNewlines)
        let instruction = raw.text("instruction").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !client.isEmpty, !instruction.isEmpty else { return nil }
        func pick(_ a: String, _ b: String) -> String { raw.text(a).isEmpty ? raw.text(b) : raw.text(a) }
        let words = pick("userWords", "user_words")
        return Self(
            client: client, action: raw.text("action"),
            conversationId: pick("conversationId", "conversation_id"),
            projectId: pick("projectId", "project_id"),
            folderPath: pick("folderPath", "folder_path"),
            projectName: pick("projectName", "project"),
            title: raw.text("title"), instruction: instruction,
            userWords: words.isEmpty ? defaultUserWords : words,
            mode: raw.text("mode").isEmpty ? "execute" : raw.text("mode"),
            presetId: pick("presetId", "preset_id"),
            taskId: pick("taskId", "task_id"),
            attachments: raw["attachments"] as? [String] ?? []
        )
    }
}

package struct CoordinatorDispatchOutcome: Sendable {
    let index: Int
    package let ok: Bool
    let queued: Bool
    let client, folderName, conversationId, projectId, mode, taskId, error: String

    init(index: Int, ok: Bool, client: String, folderName: String = "",
         conversationId: String = "", projectId: String = "", mode: String = "",
         taskId: String = "", queued: Bool = false, error: String = "") {
        self.index = index; self.ok = ok; self.client = client; self.folderName = folderName
        self.conversationId = conversationId; self.projectId = projectId; self.mode = mode
        self.taskId = taskId; self.queued = queued; self.error = error
    }

    package var record: [String: Any] {
        var row: [String: Any] = ["index": index, "ok": ok, "client": client, "queued": queued]
        if !folderName.isEmpty { row["folderName"] = Evidence.redact(folderName) }
        if !conversationId.isEmpty { row["conversationId"] = conversationId }
        if !projectId.isEmpty { row["projectId"] = projectId }
        if !mode.isEmpty { row["mode"] = mode }
        if !taskId.isEmpty { row["taskId"] = taskId }
        if !error.isEmpty { row["error"] = Evidence.redact(error) }
        return row
    }
}

package struct CoordinatorDispatcher: Sendable {
    let profile, root: URL
    let maxConcurrent: Int
    let receiptTimeout: Duration

    package init(profile: URL, root: URL) {
        self.init(profile: profile, root: root, maxConcurrent: 6, receiptTimeout: .seconds(10))
    }

    init(profile: URL, root: URL, maxConcurrent: Int = 6, receiptTimeout: Duration = .seconds(10)) {
        self.profile = profile; self.root = root
        self.maxConcurrent = max(1, maxConcurrent); self.receiptTimeout = receiptTimeout
    }

    static func normalizeClient(_ raw: String) -> WorkClient {
        switch raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "ag", "agy": .antigravity
        case "claude", "cc": WorkClient(rawValue: "claude-code")
        case let other: WorkClient(rawValue: other)
        }
    }

    package static func parseSpecs(_ args: [String: Any]) -> [CoordinatorDispatchSpec] {
        let words = args.text("userWords").isEmpty ? args.text("user_words") : args.text("userWords")
        if let rawLegs = args["legs"] as? [[String: Any]], !rawLegs.isEmpty {
            return rawLegs.compactMap { CoordinatorDispatchSpec.parse($0, defaultUserWords: words) }
        }
        return CoordinatorDispatchSpec.parse(args, defaultUserWords: words).map { [$0] } ?? []
    }

    // Compose worker prompt with verbatim user_words and <=500-token active downward constraints.
    static func composeWorkerPrompt(instruction: String, userWords: String, constraints: String) -> String {
        var parts = [instruction.trimmingCharacters(in: .whitespacesAndNewlines)]
        let words = CoordinatorPrompt.stripStateEnvelope(userWords)
        if !words.isEmpty { parts.append("【用户原话】\n" + words) }
        let trimmed = constraints.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            let bounded = CoordinatorPrompt.truncatePrefix(trimmed, maxTokens: CoordinatorPrompt.maxDownwardTokens)
            parts.append("【生效约束与偏好】\n" + bounded)
        }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    package func dispatch(_ legs: [CoordinatorDispatchSpec],
                          ledger: CoordinatorLedger) async throws -> [CoordinatorDispatchOutcome] {
        let entries = (try? ledger.workingStateEntries(includeClosed: false)) ?? []
        return try await dispatch(legs) { project in
            CoordinatorLedger.renderDownwardConstraints(entries: entries, project: project,
                                                        tokenCap: CoordinatorPrompt.maxDownwardTokens).markdown
        }
    }

    func dispatch(_ legs: [CoordinatorDispatchSpec],
                  constraintsForProject: @escaping @Sendable (String) -> String) async throws -> [CoordinatorDispatchOutcome] {
        guard !legs.isEmpty else { throw Problem("请至少提供一条派发目标。") }
        let depth = Int(ProcessInfo.processInfo.environment["MERIDIAN_DISPATCH_DEPTH"] ?? "0") ?? 0
        guard depth < 1 else { throw Problem("子任务不支持继续递归派发（深度上限为 1）。") }
        let active = (try? FactoryLedger(root: root).active()) ?? []
        // Tasks in needs_you release their concurrency slot so new dispatches never stall behind pending answers.
        let workingCount = active.count { $0.state == .working }
        let waitingTaskIDs = active.filter { $0.state == .needsYou }.map(\.taskID)
        var slots = max(0, maxConcurrent - workingCount)
        let admitted: [Bool] = legs.map { leg in
            if !leg.taskId.isEmpty && waitingTaskIDs.contains(leg.taskId) { return true }
            if slots > 0 { slots -= 1; return true }
            return false
        }
        let snapshot = await ContextSnapshot.capture(profile: profile)
        let config = try? ConfigFile(profile: profile).read()
        let presets = (try? RouterPresetStore(root: root).load()) ?? []
        if legs.count == 1 {
            return [await runLeg(0, legs[0], admitted: admitted[0], snapshot: snapshot,
                                 config: config, presets: presets, constraintsForProject: constraintsForProject)]
        }
        return await withTaskGroup(of: CoordinatorDispatchOutcome.self) { group in
            for i in legs.indices {
                let leg = legs[i], ok = admitted[i]
                group.addTask {
                    await self.runLeg(i, leg, admitted: ok, snapshot: snapshot,
                                      config: config, presets: presets, constraintsForProject: constraintsForProject)
                }
            }
            var rows = [CoordinatorDispatchOutcome]()
            for await item in group { rows.append(item) }
            return rows.sorted { $0.index < $1.index }
        }
    }

    private func runLeg(_ index: Int, _ leg: CoordinatorDispatchSpec, admitted: Bool,
                        snapshot: ContextSnapshot, config: WorkbenchConfig?, presets: [RouterPreset],
                        constraintsForProject: @Sendable (String) -> String) async -> CoordinatorDispatchOutcome {
        let client = Self.normalizeClient(leg.client)
        guard admitted else {
            return .init(index: index, ok: false, client: client.rawValue,
                         error: "当前并发执行中的任务已达上限（\(maxConcurrent)），请稍后再派发。")
        }
        do {
            let candidate = try await resolveCandidate(leg, client: client, snapshot: snapshot)
            let project = resolveProjectName(leg: leg, candidate: candidate, config: config)
            let composed = Self.composeWorkerPrompt(instruction: leg.instruction, userWords: leg.userWords,
                                                    constraints: constraintsForProject(project))
            let mode = leg.mode == "plan" ? "plan" : "execute"
            let preset = leg.presetId.isEmpty ? nil : presets.first { $0.id == leg.presetId }
            let files = buildAttachments(leg.attachments)
            let agent = (config?.agents ?? WorkClient.builtins).first { $0.client == client }
            if let agent, agent.enabled, agent.dispatchCommand.isEmpty,
               [.claudeCode, .dsh, .openCode].contains(agent.adapter) {
                return try await dispatchControlAgent(index: index, agent: agent, target: candidate,
                                                      prompt: composed, title: leg.title, mode: mode,
                                                      attachments: files, config: config)
            }
            let dispatcher = RouterDispatcher(profile: profile, root: root, receiptTimeout: receiptTimeout)
            let receipt = try await dispatcher.send(candidate, prompt: composed, attachments: files,
                                                    title: leg.title, mode: mode, preset: preset)
            return .init(index: index, ok: true, client: receipt.client.rawValue,
                         folderName: receipt.folderName, conversationId: receipt.conversationID,
                         projectId: receipt.projectID, mode: receipt.mode, taskId: receipt.taskID,
                         queued: receipt.queued)
        } catch {
            return .init(index: index, ok: false, client: client.rawValue, error: error.localizedDescription)
        }
    }

    private func resolveCandidate(_ leg: CoordinatorDispatchSpec, client: WorkClient,
                                  snapshot: ContextSnapshot) async throws -> RouterCandidate {
        let cid = (leg.action == "new" || leg.conversationId.isEmpty) ? "" : leg.conversationId
        if var found = await snapshot.resolve(client: client, conversationId: cid,
                                              projectId: leg.projectId, folderPath: leg.folderPath) {
            if !leg.taskId.isEmpty && found.meridianTaskId.isEmpty { found.meridianTaskId = leg.taskId }
            return found
        }
        let rawPath = leg.folderPath.hasPrefix("~/") ? profile.path + leg.folderPath.dropFirst() : leg.folderPath
        let path = rawPath.hasPrefix("/") ? (rawPath as NSString).standardizingPath : rawPath
        guard !path.isEmpty || !cid.isEmpty else {
            throw Problem("无法定位目标项目或对话，请先调用 meridian_router_candidates 核对真实目标。")
        }
        return RouterCandidate(client: client, folderPath: path, projectId: leg.projectId,
                               conversationId: cid, meridianTaskId: leg.taskId, title: leg.title)
    }

    private func resolveProjectName(leg: CoordinatorDispatchSpec, candidate: RouterCandidate,
                                    config: WorkbenchConfig?) -> String {
        if !leg.projectName.isEmpty { return leg.projectName }
        if let name = config.flatMap({ WorkProject.assigned(candidate.folderPath, in: $0, profile: profile) }), !name.isEmpty {
            return name
        }
        return candidate.folderName
    }

    private func buildAttachments(_ paths: [String]) -> [RouterAttachment] {
        paths.compactMap { raw in
            let url = URL(fileURLWithPath: raw.hasPrefix("~/") ? profile.path + raw.dropFirst() : raw)
            guard let stamp = FileStamp(url) else { return nil }
            let mime = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
            return RouterAttachment(url: url, name: url.lastPathComponent, mimeType: mime, bytes: stamp.size)
        }
    }

    private func dispatchControlAgent(index: Int, agent: AgentProfile, target: RouterCandidate,
                                      prompt: String, title: String, mode: String,
                                      attachments: [RouterAttachment], config: WorkbenchConfig?) async throws -> CoordinatorDispatchOutcome {
        let subject = String(Evidence.redact(title.isEmpty ? prompt : title).prefix(22))
        let req = ControlRequest(client: agent.id, workspace: target.folderPath, session: target.conversationId,
                                 message: prompt, mode: ControlMode(rawValue: mode) ?? .execute,
                                 title: subject, images: attachments.filter(\.isImage).map { $0.url.path })
        let row = target.isNew ? try await AgentControl(profile: profile).new(req) : try await AgentControl(profile: profile).send(req)
        let sid = row.text("session").isEmpty ? target.conversationId : row.text("session")
        var update = WorkUpdate()
        update.id = target.meridianTaskId.isEmpty ? nil : target.meridianTaskId
        update.title = target.meridianTaskId.isEmpty ? subject : nil
        update.project = config.flatMap { WorkProject.assigned(target.folderPath, in: $0, profile: profile) } ?? target.folderName
        update.workspace = target.folderPath; update.client = target.client; update.conversation = sid
        update.conversationTitle = target.isNew ? subject : target.title
        update.state = .working; update.stage = config?.workflow.entry; update.note = "已派发至 \(agent.name) 对话。"
        let taskID = (try? FactoryLedger(root: root).append(update).taskID) ?? target.meridianTaskId
        return .init(index: index, ok: true, client: target.client.rawValue, folderName: target.folderName,
                     conversationId: sid, projectId: target.projectId, mode: row.text("via"), taskId: taskID)
    }
}
