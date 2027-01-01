import Foundation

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
        let agent = client.profile ?? WorkClient.builtins.first { $0.client == client }
        guard let agent, agent.enabled else { return false }
        if !agent.launchCommand.isEmpty { return !conversation.isEmpty }
        return switch agent.adapter {
        case .antigravity: !searchText.isEmpty
        case .codex: CodexLink(conversation) != nil
        default: false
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
    package fileprivate(set) var state: WorkState
    package fileprivate(set) var stage: WorkStage
    package let step: String
    package let outcome: StepOutcome
    package let progress: Int
    package let note: String
    package fileprivate(set) var ask: String
    package let deliverable: String
    package let rework: Bool
    package let workspace, branch, mr: String
    package let media: [WorkMedia]
    package var executionID: String?

    // A sibling can keep working while the card stays on another execution's question.
    fileprivate struct ParallelActivity: Codable, Equatable, Sendable {
        let stage: WorkStage
        let decisionID: Int64
    }
    fileprivate var parallel: ParallelActivity?
    package var decisionID: Int64? { parallel?.decisionID }

    package var activity: Self {
        guard let parallel else { return self }
        var own = self
        own.state = .working
        own.stage = parallel.stage
        own.ask = ""
        own.parallel = nil
        return own
    }

    package var headline: String { ask.isEmpty ? note : ask }
    package var client: WorkClient { source.client }
    package static func attention(_ a: Self, _ b: Self) -> Bool {
        if a.state != b.state { return a.state.priority < b.state.priority }
        if a.date != b.date { return a.date > b.date }
        return a.id > b.id
    }
}

extension Array where Element == WorkEvent {
    fileprivate func pendingDecision(excluding execution: String?) -> WorkEvent? {
        var seen = [String: Bool]()
        for event in reversed() {
            guard event.state == .needsYou else { break }
            let id = event.executionID ?? ""
            guard event.executionID != execution, seen.updateValue(true, forKey: id) == nil else { continue }
            if event.parallel == nil { return event }
        }
        return nil
    }

    // A workflow edit moves only the closing event. Earlier visits keep their original clocks.
    package func withTerminal(_ terminal: WorkStage) -> Self {
        guard let last, last.state == .done, last.stage != terminal else { return self }
        var history = self
        history[count - 1].stage = terminal
        return history
    }
}

extension WorkEvent: DecodableWithConfiguration {
    package init(from decoder: Decoder) throws {
        try self.init(from: decoder, configuration: .init())
    }

    // Earlier JSON rows have no stage. Decode them in memory, including on a read-only connection.
    package init(from decoder: Decoder, configuration: DecodingConfiguration) throws {
        let row = try decoder.container(keyedBy: CodingKeys.self)
        id = try row.decode(Int64.self, forKey: .id)
        taskID = try row.decode(String.self, forKey: .taskID)
        project = try row.decode(String.self, forKey: .project)
        source = try row.decode(WorkSource.self, forKey: .source)
        title = WorkTitle.preferred(try row.decode(String.self, forKey: .title), conversationTitle: source.title)
        date = try row.decode(Date.self, forKey: .date)
        state = try row.decode(WorkState.self, forKey: .state)
        step = try row.decode(String.self, forKey: .step)
        let stored = try row.decodeIfPresent(WorkStage.self, forKey: .stage)
        stage = configuration.stage(stored, taskID: taskID, step: step, state: state)
        outcome = try row.decode(StepOutcome.self, forKey: .outcome)
        let recorded = try row.decode(Int.self, forKey: .progress)
        let backfill = recorded == 0 && (stored == nil || configuration.legacyProgress)
        progress = state == .done ? 100 : backfill ? WorkflowConfig.v8.definition(stage)?.progress ?? 0 : recorded
        note = try row.decode(String.self, forKey: .note)
        ask = try row.decode(String.self, forKey: .ask)
        deliverable = try row.decode(String.self, forKey: .deliverable)
        rework = try row.decode(Bool.self, forKey: .rework)
        workspace = try row.decode(String.self, forKey: .workspace)
        branch = try row.decode(String.self, forKey: .branch)
        mr = try row.decode(String.self, forKey: .mr)
        executionID = try row.decodeIfPresent(String.self, forKey: .executionID)
        parallel = try row.decodeIfPresent(ParallelActivity.self, forKey: .parallel)
        media = try row.decodeIfPresent([WorkMedia].self, forKey: .media) ?? []
    }
}

