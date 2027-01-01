import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct TourCommanderForm: View {
    let model: Workspace
    @State private var showCustom = false
    @State private var endpoint = ""
    @State private var apiKeyEnv = ""
    private var config: ConfigState { model.config }
    private var runtime: RuntimeConfig { config.value.runtime }

    private static let presets: [RuntimeProvider] = [
        ConfigDetect.agy,
        .init(id: "codex", name: "Codex", driver: .cli, command: ["codex", "exec", "-"]),
        .init(id: "claude-code", name: "Claude Code", driver: .cli, command: ["claude", "-p"]),
        .init(id: "custom", name: "自定义", driver: .api)
    ]

    var body: some View {
        let activeFolder = config.value.workspaces.first(where: \.enabled)
        VStack(alignment: .leading, spacing: 11) {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("选择默认 AI 引擎").ui(12, .semibold)
                    Spacer()
                    if !runtime.defaultProvider.isEmpty {
                        readyTag("已选定 ✓")
                    }
                }
                HStack(spacing: 7) {
                    ForEach(Self.presets) { preset in
                        engineTile(preset)
                    }
                }
                if showCustom {
                    HStack(spacing: 6) {
                        WorkbenchTextField("HTTPS 接口地址", text: $endpoint, icon: nil, height: 28, size: 12)
                            .controlID("tour-custom-endpoint")
                        WorkbenchTextField("API_KEY 环境变量名", text: $apiKeyEnv, icon: nil, height: 28, size: 12)
                            .frame(width: 146).controlID("tour-custom-env")
                        ActionButton("保存", kind: .primary, height: 28, action: saveCustom)
                            .disabled(endpoint.trimmingCharacters(in: .whitespaces).isEmpty)
                            .controlID("tour-custom-save")
                    }
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("添加 1 个代码目录").ui(12, .semibold)
                    Spacer()
                    Text("同步点亮效能统计与监控").ui(11, .regular, Theme.control)
                }
                HStack(spacing: 8) {
                    Image(systemName: "folder").ui(13, .medium, Theme.control)
                    if let folder = activeFolder {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(folder.name.isEmpty ? (folder.path as NSString).lastPathComponent : folder.name)
                                .ui(12.5, .medium).lineLimit(1)
                            Text((folder.path as NSString).abbreviatingWithTildeInPath)
                                .ui(11, .regular, Theme.control).lineLimit(1)
                        }
                        Spacer(minLength: 4)
                        readyTag("已就绪 ✓")
                    } else {
                        Text("尚未添加本机项目目录").ui(12, .regular, Theme.control)
                        Spacer(minLength: 4)
                    }
                    ActionButton(activeFolder == nil ? "选择目录" : "添加目录", kind: .outline, height: 26, action: pickFolder)
                        .controlID("tour-add-folder")
                }
                .padding(.horizontal, 10).padding(.vertical, 7)
                .insetWell(radius: 9, color: Theme.inset)
                .hairline(radius: 9, color: Theme.lineSoft)
            }
        }
    }

    private func engineTile(_ preset: RuntimeProvider) -> some View {
        let selected = runtime.defaultProvider == preset.id || (preset.id == "custom" && showCustom)
        let detected = config.health?.available.contains(preset.id) == true
        return Button { choose(preset) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 4) {
                    if let logo = BrandLogos.resolve(preset.id) {
                        BrandSymbol(brand: logo).frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "plus").ui(13, .medium, Theme.control).frame(width: 16, height: 16)
                    }
                    Spacer(minLength: 0)
                    if detected || selected {
                        Image(systemName: "checkmark.circle.fill")
                            .ui(11, .medium, detected ? Theme.done : Theme.ink)
                    }
                }
                Text(preset.name).ui(11.5, selected ? .semibold : .medium, selected ? Theme.ink : Theme.ink2).lineLimit(1)
            }
            .padding(.horizontal, 9).padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .insetWell(radius: 9, color: selected ? Theme.selection : Theme.canvas)
            .hairline(radius: 9, color: selected ? Theme.control : Theme.line)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .controlID("tour-engine-\(preset.id)")
    }

    private func choose(_ preset: RuntimeProvider) {
        if preset.id == "custom" {
            let saved = runtime.providers.first { $0.id == "custom" }
            endpoint = saved?.endpoint ?? ""
            apiKeyEnv = saved?.apiKeyEnv ?? ""
            showCustom = true
            return
        }
        showCustom = false
        config.save { draft in
            if !draft.runtime.providers.contains(where: { $0.id == preset.id }) {
                draft.runtime.providers.append(preset)
            }
            draft.runtime.defaultProvider = preset.id
        }
    }

    private func saveCustom() {
        let url = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        let key = apiKeyEnv.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !url.isEmpty else { return }
        config.save { draft in
            let item = RuntimeProvider(id: "custom", name: "自定义", driver: .api, endpoint: url, apiKeyEnv: key)
            if let index = draft.runtime.providers.firstIndex(where: { $0.id == "custom" }) {
                draft.runtime.providers[index] = item
            } else {
                draft.runtime.providers.append(item)
            }
            draft.runtime.defaultProvider = "custom"
        }
        showCustom = false
    }

    private func pickFolder() {
        guard let url = LocalDirectories.choose("添加代码目录").first else { return }
        config.save { draft in
            if let idx = draft.workspaces.firstIndex(where: { $0.path == url.path }) {
                draft.workspaces[idx].enabled = true
                draft.workspaces[idx].trackEfficiency = true
            } else {
                draft.workspaces.append(.init(id: UUID().uuidString.lowercased(), path: url.path, name: url.lastPathComponent))
            }
        }
    }
}

