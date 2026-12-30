import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct SettingsRuntimeSection: View {
    let config: ConfigState
    @State private var editing: RuntimeProvider?
    @State private var command = ""
    @State private var testing = false
    @State private var result = ""
    @State private var overridesOpen = false
    private var runtime: RuntimeConfig { config.value.runtime }
    private static let presets: [RuntimeProvider] = [
        ConfigDetect.agy,
        .init(id: "codex", name: "Codex", driver: .cli, command: ["codex", "exec", "-"]),
        .init(id: "claude-code", name: "Claude Code", driver: .cli, command: ["claude", "-p"]),
        .init(id: "opencode", name: "OpenCode", driver: .cli, command: ["opencode", "run"]),
        .init(id: "deepseek", name: "DeepSeek", driver: .api, endpoint: "https://api.deepseek.com/v1", apiKeyEnv: "DEEPSEEK_API_KEY"),
        .init(id: "custom", name: "自定义", driver: .cli)
    ]

    private var providers: [RuntimeProvider] {
        Self.presets.map { item in runtime.providers.first { $0.id == item.id } ?? item }
            + runtime.providers.filter { item in !Self.presets.contains { $0.id == item.id } }
    }

    var body: some View {
        VStack(spacing: 16) {
            RuntimeBranchDiagram(logo: editing.flatMap { BrandLogos.resolve($0.id) },
                                 agentName: config.value.agentDisplayName ?? Page.agent.title)
                .padding(.vertical, 14).frame(maxWidth: .infinity).insetWell()
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 8) {
                ForEach(providers) { provider in
                    choice(provider)
                }
            }
            if let provider = editing {
                // AppKit reads the outgoing field once more when a reset removes its provider.
                editor(Binding(get: { editing ?? provider }, set: { editing = $0 }))
            }
            if !runtime.providers.isEmpty { overrides }
        }
        .onChange(of: runtime.defaultProvider, initial: true) { selectDefault() }
        .onChange(of: runtime.providers) { selectDefault() }
        .onChange(of: editing) { result = ""; testing = false }
        .onChange(of: command) { result = ""; testing = false }
    }

    private func selectDefault() {
        editing = runtime.providers.first { $0.id == runtime.defaultProvider }
        command = SettingsCommand.format(editing?.command ?? [])
    }

    private func choice(_ provider: RuntimeProvider) -> some View {
        let selected = editing?.id == provider.id
        return Button {
            editing = provider
            command = SettingsCommand.format(provider.command)
        } label: {
            HStack(spacing: 10) {
                if let logo = BrandLogos.resolve(provider.id) {
                    BrandSymbol(brand: logo).frame(width: 27, height: 27).accessibilityHidden(true)
                } else { Image(systemName: "plus").ui(18).frame(width: 27) }
                Text(provider.name).ui(14, .medium).lineLimit(1)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").ui(13, .semibold) }
            }
            .padding(.horizontal, 14).frame(height: 60)
            .insetWell(color: selected ? Theme.selection : Theme.inset)
            .contentShape(Rectangle())
        }
        .controlID("runtime-\(provider.id)").accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func editor(_ draft: Binding<RuntimeProvider>) -> some View {
        let provider = draft.wrappedValue
        var configured = provider
        configured.command = (try? SettingsCommand.parse(command)) ?? []
        let drivers: [RuntimeProvider.Driver] = [.acp, .cli, .api]
        let saved = runtime.providers.contains(provider) && SettingsCommand.format(provider.command) == command
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                InsetSeg(items: ["ACP", "CLI", "API"], selected: Binding(
                    get: { drivers.firstIndex(of: provider.driver) ?? 0 },
                    set: { draft.driver.wrappedValue = drivers[$0] }))
                if provider.id == "custom" {
                    WorkbenchTextField("基座名称", text: draft.name, icon: nil)
                }
                if configured.supportsModel {
                    Text("默认模型").ui(13)
                    WorkbenchTextField("模型名称", text: draft.model, icon: nil).controlID("runtime-model")
                } else { Spacer() }
            }
            if provider.driver == .api {
                HStack {
                    Text("接口地址").ui(13)
                    WorkbenchTextField("HTTPS Endpoint", text: draft.endpoint, icon: nil).controlID("runtime-endpoint")
                    if provider.credentialRef.isEmpty {
                        Text("环境变量名").ui(13)
                        WorkbenchTextField("API_KEY", text: draft.apiKeyEnv, icon: nil).frame(width: 174)
                    } else {
                        Text("凭据引用").ui(13)
                        WorkbenchTextField("keychain:", text: draft.credentialRef, icon: nil).frame(width: 174)
                    }
                }
            } else {
                HStack {
                    Text("启动命令").ui(13)
                    WorkbenchTextField("可执行文件路径与参数", text: $command, icon: "terminal").controlID("runtime-command")
                }
            }
            HStack {
                if !result.isEmpty {
                    Text(result).ui(13, .medium)
                        .scrollTargetFrame(result == "已收到基座回复" ? "runtime-connected" : "runtime-failed")
                }
                Spacer()
                ActionButton(testing ? "检测中" : "检测连通性", kind: .outline) { testing = true }
                    .disabled(!saved || testing || config.store == nil).controlID("runtime-probe")
                    .help("向此基座发送一条简短测试消息")
                if !saved || runtime.defaultProvider != provider.id {
                    ActionButton(saved ? "设为默认" : "保存并设为默认", kind: .primary) { save(provider) }
                        .controlID("runtime-save")
                } else { Text("默认基座").ui(13, .medium, Theme.done) }
            }
            .task(id: testing) {
                guard testing, let store = config.store else { return }
                let bridge = HarnessBridge(home: store.profile, provider: provider.id)
                let message: String
                do {
                    let session = try await bridge.open()
                    let reply = try await bridge.prompt(session.id, "只回复 OK，不调用工具。", access: .noTools, timeout: .seconds(20))
                    message = reply.isEmpty ? "未收到回复" : "已收到基座回复"
                } catch { message = error.localizedDescription }
                await bridge.shutdown()
                if !Task.isCancelled {
                    if editing == provider && saved { result = message }
                    testing = false
                }
            }
        }
    }

    private func save(_ provider: RuntimeProvider) {
        config.save { draft in
            var next = provider
            next.command = provider.driver == .api ? [] : try SettingsCommand.parse(command)
            if provider.driver != .api { next.endpoint = "" }
            if let i = draft.runtime.providers.firstIndex(where: { $0.id == provider.id }) {
                draft.runtime.providers[i] = next
            } else { draft.runtime.providers.append(next) }
            draft.runtime.defaultProvider = provider.id
        }
    }

    private var overrides: some View {
        let keys: [WritableKeyPath<RuntimeBindings, String?>] = [\.interactive, \.route, \.polish, \.summarize]
        let titles = ["问答", "派发", "润色", "摘要"]
        let options = [SelectOption("", "跟随默认")] + runtime.providers.map {
            SelectOption($0.id, $0.name, brand: BrandLogos.resolve($0.id))
        }
        return VStack(alignment: .leading, spacing: 8) {
            ActionButton("按用途覆盖", icon: overridesOpen ? "chevron.down" : "chevron.right") { overridesOpen.toggle() }
            if overridesOpen {
                LazyVGrid(columns: [GridItem(), GridItem()]) {
                    ForEach(keys.indices, id: \.self) { index in
                        let key = keys[index]
                        HStack {
                            Text(titles[index])
                            Spacer()
                            SelectMenu(value: runtime.bindings[keyPath: key] ?? "", options: options) { id in
                                config.save { $0.runtime.bindings[keyPath: key] = id.isEmpty ? nil : id }
                            }
                        }.padding(.horizontal, 8)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
