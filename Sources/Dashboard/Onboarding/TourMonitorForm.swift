import SwiftUI
import Instrument
import WorkbenchCore

struct TourMonitorForm: View {
    let model: Workspace
    @State private var envName = "测试站"
    @State private var host = ""
    @State private var user = ""
    @State private var secret = "~/.ssh/id_ed25519"
    @State private var passwordMode = false
    @State private var savedNote = ""
    @State private var issue = ""
    private var config: ConfigState { model.config }

    private var repoPath: String {
        let current = config.value.monitor.defaultWorkspace
        if !current.isEmpty { return current }
        return config.value.workspaces.first(where: \.enabled)?.path ?? ""
    }

    var body: some View {
        let existingCount = config.value.monitor.targets.count(where: \.enabled)
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "folder").ui(12.5, .medium, Theme.control)
                if !repoPath.isEmpty {
                    Text("代码仓库：" + (repoPath as NSString).lastPathComponent).ui(12, .medium).lineLimit(1)
                    Text("复用第 1 步目录").ui(11, .regular, Theme.control)
                } else {
                    Text("尚未选择巡检关联的代码仓库").ui(12, .regular, Theme.control)
                }
                Spacer(minLength: 4)
                if existingCount > 0 && config.value.monitor.enabled {
                    readyTag("已启用 \(existingCount) 个环境 ✓")
                }
                ActionButton(repoPath.isEmpty ? "选择目录" : "更换", height: 22, action: pickRepo)
                    .controlID("tour-monitor-repo")
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .insetWell(radius: 9, color: Theme.inset)
            .hairline(radius: 9, color: Theme.lineSoft)

            VStack(spacing: 7) {
                HStack(spacing: 8) {
                    labeledField("环境名称", "测试站", text: $envName, id: "tour-monitor-name")
                    labeledField("服务器地址", "IP 或主机名", text: $host, id: "tour-monitor-host")
                }
                HStack(spacing: 8) {
                    labeledField("SSH 用户", "deploy", text: $user, id: "tour-monitor-user")
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(passwordMode ? "SSH 密码" : "认证私钥").ui(11, .medium, Theme.control)
                            Spacer()
                            Button {
                                passwordMode.toggle()
                                secret = passwordMode ? "" : "~/.ssh/id_ed25519"
                            } label: {
                                Text(passwordMode ? "改用私钥" : "改用密码").ui(10.5, .medium, Theme.control)
                            }
                            .buttonStyle(.plain).focusEffectDisabled()
                            .controlID("tour-monitor-auth-toggle")
                        }
                        WorkbenchTextField(passwordMode ? "输入密码" : "~/.ssh/id_ed25519", text: $secret,
                                           icon: nil, height: 28, size: 12, secure: passwordMode)
                            .controlID("tour-monitor-secret")
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    Image(systemName: "lock").ui(10.5, .medium, Theme.control)
                    Text(!issue.isEmpty ? issue : !savedNote.isEmpty ? savedNote : "凭据仅存本机 0600 加密文件")
                        .ui(11, .regular, !issue.isEmpty ? Theme.failed : !savedNote.isEmpty ? Theme.done : Theme.control)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                ActionButton("保存并开启监控", kind: .outline, height: 26, action: saveEnvironment)
                    .disabled(host.trimmingCharacters(in: .whitespaces).isEmpty)
                    .controlID("tour-monitor-save")
            }
        }
        .onAppear {
            if let first = config.value.monitor.targets.first {
                envName = first.name
                if let conn = try? config.store?.monitorConnections(for: [first])[first.id] {
                    host = conn.addresses
                    user = conn.user
                    switch conn.auth {
                    case .sshKey(let key): passwordMode = false; secret = key.isEmpty ? "~/.ssh/id_ed25519" : key
                    case .password(let pwd): passwordMode = true; secret = pwd
                    }
                }
            }
        }
    }

    private func labeledField(_ title: String, _ placeholder: String, text: Binding<String>, id: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).ui(11, .medium, Theme.control)
            WorkbenchTextField(placeholder, text: text, icon: nil, height: 28, size: 12).controlID(id)
        }
        .frame(maxWidth: .infinity)
    }

    private func pickRepo() {
        guard let url = LocalDirectories.choose("选择代码仓库").first else { return }
        config.save { draft in
            draft.monitor.defaultWorkspace = url.path
            if !draft.workspaces.contains(where: { $0.path == url.path }) {
                draft.workspaces.append(.init(id: UUID().uuidString.lowercased(), path: url.path, name: url.lastPathComponent))
            }
        }
    }

    private func saveEnvironment() {
        let trimmedHost = host.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedName = envName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = trimmedName.isEmpty ? "测试站" : trimmedName
        guard !trimmedHost.isEmpty else { issue = "请先填写服务器地址"; return }
        issue = ""
        let targetID = config.value.monitor.targets.first?.id ?? ("target-" + UUID().uuidString.lowercased().prefix(8))
        let workspacePath = repoPath
        let ok = config.save { draft in
            draft.monitor.enabled = true
            if !workspacePath.isEmpty { draft.monitor.defaultWorkspace = workspacePath }
            if let index = draft.monitor.targets.firstIndex(where: { $0.id == targetID }) {
                draft.monitor.targets[index].name = finalName
                draft.monitor.targets[index].enabled = true
            } else {
                draft.monitor.targets.append(.init(id: targetID, name: finalName, enabled: true))
            }
        }
        guard ok else { issue = config.error; return }
        if let store = config.store {
            do {
                try store.updateMonitorConnection(for: targetID) { conn in
                    conn.addresses = trimmedHost
                    conn.user = user.trimmingCharacters(in: .whitespacesAndNewlines)
                    let credential = secret.trimmingCharacters(in: .whitespacesAndNewlines)
                    conn.auth = passwordMode ? .password(credential) : .sshKey(credential)
                }
            } catch {
                issue = error.localizedDescription
                return
            }
        }
        savedNote = "已保存并开启「\(finalName)」监控 ✓"
    }
}
