import Foundation

// Immutable v8 vocabulary is shared by migration and historical rows. Never consult the edited workflow here.
extension WorkflowConfig {
    package static let v8 = WorkflowConfig(stages: [
        .init(id: "code", name: "设计开发", hint: "调研、UI 与代码", aliases: ["改代码"], progress: 15),
        .init(id: "check", name: "自检复审", hint: "单测与独立复审", aliases: ["本机轻检"], progress: 35),
        .init(id: "deploy", name: "部署上线", hint: "测试站、装包与主站", aliases: ["热修测试站"], progress: 50),
        .init(id: "verify", name: "实测验收", hint: "录屏、实拍与核验", aliases: ["验收录屏"], progress: 65),
        .init(id: "ok", name: "确认拍板", hint: "等你确认", progress: 80, role: .approval),
        .init(id: "tokyo", name: "送审预检", hint: "东京 5 项", aliases: ["东京预检"], progress: 90, sticky: true),
        .init(id: "ci", name: "合入交付", hint: "串行合入与发布", aliases: ["CI 合入"], progress: 95, sticky: true),
        .init(id: "delivered", name: "已交付", hint: "今日已收工", aliases: ["已收工"], progress: 100, role: .terminal)
    ], outside: .init(id: "other", name: "外轨", hint: "汇报与日常事务", progress: 15), rules: [
        .init(to: "ok", state: .needsYou, contains: ["确认合入", "验收拍板"]),
        .init(to: "tokyo", contains: ["东京预检", "送审预检"]),
        .init(to: "verify", contains: ["验收", "实测", "录屏", "实拍", "核验"]),
        .init(to: "deploy", contains: ["测试站", "热修", "部署", "上线", "主站", "装包"]),
        .init(to: "ci", equals: ["合入"], contains: ["ci合入", "合入主干", "合入main", "mr合入", "合入代码",
                                                         "合入交付", "云效ci", "ci合并", "发布"]),
        .init(to: "check", contains: ["自检", "复审", "轻检", "单测", "类型检查", "本地编译", "本机编译"]),
        .init(to: "code", contains: ["调研", "方案", "设计", "开发", "改代码", "写代码", "编码实现"], words: ["ui"])
    ])
}

extension WorkEvent {
    package struct DecodingConfiguration {
        var terminal: WorkStage?
        var legacyProgress = false
        var previous: (taskID: String, stage: WorkStage)?

        func stage(_ stored: WorkStage?, taskID: String, step: String, state: WorkState) -> WorkStage {
            if state == .done {
                if let terminal { return terminal }
                // Standalone JSON has no workflow. Preserve terminal IDs outside the v8 vocabulary.
                if let stored, WorkflowConfig.v8.definition(stored) == nil { return stored }
                return .delivered
            }
            let prior = previous?.taskID == taskID ? previous?.stage : nil
            return stored ?? WorkflowConfig.v8.infer(step, state, prior)
        }
    }
}
