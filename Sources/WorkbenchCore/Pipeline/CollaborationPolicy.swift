import Foundation
import Instrument

struct ExecutionResult: Codable, Sendable, Equatable {
    enum Verdict: String, Codable { case pass, reject, needsHuman = "needs_human" }
    let verdict: Verdict
    let summary: String
    var deliverables = [String]()
    var rejectionReason = ""

    func validate() throws {
        guard !summary.allSatisfy(\.isWhitespace), !deliverables.contains(where: { $0.allSatisfy(\.isWhitespace) }),
              verdict != .reject || !rejectionReason.allSatisfy(\.isWhitespace) else {
            throw Problem("无需重做。请补交结论，驳回时请说明原因，成果列表里不要留空。")
        }
    }

    var report: String {
        ([summary, rejectionReason] + deliverables).filter { !$0.isEmpty }.joined(separator: "\n")
    }
}

struct CollaborationPolicy: Sendable, Codable {
    let loop: CollabLoop
    let brief: String

    enum Route { case step(CollabStep), complete, ask(String) }

    func next(after step: String, result: ExecutionResult, rejections: Int) throws -> Route {
        guard let index = loop.steps.firstIndex(where: { $0.id == step }) else { throw Problem("找不到执行中的协作步骤。") }
        let current = loop.steps[index]
        switch result.verdict {
        case .pass:
            return index + 1 < loop.steps.count ? .step(loop.steps[index + 1]) : .complete
        case .reject:
            guard let back = current.onRejectStepID, let target = loop.steps.first(where: { $0.id == back }) else {
                return .ask(result.rejectionReason)
            }
            guard rejections <= current.maxReworks else {
                return .ask("已达到 \(current.maxReworks) 次返工上限。\(result.rejectionReason)")
            }
            return .step(target)
        case .needsHuman: return .ask(result.summary)
        }
    }

    static let contract = """
        完成后调用 meridian_submit_result，提交 verdict（pass、reject 或 needs_human）、summary、deliverables。
        驳回时填写 rejectionReason。只有需要用户本人决定时才用 needs_human。由 Meridian 记录进度和收工。
        """
    static let correction = "尚未收到有效结论。不要重做已完成的工作，只需补交结构化结果。\n" + contract

    static func runtime(_ agent: AgentProfile, in config: WorkbenchConfig) -> RuntimeProvider? {
        guard agent.enabled && agent.dispatchCommand.isEmpty else { return nil }
        let provider = config.runtime.providers.first { $0.id == agent.id }
        switch agent.adapter {
        case .codex:
            if let provider, provider.driver == .cli, provider.command.first?.split(separator: "/").last == "codex" {
                return provider
            }
            return .init(id: agent.id, name: agent.name, driver: .cli, command: ["codex"])
        case .antigravity: return provider?.driver == .acp ? provider : ConfigDetect.agy
        default: return provider?.driver == .acp ? provider : nil
        }
    }

    static func available(in config: WorkbenchConfig, profile: URL) -> [AgentProfile] {
        let detect = ConfigDetect(profile: profile)
        return config.agents.filter {
            guard let exe = runtime($0, in: config)?.command.first else { return false }
            return detect.executable(exe) != nil
        }
    }
}

extension FactoryConnection {
    func plan(_ id: String) throws -> CollaborationPolicy? {
        guard let value = try rows("SELECT loop_json FROM executions WHERE id=? AND loop_json IS NOT NULL", [id],
                                   { $0.text(0) }).first else { return nil }
        return try JSONDecoder().decode(CollaborationPolicy.self, from: Data(value.utf8))
    }

    func result(_ id: String) throws -> ExecutionResult? {
        try rows("""
            SELECT verdict,summary,deliverables_json,rejection_reason FROM execution_results WHERE execution_id=?
            """, [id]) { row in
            guard let verdict = ExecutionResult.Verdict(rawValue: row.text(0)) else { throw Problem("无法识别执行结论。") }
            return ExecutionResult(verdict: verdict, summary: row.text(1),
                                   deliverables: try JSONDecoder().decode([String].self, from: Data(row.text(2).utf8)),
                                   rejectionReason: row.text(3))
        }.first
    }

    func submit(_ result: ExecutionResult, for run: Execution) throws {
        try run.requireControl()
        try result.validate()
        if let existing = try self.result(run.id) {
            guard existing == result else { throw Problem("本轮已经提交过结论。") }
            return
        }
        guard run.status == .running, try !ResultDelivery.outstanding(self, run.id, receiving: true) else {
            throw Problem("请先收齐子任务的结果，再提交本轮结论。")
        }
        let files = String(decoding: try JSONEncoder().encode(result.deliverables), as: UTF8.self)
        try execute("""
            INSERT INTO execution_results(execution_id,verdict,summary,deliverables_json,rejection_reason,submitted_at)
            VALUES(?,?,?,?,?,unixepoch())
            """, [run.id, result.verdict.rawValue, result.summary, files, result.rejectionReason])
    }
}
