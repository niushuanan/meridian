import Foundation
import Instrument

package struct BoardDispatchReceipt: Sendable, Equatable {
    package let mode, title, conversationID, taskID, runID: String
    package var summary: String {
        if mode == "dry-run" { return "仅预览，任务未发出" }
        return mode == "desktop-bridge" ? "已加入 Antigravity 桌面端派发队列" : "已启动 agy 执行任务"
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
            return list.compactMap { item -> String? in
                guard (item["enabled"] as? Bool ?? true), let name = item["name"] as? String, !name.isEmpty else { return nil }
                return name
            }
        }
        return ["线上主站", "客户集群"]
    }

    package func dispatchCollect(environments: [String], windows: [String], dryRun: Bool = false) throws -> BoardDispatchReceipt {
        let envs = environments.isEmpty ? Self.configuredEnvironments(profile: profile) : environments
        guard !envs.isEmpty else { throw Problem("请先在监控配置中启用采集环境") }
        let title = "监控画板采集 · " + envs.joined(separator: "、")
        if dryRun { return BoardDispatchReceipt(mode: "dry-run", title: title, conversationID: "", taskID: "", runID: "dryrun") }
        let channel = try dispatchChannel()
        let ledger = BoardLedger(root: root)
        let run = try ledger.startRun(environments: envs, windows: windows, note: "等待 Antigravity 收集日志并绘制概念图")
        let prompt = collectPrompt(runID: run.id, environments: envs, windows: run.windows)
        do {
            try sendToAntigravity(channel, title: title, prompt: prompt, kind: "collect",
                                  pinID: "", runID: run.id, taskID: "")
        } catch {
            try ledger.finishRun(id: run.id, status: "failed", note: "采集任务未发出")
            throw error
        }
        return BoardDispatchReceipt(mode: channel.mode, title: title, conversationID: "", taskID: "", runID: run.id)
    }

    package func dispatchExecute(pin: BoardPin, userNote: String = "", dryRun: Bool = false) throws -> BoardDispatchReceipt {
        let trimmed = userNote.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = "Limix · " + pin.title
        if dryRun {
            return BoardDispatchReceipt(mode: "dry-run", title: title, conversationID: "", taskID: pin.linkedTaskID, runID: "")
        }
        let channel = try dispatchChannel()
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
        let event = try factory.append(update) { taskID in
            let prompt = executePrompt(pin: pin, userNote: trimmed, taskID: taskID)
            try sendToAntigravity(channel, title: title, prompt: prompt, kind: "execute",
                                  pinID: pin.id, runID: "", taskID: taskID)
        }
        let ledger = BoardLedger(root: root)
        _ = try ledger.update(pin.id) { item in
            item.status = .active
            item.userNote = trimmed
            item.linkedTaskID = event.taskID
        }
        return BoardDispatchReceipt(mode: channel.mode, title: title, conversationID: "", taskID: event.taskID, runID: "")
    }

    private enum Channel {
        case bridge(URL), cli(URL)
        var mode: String {
            switch self {
            case .bridge: "desktop-bridge"
            case .cli: "agy-cli"
            }
        }
    }

    // Resolve the destination once, before creating a run or a delivery task.
    private func dispatchChannel() throws -> Channel {
        let files = FileManager.default
        let configDir = profile.appending(path: ".gemini/config/meridian-monitor")
        let bridgeAlive = configDir.appending(path: "dispatch-bridge.alive")
        if let attrs = try? files.attributesOfItem(atPath: bridgeAlive.path),
           let mod = attrs[.modificationDate] as? Date,
           Date().timeIntervalSince(mod) < 90 {
            let queueDir = configDir.appending(path: "queue")
            try files.createDirectory(at: queueDir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard files.isWritableFile(atPath: queueDir.path) else {
                throw Problem("派发队列不可写，请检查监控画板派发桥的目录权限。")
            }
            return .bridge(queueDir)
        }
        let agy = profile.appending(path: ".local/bin/agy")
        guard files.isExecutableFile(atPath: agy.path) else {
            throw Problem("任务未发出。请在 Antigravity 启用「监控画板派发桥」，或安装 agy 后重试。")
        }
        return .cli(agy)
    }

    private func sendToAntigravity(_ channel: Channel, title: String, prompt: String, kind: String,
                                   pinID: String, runID: String, taskID: String) throws {
        switch channel {
        case .bridge(let queueDir):
            let payload: [String: String] = [
                "id": UUID().uuidString.lowercased(), "kind": kind, "title": title, "prompt": prompt,
                "workspace": workspacePath, "pinId": pinID, "runId": runID, "taskId": taskID,
                "createdAt": Date().formatted(.iso8601)
            ]
            let data = try JSONSerialization.data(withJSONObject: payload, options: [.prettyPrinted])
            let file = queueDir.appending(path: payload["id"]! + ".json")
            do { try PrivateFile.replace(file, with: data) }
            catch { throw Problem("无法写入派发队列，请检查目录权限和磁盘空间后重试。") }
        case .cli(let agy):
            let proc = Process()
            proc.executableURL = agy
            proc.arguments = ["--add-dir", workspacePath, "--mode", "auto", "-p", prompt, "--output-format", "json"]
            proc.standardInput = FileHandle.nullDevice
            proc.standardOutput = FileHandle.nullDevice
            proc.standardError = FileHandle.nullDevice
            do { try proc.run() }
            catch { throw Problem("无法启动 agy，" + error.localizedDescription) }
        }
    }

    private func collectPrompt(runID: String, environments: [String], windows: [String]) -> String {
        let envList = environments.joined(separator: "、")
        let winList = windows.joined(separator: "、")
        return """
        请按 `meridian` Skill（先读取 `references/monitor-board.md`）自主执行一次「监控画板」线上巡检与上板任务。

        - 批次 ID：\(runID)（请直接沿用此 ID，完成后调用 `meridian board run-finish --id \(runID) --status done --count <条数> --json`）
        - 目标环境：\(envList)
        - 关注时段：\(winList)
        - 本地代码仓：\(workspacePath)

        不要被固定模板限制，充分结合线上真实日志与本地 git 历史发挥主观能动性：遇到有价值的前后端问题或体验卡点，先查清代码溯源（什么时候、谁提交了什么、当时为什么这么改，用极简人话写入 `--origin`），自主决定最清晰的生图与表达方式后逐条写入画板；如果确实运行平稳，直接 0 条收口即可。
        """
    }

    private func executePrompt(pin: BoardPin, userNote: String, taskID: String) -> String {
        let mediaLines = pin.media.isEmpty ? "（无附图）"
            : pin.media.map { "- \($0.path)（\($0.caption)）" }.joined(separator: "\n")
        let noteBlock = userNote.isEmpty ? "我已直接同意该方案，请按此方向推进。"
            : "【我的补充意见（最高优先级）】\n\(userNote)"
        let originLine = pin.origin.isEmpty ? "" : "- 代码溯源：\(pin.origin)\n"
        let moduleLine = pin.modules.isEmpty ? "" : "- 预估涉及模块：\(pin.modules)\n"
        return """
        我从 Meridian 监控画板采纳了这条线上优化建议，请按 `meridian` Skill（参考 `references/monitor-board.md` 第 3 节）直接按我们日常研发流程推进落地（共用 Meridian 任务 ID：`\(taskID)`，不要新开重复任务卡）。

        \(noteBlock)

        【任务背景】
        - 标题：\(pin.title)
        - 来源环境：\(pin.environment)（\(pin.kind.label) · \(pin.day)）
        - 日志蛛丝马迹：\(pin.evidence)
        \(originLine)- 原始优化思路：\(pin.proposal)
        \(moduleLine)
        【已预生成的视觉基准】
        \(mediaLines)

        【执行说明】
        请先用 `read_file` 查看上述基准图（已有基准图时无需重复出图，除非我的补充意见要求大改布局），结合 `\(workspacePath)` 真实代码和溯源背景直接评估并推进研发闭环，全程沿用 `--id \(taskID)` 在 Meridian 打卡。
        """
    }
}
