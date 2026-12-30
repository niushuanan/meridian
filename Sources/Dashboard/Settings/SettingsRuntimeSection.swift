import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct SettingsRuntimeSection: View {
    let config: ConfigState
    @Environment(\.tourShowcase) private var demo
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
        .init(id: "dsh", name: "DeepSeek Harness", driver: .acp, command: ["dsh", "--profile", "acp"]),
        .init(id: "custom", name: "自定义", driver: .cli)
    ]
    static let logos = presets.compactMap { BrandLogos.resolve($0.id) }

    private var providers: [RuntimeProvider] {
        Self.presets.map { item in runtime.providers.first { $0.id == item.id } ?? item }
            + runtime.providers.filter { item in !Self.presets.contains { $0.id == item.id } }
    }

    var body: some View {
        VStack(spacing: demo == nil ? 16 : 8) {
            RuntimeBranchDiagram(logo: editing.flatMap { BrandLogos.resolve($0.id) },
                                 engine: editing?.name ?? "选择引擎", agentName: config.value.agentDisplayName ?? Page.agent.title)
                .padding(.vertical, 14).frame(maxWidth: .infinity).insetWell(radius: 12).id("runtime-overview")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 8) {
                ForEach(providers) { provider in
                    choice(provider)
                }
            }.id("runtime-choices")
            if let provider = editing {
                // AppKit reads the outgoing field once more when a reset removes its provider.
                editor(Binding(get: { editing ?? provider }, set: { editing = $0 }))
                    .padding(16).surfaceCard(radius: 12)
            }
            if !runtime.providers.isEmpty {
                overrides.padding(.horizontal, 16).padding(.vertical, 10).surfaceCard(radius: 12)
            }
        }
        .onChange(of: runtime.defaultProvider, initial: true) { selectDefault() }
        .onChange(of: runtime.providers) { selectDefault() }
        .onChange(of: demo?.engine, initial: true) { _, id in
            if let id, let provider = providers.first(where: { $0.id == id }) { select(provider) }
        }
        .onChange(of: demo?.expanded, initial: true) { _, expanded in
            if let expanded { overridesOpen = expanded }
        }
        .onChange(of: editing) { result = ""; testing = false }
        .onChange(of: command) { result = ""; testing = false }
    }

    private func selectDefault() {
        editing = runtime.providers.first { $0.id == runtime.defaultProvider }
        command = SettingsCommand.format(editing?.command ?? [])
    }

    private func select(_ provider: RuntimeProvider) {
        editing = provider
        command = SettingsCommand.format(provider.command)
    }

    private func choice(_ provider: RuntimeProvider) -> some View {
        let selected = editing?.id == provider.id
        return Button { select(provider) } label: {
            HStack(spacing: 8) {
                if let logo = BrandLogos.resolve(provider.id) {
                    BrandSymbol(brand: logo).frame(width: 27, height: 27).accessibilityHidden(true)
                } else { Image(systemName: "plus").ui(18, .regular, Theme.control).frame(width: 27) }
                Text(provider.name).ui(13.5, selected ? .semibold : .medium, selected ? Theme.ink : Theme.ink2)
                    .lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if selected { Image(systemName: "checkmark").ui(13, .semibold) }
            }
            .padding(.horizontal, 12).frame(height: 60)
            .insetWell(radius: 10, color: selected ? Theme.selection : Theme.inset)
            .overlay { if selected { Color.clear.hairline(radius: 10, color: Theme.line) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .tourCue(provider.id == "dsh" ? .harness : nil)
        .controlID("runtime-\(provider.id)").accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func editor(_ draft: Binding<RuntimeProvider>) -> some View {
        let provider = draft.wrappedValue
        var configured = provider
        var issue: String?
        if provider.driver != .api {
            do { configured.command = try SettingsCommand.parse(command) }
            catch { issue = error.localizedDescription }
        }
        let drivers: [RuntimeProvider.Driver] = [.acp, .cli, .api]
        let saved = runtime.providers.contains(provider) && SettingsCommand.format(provider.command) == command
        return VStack(spacing: 10) {
            HStack(spacing: 12) {
                InsetSeg(items: ["ACP", "CLI", "API"], selected: Binding(
                    get: { drivers.firstIndex(of: provider.driver) ?? 0 },
                    set: { i in
                        let driver = drivers[i]
                        guard driver != provider.driver else { return }
                        draft.driver.wrappedValue = driver
                        if provider.id == "dsh", driver != .api {
                            command = driver == .acp ? "dsh --profile acp" : "dsh --profile headless -"
                        }
                    })).help(explanation(provider.driver))
                if provider.id == "custom" {
                    WorkbenchTextField("引擎名称", text: draft.name, icon: nil)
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
                    WorkbenchTextField("可执行文件路径与参数", text: $command, icon: nil).controlID("runtime-command")
                }
            }
            HStack {
                if let issue {
                    Text(issue).ui(12.5, .regular, Theme.failed)
                } else if !result.isEmpty {
                    Text(result).ui(13, .medium)
                        .scrollTargetFrame(result == "已收到引擎回复" ? "runtime-connected" : "runtime-failed")
                }
                Spacer()
                ActionButton(testing ? "检测中" : "测试连接", icon: "bolt.horizontal", kind: .outline) { testing = true }
                    .disabled(!saved || testing || config.store == nil).controlID("runtime-probe")
                    .help("向此引擎发送一条简短测试消息")
                if !saved || runtime.defaultProvider != provider.id {
                    ActionButton(saved ? "设为默认" : "保存并设为默认", kind: .primary) { save(provider) }
                        .controlID("runtime-save")
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "checkmark.circle.fill").accessibilityHidden(true)
                        Text("默认")
                    }.ui(13, .medium, Theme.done)
                }
            }
            .task(id: testing) {
                guard testing, let store = config.store else { return }
                let bridge = HarnessBridge(home: store.profile, provider: provider.id)
                let message: String
                do {
                    let session = try await bridge.open()
                    let reply = try await bridge.prompt(session.id, "只回复 OK，不调用工具。", access: .noTools, timeout: .seconds(20))
                    message = reply.isEmpty ? "未收到回复" : "已收到引擎回复"
                } catch { message = error.localizedDescription }
                await bridge.shutdown()
                if !Task.isCancelled {
                    if editing == provider && saved { result = message }
                    testing = false
                }
            }
        }
    }

    private func explanation(_ driver: RuntimeProvider.Driver) -> String {
        switch driver {
        case .acp: "通过本机工具持续对话，支持流式回复。"
        case .cli: "每次请求都运行一次本机命令，读取命令的输出。"
        case .api: "直接连接模型服务，密钥可以通过环境变量提供。"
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
        let scenes: [(key: WritableKeyPath<RuntimeBindings, String?>, title: String, icon: String)] = [
            (\.interactive, "问答", "magnifyingglass"), (\.route, "路由", "arrow.triangle.branch"),
            (\.polish, "口述", "waveform"), (\.summarize, "摘要", "text.alignleft")
        ]
        let options = [SelectOption("", "跟随默认", brand: BrandLogos.resolve(runtime.defaultProvider))] + runtime.providers.map {
            SelectOption($0.id, $0.name, brand: BrandLogos.resolve($0.id))
        }
        return VStack(alignment: .leading, spacing: 8) {
            FoldHeader(title: "分场景引擎", expanded: overridesOpen, fullWidth: true) {
                overridesOpen.toggle()
            }.controlID("runtime-overrides").tourCue(.overrides)
            SectionFold(expanded: overridesOpen) {
                VStack(spacing: 4) {
                    ForEach(scenes, id: \.title) { scene in
                        HStack {
                            Image(systemName: scene.icon).ui(13, .medium, Theme.control).frame(width: 16).accessibilityHidden(true)
                            Text(scene.title).ui(13)
                            Spacer()
                            SelectMenu(value: runtime.bindings[keyPath: scene.key] ?? "", options: options) { id in
                                config.save { $0.runtime.bindings[keyPath: scene.key] = id.isEmpty ? nil : id }
                            }.controlID("runtime-binding-\(scene.title)")
                        }.padding(.horizontal, 8)
                    }
                }.controlID("runtime-bindings")
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}
