import SwiftUI
import Instrument
import WorkbenchCore
import MenuPanel

struct WorkspaceEditor: View {
    let model: Workspace
    let item: WorkspaceEntry
    let update: ((inout WorkspaceEntry) -> Void) -> Void
    private var config: ConfigState { model.config }
    private var state: EfficiencyState { model.efficiency }
    private var status: RepositoryStatus? { state.statuses[item.id] }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                field("工作区名称", "名称", \.name).controlID("workspace-name-\(item.id)")
                if !config.value.projects.isEmpty {
                    Text("归属项目").ui(12)
                    SelectMenu(value: item.projectID, options: [SelectOption("", "不归并项目")] +
                               config.value.projects.map { SelectOption($0.id, $0.name) }, maxWidth: 128) { id in
                        update { $0.projectID = id }
                    }.controlID("workspace-project-\(item.id)")
                }
            }
            HStack(spacing: 6) {
                field("工作区路径", "目录", \.path)
                ActionButton("", icon: "trash") {
                    config.save { draft in draft.workspaces.removeAll { $0.id == item.id } }
                }.help("移除工作区").accessibilityLabel("移除工作区").controlID("workspace-delete-\(item.id)")
            }
            HStack {
                Text("开发效能与 CI 适配").ui(11, .medium, Theme.muted).fixedSize()
                Hairline()
            }
            ToggleSwitch(title: "计入开发效能统计", value: Binding(get: { item.trackEfficiency }, set: { enabled in
                update { $0.trackEfficiency = enabled }
            })).controlID("efficiency-track-\(item.id)")
            if item.trackEfficiency {
                HStack {
                    Text("CI 适配器").ui(12)
                    SelectMenu(value: item.ciAdapter, options: CIAdapter.allCases.map { SelectOption($0, $0.label) }) { adapter in
                        update { $0.ciAdapter = adapter }
                    }.controlID("ci-adapter-\(item.id)")
                    Spacer()
                }
                Text(hint).ui(11, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
                if item.ciAdapter == .codeup || (item.ciAdapter == .auto && status?.adapter == .codeup) {
                    field("组织 ID", "自动识别", \.organizationId).controlID("ci-org-\(item.id)")
                    field("仓库路径", "自动识别", \.repositoryPath).controlID("ci-path-\(item.id)")
                    field("钥匙串服务名", "留空使用 aliyun，请勿填写密钥", \.keychainService)
                        .controlID("ci-keychain-\(item.id)")
                }
                if item.ciAdapter != .none {
                    Hairline()
                    connection
                }
            }
        }.padding(10).insetWell(radius: 8).hairline(radius: 8).id(item.id)
    }

    private func field(_ title: String, _ prompt: String, _ key: WritableKeyPath<WorkspaceEntry, String>) -> some View {
        HStack(spacing: 6) {
            Text(title).ui(12).fixedSize()
            SettingField(title: prompt, value: item[keyPath: key]) { value in
                update { $0[keyPath: key] = value.trimmingCharacters(in: .whitespacesAndNewlines) }
            }.accessibilityLabel(title)
        }
    }

    private var hint: String {
        switch item.ciAdapter {
        case .auto: "从 origin 自动识别 GitHub、云效 Codeup 或 GitLab。"
        case .github: "从 origin 读取仓库，使用本机 gh 登录状态。"
        case .gitlab: "从 origin 读取主机和项目路径，使用本机 glab 登录状态。"
        case .codeup: "从 origin 读取组织与仓库，可在下方覆盖。"
        case .none: "仅统计本地提交，不连接 CI。"
        }
    }

    private var connection: some View {
        let ready = status?.ready == true
        let message = status?.issue ?? ""
        let checking = state.checking == item.id
        let stamp = status?.synced.map { " · " + Display.date($0, "MM-dd HH:mm") + " 已同步" } ?? ""
        let platform = item.ciAdapter == .auto ? status?.adapter.label ?? "" : ""
        let connected = platform.isEmpty ? "凭据就绪" : platform + " 已连"
        let text = !item.enabled ? "工作区已停用" : checking ? "连接中…" :
            (ready ? connected : message.isEmpty ? "尚未测试" : "未连接") + stamp
        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if ready && item.enabled { Image(systemName: "checkmark").ui(11, .semibold, Theme.done) }
                Text(text).ui(11, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                ActionButton("测试连接", kind: .outline, height: 24) { run(false) }
                    .controlID("ci-probe-\(item.id)")
                ActionButton("立即同步", kind: .outline, height: 24) { run(true) }
                    .controlID("ci-sync-\(item.id)")
            }.disabled(!item.enabled || !state.checking.isEmpty || config.store == nil)
            if !message.isEmpty && !checking {
                Text(message).ui(11, .regular, Theme.waiting).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func run(_ sync: Bool) {
        NSApp.keyWindow?.makeFirstResponder(nil)
        if let entry = config.value.workspaces.first(where: { $0.id == item.id }) {
            state.check(entry, config: config, sync: sync)
        }
    }
}
