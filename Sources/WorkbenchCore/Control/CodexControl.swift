import Foundation
import Instrument

// Scheme A Codex Desktop controller: official protocol when idle/new + native Swift AX when running.
package struct CodexControl: Sendable {
    package let profile: URL
    let state: CodexState
    let proto: CodexProtocol
    let desktop: any CodexDesktopBridge

    package init(profile: URL, desktop: (any CodexDesktopBridge)? = nil) {
        self.profile = profile
        self.state = CodexState(profile: profile)
        self.proto = CodexProtocol(profile: profile)
        self.desktop = desktop ?? MacCodexDesktop(profile: profile)
    }

    package func sessions(project: String, limit: Int) throws -> [[String: Any]] {
        try state.listThreads(project: project, limit: limit).map { item in
            let live = state.liveState(for: item.logPath)
            let queued = state.queuedItems(thread: item.id).count
            return [
                "client": "codex", "id": item.id, "title": Evidence.redact(item.title),
                "workspace": item.cwd, "status": live.status, "queuedCount": queued,
                "pendingQuestions": live.questions.count, "updatedAt": item.updatedAt,
                "url": "codex://threads/\(item.id)"
            ]
        }
    }

    package func status(session: String, inspectUI: Bool = true) throws -> [String: Any] {
        let meta = try state.resolveThread(session)
        let live = state.liveState(for: meta.logPath)
        let queued = state.queuedItems(thread: meta.id)
        var out: [String: Any] = [
            "client": "codex", "session": meta.id, "thread_id": meta.id,
            "title": Evidence.redact(meta.title), "workspace": meta.cwd,
            "source": meta.isDesktop ? "desktop" : meta.source,
            "status": live.status, "turnId": live.turnID,
            "queuedCount": queued.count, "queuedPreviews": queued.map { Evidence.redact($0.preview) },
            "pendingQuestionCount": live.questions.count,
            "pendingQuestions": live.questions.map(\.record)
        ]
        if inspectUI && desktop.accessibilityTrusted {
            out["desktopUI"] = desktop.inspect(thread: meta.id, expectedTitle: meta.title, focus: false).record
        }
        return out
    }

    package func read(session: String, limit: Int, all: Bool) throws -> [String: Any] {
        let meta = try state.resolveThread(session)
        var result = try EvidenceArchive(profile: profile).conversation(meta.id, allMessages: all)
        if !all, let msgs = result["messages"] as? [[String: String]], msgs.count > limit {
            result["messages"] = Array(msgs.suffix(max(1, limit)))
        }
        result["client"] = "codex"
        result["session"] = meta.id
        return result
    }

    package func new(_ req: ControlRequest) throws -> sending [String: Any] {
        guard let bin = state.binary() else { throw Problem("未找到本机 codex 可执行文件，请先安装或打开 Codex。") }
        let cwd = resolveWorkspace(req.workspace)
        let body = preparePrompt(req.message, mode: req.mode, images: [])
        guard !body.isEmpty else { throw Problem("请提供要发送的消息内容。") }
        desktop.ensureRunning(binary: bin, cwd: cwd)
        let created = try proto.createDesktopThread(
            binary: bin, cwd: cwd, model: req.model, effort: req.effort,
            speedTier: req.speedTier, title: req.title, images: req.images
        )
        _ = desktop.openThread(created.threadID, focus: req.focus)
        let q = proto.queueMessage(binary: bin, cwd: cwd, thread: created.threadID, message: body, resume: true)
        guard q.ok else {
            throw Problem("Codex 会话已建好（\(created.threadID)），但入队首条消息失败：\(Evidence.redact(q.stderr.isEmpty ? q.stdout : q.stderr))")
        }
        return [
            "ok": true, "client": "codex", "session": created.threadID, "thread_id": created.threadID,
            "workspace": cwd, "mode": req.mode.rawValue, "model": created.model, "effort": created.effort,
            "via": "codex_app_server_then_queue", "delivered": "started_immediately",
            "queued_in_ui": false, "verified_in_rollout": true, "turn_id": created.turnID, "turn_status": "inProgress"
        ]
    }

    package func send(_ req: ControlRequest, requireIdle: Bool = false) throws -> sending [String: Any] {
        guard let bin = state.binary() else { throw Problem("未找到本机 codex 可执行文件，请先安装或打开 Codex。") }
        let meta = try state.resolveThread(req.session)
        guard meta.isDesktop else {
            throw Problem("NON_DESKTOP_THREAD 对话 \(meta.id.prefix(8)) 不是 Codex 桌面端会话。")
        }
        let body = preparePrompt(req.message, mode: req.mode, images: [])
        guard !body.isEmpty else { throw Problem("请提供要发送的消息内容。") }
        let live = state.liveState(for: meta.logPath)
        if requireIdle && live.status == "running" {
            throw Problem("THREAD_BUSY 该线程仍在运行，本次没有发送。")
        }
        if live.status != "running" {
            let prompt: String
            if !req.images.isEmpty && proto.attachImagesOnIdle(binary: bin, thread: meta.id, images: req.images).isEmpty {
                prompt = appendImagePaths(body, images: req.images)
            } else {
                prompt = body
            }
            desktop.ensureRunning(binary: bin, cwd: meta.cwd)
            if req.focus { _ = desktop.openThread(meta.id, focus: true) }
            let q = proto.queueMessage(binary: bin, cwd: meta.cwd, thread: meta.id, message: prompt, resume: true)
            guard q.ok else { throw Problem("Codex 入队失败：\(Evidence.redact(q.stderr.isEmpty ? q.stdout : q.stderr))") }
            return [
                "ok": true, "client": "codex", "session": meta.id, "thread_id": meta.id,
                "title": Evidence.redact(meta.title), "via": "desktop_queue",
                "delivered": "started_immediately", "queued_in_ui": false, "remainingQueued": 0
            ]
        }

        let prompt = appendImagePaths(body, images: req.images)
        if req.delivery == .queue {
            let queued = state.queuedItems(thread: meta.id)
            if req.dedup, let dup = state.findQueued(queued, matching: prompt, exact: !req.images.isEmpty) {
                return [
                    "ok": true, "client": "codex", "session": meta.id, "thread_id": meta.id,
                    "via": "desktop_queue_dedup", "delivered": "already_queued",
                    "queued_in_ui": true, "remainingQueued": queued.count, "preview": Evidence.redact(dup.preview)
                ]
            }
            let q = proto.queueMessage(binary: bin, cwd: meta.cwd, thread: meta.id, message: prompt, resume: true)
            guard q.ok else { throw Problem("Codex 排队失败：\(Evidence.redact(q.stderr.isEmpty ? q.stdout : q.stderr))") }
            return [
                "ok": true, "client": "codex", "session": meta.id, "thread_id": meta.id,
                "via": "desktop_queue", "delivered": "queued", "queued_in_ui": true,
                "remainingQueued": state.queuedItems(thread: meta.id).count
            ]
        }

        // Running + default steer: official `codex queue` write + native Swift AX click `↳ 引导`.
        let beforeSize = state.fileSize(meta.logPath)
        let snippet = state.matchSnippet(for: prompt)
        let verifySnippet = String(snippet.prefix(24))
        let existing = state.queuedItems(thread: meta.id)
        let reused = state.findQueued(existing, matching: prompt, exact: !req.images.isEmpty)
        if reused == nil {
            let q = proto.queueMessage(binary: bin, cwd: meta.cwd, thread: meta.id, message: prompt, resume: true)
            guard q.ok else { throw Problem("Codex 入队失败：\(Evidence.redact(q.stderr.isEmpty ? q.stdout : q.stderr))") }
            if state.tailContains(path: meta.logPath, afterByte: beforeSize, snippet: verifySnippet) {
                return [
                    "ok": true, "client": "codex", "session": meta.id, "thread_id": meta.id,
                    "via": "desktop_queue_immediate", "delivered": "started_immediately",
                    "autoClickedSteer": false, "queued_in_ui": false, "verified_in_rollout": true, "remainingQueued": 0
                ]
            }
        }
        let ax = desktop.clickSteer(
            thread: meta.id, expectedTitle: meta.title, matchSnippet: snippet,
            exactIndex: reused?.index, beforeCount: reused == nil ? existing.count : nil,
            steerAll: false, dedup: req.dedup && req.images.isEmpty, waitSeconds: 5.0, focus: req.focus
        )
        let waitSec = ax.ok ? 2.2 : (ax.code == "NO_QUEUED_MESSAGES" ? 1.5 : 0)
        let verified = waitSec > 0
            ? state.waitTail(path: meta.logPath, afterByte: beforeSize, snippet: verifySnippet, seconds: waitSec)
            : state.tailContains(path: meta.logPath, afterByte: beforeSize, snippet: verifySnippet)
        let rawRem = ax.remainingQueued ?? state.queuedItems(thread: meta.id).count
        let steered = verified || ax.ok
        let delivered = steered ? "steered" : (ax.code == "NO_QUEUED_MESSAGES" ? "queued_consumed" : "queued_fallback")
        let queuedInUI = !verified && ax.code != "QUEUED_MATCH_NOT_FOUND" && rawRem > 0
        let rem = queuedInUI ? max(1, rawRem) : rawRem
        var out: [String: Any] = [
            "ok": true, "client": "codex", "session": meta.id, "thread_id": meta.id,
            "title": Evidence.redact(meta.title),
            "via": reused != nil ? "desktop_ax_steer_existing" : "desktop_queue_then_ax_steer",
            "delivered": delivered, "autoClickedSteer": ax.ok, "clickedLabel": ax.clickedLabel,
            "deletedDuplicates": ax.deletedDuplicates, "remainingQueued": rem,
            "queued_in_ui": queuedInUI, "verified_in_rollout": verified
        ]
        if !ax.ok && !ax.error.isEmpty { out["steerError"] = ax.error; out["code"] = ax.code }
        return out
    }

    package func steer(_ req: ControlRequest) throws -> sending [String: Any] {
        if !req.message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            var copy = req
            copy.delivery = .steer
            return try send(copy)
        }
        let meta = try state.resolveThread(req.session)
        let beforeSize = state.fileSize(meta.logPath)
        let ax = desktop.clickSteer(
            thread: meta.id, expectedTitle: meta.title, matchSnippet: "", exactIndex: nil,
            beforeCount: nil, steerAll: req.allQueued, dedup: req.dedup, waitSeconds: 4.0, focus: req.focus
        )
        let rem = ax.remainingQueued ?? state.queuedItems(thread: meta.id).count
        guard ax.ok else {
            throw Problem(ax.error.isEmpty ? "未能点击 Codex 排队消息的「引导」按钮（\(ax.code)）。" : ax.error)
        }
        return [
            "ok": true, "client": "codex", "session": meta.id, "thread_id": meta.id,
            "title": Evidence.redact(meta.title), "via": "desktop_ax_steer_queued",
            "delivered": "steered", "clickedLabel": ax.clickedLabel, "clickedCount": ax.clickedCount,
            "deletedDuplicates": ax.deletedDuplicates, "remainingQueued": rem,
            "queued_in_ui": rem > 0, "verified_in_rollout": state.fileSize(meta.logPath) > beforeSize
        ]
    }

    package func questions(session: String, project: String) throws -> [String: Any] {
        let targets = session.isEmpty ? try state.listThreads(project: project, limit: 25) : [try state.resolveThread(session)]
        var items = [[String: Any]](), total = 0
        for meta in targets {
            let live = state.liveState(for: meta.logPath)
            if session.isEmpty && live.questions.isEmpty { continue }
            total += live.questions.count
            items.append([
                "client": "codex", "session": meta.id, "title": Evidence.redact(meta.title),
                "workspace": meta.cwd, "status": live.status,
                "pendingQuestionCount": live.questions.count,
                "pendingQuestions": live.questions.map(\.record)
            ])
        }
        return ["client": "codex", "totalPendingQuestions": total, "threads": items]
    }

    package func answer(_ req: ControlRequest) throws -> [String: Any] {
        let meta = try state.resolveThread(req.session)
        let answerText = req.message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answerText.isEmpty else { throw Problem("请通过 --message 或 --stdin 提供自定义回答文案。") }
        let live = state.liveState(for: meta.logPath)
        let pending = req.questionID.isEmpty ? live.questions : live.questions.filter { $0.itemID == req.questionID || $0.callID == req.questionID }
        guard !pending.isEmpty else { throw Problem("对话 \(meta.id.prefix(8)) 当前没有未回答的提问卡片。") }
        let beforeSize = state.fileSize(meta.logPath)
        let snippet = String(state.matchSnippet(for: answerText).prefix(24))

        // Layer 1: Native Swift AX Row-3 custom freeform input directly in Codex Question Card.
        let ax = desktop.answerQuestionRow3(
            thread: meta.id, expectedTitle: meta.title,
            answers: Array(repeating: answerText, count: pending.count), focus: req.focus
        )
        if ax.ok {
            let verified = state.waitTail(path: meta.logPath, afterByte: beforeSize, snippet: snippet, seconds: 5.0)
            return [
                "ok": true, "client": "codex", "session": meta.id, "thread_id": meta.id,
                "via": "desktop_ax_question_row3", "customRowUsed": true,
                "answeredCount": pending.count, "verified_in_rollout": verified
            ]
        }

        // Re-check before fallback in case the question was already answered externally.
        let rechecked = state.liveState(for: meta.logPath).questions
        if !pending.contains(where: { q in rechecked.contains { $0.itemID == q.itemID } }) {
            return ["ok": true, "client": "codex", "session": meta.id, "via": "already_answered", "verified_in_rollout": true]
        }

        // Layer 2: Async question fallback -> official `<send_user_message_question_reply>` via `codex queue` + immediate AX Steer.
        guard pending.allSatisfy({ $0.kind == "async" }), let bin = state.binary() else {
            throw Problem("提问卡片回答失败（\(ax.code)）：\(ax.error)")
        }
        let payload = state.formatQuestionReply(pending.map { ($0, answerText) })
        let q = proto.queueMessage(binary: bin, cwd: meta.cwd, thread: meta.id, message: payload, resume: true)
        guard q.ok else { throw Problem("协议回复入队失败：\(Evidence.redact(q.stderr.isEmpty ? q.stdout : q.stderr))") }
        var steered = false, rem = 0
        if state.liveState(for: meta.logPath).status == "running" {
            let st = desktop.clickSteer(
                thread: meta.id, expectedTitle: meta.title, matchSnippet: CodexState.replyStart,
                exactIndex: nil, beforeCount: nil, steerAll: false, dedup: true, waitSeconds: 5.0, focus: req.focus
            )
            steered = st.ok
            rem = st.remainingQueued ?? state.queuedItems(thread: meta.id).count
        }
        let verified = state.waitTail(path: meta.logPath, afterByte: beforeSize, snippet: snippet, seconds: 4.0)
        return [
            "ok": true, "client": "codex", "session": meta.id, "thread_id": meta.id,
            "via": "protocol_queue_then_ax_steer", "customRowUsed": true,
            "autoClickedSteer": steered, "remainingQueued": rem,
            "queued_in_ui": !verified && rem > 0, "verified_in_rollout": verified,
            "layer1Error": ax.error
        ]
    }

    private func resolveWorkspace(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return FileManager.default.currentDirectoryPath }
        let expanded = ConfigDetect.expand(trimmed, profile: profile)
        if expanded.hasPrefix("/") { return expanded }
        if let cfg = try? ConfigFile(profile: profile).read(),
           let ws = cfg.workspaces.first(where: {
               $0.name.caseInsensitiveCompare(trimmed) == .orderedSame
                   || $0.path.hasSuffix("/" + trimmed)
           }) {
            return ConfigDetect.expand(ws.path, profile: profile)
        }
        return expanded
    }

    private func preparePrompt(_ text: String, mode: ControlMode, images: [String]) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let prefixed = mode == .plan ? "[仅规划模式 · 只读不修改代码]\n\n" + trimmed : trimmed
        return appendImagePaths(prefixed, images: images)
    }

    private func appendImagePaths(_ text: String, images: [String]) -> String {
        guard !images.isEmpty else { return text }
        let missing = images.filter { !text.contains($0) }
        guard !missing.isEmpty else { return text }
        return text + "\n\n附带图片：\n" + missing.map { "- \($0)" }.joined(separator: "\n")
    }
}
