import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension SettingsChecks {
    static func checkOutside(_ window: NSWindow, store: ConfigStore) async throws {
        func visible(_ id: String) -> Bool { Capture.frame(window, id) != nil }
        try require(visible("更多选项") && !visible("settings-outside") &&
                    !visible("stage-outside-name") && !visible("preview-outside"), "更多选项默认应折叠且不提示已开启")
        try await Capture.click(window, "settings-stage-more")
        try require(visible("settings-outside") && !visible("stage-outside-name") && !visible("preview-outside"),
                    "未开启单列时显示了名称或预览")
        try await Capture.click(window, "settings-outside")
        let workflow = try store.load().workflow
        try require(workflow.outside?.name == "流程外" && workflow.resolve("other") == .other &&
                    visible("stage-outside-name") && visible("preview-outside"), "单列预览或命令行标识异常")
        try await Capture.click(window, "settings-stage-more")
        try require(try visible("更多选项 · 流程外已开启") && !visible("settings-outside") &&
                    !visible("preview-outside") && store.load().workflow == workflow, "折叠后应保留开启提示和配置，收起预览")
        try await Capture.click(window, "settings-stage-more")
        try require(visible("stage-outside-name") && visible("preview-outside"), "重新打开后丢失已启用的单列")
        try await Capture.click(window, "settings-outside")
        try require(try store.load().workflow.outside == nil && visible("更多选项") &&
                    !visible("stage-outside-name") && !visible("preview-outside"), "关闭单列后应恢复原标题并清除单列配置和预览")
        try await Capture.click(window, "settings-outside")
    }

    static func checkHealthAndSync(_ window: NSWindow, config: ConfigState, profile: URL, expected: Int) async throws {
        let runtime = config.value.runtime
        config.save { $0.runtime.defaultProvider = "custom" }
        try await waitForControl(window, "已找到命令")
        let api = RuntimeProvider(id: "test-api", name: "测试 API", driver: .api,
                                  endpoint: "https://fixture.invalid/v1", model: "test")
        config.save {
            $0.runtime.providers.append(api)
            $0.runtime.defaultProvider = api.id
        }
        try await waitForControl(window, "配置完整")
        config.save { $0.runtime = runtime }
        try await Capture.settle(window)
        try await Capture.click(window, "settings-detect")
        try await Capture.settle(window)
        try require(config.health?.issue == "" && config.health?.skills.values.count(where: { !$0 }) == expected,
                    "体检未返回所有待同步的 Skill")
        try await Capture.click(window, "settings-sync")
        try await Capture.settle(window)
        try require(config.health?.skills.values.count(where: { $0 }) == expected, "未实际同步并回读每个 Skill")
        try require(config.health?.skills["dsh"] == nil && !profile.appending(path: ".dsh/skills/meridian").exists,
                    "已停用的 Agent 仍被同步")
    }

    static func checkCommands(_ window: NSWindow, config: ConfigState, work: URL) async throws {
        try require(Capture.frame(window, "settings-command-list") == nil, "命令行未折叠")
        try await Capture.click(window, ["settings-commands", "settings-anchor-5"])
        try require(Capture.frame(window, "settings-command-list") != nil, "命令行未展开")
        guard let root = window.contentView?.superview else { throw Problem("命令行面板未挂载") }
        try Capture.save(root, work, "settings-commands-wide")
        try await Capture.click(window, "settings-header-export")
        let json = config.clipboard.string(forType: .string) ?? ""
        try require(object(Data(json.utf8))?["command"] as? String == "config.export", "顶栏导出未复制配置")
        let command = "meridian config detect --json"
        try await Capture.click(window, "settings-copy-" + command)
        try require(config.clipboard.string(forType: .string) == command, "复制图标没有复制对应命令")
        try await Capture.click(window, "settings-commands")
    }

    static func checkHarness(_ window: NSWindow, config: ConfigState, store: ConfigStore, work: URL) async throws {
        try await Capture.click(window, ["runtime-dsh", "runtime-save"])
        let runtime = try store.load().runtime
        let dsh = runtime.providers.first { $0.id == "dsh" }
        try require(runtime.defaultProvider == "dsh" && dsh?.name == "DeepSeek Harness" && dsh?.driver == .acp
                    && dsh?.command == ["dsh", "--profile", "acp"], "DeepSeek Harness 未使用默认 ACP 命令")
        guard let root = window.contentView?.superview else { throw Problem("引擎面板未挂载") }
        try Capture.save(root, work, "settings-harness-wide")
        let legacy = RuntimeProvider(id: "deepseek", name: "已有 DeepSeek", driver: .api,
                                     endpoint: "https://fixture.invalid/v1", model: "deepseek-chat", apiKeyEnv: "MODEL_KEY")
        config.save { $0.runtime.providers.append(legacy) }
        try await Capture.settle(window)
        try await Capture.click(window, ["CLI", "runtime-save"])
        let changed = try store.load().runtime
        let cli = changed.providers.first { $0.id == "dsh" }
        try require(cli?.driver == .cli && cli?.command == ["dsh", "--profile", "headless", "-"] &&
                    changed.providers.contains(legacy), "切换命令未生效或覆盖了已有 API")
        try await Capture.click(window, "runtime-deepseek")
        try require(Capture.frame(window, "runtime-endpoint") != nil, "旧 API 无法继续编辑")
        config.save { $0.runtime.providers.removeAll { $0.id == legacy.id } }
        try await Capture.settle(window)
    }

    static func checkWorkspaces(_ window: NSWindow, config: ConfigState, store: ConfigStore) async throws {
        let projects = config.value.projects
        try await Capture.click(window, "settings-add-project")
        guard let added = config.value.projects.last, config.value.projects.count == projects.count + 1 else {
            throw Problem("加号没有新增项目")
        }
        try await Capture.click(window, "project-delete-" + added.id)
        try require(try store.load().projects == projects, "删除新项目时改动了原有分组")
        config.save { draft in
            for i in 1...20 {
                draft.workspaces.append(.init(id: "repo-\(i)", path: "~/Projects/Archive-\(i)",
                                              name: "归档 \(i)", enabled: false))
            }
        }
        try await Capture.settle(window)
        try require(Capture.frame(window, "workspace-edit-repo-1") == nil &&
                    Capture.frame(window, "settings-visible-agent") != nil, "已停用的目录挤占了工作区")
        try await Capture.click(window, ["workspace-inactive", "workspace-enabled-repo-1"])
        try require(try store.load().workspaces[1].enabled, "无法从已停用工作区恢复")
        try await Capture.click(window, ["workspace-inactive", "workspace-edit-repo-1", "workspace-delete-repo-1"])
        try require(try !store.load().workspaces.contains { $0.id == "repo-1" }, "删除工作区未保存")
    }

    static func prepareMonitorFolders(_ config: ConfigState, profile: URL) throws {
        for folder in ["Studio", "Service", "Local", "New"] {
            try FileManager.default.createDirectory(at: profile.appending(path: "Projects/" + folder), withIntermediateDirectories: true)
        }
        config.save {
            $0.monitor.dispatchAgentID = "antigravity"
            $0.workspaces.append(.init(id: "service", path: "~/Projects/Service", name: "服务端", projectID: "studio",
                                      enabled: false, agentAliases: ["antigravity": "服务", "codex": "本地"]))
            $0.workspaces.append(.init(id: "local", path: "~/Projects/Local", agentAliases: ["codex": "本地"]))
            $0.workspaces.append(.init(id: "offline", path: "~/Projects/Offline"))
        }
        try require(config.error.isEmpty, config.error)
    }

    static func checkMonitorFolder(_ store: ConfigStore, path: String) throws {
        let config = try store.load()
        let routing = BoardRouting(profile: store.profile)
        let active = routing.workspaces(in: config, matching: path)
        let resolved = routing.resolve(.init(), defaultWorkspace: config.monitor.defaultWorkspace, collect: true)
        try require(config.monitor.defaultWorkspace == path && active.count == 1 &&
                    active.first?.agentAliases == ["antigravity": path.hasSuffix("Service") ? "服务" : ""] &&
                    resolved.error == nil && resolved.plan.agentID == "antigravity",
                    "加入范围后无法直接巡检或错误授权给其他接收端 \(resolved.error ?? "")")
    }

    static func checkPresetFields(_ window: NSWindow, model: Workspace, store: ConfigStore, work: URL) async throws {
        guard let root = window.contentView?.superview else { throw Problem("预设页面未挂载") }
        func type(_ id: String, _ value: String) async throws -> NSTextView {
            try await Capture.click(window, id)
            guard let editor = window.firstResponder as? NSTextView else { throw Problem("预设不可编辑 \(id)") }
            editor.selectAll(nil)
            editor.insertText(value, replacementRange: editor.selectedRange())
            try await Capture.settle(window)
            return editor
        }
        func key(_ text: String, _ code: UInt16) async throws {
            let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                         context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
            NSApp.sendEvent(event)
            try await Capture.settle(window)
        }
        func geometry() throws {
            guard let name = Capture.frame(window, "preset-name"), let hint = Capture.frame(window, "preset-hint"),
                  let suffix = Capture.frame(window, "preset-suffix") else { throw Problem("长预设超出了可编辑区域") }
            try require(name.height <= 31 && name.maxY < hint.minY && hint.maxY + 18 < suffix.minY &&
                        (44...88).contains(hint.height) && (88...168).contains(suffix.height),
                        "预设各行重叠或高度错误 \(name) \(hint) \(suffix)")
        }
        let name = try await type("preset-name", String(repeating: "长名称", count: 30))
        try require(name.visibleRect.height <= 24, "单行编辑器撑高了名称栏")
        _ = try await type("preset-name", "交付前复查")
        let hint = "准备交付、复测用户反馈，或检查一次跨页面改动时。\n只在验收阶段使用。"
        _ = try await type("preset-hint", hint)
        let lines = ["从用户反馈的入口开始，逐步重现操作。", "记录修改前后的表现，核对保存结果。", "关闭页面后重新打开，确认配置仍然生效。",
                     "对照宽窗和窄窗，检查文字、按钮与菜单。", "回看截图，标出未验证的部分。", "最后列出本次修改和复测结论。"]
        let suffix = lines.joined(separator: "\n")
        let editor = try await type("preset-suffix", suffix)
        try require(try editor is PromptText && store.load().routing.presets.first?.suffix == "逐项核对",
                    "多行输入未复用编辑器或打字时就写入配置")
        try await key("\r", 36)
        try require(editor.string == suffix + "\n", "回车没有在指令中换行")
        editor.insertText(suffix + "\n" + suffix, replacementRange: editor.selectedRange())
        try await Capture.settle(window)
        try geometry()
        try require(editor.bounds.height > editor.visibleRect.height, "长指令没有在编辑区内滚动")
        try await key("\u{1b}", 53)
        try require(try editor.string == "逐项核对" && store.load().routing.presets.first?.suffix == "逐项核对",
                    "Esc 没有恢复原指令")
        _ = try await type("preset-suffix", suffix)
        window.makeFirstResponder(nil)
        try await Capture.settle(window)
        let preset = try store.load().routing.presets.first
        try require(preset?.routingHint == hint && preset?.suffix == suffix && preset?.name == "交付前复查",
                    "失焦保存丢失多行内容")
        try geometry()
        try Capture.save(root, work, "settings-presets-wide")
        window.setContentSize(DashboardWindow.compact)
        try await Capture.settle(window)
        model.navigate(.settings, id: "section:workspaces")
        try await Capture.settle(window)
        try geometry()
        try Capture.save(root, work, "settings-presets-compact")
        window.setContentSize(Capture.wide)
        try await Capture.settle(window)
    }

    static func choose(_ window: NSWindow, _ id: String, row: Int, searchable: Bool = false) async throws {
        try await Capture.click(window, id)
        guard let menu = SelectSurface.current(in: window) else { throw Problem("菜单未展开 \(id)") }
        let top = menu.optionsRect.minY + SelectMetrics.inset + (searchable ? SelectMetrics.search : 0)
        try await Capture.click(window, x: menu.optionsRect.midX, y: top + (CGFloat(row) + 0.5) * SelectMetrics.row)
    }
}
