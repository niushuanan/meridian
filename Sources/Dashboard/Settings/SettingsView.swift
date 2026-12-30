import SwiftUI
import Instrument

struct SettingsView: View {
    let model: Workspace
    @Environment(\.tourShowcase) private var demo
    @State private var current = 1
    @State private var atEnd = false
    @State private var confirmReset = false
    private var config: ConfigState { model.config }
    private let labels = ["AI 引擎", "协作工具", "交付阶段", "工作区与预设", "体检与备份"]
    private let headings = ["AI 驱动引擎", "协作 Agent 与接力方式", "任务交付阶段",
                            "工作区、指令预设与侧栏", "系统体检与高级工具"]
    private let descriptions = [
        "选择默认引擎，负责 ⌘K 问答、语音路由和巡检分析。",
        "管理接入的 AI 编程工具，让它们各自独立工作，或按顺序分工接力。",
        "设置交付流水线中的阶段和进度，修改时可以实时预览。",
        "管理常用指令、本机代码目录和项目分组，调整左侧导航栏。",
        "检查本机连接和工具配置，导入或备份你的工作台设置。"
    ]

    var body: some View {
        VStack(spacing: 0) {
            PageHeader(page: .settings) { _ in
                Spacer()
                SettingsCopyButton(config: config, title: "导出", kind: .ghost) { exportConfig() }
                    .help("将 JSON 配置复制到剪贴板")
                ActionButton("恢复默认") { confirmReset = true }
            }
            if !config.error.isEmpty {
                Text(config.error).ui(13, .medium, Theme.failed).padding(12).textSelection(.enabled)
            }
            GeometryReader { area in
                let wide = area.size.width + (model.sidebarCollapsed ? 0 : Theme.sidebarWidth) >= 1040
                let anchor = tourAnchor(height: area.size.height)
                ScrollViewReader { reader in
                    HStack(alignment: .top, spacing: 22) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                setup
                                    .onGeometryChange(for: Bool.self) { $0.frame(in: .scrollView).maxY > 0 }
                                    action: { if $0 { current = 1 } }
                                ForEach(1...5, id: \.self) { number in
                                    section(number, columns: wide && area.size.width >= 926)
                                        .frame(minHeight: demo == nil ? nil : area.size.height, alignment: .topLeading)
                                        .id(number)
                                        .onGeometryChange(for: Bool.self) { proxy in
                                            let rect = proxy.frame(in: .scrollView(axis: .vertical))
                                            return rect.minY <= 48 && rect.maxY > 48
                                        } action: { if $0 { current = number } }
                                }
                            }
                            .padding(.top, 10).padding(.bottom, 32)
                        }
                        .onScrollGeometryChange(for: Bool.self) { geometry in
                            geometry.visibleRect.maxY >= geometry.contentSize.height - 1
                        } action: { _, bottom in atEnd = bottom }
                        .onChange(of: model.settingsSection, initial: true) {
                            guard let section = model.settingsSection else { return }
                            // Changing motion preferences restarts the scene at section 1.
                            if section != 1 || anchor == nil { reader.scrollTo(section, anchor: .top) }
                            model.settingsSection = nil
                        }
                        .onChange(of: anchor, initial: true) { _, anchor in
                            guard let anchor else { return }
                            withAnimation(demo?.reduced == true ? nil : .easeInOut(duration: 0.28)) {
                                reader.scrollTo(anchor, anchor: .top)
                            }
                        }
                        if wide || demo != nil { anchors(reader) }
                    }
                }
                .frame(maxWidth: Theme.maxPageWidth).padding(.horizontal, 24)
                .frame(maxWidth: .infinity)
            }
        }
        .background(Theme.canvas)
        .alert("恢复默认设置？", isPresented: $confirmReset) {
            Button("取消", role: .cancel) {}
            Button("恢复默认", role: .destructive) { config.reset() }
        } message: {
            Text("这会替换当前配置，保留任务和用量记录。")
        }
    }

    private func tourAnchor(height: CGFloat) -> String? {
        switch demo?.beat.event {
        case .advanced: height >= 640 ? "runtime-overview" : "runtime-choices"
        case .harness where height < 640: "runtime-choices"
        default: nil
        }
    }

    private func exportConfig() {
        if let data = config.exportJSON() { config.copy(String(decoding: data, as: UTF8.self)) }
    }

    private var setup: some View {
        HStack(spacing: 12) {
            SpriteView(size: 26, poster: 0)
            Text("不想手动填？让你的 AI 帮你自动配好").ui(14, .medium)
            Spacer(minLength: 6)
            SettingsCopyButton(config: config, action: config.copySetupPrompt).controlID("settings-copy")
        }
        .padding(18)
        .background(LinearGradient(colors: [Theme.inset, Theme.merged.opacity(0.06)],
                                   startPoint: .leading, endPoint: .trailing),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .hairline(radius: 14).controlID("settings-setup")
    }

    private func section(_ number: Int, columns: Bool) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text("0\(number)").ui(13, .medium, Theme.muted).monospacedDigit()
                    Text(headings[number - 1]).ui(17, .semibold)
                }.scrollTargetFrame("settings-step-\(number)")
                Text(descriptions[number - 1]).ui(13, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
            }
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
                        .frame(width: demo == nil ? 125 : 106, height: 30, alignment: .leading).contentShape(Rectangle())
                }
                .accessibilityAddTraits(selected ? [.isSelected] : [])
                .controlID("settings-anchor-\(number)").tourCue(number == 3 ? .stages : nil)
            }
        }.padding(.top, 24)
    }
}