package struct WorkUpdate: Sendable {
    package var id, title, project, conversation, conversationTitle: String?
    package var executionID: String?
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

    func checkout(using config: WorkbenchConfig = .current) -> WorkProject.Checkout {
        WorkProject.Checkout(project, workspace: workspace, currentDirectory: currentDirectory, config: config)
    }

    package func event(after history: [WorkEvent], at date: Date, checkout: WorkProject.Checkout? = nil,
                       names: WorkProject.Names = .init(), workflow: WorkflowConfig = WorkbenchConfig.current.workflow) throws -> WorkEvent {
        let checkout = checkout ?? self.checkout()
        let last = history.last
        let author = conversation.flatMap { id in history.last { $0.source.conversation == id }?.client }
        let project = names.displayName(for: history.first?.project ?? checkout.project ?? "")
        guard !project.isEmpty, let rawTitle = title ?? last?.title,
              let client = client ?? author ?? last?.client, !client.rawValue.allSatisfy(\.isWhitespace) else {
            throw Problem("第一次打卡请带上 --project、--title 和 --client。")
        }
        let old = history.last { $0.client == client && (conversation == nil || $0.source.conversation == conversation) }
        let source = WorkSource(client, conversation ?? old?.source.conversation ?? "",
                                title: conversationTitle ?? old?.source.title ?? "")
        let name = WorkTitle.preferred(rawTitle, conversationTitle: source.title, previous: last?.title)
        if executionID != nil && state == .done { throw Problem("请提交本次执行的结果，由主任务决定何时收工。") }
        let own = executionID.flatMap { id in history.last { $0.executionID == id }?.activity }
        let implicit: WorkState = executionID == nil ? (ask == nil ? last?.state ?? .working : .needsYou)
            : (own?.state == .needsYou ? .needsYou : .working)
        let state = state ?? implicit
        let pending = state == .working ? history.pendingDecision(excluding: executionID) : nil
        let prior: WorkEvent?
        if executionID != nil { prior = own }
        else if let old, old.executionID == nil, old.outcome == .active, old.stage == last?.stage, state == .working {
            prior = old
        } else { prior = last?.activity }
        var previous = prior?.stage ?? last?.stage
        if executionID != nil, state == .working, previous == workflow.approval {
            previous = history.last { $0.executionID == executionID && $0.activity.state == .working }?.activity.stage ?? workflow.entry
        }
        let stage = try workflow.next(self, state: state, previous: previous)
        let definition = workflow.definition(stage)
        let defaultProgress = definition?.progress ?? 0
        // A parallel writer may have just checked in from another checkout.
        let site = (executionID == nil ? nil : prior) ?? old ?? last
        let location = workspace ?? site?.workspace ?? ""
        let inherited = site?.workspace == location ? site : nil
        let detected = inherited == nil && !checkout.branch.isEmpty ? checkout.branch : nil
        let branch = branch ?? detected ?? site?.branch ?? checkout.branch
        let stepName = step ?? (prior?.stage == stage ? prior?.step : nil) ?? (stage == workflow.outside?.stage ? "开工" : definition?.name ?? stage.rawValue)
        let fallback = if let last, last.progress > 0 {
            last.stage == stage ? last.progress : max(last.progress, defaultProgress)
        } else {
            defaultProgress
        }
        let progress = state == .done ? 100 : progress ?? fallback
        guard (0...100).contains(progress) else { throw Problem("进度请填 0 到 100 的整数。") }
        let question = state == .needsYou ? ask ?? prior?.ask ?? "" : pending?.headline ?? ""
        let note = note ?? ask ?? deliverable ?? step ?? state.label
        let outcome = state == .done ? StepOutcome.done : outcome ?? (state == .working ? .active : .waiting)
        return WorkEvent(taskID: last?.taskID ?? taskID,
                         title: name, project: project, source: source, date: date, state: pending?.state ?? state,
                         stage: pending?.stage ?? stage, step: stepName, outcome: outcome, progress: progress, note: note,
                         ask: question, deliverable: deliverable ?? "", rework: rework || outcome == .rejected,
                         workspace: location, branch: branch, mr: mr ?? inherited?.mr ?? "",
                         media: media, executionID: executionID,
                         parallel: pending.map { .init(stage: stage, decisionID: $0.id) })
    }
}
