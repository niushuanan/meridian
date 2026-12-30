import SwiftUI
import Instrument
import MenuPanel

struct TourFinale: View {
    let model: Workspace
    private let logos: [BrandLogos] = [.antigravity, .codex, .claudeCode, .openCode, .fish]

    var body: some View {
        VStack(spacing: 28) {
            VStack(spacing: 10) {
                Text("从第一件任务开始").ui(24, .semibold)
                Text("刚才用的是示范数据。你的任务、用量和设置都保留原样。").ui(13, .regular, Theme.control)
            }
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
            }.padding(18).insetWell(radius: 12)
            Text("路由范围在 \(model.agentName) 里改，监控环境在看板里改。系统设置管理全局引擎和交付阶段。")
                .ui(13, .regular, Theme.control).lineSpacing(4).fixedSize(horizontal: false, vertical: true)
            HStack {
                ActionButton("配置全局引擎", height: 34) { openSettings("runtime") }
                    .controlID("tour-settings")
                Spacer()
                ActionButton("进入工作台", kind: .primary, height: 34) { model.tour.dismiss() }
                    .controlID("tour-enter")
            }
        }
        .padding(30).frame(width: 624).floatingPanel(radius: 20)
        .overlay(alignment: .topTrailing) { TourClose(tour: model.tour).padding(14) }
        .controlID("tour-finale")
    }

    private func openSettings(_ section: String) {
        model.tour.dismiss()
        model.navigate(.settings, id: "section:" + section)
    }
}
