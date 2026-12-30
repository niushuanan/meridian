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
    package private(set) var choices: [RouteChoice]
    package let matched: Bool
    package var title = ""
    package var mode = "execute"
    package var presetId: String?
    var uncertain = false
    var tools = [String]()
    package var candidates: [RouterCandidate] { choices.map(\.target) }

    func diversified(in snapshot: ContextSnapshot, clues: RouteClues, fallback: [RouterCandidate], text: String) -> Self {
        guard choices.count == 3, let first = choices.first,
              uncertain || first.evidenceTier == .weak,
              choices.allSatisfy({ $0.target.folderPath == first.target.folderPath }) else { return self }
        let current = first.target.folderPath
        let paths = clues.projects.map(\.source.path) + clues.rooms.map(\.folderPath)
        let named = fallback.first { item in
            item.folderPath != current && [item.title, item.alias, item.folderName].contains {
                $0.count >= 2 && text.localizedCaseInsensitiveContains($0)
            }
        }
        guard let path = named?.folderPath ?? paths.first(where: { $0 != current }) else { return self }
        let alternatives = snapshot.candidates.filter { $0.folderPath == path }
        guard var target = named ?? alternatives.first(where: { $0.isNew && $0.client == first.target.client })
                ?? fallback.first(where: { $0.folderPath == path }) ?? alternatives.first(where: \.isNew)
                ?? alternatives.first else { return self }
        if target.isNew { target.topic = QuickRouter.topic(title) }
        var result = self
        result.choices[2] = RouteChoice(target, entry: ["reason": "这个项目也有相关内容，可以切换过去。"])
        result.uncertain = true
        return result
    }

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
    func record(_ plan: RoutePlan, delivered target: RouterCandidate, prompt: String = "") throws {
        guard let first = plan.choices.first else { return }
        let db = try Writer(file)
        if first.target.folderPath != target.folderPath, plan.choices.contains(where: { $0.target.key == target.key }) {
            try RouteMemory.learn(prompt, path: target.folderPath, db: db)
        }
        guard plan.matched else { return }
        try db.execute("""
            INSERT INTO dispatch_stats(evidence,risk,tier,total,changed) VALUES(?,?,?,1,?)
            ON CONFLICT(evidence,risk,tier) DO UPDATE SET total=total+1,changed=changed+excluded.changed
            """, [first.evidenceTier.rawValue, first.intentRisk.rawValue, DispatchGate.estimate(plan).rawValue,
                  first.target.key == target.key ? "0" : "1"])
    }
}
