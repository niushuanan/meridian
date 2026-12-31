import SwiftUI
import Instrument
import MenuPanel

struct TourAccountsForm: View {
    let model: Workspace
    private var accounts: AccountState { model.accounts }

    var body: some View {
        let current = accounts.cards.first(where: \.current)
        let savedCount = accounts.cards.count(where: \.saved)
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                BrandSymbol(brand: .codex).frame(width: 22, height: 22)
                if let card = current, !card.saved {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(card.email.isEmpty ? card.name : card.email).ui(12.5, .semibold).lineLimit(1)
                        Text("检测到本机已登录 · 尚未存入保管库").ui(11, .regular, Theme.control)
                    }
                    Spacer(minLength: 4)
                    ActionButton("存入本地保管库", kind: .primary, height: 28, action: accounts.storeCurrent)
                        .disabled(accounts.working || accounts.store == nil)
                        .controlID("tour-account-store")
                } else if savedCount > 0 {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(current?.email ?? "本地账号库已就绪").ui(12.5, .semibold).lineLimit(1)
                        Text("后台每 5 分钟静默刷新 5h / 7d 窗口余量").ui(11, .regular, Theme.control)
                    }
                    Spacer(minLength: 4)
                    readyTag("已入库 \(savedCount) 个 ✓")
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("尚未检测到 Codex 登录").ui(12.5, .medium)
                        Text("用 Codex 时点击下方登录即可保存；不用可直接跳过").ui(11, .regular, Theme.control)
                    }
                    Spacer(minLength: 4)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .insetWell(radius: 10, color: Theme.inset)
            .hairline(radius: 10, color: Theme.lineSoft)
            HStack(spacing: 8) {
                ActionButton("登录添加新账号", icon: "plus", kind: .outline, height: 28, action: accounts.add)
                    .disabled(accounts.signingIn || accounts.working || accounts.store == nil)
                    .controlID("tour-account-add")
                Spacer()
                HStack(spacing: 4) {
                    Image(systemName: "lock").ui(10.5, .medium, Theme.control)
                    Text("凭据仅存本机 0600 保管库").ui(11, .regular, Theme.control)
                }
            }
        }
    }
}

struct TourPipelineForm: View {
    let model: Workspace
    private var config: ConfigState { model.config }
    private static let choices = WorkClient.builtins.filter {
        ["antigravity", "codex", "claude-code", "dsh"].contains($0.id)
    }

    var body: some View {
        let enabledCount = config.value.agents.count(where: \.enabled)
        let syncedCount = config.health?.skills.values.count(where: { $0 }) ?? 0
        let allSynced = enabledCount > 0 && syncedCount >= enabledCount
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text("启用本机协作 Agent").ui(12, .semibold)
                HStack(spacing: 7) {
                    ForEach(Self.choices) { builtin in
                        agentToggle(builtin)
                    }
                }
            }
            HStack(spacing: 8) {
                Text("打卡 Skill 状态").ui(12, .medium)
                if allSynced {
                    readyTag("\(syncedCount) / \(enabledCount) 已就绪 ✓")
                } else {
                    Text(enabledCount == 0 ? "请先启用至少 1 个 Agent" : "\(syncedCount) / \(enabledCount) 待同步")
                        .ui(11.5, .medium, Theme.control)
                }
                Spacer(minLength: 4)
                ActionButton(config.syncing ? "同步中" : "一键同步 Skill", icon: "arrow.triangle.2.circlepath",
                             kind: allSynced ? .outline : .primary, height: 28) {
                    Task { await config.syncSkills() }
                }
                .disabled(config.store == nil || config.syncing || enabledCount == 0)
                .controlID("tour-sync-skills")
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .insetWell(radius: 9, color: Theme.inset)
            .hairline(radius: 9, color: Theme.lineSoft)
            if !config.error.isEmpty {
                Text(config.error).ui(11.5, .regular, Theme.failed).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 5) {
                Image(systemName: "gearshape").ui(11, .medium, Theme.control)
                Text("内存看板零配置开箱即用 · 更多高级选项随时在左下角「系统设置」调整")
                    .ui(11, .regular, Theme.control)
            }
        }
    }

    private func agentToggle(_ builtin: AgentProfile) -> some View {
        let active = config.value.agent(builtin.id)?.enabled == true
        return Button { toggle(builtin) } label: {
            HStack(spacing: 6) {
                AgentLogo(agent: builtin, size: 15)
                Text(builtin.id == "dsh" ? "DeepSeek" : builtin.name)
                    .ui(11.5, active ? .semibold : .medium, active ? Theme.ink : Theme.ink2).lineLimit(1)
                Spacer(minLength: 0)
                if active { Image(systemName: "checkmark").ui(10.5, .semibold, Theme.done) }
            }
            .padding(.horizontal, 9).frame(height: 32)
            .frame(maxWidth: .infinity)
            .insetWell(radius: 8, color: active ? Theme.selection : Theme.canvas)
            .hairline(radius: 8, color: active ? Theme.control : Theme.line)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .controlID("tour-agent-\(builtin.id)")
    }

    private func toggle(_ builtin: AgentProfile) {
        config.save { draft in
            if let index = draft.agents.firstIndex(where: { $0.id == builtin.id }) {
                draft.agents[index].enabled.toggle()
            } else {
                draft.agents.append(builtin)
            }
        }
    }
}
