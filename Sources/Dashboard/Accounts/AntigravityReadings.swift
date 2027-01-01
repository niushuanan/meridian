import SwiftUI
import MenuPanel
import WorkbenchCore

struct AntigravityReadings: View {
    @Environment(Workspace.self) private var workspace
    let probe: AntigravityQuota
    @State private var readings = [AntigravityQuota.Bucket]()
    @State private var issue = ""
    @State private var manual = false
    @State private var nextRead = Date.distantPast

    var body: some View {
        let active = workspace.page == .accounts && workspace.delivery.windowVisible
        let now = workspace.accounts.now
        let busy = active && (manual || now >= nextRead)
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                BrandSymbol(brand: .antigravity).frame(width: 16, height: 16)
                Text("Antigravity 官方额度").ui(13, .medium)
                if !issue.isEmpty { Text(issue).ui(11.5, .regular, Theme.control) }
                Spacer(minLength: 0)
                ActionButton("刷新", icon: "arrow.clockwise", spinning: busy) { manual = true }
                    .disabled(busy).controlLabel("刷新 Antigravity 额度")
            }.padding(.horizontal, 14).frame(minHeight: 40)
            ForEach(readings) { item in
                Hairline()
                HStack(spacing: 12) {
                    Text(item.family).ui(12, .medium).frame(maxWidth: .infinity, alignment: .leading)
                    Text(item.window).ui(12, .regular, Theme.control)
                    ShareBar(fraction: item.remaining / 100).frame(width: 96)
                    Text("剩余 " + Display.percent(item.remaining)).ui(12, .medium)
                        .frame(width: 76, alignment: .trailing)
                    Text(item.reset.map { Display.date($0, "MM/dd HH:mm") + " 重置" } ?? "")
                        .ui(11.5, .regular, Theme.control).frame(width: 118, alignment: .trailing)
                }.padding(.horizontal, 14).frame(height: 32).controlID("quota-" + item.id)
            }
        }.surfaceCard()
        .task(id: busy) {
            guard busy else { return }
            defer { manual = false }
            do {
                let next = try await probe.read(allowPrompt: manual)
                guard !Task.isCancelled else { return }
                readings = next
                issue = ""
            } catch {
                guard !Task.isCancelled else { return }
                readings = []
                issue = error.localizedDescription
            }
            nextRead = now.addingTimeInterval(AccountState.autoRefreshInterval)
        }
    }
}
