import Foundation

package enum WorkClient: String, Codable, Sendable, CaseIterable {
    case antigravity, codex, claudeCode = "claude-code", dsh
    package var name: String {
        switch self {
        case .antigravity: "Antigravity"
        case .codex: "Codex"
        case .claudeCode: "Claude Code"
        case .dsh: "DSH"
        }
    }
}

package enum WorkState: String, Codable, Sendable, CaseIterable {
    case needsYou = "needs_you", blocked, working, paused, done
    package var label: String {
        switch self {
        case .needsYou: "等你拍板"
        case .blocked: "卡住了"
        case .working: "正在忙活"
        case .paused: "已暂停"
        case .done: "刚搞定"
        }
    }
    package var priority: Int { Self.allCases.firstIndex(of: self)! }
}

package enum WorkStage: String, Codable, Sendable, CaseIterable {
    case code, check, deploy, verify, ok, tokyo, ci, delivered, other

    private var details: (number: String, label: String, hint: String, alias: String?, progress: Int) {
        switch self {
        case .code: ("01", "设计开发", "调研、UI 与代码", "改代码", 15)
        case .check: ("02", "自检复审", "单测与独立复审", "本机轻检", 35)
        case .deploy: ("03", "部署上线", "测试站、装包与主站", "热修测试站", 50)
        case .verify: ("04", "实测验收", "录屏、实拍与核验", "验收录屏", 65)
        case .ok: ("05", "确认拍板", "等你确认", nil, 80)
        case .tokyo: ("06", "送审预检", "东京 5 项", "东京预检", 90)
        case .ci: ("07", "合入交付", "串行合入与发布", "ci合入", 95)
        case .delivered: ("08", "已交付", "今日已收工", "已收工", 100)
        case .other: ("外轨", "外轨", "汇报与日常事务", nil, 15)
        }
    }
    package var number: String { details.number }
    package var label: String { details.label }
    package var hint: String { details.hint }
    package var defaultProgress: Int { details.progress }

    package init?(input: String) {
        let key = input.filter { !$0.isWhitespace }.lowercased()
        guard let stage = Self.allCases.first(where: {
            key == $0.rawValue || key == $0.number || key == $0.label || key == $0.details.alias
        }) else { return nil }
        self = stage
    }

    // Older rows without a stored stage share the step vocabulary, not the writer's transition rules.
    package static func infer(step: String, state: WorkState?, previous: Self? = nil) -> Self {
        if let exact = Self(input: step), exact != .other, exact != .delivered { return exact }
        let text = step.filter { !$0.isWhitespace }.lowercased()
        if state == .needsYou && (text.contains("确认合入") || text.contains("验收拍板")) { return .ok }
        if text.contains("东京预检") || text.contains("送审预检") { return .tokyo }
        if ["验收", "实测", "录屏", "实拍", "核验"].contains(where: text.contains) { return .verify }
        if ["测试站", "热修", "部署", "上线", "主站", "装包"].contains(where: text.contains) { return .deploy }
        if text == "合入" || ["ci合入", "合入主干", "合入main", "mr合入", "合入代码", "合入交付", "云效ci", "ci合并", "发布"].contains(where: text.contains) { return .ci }
        if ["自检", "复审", "轻检", "单测", "类型检查", "本地编译", "本机编译"].contains(where: text.contains) { return .check }
        if ["调研", "方案", "设计", "开发", "改代码", "写代码", "编码实现"].contains(where: text.contains) ||
            step.range(of: #"(?i)(?<![a-z])ui(?![a-z])"#, options: .regularExpression) != nil { return .code }
        if state == .needsYou, let previous, previous != .other { return .ok }
        return previous ?? .other
    }
}

package enum StepOutcome: String, Codable, Sendable { case active, done, rejected, waiting }

package struct WorkSource: Codable, Equatable, Sendable {
    package let client: WorkClient
    package let conversation, title: String
    package init(_ client: WorkClient, _ conversation: String, title: String = "") {
        self.client = client
        self.conversation = conversation
        self.title = title
    }
    package var searchText: String { title.isEmpty ? conversation : title }
    package var canOpen: Bool {
        switch client {
        case .antigravity: !searchText.isEmpty
        case .codex: CodexLink(conversation) != nil
        case .claudeCode, .dsh: false
        }
    }
}

// Each entry describes the task at the time of the check-in. Later edits never
// change the text, author or state shown for an earlier day.
package struct WorkEvent: Codable, Equatable, Sendable, Identifiable {
    package var id: Int64 = 0
    package let taskID, title: String
    package internal(set) var project: String
    package let source: WorkSource
    package let date: Date
    package let state: WorkState
    package let stage: WorkStage
    package let step: String
    package let outcome: StepOutcome
    package let progress: Int
    package let note, ask, deliverable: String
    package let rework: Bool
    package let workspace, branch, mr: String
    package let media: [WorkMedia]

    package var headline: String { ask.isEmpty ? note : ask }
    package var client: WorkClient { source.client }
    package static func attention(_ a: Self, _ b: Self) -> Bool {
        if a.state != b.state { return a.state.priority < b.state.priority }
        if a.date != b.date { return a.date > b.date }
        return a.id > b.id
    }
}

extension WorkEvent: DecodableWithConfiguration {
    package typealias DecodingConfiguration = (taskID: String, stage: WorkStage)?

    package init(from decoder: Decoder) throws {
        try self.init(from: decoder, configuration: nil)
    }

    // Earlier JSON rows have no stage. Decode them in memory, including on a read-only connection.
    package init(from decoder: Decoder, configuration previous: DecodingConfiguration) throws {
        let row = try decoder.container(keyedBy: CodingKeys.self)
        id = try row.decode(Int64.self, forKey: .id)
        taskID = try row.decode(String.self, forKey: .taskID)
        project = try row.decode(String.self, forKey: .project)
        source = try row.decode(WorkSource.self, forKey: .source)
        title = WorkTitle.preferred(try row.decode(String.self, forKey: .title), conversationTitle: source.title)
        date = try row.decode(Date.self, forKey: .date)
        state = try row.decode(WorkState.self, forKey: .state)
        step = try row.decode(String.self, forKey: .step)
        let prior = previous?.taskID == taskID ? previous?.stage : nil
        if state == .done { stage = .delivered }
        else {
            stage = try row.decodeIfPresent(WorkStage.self, forKey: .stage)
                ?? WorkStage.infer(step: step, state: state, previous: prior)
        }
        outcome = try row.decode(StepOutcome.self, forKey: .outcome)
        let recorded = try row.decode(Int.self, forKey: .progress)
        progress = state == .done || recorded == 0 ? stage.defaultProgress : recorded
        note = try row.decode(String.self, forKey: .note)
        ask = try row.decode(String.self, forKey: .ask)
        deliverable = try row.decode(String.self, forKey: .deliverable)
        rework = try row.decode(Bool.self, forKey: .rework)
        workspace = try row.decode(String.self, forKey: .workspace)
        branch = try row.decode(String.self, forKey: .branch)
        mr = try row.decode(String.self, forKey: .mr)
        media = try row.decodeIfPresent([WorkMedia].self, forKey: .media) ?? []
    }
}

package struct WorkUpdate: Sendable {
    package var id, title, project, conversation, conversationTitle: String?
    package var client: WorkClient?
    package var state: WorkState?
    package var stage: WorkStage?
    package var step: String?
    package var outcome: StepOutcome?
    package var progress: Int?
    package var note, ask, deliverable, workspace, branch, mr: String?
    package var media = [WorkMedia]()
    var taskID: String { id ?? String(UUID().uuidString.prefix(8)).lowercased() }
    package var rework = false
    private let currentDirectory: URL?
    package init(currentDirectory: URL? = nil) { self.currentDirectory = currentDirectory }

    private func resolvedStage(after previous: WorkStage?, state: WorkState) -> WorkStage {
        if state == .done { return .delivered }
        if stage == .other { return .other }
        let next = stage ?? WorkStage.infer(step: step ?? "", state: state, previous: previous)
        if state == .needsYou { return next == .other ? .other : .ok }
        if let previous, previous == .tokyo || previous == .ci,
           !rework, outcome != .rejected, next != .ci { return previous }
        return next == .other ? previous ?? .other : next
    }

    var checkout: WorkProject.Checkout {
        WorkProject.Checkout(project, workspace: workspace, currentDirectory: currentDirectory)
    }

    package func event(after history: [WorkEvent], at date: Date, checkout: WorkProject.Checkout? = nil,
                       names: WorkProject.Names = .init()) throws -> WorkEvent {
        let checkout = checkout ?? self.checkout
        let last = history.last
        let author = conversation.flatMap { id in history.last { $0.source.conversation == id }?.client }
        let project = names.displayName(for: history.first?.project ?? checkout.project ?? "")
        guard !project.isEmpty, let rawTitle = title ?? last?.title,
              let client = client ?? author ?? last?.client else {
            throw Problem("第一次打卡请带上 --project、--title 和 --client。")
        }
        let old = history.last { $0.client == client && (conversation == nil || $0.source.conversation == conversation) }
        let source = WorkSource(client, conversation ?? old?.source.conversation ?? "",
                                title: conversationTitle ?? old?.source.title ?? "")
        let name = WorkTitle.preferred(rawTitle, conversationTitle: source.title, previous: last?.title)
        let state = state ?? (ask == nil ? last?.state ?? .working : .needsYou)
        if stage == .delivered && state != .done { throw Problem("请用 work done 收工，任务会自动归入 08 已交付。") }
        let stage = resolvedStage(after: last?.stage, state: state)
        let switched = workspace != nil && workspace != last?.workspace
        let newBranch = switched && !checkout.branch.isEmpty ? checkout.branch : nil
        let branch = branch ?? newBranch ?? history.last(where: { !$0.branch.isEmpty })?.branch ?? checkout.branch
        let stepName = step ?? (last?.stage == stage ? last?.step : nil) ?? (stage == .other ? "开工" : stage.label)
        let fallback = if let last, last.progress > 0 {
            last.stage == stage ? last.progress : max(last.progress, stage.defaultProgress)
        } else {
            stage.defaultProgress
        }
        let progress = state == .done ? 100 : progress ?? fallback
        guard (0...100).contains(progress) else { throw Problem("进度请填 0 到 100 的整数。") }
        let question = state == .needsYou ? ask ?? last?.ask ?? "" : ""
        let note = note ?? ask ?? deliverable ?? step ?? state.label
        let outcome = state == .done ? StepOutcome.done : outcome ?? (state == .working ? .active : .waiting)
        return WorkEvent(taskID: last?.taskID ?? taskID,
                         title: name, project: project, source: source, date: date, state: state,
                         stage: stage, step: stepName, outcome: outcome, progress: progress, note: note,
                         ask: question, deliverable: deliverable ?? "", rework: rework || outcome == .rejected,
                         workspace: workspace ?? last?.workspace ?? "", branch: branch,
                         mr: mr ?? last?.mr ?? "", media: media)
    }
}
