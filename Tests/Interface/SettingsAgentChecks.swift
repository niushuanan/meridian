import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension SettingsChecks {
    static func checkAgentForm(_ window: NSWindow, config: ConfigState, store: ConfigStore, work: URL) async throws {
        guard let root = window.contentView?.superview else { throw Problem("Agent 设置未挂载") }
        let before = config.value, original = try Data(contentsOf: store.file)
        func click(_ id: String) async throws { try await Capture.click(window, id) }
        func edit(_ id: String, _ value: String) async throws {
            try await click(id)
            guard let editor = window.firstResponder as? NSTextView else { throw Problem("无法编辑 \(id)") }
            editor.selectAll(nil)
            editor.insertText(value, replacementRange: editor.selectedRange())
            try await Capture.settle(window)
        }
        func unchanged(drafting: Bool) throws {
            func added(_ view: NSView) -> Bool {
                let id = view.identifier?.rawValue ?? ""
                return id.hasPrefix("settings-agent-agent-") || id.hasPrefix("agent-status-agent-") ||
                    id == "agent-status-dsh" || id == "settings-agent-dsh" || view.subviews.contains(where: added)
            }
            try require(try config.value == before && Data(contentsOf: store.file) == original && !added(root),
                        "未确认的 Agent 出现在配置、流程图或列表")
            try require((Capture.frame(window, "settings-draft-editor") != nil) == drafting &&
                        (Capture.frame(window, "settings-agent-confirm") != nil) == drafting, "草稿状态与编辑区不一致")
        }
        func inline(_ id: String) throws {
            guard let row = Capture.frame(window, "agent-status-" + id),
                  let editor = Capture.frame(window, "settings-agent-editor") else { throw Problem("未展开 \(id) 编辑区") }
            try require((0...14).contains(editor.minY - row.maxY), "编辑区没有紧跟在状态行下方 \(row) · \(editor)")
        }
        let addButton = "settings-add-agent"
        guard let start = Capture.frame(window, addButton) else { throw Problem("未显示添加 Agent") }
        try await Capture.scroll(window, at: addButton, dy: start.maxY + 126 - root.bounds.height)
        try await click(addButton)
        guard let trigger = Capture.frame(window, addButton), let menu = SelectSurface.current(in: window) else {
            throw Problem("添加 Agent 未展开")
        }
        try require(trigger.minY > root.bounds.height * 2 / 3 && menu.optionsRect.minY > trigger.maxY &&
                    root.bounds.contains(menu.optionsRect), "下方能放下两项，添加菜单却未向下展开")
        try Capture.save(root, work, "settings-agent-menu-below-wide")
        try await click("settings-anchor-2") // Dismiss the menu, then return to the section.
        try await click("settings-anchor-2")
        try await choose(window, addButton, row: 1)
        try await click("settings-agent-confirm")
        try unchanged(drafting: true)
        try await edit("settings-draft-name", "待取消的助手")
        try unchanged(drafting: true)
        try Capture.save(root, work, "settings-agent-draft-wide")
        try await click("settings-agent-antigravity")
        try unchanged(drafting: true)
        try inline("antigravity")
        try await click("settings-agent-advanced")
        try require(Capture.frame(window, "settings-agent-skill-path") != nil &&
                    Capture.frame(window, "settings-draft-skill-path") == nil, "查看已有路径时误展开草稿")
        try await click("settings-draft-name")
        try require((window.firstResponder as? NSTextView)?.string == "待取消的助手", "对照已有 Agent 时清空了输入")
        try Capture.save(root, work, "settings-agent-compare-wide")
        try await click("settings-agent-cancel")
        try inline("antigravity")
        try await click("agent-status-antigravity")
        try unchanged(drafting: false)
        try Capture.save(root, work, "settings-agent-cancelled-wide")
        try await choose(window, addButton, row: 0)
        try unchanged(drafting: true)
        let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [],
                                      timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                      context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                                      isARepeat: false, keyCode: 53)!
        NSApp.sendEvent(escape)
        try await Capture.settle(window)
        try unchanged(drafting: false)
        try require(config.save { draft in
            for i in draft.agents.indices { draft.agents[i].enabled = false }
        }, "无法准备无可用 Agent 的接力")
        try await Capture.settle(window)
        try await choose(window, addButton, row: 1)
        try await edit("settings-draft-name", "  周报助手  ")
        try await edit("settings-draft-role", "复核数字")
        try await click("接力")
        try require(try config.error.contains("启用") && store.load().collaboration.mode == .free &&
                    Capture.frame(window, "settings-agent-confirm") != nil, "接力切换失败后丢失草稿")
        try require(config.save { $0.agents = before.agents }, "无法恢复原有 Agent")
        try await Capture.settle(window)
        let saved = try Data(contentsOf: store.file)
        try await choose(window, "settings-draft-logo", row: 0, searchable: true)
        try await choose(window, "settings-draft-adapter", row: 5)
        try await click("settings-draft-advanced")
        try await edit("settings-draft-skill-path", "Reports/Skills")
        try await edit("settings-draft-dispatch", "/bin/echo \"weekly report\"")
        try await edit("settings-draft-launch", "/bin/echo")
        try await click("settings-agent-confirm")
        try require(try config.error.contains("Skill") && store.load() == before && Data(contentsOf: store.file) == saved &&
                    Capture.frame(window, "settings-agent-confirm") != nil, "路径校验失败后丢失草稿或写入了配置")
        try await edit("settings-draft-skill-path", "~/Reports/Skills")
        try await click("settings-agent-confirm")
        guard let added = try store.load().agents.last, added.name == "周报助手", added.enabled,
              added.logoKey == "OpenAI", added.adapter == .cli, added.launchCommand == ["/bin/echo"],
              added.role == "复核数字", added.skillDir == "~/Reports/Skills", added.dispatchCommand == ["/bin/echo", "weekly report"],
              Capture.frame(window, "settings-agent-" + added.id) != nil else { throw Problem("确认后 Agent 内容、启用状态或节点错误") }
        try inline(added.id)
        try Capture.save(root, work, "settings-agent-added-wide")
        try await click("settings-agent-remove")
        try require(try store.load() == before, "移除自定义 Agent 后配置未还原")

        try await choose(window, addButton, row: 0)
        try await click("settings-agent-confirm")
        try require(try store.load().agent("dsh")?.enabled == true, "内置 Agent 没有自动启用")
        try await click("agent-enabled-dsh")
        try require(config.value.agent("dsh")?.enabled == false, "停用 Agent 失败")
        try await click("settings-agent-dsh")
        let rowY = Capture.frame(window, "agent-status-dsh")?.minY
        try await click("agent-status-dsh")
        try inline("dsh")
        try require(Capture.frame(window, "agent-status-dsh")?.minY == rowY, "直接点击状态行造成页面跳动")
        try require(Capture.frame(window, "settings-agent-skill-path") == nil, "工具路径未折叠")
        try Capture.save(root, work, "settings-agent-inline-wide")
        try await click("settings-agent-advanced")
        try require(Capture.frame(window, "settings-agent-skill-path") != nil, "未展开高级路径")
        try await click("settings-agent-codex")
        try inline("codex")
        try await click("settings-agent-codex")
        guard let diagram = Capture.frame(window, "settings-agent-diagram") else { throw Problem("缺少 Agent 图框") }
        try await Capture.scroll(window, at: addButton, dy: diagram.maxY + 72 - root.bounds.height)
        try Capture.save(root, work, "settings-agent-scroll-before-wide")
        let hidden = Capture.frame(window, "agent-status-dsh")
        try require(hidden.map { $0.minY >= root.bounds.maxY } ?? true,
                    "最后一行未移到视口外 \(String(describing: hidden)) · \(root.bounds)")
        try await click("settings-agent-dsh")
        try inline("dsh")
        guard let editor = Capture.frame(window, "settings-agent-editor"),
              let row = Capture.frame(window, "agent-status-dsh") else { throw Problem("图框点击后编辑区仍在视口外") }
        try Capture.save(root, work, "settings-agent-scroll-after-wide")
        try require(row.minY >= Theme.headerHeight && root.bounds.contains(editor), "图框打开的编辑区被截断 \(editor)")
        try await click("settings-anchor-2")
        print("PASS Agent draft · compare, cancel, rejected mode, retry, inline and diagram scrolling")
    }

    static func checkRelayAgent(_ window: NSWindow, config: ConfigState, store: ConfigStore, work: URL) async throws {
        let before = config.value
        try await choose(window, "settings-add-agent", row: 0)
        try await Capture.click(window, "settings-draft-name")
        guard let editor = window.firstResponder as? NSTextView else { throw Problem("接力 Agent 未进入草稿") }
        editor.insertText("交付复核", replacementRange: editor.selectedRange())
        try await Capture.settle(window)
        try require(try store.load() == before, "接力草稿提前写入步骤")
        try await Capture.click(window, ["独立", "接力"])
        try require(try store.load() == before && Capture.frame(window, "settings-agent-confirm") != nil,
                    "切换独立与接力模式时改写了草稿")
        try await choose(window, "settings-add-step", row: 1)
        try require(config.value.collaboration.loops[0].steps.last?.agentID == "codex" &&
                    Capture.frame(window, "settings-agent-confirm") != nil, "加入已有步骤后丢失了草稿")
        try await Capture.click(window, "settings-remove-step")
        let first = before.collaboration.loops[0].steps[0]
        try require(config.save { $0.collaboration.loops.append(.init(id: "second", name: "复核接力", steps: [first])) },
                    "无法准备第二条接力")
        try await Capture.settle(window)
        try await choose(window, "settings-loop", row: 1)
        try require(config.value.collaboration.defaultLoopID == "second" &&
                    Capture.frame(window, "settings-agent-confirm") != nil, "切换接力配置后丢失了草稿")
        try await Capture.click(window, "settings-agent-" + first.id)
        try require(Capture.frame(window, "settings-step-editor") != nil &&
                    Capture.frame(window, "settings-agent-confirm") != nil, "查看接力步骤时丢失了草稿")
        try await choose(window, "settings-loop", row: 0)
        try require(config.save { $0.collaboration.loops.removeLast() }, "无法还原接力列表")
        try await Capture.settle(window)
        try require(try store.load() == before, "查看已有接力流程时写入了草稿")
        try await Capture.click(window, "settings-agent-confirm")
        let saved = try store.load()
        guard let agent = saved.agents.last, agent.enabled, agent.name == "交付复核",
              let step = saved.collaboration.loops.first?.steps.last, step.agentID == agent.id,
              let diagram = Capture.frame(window, "settings-agent-diagram"),
              let form = Capture.frame(window, "settings-step-editor"),
              let fields = Capture.frame(window, "settings-agent-editor"), let root = window.contentView?.superview
        else { throw Problem("接力没有同时添加 Agent 和步骤") }
        try require((0...16).contains(form.minY - diagram.maxY) && (0...16).contains(fields.minY - form.maxY),
                    "接力流程图、步骤与 Agent 表单次序不对")
        try Capture.save(root, work, "settings-agent-relay-wide")
        try require(config.save {
            $0.collaboration.loops[0].steps[0].onRejectStepID = step.id
            $0.collaboration.loops[0].steps[0].maxReworks = 2
            $0.collaboration.loops.append(.init(id: "solo", name: "单独复核", steps: [step]))
            $0.monitor.defaultLoopID = "solo"
        }, "无法设置接力步骤的打回目标和监控引用")
        try await Capture.settle(window)
        try await Capture.click(window, "settings-agent-remove")
        try require(try store.load() == before, "移除 Agent 后仍有空流程、派发或打回引用")
    }
}
