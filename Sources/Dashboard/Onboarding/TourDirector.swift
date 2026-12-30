import SwiftUI
import Instrument

struct TourBeat {
    enum Event {
        case opening, folders, addFolder, dismissScope, listen, type, send, arrival
        case hover, leaveChart, month, clients, grid, finding, handle, environment, manage
        case inspect, enlarge, shrink, dismissDrawer, projects, harness, advanced, stages
    }
    let time: Double
    let event: Event
    let cue: TourCue?
    let subtitle: String
    let clicks: Bool

    init(_ time: Double, _ event: Event, _ cue: TourCue?, _ subtitle: String, click: Bool = true) {
        self.time = time
        self.event = event
        self.cue = cue
        self.subtitle = subtitle
        clicks = click && cue != nil
    }
}

struct TourDirector {
    let beats: [TourBeat]
    let duration: Double
    let still: Double

    init(_ target: TourTarget) {
        switch target {
        case .agent:
            duration = 8.3
            still = 5.4
            beats = [
                .init(0, .opening, nil, "先选好允许查找对话的目录。"),
                .init(0.75, .folders, .scope, "在路由范围里，直接添加目录、启停项目或改备注。"),
                .init(1.45, .addFolder, .addFolder, "在路由范围里，直接添加目录、启停项目或改备注。", click: false),
                .init(2.3, .dismissScope, .scope, "点一下精灵，说出想做的事。"),
                .init(3.1, .listen, .hero, "也可以用右上角的快捷键开始和结束口述。"),
                .init(4.05, .type, nil, "核对识别出的项目和对话，再发送任务。"),
                .init(5.85, .send, .send, "发给 Antigravity，在流水线里跟进。"),
                .init(6.75, .arrival, nil, "任务已进入交付流水线。")
            ]
        case .token:
            duration = 7.5
            still = 0
            beats = [
                .init(0, .opening, nil, "查看 350 天的用量、缓存命中率和估算费用。"),
                .init(1.2, .hover, .chart, "沿趋势图移动指针，查看每天的用量。", click: false),
                .init(3, .leaveChart, nil, "按时间范围对比模型的消耗。"),
                .init(3.85, .month, .month, "最近 30 天，合计处理了 604.62 亿 Token。"),
                .init(5.55, .clients, .clients, "切到「按客户端」，看每个工具用了多少。")
            ]
        case .board:
            duration = 8.1
            still = 1.7
            beats = [
                .init(0, .opening, nil, "聚焦一条发现，看影响、关键指标和建议。"),
                .init(1.1, .grid, .grid, "切到画布，按状态筛选。按 G 也能切换。"),
                .init(2.6, .finding, .finding, "点一张卡，核对接收任务的项目和对话。"),
                .init(4, .handle, .handle, "开始处理后，回到卡片就能跟进进度。"),
                .init(5.35, .environment, .environment, "从环境菜单直接管理监控范围。"),
                .init(6.1, .manage, .manage, "环境、补采和巡检时间都在看板里调整。")
            ]
        case .pipeline:
            duration = 7.65
            still = 1.8
            beats = [
                .init(0, .opening, nil, "不同工具接力处理的任务，共用一条进度记录。"),
                .init(1.2, .inspect, .review, "打开待确认任务，查看每一步是谁做的。"),
                .init(2.75, .enlarge, .proof, "点开验收截图，看看实际效果。"),
                .init(4.1, .shrink, .closeProof, "看完再决定是否交付。"),
                .init(4.95, .dismissDrawer, .closeDrawer, "回到流水线，按项目查看。"),
                .init(5.95, .projects, .projects, "项目车间把同一项目的任务放在一起。")
            ]
        case .settings:
            duration = 7.7
            still = 3.5
            beats = [
                .init(0, .opening, nil, "在系统设置里统一选择引擎和协作方式。"),
                .init(1.15, .harness, .harness, "选择 DeepSeek Harness，查看默认启动命令。"),
                .init(2.85, .advanced, .overrides, "问答、路由、口述和摘要也能分别指定引擎。"),
                .init(5, .stages, .stages, "全局交付阶段在这里改，路由和监控回到各自页面调整。")
            ]
        }
    }
}
