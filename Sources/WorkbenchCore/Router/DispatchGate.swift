import Foundation
import Instrument

package struct RouteChoice: Sendable {
    package enum EvidenceTier: String, Sendable {
        case explicit = "explicit_target", verified = "tool_verified", unique = "unique_topic_match"
        case continuation = "active_continuation", weak = "weak_guess"
    }
    package enum IntentRisk: String, Sendable {
        case discussion = "read_or_discuss", edit = "normal_edit", high = "high_impact"
    }
    package let target: RouterCandidate
    package let confidence: Double?
    package let reason: String
    package let evidenceTier: EvidenceTier
    package let intentRisk: IntentRisk

    init(_ target: RouterCandidate, entry: [String: Any] = [:], defaults: [String: Any] = [:]) {
        self.target = target
        let score = (entry["confidence"] as? NSNumber)?.doubleValue
        confidence = score.flatMap { (0...1).contains($0) ? $0 : nil }
        reason = ContextTranscript.excerpt(entry.text("reason"))
        func value(_ key: String) -> String {
            entry.text(key).isEmpty ? defaults.text(key) : entry.text(key)
        }
        evidenceTier = EvidenceTier(rawValue: value("evidenceTier")) ?? .weak
        intentRisk = IntentRisk(rawValue: value("intentRisk")) ?? .high
    }
}

package struct RoutePlan: Sendable {
    package let choices: [RouteChoice]
    package let matched: Bool
    package var title = ""
    package var mode = "execute"
    package var presetId: String?
    var uncertain = false
    package var candidates: [RouterCandidate] { choices.map(\.target) }
    func checked(against hints: [RouterCandidate]) -> Self {
        guard let first = hints.first, let top = choices.first, top.evidenceTier == .unique,
              first.key != top.target.key else { return self }
        var result = self
        result.uncertain = true
        return result
    }

    package var margin: Double {
        guard let first = choices.first?.confidence, let second = choices.dropFirst().first?.confidence else { return 0 }
        return first - second
    }
}

// Evaluate predictions only. Every delivery still requires the user's explicit confirmation.
package enum DispatchGate: String, Sendable {
    case confirmation = "L1", delayed = "L2", direct = "L3"

    package static func estimate(_ plan: RoutePlan) -> Self {
        guard plan.matched, !plan.uncertain, let top = plan.choices.first, let score = top.confidence,
              score >= 0.88, plan.margin >= 0.30, top.evidenceTier != .weak,
              top.intentRisk != .high else { return .confirmation }
        if score >= 0.93, plan.margin >= 0.40, !top.target.isNew, top.intentRisk == .discussion,
           [.explicit, .verified, .unique].contains(top.evidenceTier) { return .direct }
        return .delayed
    }
}

extension RouterMap {
    func record(_ plan: RoutePlan, delivered target: RouterCandidate) throws {
        guard plan.matched, let first = plan.choices.first else { return }
        let db = try Writer(file)
        try db.execute("""
            INSERT INTO dispatch_stats(evidence,risk,tier,total,changed) VALUES(?,?,?,1,?)
            ON CONFLICT(evidence,risk,tier) DO UPDATE SET total=total+1,changed=changed+excluded.changed
            """, [first.evidenceTier.rawValue, first.intentRisk.rawValue, DispatchGate.estimate(plan).rawValue,
                  first.target.key == target.key ? "0" : "1"])
    }
}
