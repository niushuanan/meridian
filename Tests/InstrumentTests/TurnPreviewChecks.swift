import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testTurnPreview() throws {
        let sample = ContextFixture()
        defer { try? FileManager.default.removeItem(at: sample.profile) }
        try sample.prepare()
        let probe = ContextProbe(profile: sample.profile)

        // New conversation never performs disk I/O or returns turn history.
        let fresh = RouterCandidate(client: .antigravity, folderPath: sample.folder.path)
        equal(probe.latestTurn(for: fresh), nil)

        // 1. Antigravity: official final answer after 380KB tool output, stripping wrapper and secrets.
        let agAnswer = probe.latestTurn(for: RouterCandidate(client: .antigravity, folderPath: sample.folder.path, conversationId: sample.ag))
        equal(agAnswer, ConversationTurnPreview(question: "扫码 失败", reply: "已修复 〔已隐藏〕", replyKind: .answer))

        func writeAG(_ id: String, _ lines: String) throws {
            let file = sample.profile.appending(path: ".gemini/antigravity/brain/\(id)/.system_generated/logs/transcript.jsonl")
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(lines.utf8).write(to: file)
        }

        // 2. Antigravity: progress reply when tool_calls are active and no final answer yet.
        let agProgressID = UUID().uuidString.lowercased()
        try writeAG(agProgressID, """
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"旧问题"}
            {"type":"PLANNER_RESPONSE","content":"旧答案"}
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"检查菜单栏图标为什么模糊"}
            {"type":"PLANNER_RESPONSE","content":"正在核对 2x 矢量资源与缩放逻辑","thinking":"Reading BrandArt.swift","tool_calls":[{"name":"read_file"}]}

            """)
        let agProgress = probe.latestTurn(for: RouterCandidate(client: .antigravity, folderPath: sample.folder.path, conversationId: agProgressID))
        equal(agProgress, ConversationTurnPreview(question: "检查菜单栏图标为什么模糊", reply: "正在核对 2x 矢量资源与缩放逻辑", replyKind: .progress))

        // 3. Antigravity: thinking fallback when latest turn only has reasoning and no visible content yet.
        let agThinkID = UUID().uuidString.lowercased()
        try writeAG(agThinkID, """
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"上一轮问题"}
            {"type":"PLANNER_RESPONSE","content":"上一轮完整回复，绝对不能串台"}
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"<USER_REQUEST>把候选列表悬停预览做到右侧</USER_REQUEST>"}
            {"type":"PLANNER_RESPONSE","content":"","thinking":"先核对 AgentHudPanel 的 560pt 宽度限制和附着子窗坐标系","tool_calls":[{"name":"read_file"}]}
            {"type":"GENERIC","content":"\(String(repeating: "z", count: 120_000))"}

            """)
        let agThink = probe.latestTurn(for: RouterCandidate(client: .antigravity, folderPath: sample.folder.path, conversationId: agThinkID))
        equal(agThink, ConversationTurnPreview(question: "把候选列表悬停预览做到右侧",
                                               reply: "先核对 AgentHudPanel 的 560pt 宽度限制和附着子窗坐标系",
                                               replyKind: .thinking))

        // 4. Antigravity: pending state when user asked a new question with no reply or thinking yet.
        let agPendingID = UUID().uuidString.lowercased()
        try writeAG(agPendingID, """
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"第一轮"}
            {"type":"PLANNER_RESPONSE","content":"第一轮已答完"}
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"刚刚发出的新需求，对方还没开始回复"}
            {"type":"GENERIC","content":"queued"}

            """)
        let agPending = probe.latestTurn(for: RouterCandidate(client: .antigravity, folderPath: sample.folder.path, conversationId: agPendingID))
        equal(agPending, ConversationTurnPreview(question: "刚刚发出的新需求，对方还没开始回复", reply: "", replyKind: .pending))

        // 5. Codex SQLite: final answer skips system wrapper prompts and beats earlier commentary.
        let codexFinal = probe.latestTurn(for: RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: sample.codex))
        equal(codexFinal, ConversationTurnPreview(question: "调低 延时", reply: "已调整", replyKind: .answer))

        // 6. Codex SQLite: commentary progress, reasoning fallback, and pending states.
        let codexProgressID = UUID().uuidString.lowercased()
        let codexThinkID = UUID().uuidString.lowercased()
        let codexPendingID = UUID().uuidString.lowercased()
        try sample.database(".codex/thread_history_1.sqlite", """
            INSERT INTO thread_items VALUES
              ('\(codexProgressID)','userMessage',1,'{"content":[{"text":"旧轮次"}]}'),
              ('\(codexProgressID)','agentMessage',2,'{"phase":"final_answer","text":"旧轮次终稿"}'),
              ('\(codexProgressID)','userMessage',3,'{"content":[{"text":"把打包脚本并行化"}]}'),
              ('\(codexProgressID)','agentMessage',4,'{"phase":"commentary","text":"正在跑并行 LTO 链接计时"}'),
              ('\(codexThinkID)','userMessage',1,'{"content":[{"text":"排查滚动条闪烁"}]}'),
              ('\(codexThinkID)','reasoning',2,'{"summary":["检查 NSScrollView 偏移与动画周期"],"content":[]}'),
              ('\(codexPendingID)','userMessage',1,'{"content":[{"text":"上一题"}]}'),
              ('\(codexPendingID)','agentMessage',2,'{"phase":"final_answer","text":"上一题答案"}'),
              ('\(codexPendingID)','userMessage',3,'{"content":[{"text":"刚发的新追问"}]}');
            """)
        equal(probe.latestTurn(for: RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: codexProgressID)),
              ConversationTurnPreview(question: "把打包脚本并行化", reply: "正在跑并行 LTO 链接计时", replyKind: .progress))
        equal(probe.latestTurn(for: RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: codexThinkID)),
              ConversationTurnPreview(question: "排查滚动条闪烁", reply: "检查 NSScrollView 偏移与动画周期", replyKind: .thinking))
        equal(probe.latestTurn(for: RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: codexPendingID)),
              ConversationTurnPreview(question: "刚发的新追问", reply: "", replyKind: .pending))

        // 7. Codex rollout JSONL fallback when thread is not yet in thread_history_1.sqlite.
        let rolloutID = UUID().uuidString.lowercased()
        let rolloutFile = sample.profile.appending(path: ".codex/sessions/2026/12/31/rollout-\(rolloutID).jsonl")
        try FileManager.default.createDirectory(at: rolloutFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("""
            {"type":"event_msg","payload":{"type":"user_message","message":"优化冷启动内存"}}
            {"type":"response_item","payload":{"type":"message","role":"assistant","phase":"commentary","content":[{"text":"先采样物理占用"}]}}
            {"type":"response_item","payload":{"type":"message","role":"assistant","phase":"final_answer","content":[{"text":"已改为按需加载并释放缓存"}]}}

            """.utf8).write(to: rolloutFile)
        try sample.database(".codex/state_5.sqlite", """
            INSERT INTO threads(id,title,rollout_path) VALUES('\(rolloutID)','冷启动','\(rolloutFile.path)');
            """)
        equal(probe.latestTurn(for: RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: rolloutID)),
              ConversationTurnPreview(question: "优化冷启动内存", reply: "已改为按需加载并释放缓存", replyKind: .answer))

        // 8. Codex long tool run with 30 trailing empty reasoning rows still preserves commentary progress.
        let codexLongRunID = UUID().uuidString.lowercased()
        let emptyReasonings = (5...34).map { ordinal in
            "('\(codexLongRunID)','reasoning',\(ordinal),'{\"summary\":[],\"content\":[]}')"
        }.joined(separator: ",")
        try sample.database(".codex/thread_history_1.sqlite", """
            INSERT INTO thread_items VALUES
              ('\(codexLongRunID)','userMessage',1,'{"content":[{"text":"排查线上超时"}]}'),
              ('\(codexLongRunID)','agentMessage',4,'{"phase":"commentary","text":"正在核对网关连接池配置"}'),
              \(emptyReasonings);
            """)
        equal(probe.latestTurn(for: RouterCandidate(client: .codex, folderPath: sample.folder.path, conversationId: codexLongRunID)),
              ConversationTurnPreview(question: "排查线上超时", reply: "正在核对网关连接池配置", replyKind: .progress))

        // 9. Custom agent ID inheriting codex adapter resolves history through adapter routing.
        let store = ConfigStore(profile: sample.profile)
        var customConfig = try store.load()
        customConfig.agents.append(AgentProfile(id: "codex-work", name: "Codex Work", adapter: .codex))
        try store.save(customConfig)
        let customProbe = ContextProbe(profile: sample.profile)
        equal(customProbe.latestTurn(for: RouterCandidate(client: WorkClient(rawValue: "codex-work"),
                                                          folderPath: sample.folder.path, conversationId: sample.codex)),
              ConversationTurnPreview(question: "调低 延时", reply: "已调整", replyKind: .answer))

        // 10. Long-text clamping and zero disk writes guarantee.
        let longID = UUID().uuidString.lowercased()
        let longQ = String(repeating: "问题片段", count: 200)
        let longA = String(repeating: "回答正文", count: 300)
        try writeAG(longID, """
            {"type":"USER_INPUT","source":"USER_EXPLICIT","content":"\(longQ)"}
            {"type":"PLANNER_RESPONSE","content":"\(longA)"}

            """)
        func diskSnapshot() -> [String] {
            let enumerator = FileManager.default.enumerator(at: sample.profile, includingPropertiesForKeys: [.fileSizeKey])
            var entries = [String]()
            while let url = enumerator?.nextObject() as? URL {
                let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
                entries.append("\(url.path):\(size)")
            }
            return entries.sorted()
        }
        let before = diskSnapshot()
        let longTurn = probe.latestTurn(for: RouterCandidate(client: .antigravity, folderPath: sample.folder.path, conversationId: longID))
        let after = diskSnapshot()
        equal(before, after)
        try require((longTurn?.question.count ?? 0) == 220 && (longTurn?.reply.count ?? 0) == 340,
                    "超长问答未按低内存字符上限截断")
        print("PASS TurnPreview · AG/Codex answers, progress, thinking, pending, rollout fallback, clamping and zero disk writes")
    }
}
