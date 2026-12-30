import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func checkHudMenus(_ agent: AgentState, _ work: URL) async throws {
        let prompt = agent.prompt
        // Mount the native panel without handing it the desktop keyboard. testPanelFocus exercises global wake and focus.
        let panel = AgentHudPanel(agent)
        defer { panel.hide() }
        guard let host = panel.contentView else { throw Problem("未打开桌面快捷路由") }
        Capture.isolatePointer(in: panel)
        panel.orderBack(nil)
        try await Capture.settle(panel)
        try await checkSendButton(panel, agent, work)

        guard let file = agent.presetStore.file,
              var presets = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [[String: Any]] else {
            throw Problem("无法读取隔离窗口的预设配置")
        }
        presets[0]["folderMatch"] = ["acme-web"]
        try JSONSerialization.data(withJSONObject: presets).write(to: file)
        let scopedID = "agent-preset-standard-dev"
        try await Capture.click(panel, "agent-preset")
        try require(agent.presetMenuOpen, "未重新展开桌面预设")
        try require(agent.presets.first?.scopeLabel == "仅 acme-web", "重新展开菜单未读取新的目录限制")
        try await Capture.click(panel, [scopedID, "agent-preset"])
        try require(agent.activePreset?.scopeLabel == "仅 acme-web" && agent.availablePresets == agent.presets,
                    "命中目录时未能选择限定预设")
        try require(agent.prompt == prompt, "切换预设时草稿发生了变化")
        try Capture.save(host, work, "hud-presets-matched")
        try await Capture.click(panel, "agent-route")
        let routeGap = try checkHudBridge(panel, trigger: "agent-route", menu: "agent-list")
        try Capture.save(host, work, "hud-candidates")
        try await Capture.click(panel, ["agent-candidate-1", "agent-preset"])
        try require(!panel.containsSurface(routeGap), "候选收起后仍拦截胶囊间隙")
        guard let scoped = Capture.frame(panel, scopedID), let design = Capture.frame(panel, "agent-preset-ui-ux-first") else {
            throw Problem("切换到其他目录后限定预设或通用预设消失")
        }
        try require(scoped.maxY <= design.minY && agent.availablePresets.count == 2 && agent.selectedPresetID == nil,
                    "切换目录后预设顺序或可选范围不正确")
        try await Capture.click(panel, scopedID)
        try require(agent.presetMenuOpen && agent.selectedPresetID == nil && !agent.presetPinned, "点击灰色预设改变了选择")
        try await Capture.click(panel, ["agent-preset-ui-ux-first", "agent-preset"])
        try require(agent.activePreset?.id == "ui-ux-first", "未能选择通用预设")
        try Capture.save(host, work, "hud-presets-scoped")
        let turbo = try Capture.center(panel, "agent-preset-turbo-direct")
        try await Capture.drag(panel, from: turbo, to: CGPoint(x: turbo.x + 3, y: turbo.y + 1))
        try require(agent.activePreset?.codexPersistent == true && !agent.presetMenuOpen, "轻滑点击未切换到狂暴预设")
        agent.add([work])
        await agent.importing?.value
        try await Capture.settle(panel)
        try require(!agent.issue.isEmpty && Capture.frame(panel, "agent-issue") != nil &&
                    agent.activePreset?.id == "turbo-direct", "附件失败后浮窗没有保留预设与提示")
        try await Capture.click(panel, ["agent-preset", "agent-preset-none"])
        try require(agent.activePreset == nil && agent.presetPinned && !agent.presetMenuOpen, "附件失败后浮窗无法取消预设")
        try await checkPresetOverflow(panel, agent, file)
        print("PASS Preset UI · scoped rows, disabled clicks, light drag, overflow, compact draft, dismissal and HUD errors")
    }

    private func checkSendButton(_ panel: AgentHudPanel, _ agent: AgentState, _ work: URL) async throws {
        guard let host = panel.contentView, agent.canSend,
              let button = Capture.target(panel, "agent-send"),
              let frame = Capture.frame(panel, "agent-send") else { throw Problem("未找到可用的发送键") }
        let area = frame.applying(CGAffineTransform(scaleX: 2, y: 2))
        func pixels() throws -> [BrandChecks.Pixel] {
            guard let image = try NativeFilm.image(host).cropping(to: area) else { throw Problem("未能截取发送键") }
            return try BrandChecks.pixels(image)
        }
        let baseline = try pixels()
        try require(baseline.contains { $0.b > 200 && $0.r < 150 }, "发送键未显示蓝色底色")

        // Sample while the click is settling, so a short fade cannot hide between two stills.
        func click(_ key: String) async throws {
            let tap = Task { @MainActor in try await Capture.click(panel, key) }
            defer { tap.cancel() }
            for _ in 0..<12 {
                try await Task.sleep(for: .milliseconds(16))
                let current = try pixels()
                try require(Capture.target(panel, "agent-send") === button && Capture.frame(panel, "agent-send") == frame,
                            "点击 \(key) 时发送键被替换或移动")
                try require(current == baseline, "点击 \(key) 时发送键闪烁")
            }
            try await tap.value
            let settled = try pixels()
            try require(Capture.target(panel, "agent-send") === button && settled == baseline, "切换预设后发送键发生变化")
        }

        try await click("agent-preset")
        try require(!panel.isKeyWindow, "菜单截图窗口抢占了桌面键盘")
        let presetGap = try checkHudBridge(panel, trigger: "agent-preset", menu: "agent-preset-list")
        guard let row = Capture.target(panel, "agent-preset-none") else { throw Problem("未显示无后缀选项") }
        try require(agent.presets.count == 3 && row.enclosingScrollView == nil, "四行预设不应使用滚动容器")
        try Capture.save(host, work, "hud-presets")
        try await click("agent-preset-none")
        try require(!agent.presetMenuOpen && agent.activePreset == nil, "浮窗未取消预设")
        try require(!panel.containsSurface(presetGap), "预设收起后仍拦截胶囊下方的点击")
        print("PASS HUD presets · same send control, frame and 2× pixels during open and selection, four rows without scrolling")
    }

    private func checkHudBridge(_ panel: AgentHudPanel, trigger: String, menu: String) throws -> CGPoint {
        guard let list = Capture.frame(panel, menu), let button = Capture.frame(panel, trigger) else {
            throw Problem("桌面菜单未展开 \(menu)")
        }
        if menu == "agent-preset-list" {
            try require(list.width == 344 && list.minX == button.minX, "桌面预设菜单宽度或左缘对齐有误")
        } else {
            try require(list.minY - button.maxY == 4, "路由候选与胶囊的间距为 \(list.minY - button.maxY)pt")
        }
        let y = panel.frame.height - list.minY + 2
        let gap = CGPoint(x: button.midX, y: y)
        try require(panel.containsSurface(gap), "\(menu) 的 4pt 间隙会穿透")
        try require(!panel.containsSurface(CGPoint(x: list.maxX + 10, y: y)), "\(menu) 拦截了空白处的点击")
        let hit = CGPoint(x: list.midX, y: panel.frame.height - list.midY)
        try require(list.maxY <= panel.frame.height && panel.containsSurface(hit), "\(menu) 被裁切或不能点击")
        print("PASS HUD · \(menu) · 4pt gap hit, menu hit, outside passes through")
        return gap
    }

    private func checkPresetOverflow(_ panel: AgentHudPanel, _ agent: AgentState, _ file: URL) async throws {
        let presets = (1...7).map { ["id": "sample-\($0)", "name": "自定义预设 \($0)", "suffix": "给出验收步骤"] }
        try JSONSerialization.data(withJSONObject: presets).write(to: file)
        try await Capture.click(panel, "agent-preset")
        try await Capture.scroll(panel, at: "agent-preset-sample-1", dy: 400)
        try await Capture.click(panel, "agent-preset-sample-7")
        try require(!agent.presetMenuOpen && agent.selectedPresetID == "sample-7", "较长的预设列表无法滚动到最后一个预设")
    }
}
