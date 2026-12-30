import Foundation

package struct StageDefinition: Codable, Equatable, Sendable, Identifiable {
    package enum Role: String, Codable, Sendable { case normal, approval, terminal }
    package var id, name, hint: String
    package var aliases: [String]
    package var progress: Int
    package var role: Role
    package var sticky: Bool
    package var stage: WorkStage { WorkStage(rawValue: id) }

    package init(id: String, name: String, hint: String = "", aliases: [String] = [], progress: Int,
                 role: Role = .normal, sticky: Bool = false) {
        self.id = id
        self.name = name
        self.hint = hint
        self.aliases = aliases
        self.progress = progress
        self.role = role
        self.sticky = sticky
    }
}

package struct StageRule: Codable, Equatable, Sendable {
    package var to: String
    package var state: WorkState?
    package var equals, contains, words: [String]
    package init(to: String, state: WorkState? = nil, equals: [String] = [], contains: [String] = [], words: [String] = []) {
        self.to = to
        self.state = state
        self.equals = equals
        self.contains = contains
        self.words = words
    }

    fileprivate func matches(_ text: String, original: String, state: WorkState?) -> Bool {
        guard self.state == nil || self.state == state else { return false }
        if equals.isEmpty && contains.isEmpty && words.isEmpty { return self.state != nil }
        if equals.contains(where: { $0.stageKey == text }) || contains.contains(where: { text.contains($0.stageKey) }) {
            return true
        }
        return words.contains {
            let word = NSRegularExpression.escapedPattern(for: $0)
            return original.range(of: "(?i)(?<![a-z])" + word + "(?![a-z])", options: .regularExpression) != nil
        }
    }
}

package extension String {
    var stageKey: String { filter { !$0.isWhitespace }.lowercased() }
}

package struct WorkflowConfig: Codable, Equatable, Sendable {
    package var stages: [StageDefinition]
    package var outside: StageDefinition?
    package var rules: [StageRule]

    package init(stages: [StageDefinition] = [
        .init(id: "plan", name: "规划设计", progress: 20),
        .init(id: "code", name: "执行开发", progress: 55),
        .init(id: "review", name: "验收拍板", progress: 85, role: .approval),
        .init(id: "delivered", name: "已交付", progress: 100, role: .terminal)
    ], outside: StageDefinition? = nil, rules: [StageRule] = []) {
        self.stages = stages
        self.outside = outside
        self.rules = rules
    }

    package var all: [StageDefinition] { stages + [outside].compactMap { $0 } }
    package var entry: WorkStage { stages.first?.stage ?? .plan }
    package var terminal: WorkStage { stages.first { $0.role == .terminal }?.stage ?? .delivered }
    package var approval: WorkStage? { stages.first { $0.role == .approval }?.stage }
    package func definition(_ stage: WorkStage) -> StageDefinition? {
        stage == outside?.stage ? outside : stages.first { $0.id == stage.rawValue }
    }

    package func number(_ stage: WorkStage) -> String {
        guard let i = stages.firstIndex(where: { $0.stage == stage }) else { return stage == outside?.stage ? "外轨" : "" }
        return String(format: "%02d", i + 1)
    }

    package func resolve(_ input: String) -> WorkStage? {
        let key = input.stageKey
        guard !key.isEmpty else { return nil }
        if let index = Int(key), index > 0, index <= stages.count, key == String(format: "%02d", index) {
            return stages[index - 1].stage
        }
        return all.first { item in
            item.id.stageKey == key || item.name.stageKey == key || item.aliases.contains { $0.stageKey == key }
        }?.stage
    }

    func infer(_ step: String, _ state: WorkState, _ previous: WorkStage?) -> WorkStage {
        if let exact = resolve(step), exact != outside?.stage, exact != terminal { return exact }
        let text = step.stageKey
        if let rule = rules.first(where: { $0.matches(text, original: step, state: state) }) {
            return WorkStage(rawValue: rule.to)
        }
        if state == .needsYou, let previous, previous != outside?.stage, let approval { return approval }
        return previous ?? outside?.stage ?? entry
    }

    func next(_ update: WorkUpdate, state: WorkState, previous: WorkStage?) throws -> WorkStage {
        if state == .done { return terminal }
        let previous = previous.flatMap { definition($0)?.stage }
        if let stage = update.stage {
            guard let item = definition(stage) else { throw Problem("该环节已移除，请查看当前交付流程。") }
            if item.role == .terminal { throw Problem("请用 work done 收工，任务会自动归入已交付。") }
            if stage == outside?.stage { return stage }
        }
        let next = update.stage ?? infer(update.step ?? "", state, previous)
        if state == .needsYou { return next == outside?.stage ? next : approval ?? next }
        if let previous, let item = definition(previous), item.sticky, !update.rework, update.outcome != .rejected {
            guard let old = stages.firstIndex(of: item), let new = stages.firstIndex(where: { $0.stage == next }),
                  new > old else { return previous }
        }
        return next == outside?.stage && update.stage == nil ? previous ?? next : next
    }
}
