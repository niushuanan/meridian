import Foundation
import Instrument

package struct BoardDispatchReceipt: Sendable, Equatable {
    package let mode, title, conversationID, taskID, runID: String
    package var summary: String {
        mode == "desktop-bridge" ? "已发往 Antigravity 桌面端新对话" : "已拉起 Antigravity 原生对话执行"
    }
}

package struct BoardDispatcher: Sendable {
    package let profile, root: URL
    private let workspacePath: String

    package init(profile: URL = home, root: URL? = nil, workspace: String = "") {
        self.profile = profile
        self.root = root ?? profile.appending(path: "Library/Application Support/BigBrother")
        if !workspace.isEmpty { workspacePath = workspace }
        else { workspacePath = Self.configuredWorkspace(profile: profile) }
    }

    package static func configuredWorkspace(profile: URL = home) -> String {
        let cfg = profile.appending(path: ".gemini/config/meridian-monitor/targets.json")
        if let data = try? Data(contentsOf: cfg),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let ws = obj["workspace"] as? String, !ws.isEmpty { return ws }
        return profile.appending(path: "AGI/limix-mono").path
    }

    package static func configuredEnvironments(profile: URL = home) -> [String] {
        let cfg = profile.appending(path: ".gemini/config/meridian-monitor/targets.json")
        if let data = try? Data(contentsOf: cfg),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let list = obj["targets"] as? [[String: Any]] {
            let names = list.compactMap { item -> String? in
                guard (item["enabled"] as? Bool ?? true), let name = item["name"] as? String, !name.isEmpty else { return nil }
                return name
            }
            if !names.isEmpty { return names }
        }
        return ["线上主站", "客户集群"]
    }

    package func dispatchCollect(environments: [String], windows: [String], dryRun: Bool = false) throws -> BoardDispatchReceipt {
        let ledger = BoardLedger(root: root)
        let envs = environments.isEmpty ? Self.configuredEnvironments(profile: profile) : environments
        let wins = windows.isEmpty ? ["昨晚全天（00:00–24:00）"] : windows
        let run = dryRun ? BoardRun(id: "dryrun", day: BoardClock.dayKey(), environments: envs, windows: wins)
            : try ledger.startRun(environments: envs, windows: wins, note: "等待 Antigravity 收集日志并绘制概念图")
        let title = "监控画板采集 · " + envs.joined(separator: "、")
        let prompt = collectPrompt(runID: run.id, environments: envs, windows: wins)
        if dryRun { return BoardDispatchReceipt(mode: "dry-run", title: title, conversationID: "", taskID: "", runID: run.id) }
        let mode = try sendToAntigravity(title: title, prompt: prompt, kind: "collect", pinID: "", runID: run.id, taskID: "")
        return BoardDispatchReceipt(mode: mode, title: title, conversationID: "", taskID: "", runID: run.id)
    }

    package func dispatchExecute(pin: BoardPin, userNote: String = "", dryRun: Bool = false) throws -> BoardDispatchReceipt {
        let trimmed = userNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = "Limix · " + pin.title
        if dryRun {
            return BoardDispatchReceipt(mode: "dry-run", title: title, conversationID: "", taskID: pin.linkedTaskID, runID: "")
        }
        let factory = FactoryLedger(root: root)
        var update = WorkUpdate()
        if !pin.linkedTaskID.isEmpty { update.id = pin.linkedTaskID }
        update.project = "Limix"
        update.title = String(pin.title.prefix(22))
        update.client = .antigravity
        update.stage = .code
        update.step = "监控画板立项"
        update.state = .working
        update.progress = 15
        update.workspace = workspacePath
        update.note = trimmed.isEmpty
            ? "从监控画板直接采纳，跳过重复出图，正在对照源码评估并派发开发。"
            : "从监控画板采纳并附补充意见：\(trimmed)"
        update.media = pin.media
        let event = try factory.append(update)
        let ledger = BoardLedger(root: root)
        _ = try ledger.update(pin.id) { item in
            item.status = .active
            item.userNote = trimmed
            item.linkedTaskID = event.taskID
        }
        let prompt = executePrompt(pin: pin, userNote: trimmed, taskID: event.taskID)
        let mode = try sendToAntigravity(title: title, prompt: prompt, kind: "execute",
                                         pinID: pin.id, runID: "", taskID: event.taskID)
        return BoardDispatchReceipt(mode: mode, title: title, conversationID: "", taskID: event.taskID, runID: "")
    }

    private func sendToAntigravity(title: String, prompt: String, kind: String,
                                   pinID: String, runID: String, taskID: String) throws -> String {
        let configDir = profile.appending(path: ".gemini/config/meridian-monitor")
        let bridgeAlive = configDir.appending(path: "dispatch-bridge.alive")
        if let attrs = try? FileManager.default.attributesOfItem(atPath: bridgeAlive.path),
           let mod = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(mod) < 90 {
            let queueDir = configDir.appending(path: "queue")
            try FileManager.default.createDirectory(at: queueDir, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let payload: [String: String] = [
                "id": UUID().uuidString.lowercased(), "kind": kind, "title": title, "prompt": prompt,
                "workspace": workspacePath, "pinId": pinID, "runId": runID, "taskId": taskID,
                "createdAt": Date().formatted(.iso8601)
            ]
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
            let file = queueDir.appending(path: payload["id"]! + ".json")
            try PrivateFile.replace(file, with: data)
            return "desktop-bridge"
        }
        let agy = profile.appending(path: ".local/bin/agy")
        guard FileManager.default.isExecutableFile(atPath: agy.path) else {
            throw Problem("未找到 ~/.local/bin/agy，且桌面端派发桥未启用。请先在 Antigravity 启用「监控画板派发桥」或安装 agy。")
        }
        let proc = Process()
        proc.executableURL = agy
        proc.arguments = ["--add-dir", workspacePath, "--mode", "auto", "-p", prompt, "--output-format", "json"]
        proc.standardInput = FileHandle.nullDevice
        proc.standardOutput = FileHandle.nullDevice
        proc.standardError = FileHandle.nullDevice
        try proc.run()
        return "agy-cli"
    }

    private func collectPrompt(runID: String, environments: [String], windows: [String]) -> String {
        let collector = profile.appending(path: ".gemini/config/meridian-monitor/collect.py").path
        let envList = environments.joined(separator: ",")
        let winList = windows.joined(separator: "、")
        return """
        执行「监控画板」线上日志收集与视觉提案上板任务（批次 ID：\(runID)）。
        1. 先运行 `meridian board memories --json` 读取我之前标记「不同意」的避坑记录，避免重复提出已拒绝的方向。
        2. 运行只读聚合脚本收集脱敏线索包：`python3 "\(collector)" --envs "\(envList)" --windows "\(winList)"`。
        3. 结合 `\(workspacePath)` 真实源码，提炼 1–3 条最有价值的真实优化点（不限于报错，重点关注慢等待、高频重复操作、中途取消或连接阻塞；若确实风平浪静则不硬凑）。
        4. 为每条建议产出精致的视觉图（前端体验点用 Google Flow 生成 UI/UX 改版图；纯后端 Bug 也生成一张清晰的「当前卡点 → 拟改方案」架构概念图）。
        5. 每完成一条就立即调用 `meridian board add --title "..." --env "..." --kind frontend|backend --summary "..." --metric "值|说明" --evidence "..." --proposal "..." --modules "..." --media "图路径|说明" --json` 贴到画板上。
        6. 全部贴完后执行 `meridian board run-finish --id \(runID) --status done --count <新增条数> --json`。
        """
    }

    private func executePrompt(pin: BoardPin, userNote: String, taskID: String) -> String {
        let mediaLines = pin.media.isEmpty ? "（无附图）"
            : pin.media.map { "- \($0.path)（\($0.caption)）" }.joined(separator: "\n")
        let noteBlock = userNote.isEmpty ? "我已直接同意该方案，请按此方向推进。"
            : "【我的补充意见（最高优先级）】\n\(userNote)"
        let designHint = pin.kind == .frontend
            ? "UI/UX 设计基准图已经预先画好，无需重复用 Google Flow 出图（除非我的补充意见要求大改整体布局）。"
            : "后端根因与改造概念图已预生成，请先核对真实源码确认根因链路与最小干净改法。"
        return """
        我从 Meridian 监控画板采纳了这条线上优化建议，请直接按我们日常研发流程推进落地（共用 Meridian 任务 ID：`\(taskID)`，不要新开重复任务卡）。

        \(noteBlock)

        【任务背景】
        - 标题：\(pin.title)
        - 来源环境：\(pin.environment)（\(pin.kind.label) · \(pin.day)）
        - 日志蛛丝马迹：\(pin.evidence)
        - 原始优化思路：\(pin.proposal)
        \(pin.modules.isEmpty ? "" : "- 预估涉及模块：\(pin.modules)\n")
        【已预生成的视觉基准】
        \(mediaLines)

        【执行要求】
        1. \(designHint)
        2. 请先用 `read_file` 查看上述基准图，并对照 `\(workspacePath)` 真实代码评估可行性；若无明显过度防御或架构冲突，直接按常规流程派 Codex 开发、自检、测试站实测录屏并推进合入。
        3. 全程沿用 `--id \(taskID)` 在 Meridian 打卡同步进展。
        """
    }
}