struct TourOverviewForm: View {
    let model: Workspace
    @State private var aliasDraft = ""
    private var config: ConfigState { model.config }
    private var workspace: WorkspaceEntry? { config.value.workspaces.first(where: \.enabled) }

    var body: some View {
        let adapters = CIAdapter.allCases
        let current = workspace?.ciAdapter ?? .auto
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "folder").ui(13, .medium, Theme.control)
                if let item = workspace {
                    Text(item.name.isEmpty ? (item.path as NSString).lastPathComponent : item.name)
                        .ui(12.5, .medium).lineLimit(1)
                    Text("复用第 1 步目录").ui(11, .regular, Theme.control)
                    Spacer(minLength: 4)
                    if let commits = model.efficiency.report?.commits, commits > 0 {
                        readyTag("已扫到 \(commits) 次提交 ✓")
                    } else {
                        readyTag("已关联工作区 ✓")
                    }
                } else {
                    Text("暂未添加代码目录（Token 统计仍自动生效）").ui(12, .regular, Theme.control)
                    Spacer(minLength: 4)
                    ActionButton("补选目录", kind: .outline, height: 24, action: addRepo)
                        .controlID("tour-overview-add-repo")
                }
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .insetWell(radius: 9, color: Theme.inset)
            .hairline(radius: 9, color: Theme.lineSoft)
            VStack(alignment: .leading, spacing: 5) {
                Text("CI 平台适配（可选，用于统计一次通过率）").ui(11.5, .medium, Theme.control)
                InsetSeg(items: ["自动识别", "GitHub", "云效", "GitLab", "仅本地"], selected: Binding(
                    get: { adapters.firstIndex(of: current) ?? 0 },
                    set: { idx in
                        guard let item = workspace, adapters.indices.contains(idx) else { return }
                        config.save { draft in
                            if let i = draft.workspaces.firstIndex(where: { $0.id == item.id }) {
                                draft.workspaces[i].ciAdapter = adapters[idx]
                            }
                        }
                    }
                ), compact: true)
                .disabled(workspace == nil)
                .controlID("tour-ci-adapter")
            }
            HStack(spacing: 8) {
                Text("Git 别名").ui(12, .medium, Theme.control).fixedSize()
                WorkbenchTextField("选填：本人其他邮箱或用户名，逗号分隔", text: $aliasDraft, icon: nil,
                                   height: 28, size: 12, submitOnBlur: true, submit: saveAliases)
                    .controlID("tour-git-aliases")
            }
        }
        .onAppear { aliasDraft = config.value.gitAuthorAliases?.joined(separator: "，") ?? "" }
    }

    private func saveAliases() {
        let items = aliasDraft.split { ",，".contains($0) }.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        config.save { $0.gitAuthorAliases = items.isEmpty ? nil : items }
    }

    private func addRepo() {
        guard let url = LocalDirectories.choose("添加代码目录").first else { return }
        config.save { draft in
            guard !draft.workspaces.contains(where: { $0.path == url.path }) else { return }
            draft.workspaces.append(.init(id: UUID().uuidString.lowercased(), path: url.path, name: url.lastPathComponent))
        }
        model.overviewTab = 1
    }
}

@MainActor func readyTag(_ text: String) -> some View {
    Text(text)
        .ui(11, .medium, Theme.done)
        .padding(.horizontal, 7).frame(height: 20)
        .insetWell(radius: 6, color: Theme.done.opacity(0.12))
}
