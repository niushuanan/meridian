import Foundation
import Instrument
import WorkbenchCore

enum BoardSample {
    static let environments = ["Limix 主站", "Linlee 客户机"]

    static let schedule = BoardScheduleState(hour: 2, minute: 15, timeZone: "Asia/Shanghai", slots: [
        .init(id: "sync", name: "主干同步", hour: 1, minute: 30, timeZone: "Asia/Shanghai"),
        .init(id: "cleanup", name: "磁盘清理", hour: 5, minute: 30, timeZone: "Asia/Shanghai")
    ])

    static func snapshot(now: Date, latest: [WorkEvent]) -> BoardSnapshot {
        let today = BoardClock.dayKey(now)
        let morning = (BoardClock.date(from: today) ?? now).addingTimeInterval(-7 * 3600 - 12 * 60)
        let main = environments[0], client = environments[1]
        var pins = [
            BoardPin(id: "covers", day: today, environment: main, kind: .error,
                     title: "客户展示页的封面权限异常，整页图片加载失败", summary: "封面权限 0600 → 请求返回 403",
                     metrics: [.init("112 次", "403"), .init("3,420 张", "封面")],
                     evidence: "展示页能打开，但封面都变成了空白。静态服务读取新封面时被拒绝。",
                     origin: "导入脚本保留了临时文件的权限，只有导入进程能看图。",
                     proposal: "发布时授予静态服务只读权限 → 检查封面能否加载",
                     rawSample: "GET /covers/sample.png 403 Forbidden", severity: .p0,
                     steps: ["修正封面导入时的默认读权限", "抽查历史封面，补齐静态服务的只读权限", "用展示页核对首屏与翻页后的图片"],
                     prodAction: "只调整主站封面目录中受影响文件的读取权限。抽查失败立即恢复原权限，停止批量修改。",
                     route: BoardRoutePlan(workspace: "Limix", conversationID: "covers-review", conversationTitle: "展示页图片加载")),
            BoardPin(id: "polling", day: today, environment: main, kind: .perf,
                     title: "对话页每 1.8 秒轮询一次，占了近半流量",
                     summary: "每 1.8 秒拉取 → 39 个会话空转 → 占 47.7% 流量",
                     metrics: [.init("47.7%", "流量"), .init("1.8s", "轮询"), .init("35,316 次", "请求")],
                     evidence: "39 个会话持续请求任务进度，切到后台后仍在轮询。",
                     origin: "接入进度条时另开了定时请求，没有复用主会话的事件流。",
                     proposal: "复用主会话事件流 → 后台暂停更新 → 返回时同步进度",
                     rawSample: "GET /tasks/progress 200 18ms\nGET /tasks/progress 200 21ms"),
            BoardPin(id: "tunnel", day: today, environment: client, kind: .error,
                     title: "同步隧道连接失败，客户端反复重启", summary: "326 次重启 · 42 次失败",
                     evidence: "目标地址变更后，旧连接持续失败。", proposal: "更新连接配置 → 验证同步恢复", severity: .p0,
                     route: BoardRoutePlan(workspace: "Linlee", collab: .agSolo)),
            BoardPin(id: "storage", day: today, environment: main, kind: .perf,
                     title: "根盘占用 95%，发布脚本漏清旧镜像", summary: "仅剩 5.2 GB · 48.6 GB 可回收",
                     evidence: "连续发布后，旧版本仍占用磁盘。", proposal: "保留回退版本 → 清理无引用镜像"),
            BoardPin(id: "review", day: today, environment: main, kind: .perf,
                     title: "每日点评连续触发 120 秒超时", summary: "120s 超时",
                     evidence: "汇总查询等待时间过长，点评来不及生成。", proposal: "先汇总数据 → 分批生成点评",
                     status: .active, linkedTaskID: "work-1", conversationID: "review-thread"),
            BoardPin(id: "waiting", day: today, environment: main, kind: .ux,
                     title: "跨店汇总超过 8 秒，页面没有进度提示", summary: "42 次卡顿 · 14 次重复提交",
                     evidence: "汇总期间页面没有变化，用户以为点击没生效。", proposal: "在消息内显示当前步骤", severity: .p2),
            BoardPin(id: "import", day: BoardClock.shifted(today, by: -2), environment: client, kind: .ux,
                     title: "批量导入门店资料失败后，页面只显示未通过校验，店长找不到需要修改的具体行和字段",
                     summary: "19 次重复导入", proposal: "定位到首条错误记录"),
            BoardPin(id: "resolved", day: BoardClock.shifted(today, by: -2), environment: main, kind: .perf,
                     title: "导出时重复请求同一批库存", status: .done, linkedTaskID: "export", conversationID: "export-thread",
                     verificationNote: "今日抽查的导出请求均只执行一次。", verifiedDay: today),
            BoardPin(id: "avoided", day: BoardClock.shifted(today, by: -2), environment: main, kind: .ux,
                     title: "增加独立二级侧栏", status: .declined, declinedReason: "沿用现有目录，少占一列空间")
        ]
        for i in pins.indices { pins[i].createdAt = morning.addingTimeInterval(Double(i)) }
        let run = BoardRun(id: "morning", day: today, environments: environments, windows: ["昨天全天"],
                           status: "done", pinCount: 6, startedAt: morning, finishedAt: morning)
        let prior = morning.addingTimeInterval(-86400)
        let quiet = BoardRun(id: "quiet", day: BoardClock.dayKey(prior), environments: [main], windows: ["昨天全天"],
                             status: "done", startedAt: prior, finishedAt: prior)
        return BoardSnapshot(pins: pins, runs: [run, quiet], latest: latest, configuredEnvironments: environments, now: now)
    }
}
