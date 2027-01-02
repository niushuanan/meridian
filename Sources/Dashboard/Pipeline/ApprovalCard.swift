import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct ApprovalList: View {
    let center: ApprovalCenter
    let entries: [ApprovalItem]
    var palette = false

    var body: some View {
        let count = entries.count { $0.status.active }
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                FactoryHeading(title: count > 0 ? "权限审批" : "权限审批记录",
                               count: count > 0 ? count : entries.count, color: Theme.ink2)
                Spacer()
                if count < entries.count {
                    ActionButton("清除已处理", height: 22) { center.clear(entries) }.controlID("approval-clear")
                }
            }.frame(height: 22)
            if !center.issue.isEmpty {
                Text(center.issue).ui(12, .medium, Theme.control)
                ActionButton("重新读取", action: center.refresh)
            }
            ForEach(entries) { item in
                ApprovalCard(center: center, item: item, palette: palette, holdPosition: count > 0)
            }
        }
    }
}

private struct ApprovalCard: View {
    let center: ApprovalCenter
    let item: ApprovalItem
    let palette, holdPosition: Bool
    @State private var expanded = false
    @State private var held = false

    private var title: String {
        let origin = item.local ? "⌘K" : item.project
        return [item.source, origin, item.call.title].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var body: some View {
        if item.status.active || (held && holdPosition) {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 7) {
                    if let brand = BrandLogos.provider(item.source) {
                        BrandSymbol(brand: brand).frame(width: 15, height: 15)
                    }
                    Text(verbatim: title).ui(13, .semibold).lineLimit(1).help(title)
                    Spacer(minLength: 0)
                    if item.status.active {
                        Text(item.statusText).ui(11.5, .medium, Theme.control).fixedSize()
                            .help(item.writeIssue ?? item.statusText)
                    }
                }
                command
                if item.status.active { actions }
                else { receipt.frame(height: 28) }
            }
            .padding(13).surfaceCard()
            .onAppear { held = true }
        } else {
            receipt.padding(12).insetWell().onAppear { held = false }
        }
    }

    private var actions: some View {
        HStack(spacing: 5) {
            ActionButton("批准执行", kind: .primary, tint: Theme.merged) { center.decide(item.id, .once) }
                .controlID("approve-" + item.id)
            ActionButton("拒绝") { center.decide(item.id, .reject) }
                .controlID(palette && item.local ? "command-deny" : "reject-" + item.id)
            if palette && item.local {
                ActionButton("本会话放行") { center.decide(item.id, .session) }
                    .help("本次会话内再次使用「\(item.call.title)」时不再询问")
                ActionButton("仅复制文案") {
                    if center.decide(item.id, .copy) {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(item.call.copyText, forType: .string)
                    }
                }
            }
        }.disabled(item.status != .pending)
    }

    private var receipt: some View {
        HStack(spacing: 7) {
            if case .failed(let reason) = item.status {
                Image(systemName: "exclamationmark.triangle")
                Text(verbatim: reason).fixedSize(horizontal: false, vertical: true)
            } else {
                Image(systemName: "checkmark").foregroundStyle(item.status == .approved ? Theme.done : Theme.control)
                Text(item.status.label).fixedSize()
            }
            if !held || !holdPosition {
                Text(verbatim: "·  " + item.text.preview).fixedSize(horizontal: false, vertical: true).help(item.text.full)
            }
            Spacer(minLength: 0)
        }.ui(12.5, .regular, Theme.ink2).controlID("receipt-" + item.id)
    }

    private var command: some View {
        let text = item.text
        let directory = item.directory
        let warning = [text.warning, directory?.warning ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
        return VStack(alignment: .leading, spacing: 6) {
            if let directory {
                Text(verbatim: "工作目录  " + (expanded ? directory.full : directory.preview)).ui(11, .regular, Theme.control)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Text(verbatim: expanded ? text.full : text.preview)
                .font(.system(size: 12.5, design: .monospaced)).textSelection(.enabled).lineSpacing(2)
                .fixedSize(horizontal: false, vertical: true)
            if !warning.isEmpty || text.clipped || directory?.clipped == true {
                HStack {
                    Text(verbatim: warning).ui(11.5, .semibold, Theme.merged).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if text.clipped || directory?.clipped == true {
                        ActionButton(expanded ? "收起" : "查看完整内容", height: 21) { expanded.toggle() }
                            .controlID("expand-approval-" + item.id)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(9).insetWell(radius: 7)
    }
}
