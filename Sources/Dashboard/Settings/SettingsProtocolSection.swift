import SwiftUI
import Instrument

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
                    ActionButton(config.checking ? "正在检测" : "重新检测") { Task { await config.detect() } }
                        .disabled(config.store == nil || config.checking || config.syncing)
                        .controlID("settings-detect")
                    ActionButton(config.syncing ? "正在同步" : "同步全部 Skill", tint: Theme.ink) { Task { await config.syncSkills() } }
                        .disabled(config.store == nil || config.syncing || config.checking).controlID("settings-sync")
                }
                if let health = config.health {
                    status("工作台配置", health.issue.isEmpty ? "校验通过" : health.issue, ok: health.issue.isEmpty)
                    if health.issue.isEmpty {
                        let provider = config.value.runtime.providers.first { $0.id == config.value.runtime.defaultProvider }
                        if let provider {
                            let available = health.available.contains(provider.id)
                            let label = provider.driver == .api
                                ? (!provider.credentialRef.isEmpty ? "钥匙串待验证" : available ? "配置完整" : "缺少环境变量")
                                : (available ? "已找到命令" : "未找到命令")
                            status(provider.name, label, ok: available)
                        } else { status("AI 引擎", "未选择", ok: false) }
                        status("本机 Agent", "检测到 \(health.agents.count) 个", ok: !health.agents.isEmpty)
                        status("桌面派发", health.bridge ? "已启动" : "未启动", ok: health.bridge)
                        let count = config.value.agents.count(where: \.enabled)
                        let ready = health.skills.values.count(where: { $0 })
                        status("Skill", count == 0 ? "暂无启用的 Agent" : "已同步 \(ready) / \(count)",
                               ok: ready == count && count > 0)
                    }
                } else if config.store == nil {
                    Text("预览模式下不读取本机配置").ui(13)
                } else if !config.checking {
                    Text("配置已更新，请重新检测").ui(13)
                }
            }.padding(16).surfaceCard(radius: 12)
            HStack {
                Text("配置备份").ui(15, .semibold)
                if imported && config.error.isEmpty { Text("已导入").ui(13, .medium, Theme.done) }
                Spacer()
                SettingsCopyButton(config: config, title: "导出 JSON", kind: .ghost, action: exportConfig)
                    .controlID("settings-export").help("将 JSON 配置复制到剪贴板")
                ActionButton("粘贴导入 JSON") {
                    let text = config.clipboard.string(forType: .string) ?? ""
                    imported = config.importJSON(Data(text.utf8))
                }.controlID("settings-import")
            }.padding(16).surfaceCard(radius: 12)
            VStack(spacing: 10) {
                FoldHeader(title: "命令行与自动化（高级）", expanded: showingCommands, fullWidth: true) {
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
                ActionButton("重播新手指引") { model.startOnboarding(replay: true) }
                    .controlID("settings-replay")
                Spacer()
                ActionButton("前往交付流水线", kind: .primary, height: 34) { model.navigate(.pipeline) }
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
            SettingsCopyButton(config: config, title: "复制", kind: .ghost) { config.copy(text) }
        }
    }

    private func status(_ title: String, _ detail: String, ok: Bool) -> some View {
        HStack {
            Capsule().fill(ok ? Theme.done : Theme.waiting).frame(width: 6, height: 6)
            Text(title).ui(13)
            Spacer()
            Text(detail).ui(13, .medium, ok ? Theme.done : Theme.ink2)
        }
    }
}
