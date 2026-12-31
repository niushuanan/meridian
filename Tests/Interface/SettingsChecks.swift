import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

@MainActor enum SettingsChecks {
    static func run(_ work: URL) async throws {
        let profile = work.appending(path: "settings-profile")
        let store = ConfigStore(profile: profile)
        defer { try? FileManager.default.removeItem(at: profile) }
        let initial = try store.update { config in
            config.runtime.providers = [ConfigDetect.agy]
            config.runtime.defaultProvider = ConfigDetect.agy.id
            config.agents = WorkClient.builtins.filter { $0.adapter != .dsh }
            config.projects = [.init(id: "studio", name: "工作台", aliases: ["studio", "desktop"])]
            config.workspaces = [.init(id: "app", path: "~/Projects/Studio", name: "桌面端", projectID: "studio")]
            config.monitor.defaultWorkspace = "~/Projects/Studio"
            config.monitor.enabled = true
            config.monitor.targets = [.init(id: "live", name: "主站")]
        }
        let external = DesktopBridge(profile: profile).directory.appending(path: "targets.json")
        let fixture = #"{"targets":[{"id":"live","name":"主站","enabled":true,"hosts":["fixture.invalid"],"password":"fixture"}]}"#
        try Data(fixture.utf8).write(to: external)
        let model = Workspace(profile: profile, root: store.root, actions: Scenes.inertConversations)
        let config = model.config
        config.start()
        let peer = ConfigState(profile: profile, root: store.root)
        peer.start()
        defer { peer.stop() }
        config.clipboard = .withUniqueName()
        let controller = DashboardWindow(model, size: Capture.wide)
        let window = controller.window
        defer { window.close(); config.clipboard.releaseGlobally() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        guard let root = window.contentView?.superview else { throw Problem("设置窗口未挂载") }
        func click(_ id: String) async throws { try await Capture.click(window, id) }
        func snap(_ name: String) throws { try Capture.save(root, work, name) }
        func frame(_ id: String) throws -> CGRect {
            guard let rect = Capture.frame(window, id) else { throw Problem("控件不可见 \(id)") }
            return rect
        }
        func edit(_ id: String, _ text: String, commit: Bool = true) async throws {
            try await click(id)
            guard let editor = window.firstResponder as? NSTextView else { throw Problem("未能编辑 \(id)") }
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
            if commit { window.makeFirstResponder(nil) }
            try await Capture.settle(window)
        }
        func jump(_ n: Int) async throws {
            try await click("settings-anchor-\(n)")
            let rect = try frame("settings-step-\(n)")
            try require(rect.minY >= 44 && (n == 5 || rect.minY < 98), "定位第 \(n) 步失败 \(rect)")
        }
        func choose(_ id: String, row: Int) async throws {
            try await click(id)
            guard let menu = SelectSurface.current(in: window) else { throw Problem("菜单未展开 \(id)") }
            try await Capture.click(window, x: menu.optionsRect.midX,
                                    y: menu.optionsRect.minY + 6 + (CGFloat(row) + 0.5) * Theme.rowHeight)
        }
        func checkScrollers(_ view: NSView) throws {
            try require(!(view is NSScroller) && !(view is NSTabView), "设置页出现滚动条或分页栏")
            for child in view.subviews { try checkScrollers(child) }
        }

        try require(model.page == .pipeline && !model.tourActive, "默认打开或导览开关异常")
        try await click("sidebar-settings")
        try require(model.page == .settings, "左下角设置未打开")
        try checkScrollers(root)
        try snap("settings-wide")
        let before = try frame("settings-step-1")
        try await click("settings-copy")
        let prompt = config.clipboard.string(forType: .string) ?? ""
        for action in ["config detect", "config show", "config apply", "skill install", "skill check"] {
            try require(prompt.contains("meridian " + action), "配置提示词漏掉 \(action)")
        }
        try await Capture.scroll(window, at: "settings-setup", dy: 105)
        try require(try frame("settings-step-1").minY < before.minY, "滚轮未连续向下滚动")
        try require(try frame("page-header").minY == 0, "页头随滚动移走")
        try await jump(1)
        try await checkHarness(window, config: config, store: store, work: work)
        try await click("runtime-custom")
        try await edit("runtime-command", "/bin/cat")
        try await click("runtime-save")
        try require(try store.load().runtime.defaultProvider == "custom", "未保存自定义引擎")
        try await click("runtime-probe")
        try await Capture.settle(window)
        try require(Capture.frame(window, "runtime-connected") != nil, "本机命令未实际回复")
        try await click("runtime-antigravity")
        try await click("runtime-save")
        try await click("runtime-overrides")
        try await choose("runtime-binding-路由", row: 2)
        let runtime = try store.load().runtime
        try require(runtime.bindings.route == "dsh" && runtime.defaultProvider == "antigravity", "单独设置路由引擎时改动了默认引擎")
        try snap("settings-runtime-bindings-wide")
        try await click("runtime-overrides")
        try await jump(2)
        try await choose("settings-add-agent", row: 0)
        try require(try store.load().agent("dsh")?.enabled == true, "添加 Agent 失败")
        try await click("agent-enabled-dsh")
        try require(config.value.agent("dsh")?.enabled == false, "停用 Agent 失败")
        try await click("settings-agent-dsh")
        try await click("agent-status-dsh")
        try require(Capture.frame(window, "settings-skill-path") == nil, "工具路径未折叠")
        try await click("settings-agent-advanced")
        _ = try frame("settings-skill-path")
        try await click("接力")
        try require(config.value.collaboration.loops.first?.steps.count == initial.agents.count, "没有为启用的 Agent 建立接力")
        try snap("settings-agents-unsynced-wide")
        let originalSteps = config.value.collaboration.loops[0].steps
        try await choose("settings-add-step", row: 1)
        try require(try store.load().collaboration.loops[0].steps.last?.agentID == "codex", "未加入所选 Agent 的步骤")
        try await click("settings-remove-step")
        try require(try store.load().collaboration.loops[0].steps == originalSteps, "移除步骤影响原有接力")
        let firstStep = config.value.collaboration.loops[0].steps[0]
        try await click("settings-agent-" + firstStep.id)
        try await click("独立新会话")
        try require(try store.load().collaboration.loops[0].steps[0].freshSession, "未保存新会话选项")
        let review = config.value.collaboration.loops[0].steps[2]
        try await click("settings-agent-" + review.id)
        try await choose("step-reject", row: 2)
        try await edit("step-reworks", "2")
        let steps = try store.load().collaboration.loops[0].steps
        try require(steps[2].onRejectStepID == steps[1].id && steps[2].maxReworks == 2, "打回目标或次数未保存")
        try snap("settings-agent-editor-wide")
        try await click("settings-agent-" + review.id)
        try await jump(3)
        let beforeTyping = store.revision
        try await edit("stage-name-plan", "需求梳理", commit: false)
        try require(Capture.frame(window, "preview-需求梳理") != nil, "改名未在输入时更新预览")
        try require(store.revision == beforeTyping, "打字时写入了环节名称")
        try await edit("stage-progress-plan", "25", commit: false)
        try require(Capture.frame(window, "preview-plan-25") != nil, "进度未在输入时更新预览")
        let typed = try store.load().workflow.stages[0]
        try require(typed.name == "需求梳理" && typed.progress == 20, "失焦前写入了进度，或失焦后未保存名称")
        try await click("settings-add-stage")
        let workflow = try store.load().workflow
        try require(workflow.stages.count == 5 && workflow.stages.first?.progress == 25 &&
                    workflow.stages.last?.role == .terminal && workflow.stages.count(where: { $0.role == .terminal }) == 1,
                    "编辑环节破坏终态或未保存")
        try await choose("stage-approval", row: 0)
        try require(config.value.workflow.approval == nil, "不能取消确认阶段")
        try await choose("stage-approval", row: 1)
        try require(config.value.workflow.approval == .code &&
                    config.value.workflow.stages.count(where: { $0.role == .approval }) == 1, "未移动确认阶段")
        try snap("settings-stages-wide")
        try await checkOutside(window, store: store)
        try await edit("stage-outside-name", "临时协助")
        try require(try store.load().workflow.outside?.name == "临时协助", "流程外名称未保存")
        try require(peer.value.workflow == config.value.workflow, "配置广播未送达第二个订阅者")
        try snap("settings-outside-wide")
        try await click("settings-stage-more")
        try await click("stage-delete-" + workflow.stages[3].id)
        try require(config.value.workflow.stages.count == 4, "新增环节无法移除")
        model.navigate(.agent)
        Scenes.composed(model.agent)
        try await Capture.settle(window)
        try await click("agent-preset")
        try await click("agent-preset-edit")
        try require(try (44..<98).contains(frame("settings-step-4").minY) && model.page == .settings, "编辑预设未定位到第四步")
        try await checkWorkspaces(window, config: config, store: store)
        try await click("preset-add")
        try await edit("preset-name", "验收")
        try await edit("preset-hint", "检查交付结果")
        try await edit("preset-suffix", "逐项核对")
        let presets = try RouterPresetStore(root: store.root).load()
        try require(presets.first?.name == "验收" && presets.first?.routingHint == "检查交付结果" &&
                    presets.first?.suffix == "逐项核对" && model.agent.presets == presets,
                    "路由预设未落盘或未同步")
        try await checkPresetFields(window, model: model, store: store, work: work)
        try await jump(4)
        try await click("preset-delete")
        try require(try store.load().routing.presets.isEmpty && model.agent.presets.isEmpty, "路由预设未删除")
        try require(Capture.frame(window, "monitor-enabled") == nil, "工作区仍有监控表单")
        try await click("settings-visible-board")
        try require(!model.visiblePrimaryPages.contains(.board), "未能通过侧栏设置隐藏看板")
        try require(Capture.frame(window, "监控看板") != nil && Capture.frame(window, "监控环境") == nil, "入口应显示监控看板")
        try await click("settings-open-board")
        try require(model.page == .board, "无法从设置进入已隐藏的看板")
        let workspaces = config.value.workspaces
        try prepareMonitorFolders(config, profile: profile)
        try await Capture.settle(window)
        try await click("board-env-filter")
        try snap("board-env-menu-wide")
        try await click("board-env-manage")
        try require(model.board.tool == .environments && Capture.frame(window, "board-env-manager") != nil, "环境管理未打开")
        let routing = BoardRouting(profile: profile)
        try require(routing.workspaces(in: config.value).map(\.id) == ["app"], "可选仓库混入停用、不可访问或仅其他接收端可用的目录")
        try await edit("board-env-path", "~/Projects/Service")
        try require(config.value.monitor.defaultWorkspace == "~/Projects/Studio" && Capture.frame(window, "board-env-join") != nil,
                    "未授权的仓库直接覆盖了可用配置")
        try snap("board-env-route-wide")
        try await click("board-env-join")
        try checkMonitorFolder(store, path: "~/Projects/Service")
        let service = config.value.workspaces.first { $0.id == "service" }
        try require(service?.enabled == false && service?.agentAliases == ["codex": "本地"], "启用巡检时改了其他接收端的权限或别名")
        try await edit("board-env-path", profile.appending(path: "Projects/New").path)
        try await click("board-env-join")
        try checkMonitorFolder(store, path: profile.appending(path: "Projects/New").path)
        try await choose("board-env-workspaces", row: 0)
        try require(config.value.monitor.defaultWorkspace == "~/Projects/Studio", "未应用已有工作区")
        try await click("monitor-enabled")
        try require(model.board.snapshot.configuredEnvironments.isEmpty, "关闭监控后仍可补采")
        try await click("board-env-done")
        try snap("board-env-paused-wide")
        try await click("board-quiet-add")
        try require(model.board.tool == .environments, "静默页未直达环境管理")
        try await click("board-env-done")
        try await click("board-collect-trigger")
        try await click("board-collector-add")
        try require(model.board.tool == .environments, "无可用环境时未直达环境管理")
        try await click("monitor-enabled")
        let added = try await checkBoardConnection(window, config: config, store: store, work: work)
        try await edit("target-name-" + added.id, "测试站")
        try await click("target-enabled-" + added.id)
        try await edit("target-name-live", "生产站")
        try require(model.board.collectEnvs == ["生产站", "测试站"], "补采列表没有跟随环境变更")
        try require(model.page == .board && model.board.tool == .environments && !model.visiblePrimaryPages.contains(.board),
                    "连续修改环境时跳出了隐藏看板或关闭了管理面板")
        try snap("board-env-manager-wide")
        try await click("target-enabled-live")
        let raw = try Data(contentsOf: external)
        let target = (object(raw)?["targets"] as? [[String: Any]])?.first
        try require(target?["hosts"] as? [String] == ["fixture.invalid"] && target?.text("name") == "生产站" &&
                    target?["enabled"] as? Bool == false, "监控目标连接信息丢失或公开字段未更新")
        try await click("target-remove-live")
        let after = try Data(contentsOf: external)
        let removed = (object(after)?["targets"] as? [[String: Any]])?.first
        try require(removed?.text("password") == "fixture" && removed?["enabled"] as? Bool == false &&
                    removed?["hosts"] as? [String] == ["fixture.invalid"] && config.value.monitor.targets.count == 1,
                    "移除目标时覆盖了本地连接配置")
        try await click("board-env-done")
        try await click("board-collect-trigger")
        try await click("board-collector-manage")
        try require(model.board.tool == .environments, "未从补采直达环境配置")
        model.navigate(.settings, id: "section:workspaces")
        try await Capture.settle(window)
        try await jump(4)
        config.save { $0.workspaces = workspaces }
        try await Capture.settle(window)
        try await click("settings-visible-board")
        config.save { $0.home = "settings" }
        try await click("settings-visible-agent")
        try require(try store.load().home == "settings", "侧栏操作覆盖了设置首页")
        try require(!model.visiblePrimaryPages.contains(.agent) && Capture.frame(window, "page-5") == nil, "模块未隐藏")
        let order = try frame("settings-order-token")
        try await Capture.click(window, x: order.maxX - 13, y: order.midY)
        try require(model.visiblePrimaryPages.first == .accounts, "侧栏顺序没有更新")
        try snap("settings-workspace-wide")
        try await jump(5)
        try await checkHealthAndSync(window, config: config, profile: profile, expected: initial.agents.count)
        try await jump(2)
        try snap("settings-agents-wide")
        try await jump(5)
        try snap("settings-protocol-wide")
        try await checkCommands(window, config: config, work: work)
        try await click("settings-export")
        let exported = config.clipboard.string(forType: .string) ?? ""
        let saved = try store.load()
        try require(!exported.isEmpty && !exported.contains("fixture.invalid"), "导出为空或带出监控私有信息")
        try checkPublicTargets(Data(exported.utf8))
        config.save { $0.workflow.outside = nil }
        try await Capture.settle(window)
        try await click("settings-import")
        try require(try store.load() == saved, "导入未还原完整快照 \(config.error)")
        try await jump(5)
        try snap("settings-imported-wide")
        for text in ["{", #"{"home":"unknown"}"#] {
            config.copy(text)
            try await Capture.settle(window)
            try await click("settings-import")
            try require(!config.error.isEmpty && config.value == saved && (try store.load()) == saved, "错误导入覆盖了原配置")
        }
        config.copy(exported)
        try await Capture.settle(window)
        try await click("settings-import")
        try checkScrollers(root)
        try await jump(5)
        try await click("settings-pipeline")
        try require(model.page == .pipeline, "未打开交付流水线")
        model.handle(Message.destination(URL(string: "meridian://settings?section=workflow")!)!)
        try await Capture.settle(window)
        _ = try frame("settings-step-3")
        window.setContentSize(DashboardWindow.compact)
        try await Capture.settle(window)
        try require(Capture.frame(window, "settings-anchor-1") == nil, "窄窗仍有右侧目录")
        model.handle(Message(.open, .settings, id: "section:stages"))
        try await Capture.settle(window)
        try require(try frame("settings-preview").minY > frame("stage-name-plan").maxY, "窄窗预览未移至下方")
        try snap("settings-stages-compact")
        try await Capture.scroll(window, at: "settings-step-3", dy: -5000)
        try require(try frame("settings-setup").minY >= Theme.headerHeight, "窄窗无法连续滚回顶部")
        try snap("settings-compact")
        try checkScrollers(root)
        model.navigate(.accounts)
        try store.update { $0.sidebar.removeAll { $0 == "accounts" } }
        try await Capture.settle(window)
        try require(model.page == .token, "当前页面隐藏后未回到首个可见页面")
        try await click("sidebar-settings")
        config.reset(section: "runtime")
        try await Capture.settle(window)
        try require(try store.load().runtime == RuntimeConfig() && config.value.workflow == saved.workflow, "分区重置误改其他配置")
        try require(Capture.frame(window, "runtime-command") == nil, "恢复默认后仍保留旧引擎编辑区")
        try require(Capture.frame(window, "runtime-deepseek") == nil, "仍有旧 API 快捷入口")
        model.commands.query = "如何生成周报"
        let setup = model.choices.last
        try require(setup?.action == .page(.settings) && setup?.title.contains("AI 引擎") == true,
                    "未配置引擎时命令栏没有指向系统设置")
        model.commands.query = ""
        try await click("runtime-dsh")
        try await click("API")
        _ = try frame("runtime-endpoint")
        config.save { $0.onboardingDismissed = true }
        config.reset()
        let reset = try store.load()
        try require(reset.onboardingDismissed && reset.workflow == WorkflowConfig() && reset.agents.isEmpty,
                    "恢复默认后配置有误或导览重现")
        try await coldLink(store)
        let emptyStore = try store.update { $0.sidebar = []; $0.home = "settings" }
        try require(emptyStore.sidebar.isEmpty && emptyStore.home == "settings", "底层未放行空侧栏并切回设置首页")
        try store.reset(section: "sidebar")
        let sample = Workspace(profile: nil, root: nil)
        sample.config.save { $0.sidebar = []; $0.home = "settings" }
        try require(sample.page == .settings && sample.visiblePrimaryPages.isEmpty, "全隐藏时未回到设置")
        print("PASS Settings · native scroll, anchors, runtime, loop, preview, monitor, sidebar, JSON, Skill, wide and compact")
    }

    private static func coldLink(_ store: ConfigStore) async throws {
        let model = Workspace(profile: store.profile, root: store.root, actions: Scenes.inertConversations)
        model.handle(Message.destination(URL(string: "meridian://settings?section=monitor")!)!)
        try require(model.page == .board && model.board.tool == .environments && !model.tourActive, "深链未保留首次定位")
        let controller = DashboardWindow(model, size: CGSize(width: 1040, height: 740))
        let window = controller.window
        defer { window.close() }
        controller.show(activate: false)
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)
        try require(Capture.frame(window, "board-env-manager") != nil, "旧深链没有打开看板环境管理")
        model.navigate(.settings, id: "section:workspaces")
        try await Capture.settle(window)
        guard let heading = Capture.frame(window, "settings-step-4") else { throw Problem("首次打开未显示指定分区") }
        try require(heading.minY < 100 && Capture.frame(window, "settings-anchor-4") != nil, "1040 点窗口定位或目录有误")
        window.setContentSize(CGSize(width: 1039, height: 740))
        try await Capture.settle(window)
        try require(Capture.frame(window, "settings-anchor-4") == nil, "1039 点窗口没有收起目录")
    }
}
