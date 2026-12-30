import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension HarnessChecks {
    // Optional 16 kHz PCM clip: change the refund button to blue and keep orders green.
    func exerciseRouter(wav: String?) async throws {
        let bridge = HarnessBridge(home: home)
        let router = QuickRouter(bridge: bridge)
        let project = "/Example/演示商店", group = "store-preview"
        let existing = RouterCandidate(client: .antigravity, folderPath: project, projectId: group,
                                      conversationId: "shipping", lastUserQuestion: "列出缺货商品的物流状态")
        let codex = RouterCandidate(client: .codex, folderPath: project, conversationId: "palette",
                                   lastUserQuestion: "只查一遍列表配色，保留之前的对比度")
        let fresh = RouterCandidate(client: .antigravity, folderPath: project, projectId: group)
        let snapshot = ContextSnapshot(candidates: [existing, codex, fresh])
        let speech = "演示商店开一个新对话开发退款页。把按钮改成红色，嗯不对，蓝色。订单页保留绿色。"
        do {
            await router.prepare(snapshot: snapshot)
            try await Task.sleep(for: .seconds(5))
            let start = ContinuousClock.now
            var first: Duration?
            async let plan = router.route(speech, snapshot: snapshot)
            async let text = router.polish(speech, snapshot: snapshot) { _ in
                if first == nil { first = start.duration(to: .now) }
            }
            let (result, draft) = await (plan, text)
            let elapsed = start.duration(to: .now)
            try require(!result.title.isEmpty && result.candidates.count == 3 && result.candidates.first == fresh,
                        "没有选中新对话或路由未返回。耗时 \(elapsed)")
            try require(first != nil && draft.contains("蓝") && draft.contains("绿") && !draft.contains("红"),
                        "改口或保留要求有误。")
            log("PASS 双路 · 新项目选择、3 个候选、改口和原色保留。首字 \(first!)，全部 \(elapsed)")
            let more = "继续 Codex 刚才列表配色的对话，只给出方案。"
            let follow = await router.route(more, snapshot: snapshot)
            try require(!follow.title.isEmpty && follow.candidates.first == codex && follow.mode == "plan",
                        "未能定位点名的 Codex 线程或保留方案限定。")
            log("PASS 续问 · 已定位明确指定的 Codex 对话并选择计划模式")
            let change = await router.route(more + "\n更正，直接修改代码。", snapshot: snapshot)
            try require(!change.title.isEmpty && change.candidates.first == codex && change.mode == "execute",
                        "修改后的指令仍沿用旧的执行建议。")
            log("PASS 改写 · 在同一条 Codex 对话中按最终指令更新执行模式")
            if let wav {
                let clip = try Data(contentsOf: URL(fileURLWithPath: wav))
                let audio = VoiceAudio(data: clip, format: .wav, duration: Double(max(0, clip.count - 44)) / 32_000)
                let phrase = await router.polish("", snapshot: snapshot, audio: audio)
                try require(["退款", "订单", "蓝", "绿"].allSatisfy(phrase.contains), "音频识别没有保留两个页面及指定颜色。")
                log("PASS WAV · 纯音频输入保留两个页面与各自颜色")
            }
        } catch {
            await bridge.shutdown()
            throw error
        }
        await bridge.shutdown()
    }
}
