import SwiftUI
import Instrument

struct SettingsView: View {
    let model: Workspace
    @State private var current = 1
    @State private var atEnd = false
    @State private var confirmReset = false
    private var config: ConfigState { model.config }
    private var active: Bool { model.page == .settings && !model.tourActive }
    private let labels = ["AI 基座", "协作 Agent", "交付环节", "工作区与监控", "CLI 与自检"]
    private let headings = ["AI 核心底座", "协作 Agent 与多 Agent 循环", "交付环节与实时预览",
                            "工作区、项目归并与监控", "CLI 与健康自检"]

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(page: .settings) { _ in
                Spacer()
                SettingsCopyButton(config: config, title: "导出", kind: .outline) { exportConfig() }
                    .help("将 JSON 配置复制到剪贴板")
                ActionButton("恢复默认", kind: .outline) { confirmReset = true }
            }
            if !config.error.isEmpty {
                Text(config.error).ui(13, .medium, Theme.failed).padding(12).textSelection(.enabled)
            }
            GeometryReader { area in
                let wide = area.size.width + (model.sidebarCollapsed ? 0 : Theme.sidebarWidth) >= 1040
                ScrollViewReader { reader in
                    HStack(alignment: .top, spacing: 22) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                setup
                                    .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).maxY > 0 }
                                    action: { if $0 { current = 1 } }
                                ForEach(1...5, id: \.self) { number in
                                    section(number, columns: wide && area.size.width >= 926)
                                        .id(number)
                                        .onGeometryChange(for: Bool.self) { proxy in
                                            let rect = proxy.frame(in: .scrollView(axis: .vertical))
                                            return rect.minY <= 48 && rect.maxY > 48
                                        } action: { if $0 { current = number } }
                                }
                            }
                            .padding(.top, 24).padding(.bottom, 32)
                        }
                        .onScrollGeometryChange(for: Bool.self) { geometry in
                            geometry.visibleRect.maxY >= geometry.contentSize.height - 1
                        } action: { _, bottom in atEnd = bottom }
                        .onChange(of: model.settingsSection, initial: true) {
                            guard let section = model.settingsSection else { return }
                            reader.scrollTo(section, anchor: .top)
                            model.settingsSection = nil
                        }
                        if wide { anchors(reader) }
                    }
                }
                .frame(maxWidth: Theme.maxPageWidth).padding(.horizontal, 24)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Theme.canvas)
        .task(id: active) { if active { await config.detect() } }
        .onChange(of: config.health == nil) {
            if active && config.health == nil { Task { await config.detect() } }
        }
        .alert("恢复默认设置？", isPresented: $confirmReset) {
            Button("取消", role: .cancel) {}
            Button("恢复默认", role: .destructive) { config.reset() }
        } message: {
            Text("这会替换当前配置，保留任务和用量记录。")
        }
    }

    private func exportConfig() {
        if let data = config.exportJSON() { config.copy(String(decoding: data, as: UTF8.self)) }
    }

    private var setup: some View {
        VStack(spacing: 18) {
            HStack(spacing: 10) {
                SpriteView(size: 30, poster: 0)
                Text("把配置 Skill 发给你的 Agent，自动完成配置").ui(15, .semibold)
                Spacer(minLength: 6)
                SettingsCopyButton(config: config, action: config.copySetupPrompt).controlID("settings-copy")
            }
            Hairline()
            AutoSetupFlowDiagram()
        }
        .padding(20)
        .background(LinearGradient(colors: [Theme.inset, Theme.merged.opacity(0.06)],
                                   startPoint: .leading, endPoint: .trailing), in: RoundedRectangle(cornerRadius: 14))
        .hairline(radius: 14).controlID("settings-setup")
    }

    private func section(_ number: Int, columns: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(spacing: 10) {
                Text("STEP 0\(number)").ui(12, .semibold, Theme.canvas)
                    .padding(.horizontal, 9).padding(.vertical, 4).background(Theme.graphite, in: Capsule())
                Text(headings[number - 1]).ui(17, .semibold)
            }.scrollTargetFrame("settings-step-\(number)")
            switch number {
            case 1: SettingsRuntimeSection(config: config)
            case 2: SettingsAgentsSection(config: config)
            case 3: SettingsStagesSection(config: config, columns: columns)
            case 4: SettingsWorkspaceSection(model: model, columns: columns)
            default: SettingsProtocolSection(model: model, exportConfig: exportConfig)
            }
            if number < 5 { Hairline().padding(.top, 8) }
        }.padding(.top, 26)
    }

    private func anchors(_ reader: ScrollViewProxy) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(1...5, id: \.self) { number in
                let selected = (atEnd ? 5 : current) == number
                Button {
                    reader.scrollTo(number, anchor: .top)
                } label: {
                    Text("0\(number)  \(labels[number - 1])")
                        .ui(13, selected ? .semibold : .regular, selected ? Theme.ink : Theme.control)
                        .frame(width: 125, height: 30, alignment: .leading).contentShape(Rectangle())
                }
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .controlID("settings-anchor-\(number)")
            }
        }.padding(.top, 24)
    }
}
