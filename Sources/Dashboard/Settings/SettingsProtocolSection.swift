import SwiftUI
import Instrument
import MenuPanel

struct SettingsProtocolSection: View {
    let model: Workspace
    let exportConfig: () -> Void
    @State private var imported = false
    @State private var showingCommands = false
    private var config: ConfigState { model.config }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(spacing: 12) {
                HStack {
                    Text("环境体检").ui(15, .semibold)
                    Spacer()
                    ActionButton(config.checking ? "检测中" : "检测", icon: "arrow.clockwise", kind: .outline,
                                 spinning: config.checking) { Task { await config.detect() } }
                        .disabled(config.store == nil || config.checking || config.syncing)
                        .controlID("settings-detect")
                    ActionButton(config.syncing ? "同步中" : "同步 Skill", icon: "arrow.triangle.2.circlepath",
                                 kind: .outline) { Task { await config.syncSkills() } }
                        .disabled(config.store == nil || config.syncing || config.checking).controlID("settings-sync")
                }
                if let health = config.health {
                    results(health)
                } else if config.store == nil {
                    Text("预览模式").ui(13, .regular, Theme.control)
                } else if !config.checking {
                    Text("待检测").ui(13, .regular, Theme.control)
                }
            }.padding(16).surfaceCard(radius: 12)
            HStack {
                Text("配置备份").ui(15, .semibold)
                if imported && config.error.isEmpty { Text("已导入").ui(13, .medium, Theme.done) }
                Spacer()
                SettingsCopyButton(config: config, title: "导出 JSON", icon: "square.and.arrow.up", kind: .outline, action: exportConfig)
                    .controlID("settings-export").help("将 JSON 配置复制到剪贴板")
                ActionButton("粘贴导入", icon: "doc.on.clipboard", kind: .outline) {
                    let text = config.clipboard.string(forType: .string) ?? ""
                    imported = config.importJSON(Data(text.utf8))
                }.controlID("settings-import")
            }.padding(16).surfaceCard(radius: 12)
            VStack(spacing: 10) {
                FoldHeader(title: "命令行", icon: "terminal", expanded: showingCommands, fullWidth: true) {
                    showingCommands.toggle()
                }.controlID("settings-commands")
                if showingCommands {
                    VStack(spacing: 6) {
                        command("meridian config show --json")
                        command("meridian config detect --json")
                        command("meridian config export --json")
                        command("meridian config apply --file config.json --dry-run --json")
                    }.controlID("settings-command-list")
                }
            }.padding(16).surfaceCard(radius: 12)
            HStack {
                ActionButton("重播导览", icon: "arrow.counterclockwise", kind: .outline) { model.startOnboarding(replay: true) }
                    .controlID("settings-replay")
                Spacer()
                ActionButton("交付流水线", trailingIcon: "arrow.right", kind: .primary, height: 34) { model.navigate(.pipeline) }
                    .controlID("settings-pipeline")
            }
        }
        .task(id: imported) {
            guard imported else { return }
            try? await Task.sleep(for: .seconds(2))
            if !Task.isCancelled { imported = false }
        }
    }

    private func command(_ text: String) -> some View {
        HStack {
            Text(text).font(.system(size: 13, design: .monospaced)).textSelection(.enabled)
            Spacer()
            SettingsCopyButton(config: config, title: "", kind: .ghost) { config.copy(text) }
                .help("复制命令").controlID("settings-copy-\(text)")
        }
    }

    @ViewBuilder private func results(_ health: ConfigState.Health) -> some View {
        let valid = health.issue.isEmpty
        status("工作台配置", valid ? "通过" : health.issue, ok: valid,
               icon: valid ? "checkmark.circle.fill" : "exclamationmark.triangle.fill", tint: valid ? Theme.done : Theme.waiting)
        if valid {
            let runtime = config.value.runtime
            if let provider = runtime.providers.first(where: { $0.id == runtime.defaultProvider }) {
                let ready = health.available.contains(provider.id)
                let label = if ready {
                    provider.driver == .api ? "配置完整" : "已找到命令"
                } else if provider.driver == .api {
                    provider.credentialRef.isEmpty ? "缺少环境变量" : "钥匙串待验证"
                } else { "未找到" }
                status(provider.name, label, ok: ready, icon: "cpu", logo: BrandLogos.resolve(provider.id))
                    .scrollTargetFrame(label)
            } else {
                status("AI 引擎", "未选择", ok: false, icon: "cpu")
            }
            status("本机 Agent", "\(health.agents.count)", ok: !health.agents.isEmpty, icon: "laptopcomputer", agents: health.agents)
            status("桌面派发", health.bridge ? "已启动" : "未启动", ok: health.bridge, icon: "bolt.horizontal")
            let count = config.value.agents.count(where: \.enabled)
            let ready = health.skills.values.count(where: { $0 })
            status("Skill", count == 0 ? "暂无" : "\(ready) / \(count)", ok: ready == count && count > 0, icon: "square.stack.3d.up")
        }
    }

    private func status(_ title: String, _ detail: String, ok: Bool, icon: String, tint: Color = Theme.control,
                        logo: BrandLogos? = nil, agents: [String] = []) -> some View {
        HStack {
            if let logo {
                BrandSymbol(brand: logo).frame(width: 16, height: 16).accessibilityHidden(true)
            } else {
                Image(systemName: icon).ui(14, .medium, tint).frame(width: 16, height: 16).accessibilityHidden(true)
            }
            Text(title).ui(13)
            Spacer()
            ForEach(agents, id: \.self) { id in
                if let logo = BrandLogos.resolve(id) {
                    BrandSymbol(brand: logo).frame(width: 16, height: 16).help(logo.rawValue)
                }
            }
            Text(detail).ui(13, .medium, ok ? Theme.done : Theme.ink2)
        }
    }
}
