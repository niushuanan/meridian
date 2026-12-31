import SwiftUI
import WorkbenchCore

extension MonitorConnection {
    var summary: String {
        guard let first = hosts.first else {
            return legacyHostCount > 0 ? "已在配置文件中设置 \(legacyHostCount) 台服务器" : "未配置服务器连接"
        }
        let login = user.isEmpty ? "" : user + "@"
        let suffix = port.flatMap { $0 == 22 ? nil : ":\($0)" } ?? ""
        let count = max(hosts.count, legacyHostCount)
        let more = count > 1 ? " 等 \(count) 台" : ""
        return login + first + suffix + more + " · " + (usesPassword ? "密码" : "SSH 密钥")
    }

    fileprivate var usesPassword: Bool {
        if case .password = auth { return true }
        return false
    }
}

struct BoardEnvEditor: View {
    let id: String
    let connection: MonitorConnection
    let save: ((inout MonitorConnection) throws -> Void) -> Void
    @State private var passwordMode: Bool?

    var body: some View {
        let password = passwordMode ?? connection.usesPassword
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                label("服务器地址")
                let hint = connection.legacyHostCount > 0 ? "填写新地址将替换原服务器列表" : "多台服务器用逗号或空格分隔"
                SettingField(title: hint, value: connection.addresses) { addresses in
                    save { $0.addresses = addresses }
                }.controlID("target-hosts-" + id)
            }
            HStack(spacing: 8) {
                label("登录用户")
                SettingField(title: "用户名", value: connection.user) { value in
                    save { $0.user = value.trimmingCharacters(in: .whitespacesAndNewlines) }
                }.controlID("target-user-" + id)
                Text("SSH 端口").ui(12, .medium, Theme.control)
                SettingField(title: "22", value: connection.port.map(String.init) ?? "", digitsOnly: true) { value in
                    save { try $0.setPort(value) }
                }.frame(width: 82).controlID("target-port-" + id)
            }
            HStack(spacing: 8) {
                label("认证方式")
                InsetSeg(items: ["SSH 密钥", "密码"], selected: Binding(
                    get: { password ? 1 : 0 }, set: { passwordMode = $0 == 1 }
                )).controlID("target-auth-" + id)
            }
            HStack(spacing: 8) {
                if password {
                    label("登录密码")
                    SettingField(title: "输入密码", value: credential(password: true), secure: true) { value in
                        save { $0.auth = .password(value) }
                    }.controlID("target-password-" + id)
                } else {
                    label("私钥路径")
                    SettingField(title: "~/.ssh/id_ed25519", value: credential(password: false)) { value in
                        save { $0.auth = .sshKey(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    }.controlID("target-sshKey-" + id)
                    ActionButton("选择密钥", action: chooseKey).controlID("target-choose-key-" + id)
                }
            }
            HStack(spacing: 8) {
                label("跳板机（选填）")
                SettingField(title: "user@bastion，留空直连", value: connection.jumpHost) { value in
                    save { $0.jumpHost = value.trimmingCharacters(in: .whitespacesAndNewlines) }
                }.controlID("target-jumpHost-" + id)
            }
        }.controlID("target-editor-" + id)
    }

    private func label(_ text: String) -> some View {
        Text(text).ui(12, .medium, Theme.control).frame(width: 88, alignment: .leading)
    }

    // Switching tabs only previews the other method. Replace credentials when the user enters a new one.
    private func credential(password: Bool) -> String {
        switch (password, connection.auth) {
        case (true, .password(let value)), (false, .sshKey(let value)): value
        default: ""
        }
    }

    private func chooseKey() {
        let panel = NSOpenPanel()
        panel.prompt = "选择密钥"
        panel.showsHiddenFiles = true
        panel.directoryURL = FileManager.default.homeDirectoryForCurrentUser.appending(path: ".ssh", directoryHint: .isDirectory)
        if panel.runModal() == .OK, let file = panel.url {
            save { $0.auth = .sshKey(file.path) }
        }
    }
}
