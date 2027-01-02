import Foundation
import Instrument
import WorkbenchCore

@MainActor enum MCPTools {
    static let text: Record = ["type": "string"]
    static let number: Record = ["type": "integer"]
    static let flag: Record = ["type": "boolean"]
    static func one(_ list: [String]) -> Record { ["type": "string", "enum": list] }

    static func fields(_ properties: Record, _ required: [String] = []) -> Record {
        ["type": "object", "properties": properties, "required": required, "additionalProperties": false]
    }

    static func props(_ spec: String, extra: Record = [:]) -> Record {
        var out = extra
        for entry in spec.split(separator: ",") {
            let parts = entry.split(separator: ":", maxSplits: 1)
            let key = String(parts[0]), kind = parts.count > 1 ? String(parts[1]) : "s"
            switch kind {
            case "n": out[key] = number
            case "b": out[key] = flag
            case "a": out[key] = ["type": "array", "items": text] as Record
            case _ where kind.hasPrefix("e:"): out[key] = one(kind.dropFirst(2).split(separator: "|").map(String.init))
            default: out[key] = text
            }
        }
        return out
    }

    static func tool(_ name: String, _ description: String, _ properties: Record = [:],
                     _ required: [String] = [], read: Bool = true) -> Record {
        ["name": "meridian_" + name, "description": description,
         "inputSchema": fields(properties, required), "annotations": ["readOnlyHint": read]]
    }

    static func sharedReadTools(includeProbe: Bool) -> [Record] {
        let workflow = WorkbenchConfig.current.workflow
        let stages = workflow.all.map(\.stage.rawValue) + workflow.stages.indices.map { String(format: "%02d", $0 + 1) }
        var list = [
            tool("work_list", "默认列出活跃任务。支持按项目、状态、交付环节或编号筛选。查已交付可用 state=done。",
                 props("project", extra: ["state": one(WorkState.allCases.map(\.rawValue)), "stage": one(stages)])),
            tool("work_inspect", "按任务 ID 看各端接力、提问与交付记录。", props("id"), ["id"]),
            tool("digest", "按打卡记录汇总工作。默认今天，可选自然周、月、偏移量或最近几小时。",
                 props("period:e:day|week|month,offset:n,project", extra: ["hours": oneHours])),
            tool("token_stats", "查询处理量、净新增、标价、模型、客户端、每日用量及预测。可给出起止日期 YYYY-MM-DD。",
                 props("range:e:today|7d|30d|all,client,model,start,end")),
            tool("accounts_status", "查看官方账号、中转站、可用额度及更新时间、切号策略。指定 thread 可核查是否限额。", props("thread")),
            tool("memory_snapshot", "读取当前物理内存、压力、交换空间与占用最高的进程组。", props("top:n"))
        ]
        if includeProbe {
            list.append(tool("probe_workspace", "在启用目录里查一段原文、报错码或代码符号。query 只填一个短词，省略 folder 可跨项目核对。",
                             props("query,folder"), ["query"]))
        }
        return list
    }

    static func catalog(router: Bool = false, collaboration: Bool = false, coordinator: Bool = false) -> [Record] {
        if coordinator { return CoordinatorMCP.tools() }
        var list = [Record]()
        func add(_ name: String, _ desc: String, _ spec: String, _ extra: Record = [:], _ req: [String] = [], read: Bool = true) {
            list.append(tool(name, desc, props(spec, extra: extra), req, read: read))
        }
        if collaboration {
            add("agents", "查询本次可委派的 Agent 和权限上限。长结果用 offset 续读。", "offset:n")
            add("delegate", "委派独立子任务，重试沿用同一 key。默认只读并共享工作区，workspace 可指定已绑定工作树。",
                "agentId,key,instruction,access:e:verify|confirm|full,mode:e:async|wait,timeoutMs:n,workspace",
                [:], ["agentId", "key", "instruction"], read: false)
            add("run_status", "查询本轮或直接子任务。读取终态即确认收到。用 itemId 反查交接省略项，用 offset 续读长结果。",
                "id,itemId,offset:n", read: false)
            add("submit_result", "提交本次结论，无成果传空列表。驳回时请写明原因或问题清单。",
                "verdict:e:pass|reject|needs_human,summary,deliverables:a,rejectionReason,findings:a",
                [:], ["verdict", "summary", "deliverables"], read: false)
            return list
        }
        let shared = sharedReadTools(includeProbe: router)
        if router {
            let client: Record = ["client": one(RouterScope.clients.map(\.rawValue))]
            list.append(contentsOf: [shared[0], shared[1], shared[6]])
            add("search_rooms", "用主题或项目别称搜索启用目录的对话和画像。只返回与查询相关的摘要和历史改选参考。", "query,limit:n", client, ["query"])
            add("search_context", "按对话主题、关键词或文件夹查找桌面对话和项目。只返回本机真实目标。", "query,limit:n", client, ["query"])
            add("read_transcript", "读取指定桌面对话最近几轮脱敏问答，默认 6 轮。", "conversationId,lastN:n", client, ["client", "conversationId"])
            return list
        }
        list.append(contentsOf: shared)
        add("account_switch", "按账号 ID 安全切换，不强退 Codex。切入中转站需明确确认使用新线程。",
            "id,confirmNewThread:b,later:b", [:], ["id"], read: false)
        if WorkbenchConfig.current.agents.contains(where: { $0.enabled && $0.adapter == .codex }) {
            add("codex_threads", "按项目查找本机 Codex 线程，返回线程 ID、最近更新时间和会话标题。", "project,limit:n")
            add("codex_relay", "read 默认返回最近 16 条消息，allMessages 为 true 时读取全部问答。steer 引导，resume 只续跑空闲线程，new 在指定项目新开。执行前核对目标和文案。按 delivered、queued_in_ui 和 via 报告投递状态，排队不能当作已引导。",
                "action:e:read|steer|resume|new,thread,project,message,allMessages:b,mode:e:plan|execute", [:], ["action"], read: false)
        }
        add("open_surface", "打开 Meridian 页面。pipeline 可指定任务 id，digest 可指定 period、offset 或 hours。",
            "id,period:e:day|week|month,offset:n,project",
            ["surface": one(Args.commands["open"] ?? []), "hours": oneHours], ["surface"], read: false)
        return list
    }

    private static var oneHours: Record { ["type": "integer", "enum": DigestWindow.supportedHours] }
}
