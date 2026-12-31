import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testEfficiency(_ work: URL) async throws {
        try await testRepositoryActions(work)
        try await testSyncCancellation(work)
        let model = Workspace.tourPreview(for: Scenes.legacyConfig)
        model.navigate(.token)
        let state = model.efficiency
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close() }
        controller.show(activate: false)
        window.makeKey()
        Capture.isolatePointer(in: window)
        guard let root = window.contentView?.superview else { throw Problem("总览主窗未挂载") }
        func click(_ id: String) async throws { try await Capture.click(window, id) }
        func rect(_ id: String) throws -> CGRect { try headerFrame(window, id) }
        func shot(_ name: String) throws { try Capture.save(root, work, "engineering-" + name) }
        func resize(_ size: CGSize) async throws {
            window.setContentSize(size)
            try await Capture.settle(window)
        }
        model.token.openInsights = []
        try await resize(Capture.wide)
        try require(state.report == nil && model.overviewTab == 0 && !state.refreshing &&
                    Page.token.configID == "token" && Page.token.title == "效能工程总览", "总览首屏或内部标识有误")
        model.commands.query = "效能工程总览"
        try require(model.choices.first?.action == .page(.token), "搜索未找到总览")
        model.commands.query = "开发效能"
        try require(model.choices.first?.action == .efficiency, "搜索未找到开发效能")
        model.commands.query = ""
        let header = try rect("page-header"), tokenRange = try rect("今天")
        try require(try header.height == 44 && header.contains(rect("开发效能")) && header.contains(rect("overview-refresh")) &&
                    tokenRange.minY > header.maxY && rect("token-filters").midY == tokenRange.midY, "总览标题与工具条没有分层")
        try await click("今日时段")
        try await click("每小时")
        try await click("350 天热力图")
        try shot("token-wide")
        TourEfficiency.install(in: model)
        try await click("开发效能")
        try require(try model.overviewTab == 1 && state.range == 2 && state.merge == 0 && state.report?.commits == 1486 &&
                    rect("今天").minY == tokenRange.minY && rect("efficiency-project").midY == tokenRange.midY, "两个工具条未对齐或默认口径有误")
        try shot("development-wide")
        let plot = try rect("scrub-efficiency")
        let image = try Capture.raster(root)
        var pixel = [Int](repeating: 0, count: image.samplesPerPixel)
        let greenRows = (Int(plot.minY * 2)..<Int(plot.maxY * 2)).filter { y in
            stride(from: Int(plot.minX * 2), to: Int(plot.maxX * 2), by: 4).contains { x in
                image.getPixel(&pixel, atX: x, y: y)
                return pixel[1] > pixel[0] + 25 && pixel[1] > pixel[2] + 10
            }
        }
        try require(greenRows.count > 60, "同期 Token 曲线缺失或被压平")
        try await resize(DashboardWindow.compact)
        for id in ["纯代码", "efficiency-settings", "单次提交算力", "efficiency-sort", "scrub-efficiency"] {
            try require(try root.bounds.contains(rect(id)), "窄窗控件被截断 \(id)")
        }
        try shot("development-compact")
        try await click("含 Merge")
        try require((state.report?.commits ?? 0) > 1486, "合并提交未计入")
        try await click("纯代码")
        try await resize(Capture.wide)
        try await Capture.drag(window, chart: "efficiency", to: 0.7)
        try require(Capture.frame(window, "efficiency-readout") != nil, "节奏图没有标尺读数")
        try await click("efficiency-token-line")
        try require(!state.showTokens, "Token 曲线开关失效")
        for (name, index) in [("24 小时作息", 1), ("平均任务耗时", 2), ("CI 一次通过率", 3), ("有效提交数", 0)] {
            try await click(name)
            try require(state.chart == index, "主视图未联动 \(name)")
            if index > 0 { try shot(["", "hours-wide", "stages-wide", "ci-trend-wide"][index]) }
        }
        try await SettingsChecks.choose(window, "efficiency-sort", row: 2)
        try require(state.order == 2, "未按 CI 一次通过率排序")
        try await click("提交热力图")
        try await click("scrub-commits")
        try require(Capture.frame(window, "commit-day") != nil, "点选热力图无日期明细")
        try shot("commit-map-wide")
        try await click("CI 门禁记录")
        try require(state.detail == 2 && state.report?.ci.failures.isEmpty == false, "CI 门禁缺少失败项")
        try shot("ci-runs-wide")
        try await click("代码结构")
        try require(state.detail == 3 && state.report?.types.reduce(0, +) == 1486, "提交类型统计不符")
        try await click("按项目")
        try await click("提交类型与 CI 高频失败门禁")
        try require(state.insights, "失败门禁洞察未展开")
        try await click("提交类型与 CI 高频失败门禁")
        try await SettingsChecks.choose(window, "efficiency-project", row: 1)
        try require(state.report?.single == true && state.report?.tokensPerCommit == nil &&
                    state.report?.costPerCommit == nil && Capture.frame(window, "efficiency-token-line") == nil,
                    "单项目不应显示全机用量和算力曲线")
        try shot("one-project-wide")
        try await SettingsChecks.choose(window, "efficiency-project", row: 0)
        let total = state.report?.total
        model.token.chooseClient("codex")
        try await click("单次提交算力")
        try require(model.overviewTab == 0 && model.token.range == 2 && model.token.client.isEmpty &&
                    model.token.metric == .cost && model.token.report?.total.fresh == total?.fresh,
                    "单次提交算力没有回到同期全机账单")
        try await click("开发效能")
        try await click("efficiency-settings")
        try require(try model.page == .settings && root.bounds.contains(rect("settings-step-4")), "配置数据源未定位到工作区")
        try await click("workspace-edit-core-platform")
        for id in ["ci-probe-core-platform", "ci-sync-core-platform", "ci-keychain-core-platform", "ci-ready-desktop-studio"] {
            try require(try root.bounds.contains(rect(id)), "工作区缺少 CI 控件 \(id)")
        }
        try shot("workspace-ci-wide")
        try await SettingsChecks.choose(window, "ci-adapter-core-platform", row: 1)
        try require(model.config.value.workspaces.first?.ciAdapter == .github &&
                    Capture.frame(window, "ci-keychain-core-platform") == nil, "GitHub 沿用了云效配置表单")
        try await click("efficiency-track-core-platform")
        try require(model.config.value.workspaces.first?.trackEfficiency == false &&
                    Capture.frame(window, "ci-adapter-core-platform") == nil, "停用开发效能未收起适配器")
        print("PASS Engineering · native tabs, charts, attribution, filters, billing and workspace CI")
    }

    private func testSyncCancellation(_ work: URL) async throws {
        let fixture = try EfficiencyFixture(work)
        defer { try? FileManager.default.removeItem(at: fixture.profile) }
        let model = Workspace(profile: fixture.profile, root: fixture.store.root, actions: Scenes.inertConversations)
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { if window.isVisible { window.close() } }
        controller.show(activate: false)
        window.makeKey()
        window.setContentSize(Capture.wide)
        Capture.isolatePointer(in: window)
        await model.start()
        model.setWindowVisible(true)
        try await Capture.settle(window)
        try await Capture.click(window, "开发效能")
        try await fixture.waitForSlowRequests(1)
        try await Capture.click(window, "Token 统计")
        try require(!model.efficiency.refreshing, "切回账单后仍在同步开发效能")
        try await Capture.click(window, "开发效能")
        try await fixture.waitForSlowRequests(2)
        window.close()
        await model.finish()
        try fixture.checkCache()
        try require(!model.efficiency.refreshing, "关闭窗口后仍在同步开发效能")
        print("PASS Engineering cancellation · native tab switch, reopen, close and completed cache")
    }

    // Use the ordinary window lifecycle and a real temporary checkout. The fixture CLI never opens a network connection.
    func testRepositoryActions(_ work: URL) async throws {
        let profile = work.appending(path: "engineering-profile")
        let store = ConfigStore(profile: profile)
        let repo = profile.appending(path: "studio")
        let tool = profile.appending(path: ".local/bin/gh")
        let calls = profile.appending(path: "connections")
        defer { try? FileManager.default.removeItem(at: profile) }
        try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        let fixture = """
        #!/bin/zsh -f
        if [[ "$4" == user ]]; then echo demo; exit 0; fi
        echo test >> "$HOME/connections"
        echo '[{"id":1,"name":"build","event":"push","actor":{"login":"demo"},"number":7,"head_branch":"desk","conclusion":"success","created_at":"\(Date().ISO8601Format())"},
               {"id":2,"event":"schedule","actor":{"login":"demo"},"conclusion":"failure","created_at":"\(Date().ISO8601Format())"},
               {"id":3,"event":"push","actor":{"login":"teammate"},"conclusion":"failure","created_at":"\(Date().ISO8601Format())"}]'
        """
        try Data(fixture.utf8).write(to: tool)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: tool.path)
        let git = EfficiencyProcess("git", profile: profile, seconds: 8)
        _ = try git.output(["init", "-b", "trunk", repo.path])
        for args in [["config", "user.name", "Demo"], ["config", "user.email", "demo@example.invalid"],
                     ["commit", "--allow-empty", "-m", "feat: 打开工作区"], ["remote", "add", "origin", "git@github.com:example/studio.git"]] {
            _ = try git.output(["-C", repo.path] + args)
        }
        try store.update {
            $0.home = "token"
            $0.projects = [.init(id: "core", name: "核心平台", aliases: ["studio", "core"])]
            $0.workspaces = [.init(id: "studio", path: "~/studio", name: "Studio", projectID: "core")]
        }
        let model = Workspace(profile: profile, root: store.root, actions: Scenes.inertConversations)
        let controller = DashboardWindow(model)
        let window = controller.window
        defer { window.close(); model.stop() }
        controller.show(activate: false)
        window.makeKey()
        window.setContentSize(Capture.wide)
        Capture.isolatePointer(in: window)
        await model.start()
        model.setWindowVisible(true)
        let state = model.efficiency
        func finish(_ count: Int) async throws {
            for _ in 0..<160 {
                if !state.refreshing && state.checking.isEmpty { break }
                try await Task.sleep(for: .milliseconds(25))
            }
            let actual = try String(contentsOf: calls, encoding: .utf8).split(separator: "\n").count
            try require(actual == count && state.statuses["studio"]?.ready == true,
                        "CI 调用次数或连接状态不符，预期 \(count)，实际 \(actual)")
        }
        try await Capture.settle(window)
        try require(!calls.exists && state.report == nil && !store.root.appending(path: "Efficiency").exists,
                    "Token 统计启动了开发效能读取")
        try await Capture.click(window, "开发效能")
        try await finish(1)
        try require(state.report?.commits == 1 && state.report?.ci.firstPassed == 1 && state.report?.ci.total == 1,
                    "开发效能应只统计本人提交触发的 CI，排除定时巡检和其他协作者")
        model.handle(Message(.open, .token))
        try await Capture.settle(window)
        try require(model.overviewTab == 0, "原有 Token 深链未打开统计页")
        try await Capture.click(window, "开发效能")
        try await finish(1)
        try await Capture.click(window, ["efficiency-settings", "workspace-edit-studio", "ci-probe-studio"])
        try await finish(2)
        try await Capture.click(window, "ci-sync-studio")
        try await finish(3)
        try await Capture.click(window, "workspace-edit-studio")
        try require(Capture.frame(window, "ci-ready-studio") != nil, "折叠行未显示真实连接状态")
        let aliyun = tool.deletingLastPathComponent().appending(path: "aliyun")
        let helper = #"""
        #!/bin/zsh -f
        echo test >> "$HOME/connections"
        case "$*" in
          *codeup-get-repository*studio%2Fgroup%2F*) echo '{"id":19}' ;;
          *codeup-list-change-requests*"--project-ids 19"*) echo '[]' ;;
          *) exit 1 ;;
        esac
        """#
        try Data(helper.utf8).write(to: aliyun)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: aliyun.path)
        _ = try EfficiencyProcess("git", profile: profile, seconds: 8)
            .output(["-C", repo.path, "remote", "set-url", "origin", "git@codeup.aliyun.com:studio/group/app.git"])
        try await Capture.click(window, ["workspace-edit-studio", "ci-sync-studio"])
        try await finish(5)
        try await Capture.click(window, "ci-path-studio")
        guard let editor = window.firstResponder as? NSTextView else { throw Problem("未能编辑仓库路径") }
        editor.insertText("group/desktop", replacementRange: editor.selectedRange())
        window.makeFirstResponder(nil)
        try await Capture.settle(window)
        try require(try store.load().workspaces.first?.repositoryPath == "group/desktop" &&
                    state.statuses["studio"]?.ready == false && Capture.frame(window, "ci-keychain-studio") != nil,
                    "编辑路径后连接状态未失效或云效字段被收起")
        try await Capture.click(window, "ci-sync-studio")
        try await finish(7)
        try await Capture.settle(window)
        guard let root = window.contentView?.superview else { throw Problem("工作区未挂载") }
        try Capture.save(root, work, "engineering-workspace-auto-wide")
        for field in ["user.name", "user.email"] {
            _ = try EfficiencyProcess("git", profile: profile, seconds: 8).output(["-C", repo.path, "config", "--unset", field])
        }
        try await Capture.click(window, "ci-sync-studio")
        try await finish(9)
        try await Capture.settle(window)
        try require(state.statuses["studio"]?.issue.contains("全部作者") == true, "缺少身份时未说明 CI 统计范围")
        try Capture.save(root, work, "engineering-workspace-identity-wide")
        model.setWindowVisible(false)
        model.navigate(.token)
        try await finish(9)
        print("PASS Engineering sources · lazy startup, cache reuse, connection test, manual sync and hidden window")
    }
}
