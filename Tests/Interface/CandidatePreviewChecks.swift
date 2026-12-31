import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testCandidatePreview(_ work: URL) async throws {
        try checkPreviewLayoutGeometry()

        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()

        // Add a pending Antigravity conversation and a thinking Antigravity conversation for full visual verification.
        let pendingID = UUID().uuidString.lowercased()
        let thinkingID = UUID().uuidString.lowercased()
        func writeAG(_ id: String, _ lines: String) throws {
            let file = sample.profile.appending(path: ".gemini/antigravity/brain/\(id)/.system_generated/logs/transcript.jsonl")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(lines.utf8).write(to: file)
        }
        try writeAG(pendingID, """
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"帮我确认一下今天测试站新部署的灰度回调接口，看是不是因为超时时间设太短导致重试风暴"}

            """)
        try writeAG(thinkingID, """
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"排查监控看板窄窗口切换标签时偶发卡顿的问题，顺便检查一下是不是动画叠加导致的渲染回流"}
            {"type":"PLANNER_RESPONSE","content":"","thinking":"先检查 BoardView 切换画布和简报时的布局测量路径，确认是否存在重复的 GeometryReader 更新以及未收起的悬浮窗监听器，再定位具体耗时帧。","tool_calls":[{"name":"read_file"}]}

            """)
        // Enrich sample.ag with realistic multi-line question & answer so 2-line / 3-line truncation is visually exercised.
        try writeAG(sample.ag, """
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"把监控看板每日简报卡片的内部间距从 14pt 收紧到 10pt，同时保持 0.5pt 冷灰细线和纯白底色不变，确认紧凑窗和宽窗下都不会出现裁切或对齐错位"}
            {"type":"PLANNER_RESPONSE","content":"已经把每日简报卡片内边距统一收紧到 10pt，保留了 0.5pt 冷灰细线与纯白底色。刚刚在 1280×800 宽窗和 960×640 紧凑窗下都跑了 2× 实拍对比，卡片边缘对齐完整、没有遮挡或裁切，相关界面单测也全部通过。"}

            """)

        let store = ConfigStore(profile: sample.profile)
        try store.save(Scenes.legacyConfig)
        let model = Workspace(profile: sample.profile, root: store.root, now: Scenes.now)
        model.navigate(.agent)
        let state = model.agent
        let controller = DashboardWindow(model, size: Capture.wide)
        let window = controller.window
        defer { state.stop(); window.close() }
        controller.show(activate: false)
        Capture.isolatePointer(in: window)
        state.stage = .composing
        state.pose = .readyToConfirm
        state.poster = 0.4
        state.prompt = "把候选列表右侧的黑色悬浮预览做扎实"
        state.candidates = [
            RouterCandidate(client: .antigravity, folderPath: sample.folder.path, conversationId: sample.ag,
                            lastUserQuestion: "简报卡片间距", updatedAt: Date().addingTimeInterval(-720),
                            title: "监控看板 · 调整每日简报卡片间距", topic: "简报卡片间距调整"),
            RouterCandidate(client: .antigravity, folderPath: sample.folder.path, conversationId: thinkingID,
                            lastUserQuestion: "排查卡顿", updatedAt: Date().addingTimeInterval(-180),
                            title: "监控看板 · 排查切页卡顿", topic: "排查看板切页卡顿"),
            RouterCandidate(client: .antigravity, folderPath: sample.folder.path, conversationId: pendingID,
                            lastUserQuestion: "灰度回调接口", updatedAt: Date().addingTimeInterval(-60),
                            title: "测试站 · 排查灰度回调超时", topic: "灰度回调超时排查")
        ]
        try await Capture.settle(window)

        // 1. Expanding candidates alone must not open a preview panel before hover or arrow navigation.
        try await Capture.click(window, "agent-route")
        try require(state.expanded && state.previewPanel == nil && state.turnPreviews.isEmpty,
                    "仅展开候选列表时不应提前弹出预览或预读缓存")

        // 2. Hovering row 0 waits for debounce, loads real answer turn, and opens the non-key preview panel.
        state.hoverCandidate(0, inside: true)
        await state.previewShowTask?.value
        await state.previewTask?.value
        try await Capture.settle(window)
        guard let panel = state.previewPanel, let previewHost = panel.contentView else {
            throw Problem("悬停有效对话时未弹出右侧预览窗口")
        }
        try require(panel.isVisible && !panel.canBecomeKey && !panel.canBecomeMain && panel.ignoresMouseEvents,
                    "预览窗口不应抢焦点或拦截鼠标事件")
        try require(state.activeTurnPreview?.replyKind == .answer && state.turnPreviews.count == 1,
                    "未读取到第一条对话的正式问答原文")
        try savePreviewShot(previewHost, work, "candidate-preview-answer")
        if let root = window.contentView?.superview {
            try saveSideBySideShot(parent: window, parentView: root, preview: panel, previewView: previewHost,
                                   work: work, name: "candidate-preview-side-by-side")
        }

        // 3. Keyboard arrow navigation switches smoothly to thinking turn, and leaving old hover row keeps it open.
        state.focusCandidate(1)
        await state.previewTask?.value
        try await Capture.settle(window)
        state.hoverCandidate(0, inside: false)
        try await Task.sleep(for: .milliseconds(90))
        try require(state.activeTurnPreview?.replyKind == .thinking && state.previewPanel === panel && panel.isVisible,
                    "键盘切换未复用预览窗口或在离开原悬停行时被误关")
        try savePreviewShot(previewHost, work, "candidate-preview-thinking")

        state.focusCandidate(2)
        await state.previewTask?.value
        try await Capture.settle(window)
        try require(state.activeTurnPreview?.replyKind == .pending && state.activeTurnPreview?.hasHistory == true,
                    "尚未回复的对话未正确进入等待回复态")
        try savePreviewShot(previewHost, work, "candidate-preview-pending")

        // 4. Switching to a "new conversation" candidate hides the panel without crashing.
        state.candidates[2] = RouterCandidate(client: .antigravity, folderPath: sample.folder.path, topic: "新功能讨论")
        state.hoverCandidate(2, inside: true)
        try await Capture.settle(window)
        try require(state.previewPanel == nil && state.previewIndex == nil, "悬停新对话时未收起右侧预览窗")

        // 5. Re-hovering cached row 0 respects debounce, then returns synchronously without a background disk read.
        state.hoverCandidate(0, inside: true)
        try require(state.previewPanel == nil && state.previewShowTask != nil,
                    "重新悬停时应经过防抖，避免鼠标快速扫过误弹")
        await state.previewShowTask?.value
        try require(state.previewTask == nil && state.previewPanel?.isVisible == true,
                    "命中同次展开缓存时不应重复读盘 task=\(state.previewTask != nil) panel=\(state.previewPanel != nil) visible=\(state.previewPanel?.isVisible == true) anchor=\(state.candidateListView != nil) cache=\(state.turnPreviews.count)")
        if let cachedHost = state.previewPanel?.contentView {
            let rep = try Capture.raster(cachedHost)
            let corner = rep.colorAt(x: 2, y: 2)?.alphaComponent ?? 1
            let bottomEdge = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh - 2)?.alphaComponent ?? 1
            try require(corner == 0 && bottomEdge < 0.05,
                        "预览面板透明出血边异常，卡片阴影或底边被裁切 corner=\(corner) bottom=\(bottomEdge)")
        }

        // 6. Opening command palette or scope overlay closes dropdown and clears preview panel & cache.
        model.showCommands()
        try require(!state.expanded && state.previewPanel == nil && state.turnPreviews.isEmpty,
                    "打开命令栏后未收起候选预览或未清空缓存")
        model.commands.close()
        try await Capture.settle(window)
        try await Capture.click(window, "agent-route")
        state.hoverCandidate(0, inside: true)
        await state.previewShowTask?.value
        await state.previewTask?.value
        try await Capture.settle(window)
        try require(state.previewPanel?.isVisible == true, "重新展开候选后预览未恢复")
        try await Capture.click(window, "agent-scope")
        try require(state.routing.presented && !state.expanded && state.previewPanel == nil && state.turnPreviews.isEmpty,
                    "打开路由范围时未关闭候选预览窗")
        state.routing.close()
        try await Capture.settle(window)
        try await Capture.click(window, "agent-route")
        try require(state.expanded, "关闭路由范围后未能重新展开候选列表")
        state.hoverCandidate(0, inside: true)
        await state.previewShowTask?.value
        await state.previewTask?.value
        try await Capture.click(window, "agent-candidate-0")
        try require(!state.expanded && state.previewPanel == nil && state.turnPreviews.isEmpty,
                    "选定对话后未卸载预览窗或未清空缓存")

        // 7. Desktop floating HUD verifies the preview panel works without breaking HUD click-through.
        state.floating = true
        let hud = AgentHudPanel(state)
        state.panel = hud
        defer { hud.hide() }
        Capture.isolatePointer(in: hud)
        hud.orderBack(nil)
        try await Capture.settle(hud)
        try await Capture.click(hud, "agent-route")
        guard let list = Capture.frame(hud, "agent-list") else { throw Problem("浮窗未展开候选列表") }
        state.hoverCandidate(0, inside: true)
        await state.previewShowTask?.value
        await state.previewTask?.value
        try await Capture.settle(hud)
        try require(state.previewPanel?.isVisible == true && state.previewPanel?.ignoresMouseEvents == true,
                    "桌面浮窗悬停候选时未弹出预览窗")
        try require(!hud.containsSurface(CGPoint(x: list.maxX + 10, y: hud.frame.height - list.minY + 2)),
                    "预览窗破坏了桌面浮窗的外部点击穿透")
        hud.pause()
        try require(!state.expanded && state.previewPanel == nil && state.turnPreviews.isEmpty,
                    "桌面浮窗失活后未释放预览窗与缓存")
        print("PASS CandidatePreview · layout, answer/thinking/pending states, new-chat skip, cache release and HUD isolation")
    }

    private func checkPreviewLayoutGeometry() throws {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let centered = CGRect(x: 420, y: 400, width: 480, height: 156)
        let right = CandidatePreviewLayout.place(anchor: centered, cardHeight: 148, screen: screen)
        try require(right.side == .trailing && right.cardRect.minX == centered.maxX + CandidatePreviewLayout.gap &&
                    right.cardRect.maxY == centered.maxY &&
                    right.panelFrame == right.cardRect.insetBy(dx: -CandidatePreviewLayout.shadowInset,
                                                               dy: -CandidatePreviewLayout.shadowInset),
                    "右侧预览定位或顶边对齐不准确 \(right)")

        let nearRightEdge = CGRect(x: 940, y: 400, width: 480, height: 156)
        let flipped = CandidatePreviewLayout.place(anchor: nearRightEdge, cardHeight: 148, screen: screen)
        try require(flipped.side == .leading && flipped.cardRect.maxX == nearRightEdge.minX - CandidatePreviewLayout.gap,
                    "贴近屏幕右边缘时未自动翻转到左侧 \(flipped)")

        let nearBottom = CGRect(x: 420, y: 60, width: 480, height: 40)
        let clamped = CandidatePreviewLayout.place(anchor: nearBottom, cardHeight: 160, screen: screen)
        try require(clamped.cardRect.minY == CandidatePreviewLayout.screenMargin,
                    "贴近屏幕底部时未向上钳位防裁切 \(clamped)")
    }

    private func savePreviewShot(_ view: NSView, _ directory: URL, _ name: String) throws {
        let rep = try Capture.raster(view)
        guard let data = rep.representation(using: .png, properties: [:]) else { throw Problem("无法保存预览截图 \(name)") }
        let url = directory.appending(path: name + ".png")
        try data.write(to: url, options: .atomic)
        print("\(name).png \(rep.pixelsWide) × \(rep.pixelsHigh)")
    }

    // Composite parent window and floating preview panel using their real relative screen layout for visual inspection.
    private func saveSideBySideShot(parent: NSWindow, parentView: NSView, preview: CandidatePreviewPanel,
                                    previewView: NSView, work: URL, name: String) throws {
        guard let listFrame = Capture.frame(parent, "agent-list") else { return }
        let parentRep = try Capture.raster(parentView)
        let previewRep = try Capture.raster(previewView)
        let inset = CandidatePreviewLayout.shadowInset
        let cardW = CandidatePreviewLayout.cardWidth
        let cardH = previewView.bounds.height - inset * 2
        let gap = CandidatePreviewLayout.gap
        let listScreenX = listFrame.minX
        let previewCardX = listScreenX + listFrame.width + gap
        let totalW = max(parentView.bounds.width, previewCardX + cardW + inset)
        let totalH = parentView.bounds.height
        let scale: CGFloat = 2
        guard let canvas = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(totalW * scale),
                                            pixelsHigh: Int(totalH * scale), bitsPerSample: 8, samplesPerPixel: 4,
                                            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                            bytesPerRow: 0, bitsPerPixel: 32),
              let ctx = NSGraphicsContext(bitmapImageRep: canvas) else { return }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ctx
        NSColor.white.setFill()
        CGRect(origin: .zero, size: CGSize(width: totalW * scale, height: totalH * scale)).fill()
        parentRep.draw(in: CGRect(x: 0, y: 0, width: parentView.bounds.width * scale, height: totalH * scale),
                       from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        let cardTopFromBottom = totalH - listFrame.minY
        let panelOriginY = (cardTopFromBottom - cardH - inset) * scale
        let panelOriginX = (previewCardX - inset) * scale
        previewRep.draw(in: CGRect(x: panelOriginX, y: panelOriginY,
                                   width: previewView.bounds.width * scale, height: previewView.bounds.height * scale),
                        from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: false, hints: nil)
        NSGraphicsContext.restoreGraphicsState()
        guard let data = canvas.representation(using: .png, properties: [:]) else { return }
        try data.write(to: work.appending(path: name + ".png"), options: .atomic)
        print("\(name).png \(canvas.pixelsWide) × \(canvas.pixelsHigh)")
    }
}
