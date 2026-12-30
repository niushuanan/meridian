import SwiftUI
import Instrument
import MenuPanel

extension AgentProfile {
    var brand: BrandLogos? {
        BrandLogos.resolve(logoKey) ?? BrandLogos.resolve(id) ?? BrandLogos.resolve(name)
            ?? BrandLogos.resolve(adapter.rawValue)
    }

    func opens(_ source: WorkSource) -> Bool {
        guard enabled else { return false }
        if !launchCommand.isEmpty { return !source.conversation.isEmpty }
        switch adapter {
        case .antigravity: return !source.searchText.isEmpty
        case .codex: return CodexLink(source.conversation) != nil
        default: return false
        }
    }
}

extension Array where Element == AgentProfile {
    // A removed client still owns its past check-ins, but can no longer launch a command.
    func identity(_ client: WorkClient) -> AgentProfile {
        if let agent = first(where: { $0.client == client }) { return agent }
        let known = WorkClient.builtins.first { $0.client == client }
        return AgentProfile(id: client.rawValue, name: known?.name ?? client.rawValue,
                            logoKey: known?.logoKey ?? "", enabled: false)
    }
}

struct AgentLogo: View {
    let agent: AgentProfile
    var size: CGFloat = 16

    var body: some View {
        Group {
            if let brand = agent.brand { BrandSymbol(brand: brand) }
            else { Text(String(agent.name.prefix(1))).ui(size * 0.8, .semibold, Theme.control) }
        }
        .frame(width: size, height: size)
        .accessibilityLabel(agent.name)
    }
}
