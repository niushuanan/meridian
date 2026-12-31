import SwiftUI
import Instrument

struct TourFinale: View {
    let model: Workspace
    private var workflow: WorkflowConfig { model.config.value.workflow }

    var body: some View {
        VStack(spacing: 22) {
            HStack(spacing: 6) {
                Text("一切就绪，开启")
                TourBrushMark.hundred.frame(height: 46)
                Text("研发流")
            }
            .ui(24, .semibold).accessibilityElement(children: .combine)
            .scrollTargetFrame("tour-headline")
            VStack(spacing: 10) {
                HStack {
                    Text("交付流程").ui(16, .semibold)
                    if let outside = workflow.outside {
                        Text("汇报和日常事务走" + outside.name).ui(12.5, .regular, Theme.control)
                            .scrollTargetFrame("tour-outside-" + outside.name)
                    }
                    Spacer()
                    ActionButton("调整阶段", icon: "slider.horizontal.3", kind: .outline) { openSettings("workflow") }
                        .controlID("settings-expand")
                }
                StageMiniPreview(workflow, showsProgress: false)
            }.controlID("tour-workflow")
            VStack(alignment: .leading, spacing: 14) {
                Text("让你的 AI 帮你配置").ui(16, .semibold)
                HStack(spacing: 16) {
                    ForEach(SettingsRuntimeSection.logos, id: \.rawValue) { brand in
                        BrandSymbol(brand: brand).frame(width: 26, height: 26)
                    }
                    Spacer()
                    SettingsCopyButton(config: model.config, action: model.config.copySetupPrompt)
                        .controlID("tour-copy")
                }
            }.padding(18).insetWell(radius: 12)
            HStack {
                ActionButton("配置全局引擎", kind: .outline, height: 34) { openSettings("runtime") }
                    .controlID("tour-settings")
                Spacer()
                ActionButton("进入工作台", kind: .primary, height: 34) { model.tour.dismiss() }
                    .controlID("tour-enter")
            }
        }
        .padding(30).frame(width: 624).floatingPanel(radius: 18)
        .overlay(alignment: .topTrailing) { TourClose(tour: model.tour).padding(14) }
        .controlID("tour-finale")
    }

    private func openSettings(_ section: String) {
        model.tour.dismiss()
        model.navigate(.settings, id: "section:" + section)
    }
}
