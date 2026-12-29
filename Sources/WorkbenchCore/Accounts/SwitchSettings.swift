import Foundation
import Instrument

package struct SwitchSettings: Codable, Equatable, Sendable {
    package enum Mode: String, Codable, CaseIterable, Sendable { case confirm, restart, later }
    package var switchMode = Mode.confirm
    package var autoSwitchOnLimit = false
    package var fallbackToRelay = false
    package var preferredRelayID = ""
    package var switchThresholdPercent = 0 {
        didSet { switchThresholdPercent = Self.percent(switchThresholdPercent) }
    }
    package var accountQuotaFloors: [String: Int] = [:] {
        didSet { accountQuotaFloors = Self.floors(accountQuotaFloors) }
    }

    package init() {}

    package init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        switchMode = try values.decodeIfPresent(Mode.self, forKey: .switchMode) ?? .confirm
        autoSwitchOnLimit = try values.decodeIfPresent(Bool.self, forKey: .autoSwitchOnLimit) ?? false
        fallbackToRelay = try values.decodeIfPresent(Bool.self, forKey: .fallbackToRelay) ?? false
        preferredRelayID = try values.decodeIfPresent(String.self, forKey: .preferredRelayID) ?? ""
        switchThresholdPercent = Self.percent(try values.decodeIfPresent(Int.self, forKey: .switchThresholdPercent) ?? 0)
        accountQuotaFloors = Self.floors(try values.decodeIfPresent([String: Int].self, forKey: .accountQuotaFloors) ?? [:])
    }

    private static func percent(_ value: Int) -> Int { min(99, max(0, value)) }
    private static func floors(_ values: [String: Int]) -> [String: Int] {
        values.compactMapValues { $0 > 0 ? percent($0) : nil }
    }

    package func floor(for id: String) -> Int { accountQuotaFloors[id] ?? 0 }
    package func effectiveThreshold(for id: String?) -> Int {
        max(switchThresholdPercent, id.map(floor(for:)) ?? 0)
    }

    package func preferredRelay(in routes: [RelayCard], excluding active: String? = nil) -> RelayCard? {
        let direct = routes.filter { !$0.needsProxy && $0.id != active }
        return direct.first { $0.id == preferredRelayID } ?? direct.first { $0.name == "Limix" } ?? direct.first
    }
}

extension AccountStore {
    package var policyFile: URL { vault.appending(path: "policy.json") }
    package func settings() throws -> SwitchSettings {
        guard policyFile.exists else { return SwitchSettings() }
        return try JSONDecoder().decode(SwitchSettings.self, from: PrivateFile.read(policyFile))
    }

    // The caller already holds the vault lock, including during account removal.
    func writeSettings(_ value: SwitchSettings) throws {
        try PrivateFile.replace(policyFile, with: JSONEncoder().encode(value))
    }

    @discardableResult
    package func updateSettings(_ edit: (inout SwitchSettings) throws -> Void) throws -> SwitchSettings {
        try locked {
            var value = try settings()
            try edit(&value)
            try writeSettings(value)
            return value
        }
    }
}
