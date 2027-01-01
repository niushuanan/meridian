import Foundation
import Instrument
import WorkbenchCore

@MainActor enum MCPTools {
    private static let text: Record = ["type": "string"]
    private static let number: Record = ["type": "integer"]
    private static let flag: Record = ["type": "boolean"]
    private static func one(_ list: [String]) -> Record { ["type": "string", "enum": list] }

    private static func fields(_ properties: Record, _ required: [String] = []) -> Record {
        ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
    }

    static func catalog(router: Bool = false, collaboration: Bool = false) -> [Record] {
        var list = [Record]()
        func add(_ name: String, _ description: String, _ properties: Record = [:],
                 _ required: [String] = [], read: Bool = true) {
            list.append(["name": "meridian_" + name, "description": description,
                         "inputSchema": fields(properties, required), "annotations": ["readOnlyHint": read]])
        }
        if collaboration {
            add("agents", "查询本次可委派的 Agent 和权限上限。长结果用 offset 续读。", ["offset": number])
            add("delegate", "委派独立子任务，重试沿用同一 key。默认只读并共享工作区，workspace 可指定已绑定工作树。",
                ["agentId": text, "key": text, "instruction": text, "access": one(["verify", "confirm", "full"]),
                 "mode": one(["async", "wait"]), "timeoutMs": number, "workspace": text],
                ["agentId", "key", "instruction"], read: false)
            add("run_status", "查询本轮或直接子任务。读取终态即确认收到。用 itemId 反查交接省略项，用 offset 续读长结果。",
                ["id": text, "itemId": text, "offset": number], read: false)
            let strings: Record = ["type": "array", "items": text]
            add("submit_result", "提交本次结论，无成果传空列表。驳回时请写明原因或问题清单。",
                ["verdict": one(["pass", "reject", "needs_human"]), "summary": text, "deliverables": strings,
                 "rejectionReason": text, "findings": strings], ["verdict", "summary", "deliverables"], read: false)
            return list
        }
        let config = WorkbenchConfig.current
        let workflow = config.workflow
        let stages = workflow.all.map(\.stage)
        let numbers = workflow.stages.indices.map { String(format: "%02d", $0 + 1) }
        add("work_list", "默认列出活跃任务。支持按项目、状态、交付环节或编号筛选。查已交付可用 state=done。",
            ["project": text, "state": one(WorkState.allCases.map(\.rawValue)), "stage": one(stages.map(\.rawValue) + numbers)])
        add("work_inspect", "按任务 ID 看各端接力、提问与交付记录。", ["id": text], ["id"])
        if router {
            let client = one(RouterScope.clients.map(\.rawValue))
            add("probe_workspace", "在启用目录里查一段原文、报错码或代码符号。query 只填一个短词，省略 folder 可跨项目核对。",
                ["query": text, "folder": text], ["query"])
            add("search_rooms", "用主题或项目别称搜索启用目录的对话和画像。只返回与查询相关的摘要和历史改选参考。",
                ["query": text, "client": client, "limit": number], ["query"])
            add("search_context", "按对话主题、关键词或文件夹查找桌面对话和项目。只返回本机真实目标。",
                ["query": text, "client": client, "limit": number], ["query"])
            add("read_transcript", "读取指定桌面对话最近几轮脱敏问答，默认 6 轮。",
                ["client": client, "conversationId": text, "lastN": number], ["client", "conversationId"])
            return list
        }
        add("digest", "按打卡记录汇总工作。默认今天，可选自然周、月、偏移量或最近几小时。",
            ["period": one(["day", "week", "month"]), "offset": number, "hours": oneHours, "project": text])
        add("token_stats", "查询处理量、净新增、标价、模型、客户端、每日用量及预测。可给出起止日期 YYYY-MM-DD。",
            ["range": one(["today", "7d", "30d", "all"]), "client": text, "model": text, "start": text, "end": text])
        add("accounts_status", "查看官方账号、中转站、可用额度及更新时间、切号策略。指定 thread 可核查是否限额。", ["thread": text])
        add("memory_snapshot", "读取当前物理内存、压力、交换空间与占用最高的进程组。", ["top": number])
        add("account_switch", "按账号 ID 安全切换，不强退 Codex。切入中转站需明确确认使用新线程。",
            ["id": text, "confirmNewThread": flag, "later": flag], ["id"], read: false)
        if config.agents.contains(where: { $0.enabled && $0.adapter == .codex }) {
            add("codex_threads", "按项目查找本机 Codex 线程，返回线程 ID、最近更新时间和会话标题。", ["project": text, "limit": number])
            add("codex_relay", "read 默认返回最近 16 条消息，allMessages 为 true 时读取全部问答。steer 引导，resume 只续跑空闲线程，new 在指定项目新开。执行前核对目标和文案。按 delivered、queued_in_ui 和 via 报告投递状态，排队不能当作已引导。",
                ["action": one(["read", "steer", "resume", "new"]), "thread": text, "project": text, "message": text,
                 "allMessages": flag, "mode": one(["plan", "execute"])], ["action"], read: false)
        }
        add("open_surface", "打开 Meridian 页面。pipeline 可指定任务 id，digest 可指定 period、offset 或 hours。",
            ["surface": one(Args.commands["open"] ?? []),
             "id": text, "period": one(["day", "week", "month"]), "offset": number,
             "hours": oneHours, "project": text],
            ["surface"], read: false)
        return list
    }

    private static var oneHours: Record { ["type": "integer", "enum": DigestWindow.supportedHours] }
}
