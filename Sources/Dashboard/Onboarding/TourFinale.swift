import SwiftUI
import Instrument
import MenuPanel

struct TourFinale: View {
    let model: Workspace
    private let logos: [BrandLogos] = [.antigravity, .codex, .claudeCode, .openCode, .deepSeek]

    var body: some View {
        VStack(spacing: 28) {
            Text("从四个交付环节开始").ui(24, .semibold).padding(.top, 12)
            StageMiniPreview(WorkflowConfig()) { openSettings("workflow") }
                .frame(height: 86).controlID("tour-workflow")
            VStack(alignment: .leading, spacing: 14) {
                Text("让你的 AI 帮你配置").ui(16, .semibold)
                HStack(spacing: 16) {
                    ForEach(logos, id: \.rawValue) { brand in
                        BrandSymbol(brand: brand).frame(width: 26, height: 26)
                    }
                    Spacer()
                    SettingsCopyButton(config: model.config, action: model.config.copySetupPrompt)
                        .controlID("tour-copy")
                }
            }.padding(20).insetWell(radius: 12)
            HStack {
                ActionButton("去系统设置", kind: .outline, height: 34) { openSettings("runtime") }
                    .controlID("tour-settings")
                Spacer()
                ActionButton("进入工作台", kind: .primary, height: 34) { model.tour.dismiss() }
                    .controlID("tour-enter")
            }
        }
        .padding(30).frame(width: 600).floatingPanel(radius: 20)
        .overlay(alignment: .topTrailing) { TourClose(tour: model.tour).padding(14) }
        .controlID("tour-finale")
    }

    private func openSettings(_ section: String) {
        model.tour.dismiss()
        model.navigate(.settings, id: "section:" + section)
    }
}
