import Foundation
import Instrument

// The CLI and the HTTP endpoint use different key styles. Decode only the verdicts,
// gate labels and timestamps, leaving annotations, links and logs out of the model.
struct CodeupChecks: Decodable {
    private struct Check: Decodable {
        let state, status, conclusion, name, taskName, context, createdAt: String?
        let invalid: Bool?

        var result: String { (state ?? conclusion ?? "").lowercased() }
        var label: String { taskName ?? context ?? name ?? "" }
    }

    private struct Runs: Decodable {
        struct Suite: Decodable {
            let suiteCheckRuns: [Check]?
        }
        let groupedCheckRuns: [Suite]?
        let tiledCheckRuns: [Check]?

        var checks: [Check] {
            (groupedCheckRuns ?? []).flatMap { $0.suiteCheckRuns ?? [] } + (tiledCheckRuns ?? [])
        }
    }

    private struct Counts: Decodable {
        let successCount, failureCount, errorCount, runningCount, inProgressCount: Int?
    }

    private let status, displayType: String?
    private let checkList, commitStatuses: [Check]?
    private let checkRuns: Runs?
    private let checkStatInfo: Counts?

    private struct Reply: Decodable {
        enum Keys: String, CodingKey { case data }
        let checks: CodeupChecks

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: Keys.self)
            checks = try container.decodeIfPresent(CodeupChecks.self, forKey: .data) ?? CodeupChecks(from: decoder)
        }
    }

    static func read(_ bytes: Data) throws -> Self {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let value = try? decoder.decode(Reply.self, from: bytes).checks,
              value.checkList != nil || value.commitStatuses != nil || value.checkRuns != nil ||
              value.checkStatInfo != nil || value.displayType == "DEFAULT_PAGE_NO_CONFIG" else {
            throw Problem("未读到云效门禁列表，请检查合并请求权限。")
        }
        return value
    }

    var unconfigured: Bool { displayType == "DEFAULT_PAGE_NO_CONFIG" }

    func run(_ change: Int, branch: String, created: Date? = nil, version: Int? = nil) -> CIRun? {
        guard !unconfigured, status != "RUNNING",
              (checkStatInfo?.runningCount ?? 0) + (checkStatInfo?.inProgressCount ?? 0) == 0 else { return nil }
        let gates = ((checkList ?? []) + (commitStatuses ?? []) + (checkRuns?.checks ?? [])).filter {
            $0.invalid != true && !["skipped", "cancelled", "neutral"].contains($0.result)
        }
        let errors = (checkStatInfo?.failureCount ?? 0) + (checkStatInfo?.errorCount ?? 0)
        guard !gates.isEmpty || (checkStatInfo?.successCount ?? 0) + errors > 0,
              let date = gates.compactMap({ $0.createdAt.flatMap(CIRemoteReader.date) }).min() ?? created else { return nil }

        var failures = [String](), passed = errors == 0 && status != "FAIL"
        for gate in gates {
            if let state = gate.status, gate.conclusion != nil, state.lowercased() != "completed" { return nil }
            switch gate.result {
            case "success", "passed", "pass": continue
            case "fail", "failure", "failed", "error", "timed_out", "action_required":
                passed = false
                if !gate.label.isEmpty && !failures.contains(gate.label) { failures.append(gate.label) }
            default: return nil
            }
        }
        return CIRun(date: date, change: change, branch: branch, passed: passed, failed: failures.sorted(), attempt: version)
    }
}
