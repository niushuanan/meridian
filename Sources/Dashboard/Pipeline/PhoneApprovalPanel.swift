import SwiftUI
import WorkbenchCore
import MenuPanel

struct PhoneApprovalPanel: View {
    let server: RemoteApprovalServer

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ToggleSwitch(title: "允许手机遥控", value: Binding(
                get: { server.enabled }, set: { $0 ? server.start() : server.stop() }
            )).controlID("phone-enable")
            if !server.issue.isEmpty { Text(server.issue).ui(12, .medium, Theme.control) }
            if server.enabled {
                if !server.network.isEmpty {
                    Text(server.network).textSelection(.enabled).ui(12, .medium)
                }
                Text(verbatim: "终端执行：tailscale serve --bg http://127.0.0.1:\(server.port)")
                    .textSelection(.enabled).ui(12, .regular, Theme.control)
                Hairline()
                HStack {
                    if !server.code.isEmpty {
                        Text(server.code).font(.system(size: 17, weight: .semibold, design: .monospaced))
                            .textSelection(.enabled)
                        Text("5 分钟内有效，仅用一次").ui(12, .regular, Theme.control)
                    }
                    Spacer()
                    ActionButton(server.code.isEmpty ? "生成配对码" : "换一个", height: 24) { server.renew() }
                        .controlID("phone-renew")
                }
                ForEach(server.devices) { device in
                    HStack(spacing: 6) {
                        Text(device.name).ui(13, .medium)
                        Text(device.allowed ? "已允许" : "请核对手机上的编号").ui(11.5, .regular, Theme.control)
                        Spacer(minLength: 0)
                        if !device.allowed {
                            ActionButton("允许该设备", kind: .primary, tint: Theme.merged) { server.allow(device.id) }
                                .controlID("phone-allow")
                        }
                        ActionButton(device.allowed ? "撤销" : "拒绝") { server.revoke(device.id) }
                            .controlID("phone-revoke-" + device.id)
                    }
                }
            } else {
                Text("开启后仅监听本机。手机访问需配置 Tailscale Serve，并在这台 Mac 上确认配对。")
                    .ui(12, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(13).surfaceCard()
    }
}
