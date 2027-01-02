import SwiftUI
import Instrument
import MenuPanel

struct TourStepIllustration: View {
    let step: TourStep
    let model: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing: 8) {
            graphic.frame(height: 50)
            Text(step.summary)
                .ui(12, .regular, Theme.ink2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .scrollTargetFrame("tour-body")
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: .infinity)
        .insetWell(radius: 11, color: Theme.inset)
        .hairline(radius: 11, color: Theme.lineSoft)
    }

    @ViewBuilder private var graphic: some View {
        switch step {
        case .commander: commanderArt
        case .overview: overviewArt
        case .accounts: accountsArt
        case .monitor: monitorArt
        case .pipeline: pipelineArt
        }
    }

    private var commanderArt: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) {
                Image(systemName: "waveform").ui(13, .medium, Theme.merged)
                SpriteView(size: 32, poster: reduced ? 0 : nil)
            }
            flowArrow
            HStack(spacing: 5) {
                if let logo = BrandLogos.resolve(model.config.value.runtime.defaultProvider) {
                    BrandSymbol(brand: logo).frame(width: 16, height: 16)
                } else {
                    Image(systemName: "cpu").ui(14, .medium, Theme.ink)
                }
                Text("AI 引擎").ui(11.5, .medium)
            }
            .padding(.horizontal, 10).frame(height: 30)
            .surfaceCard(radius: 8, edge: Theme.lineSoft)
            flowArrow
            HStack(spacing: 5) {
                Image(systemName: "folder").ui(13, .medium, Theme.control)
                Text("项目对话").ui(11.5, .medium)
            }
            .padding(.horizontal, 10).frame(height: 30)
            .surfaceCard(radius: 8, edge: Theme.lineSoft)
        }
    }

    private var overviewArt: some View {
        HStack(spacing: 16) {
            HStack(spacing: 8) {
                HStack(alignment: .bottom, spacing: 5) {
                    miniBar(12, Theme.line)
                    miniBar(22, Theme.control)
                    miniBar(16, Theme.line)
                    miniBar(26, Theme.graphite)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Token 账单").ui(11.5, .semibold)
                    Text("自动读取 ✓").ui(10.5, .medium, Theme.done)
                }
            }
            Hairline(axis: .vertical).frame(height: 32)
            HStack(spacing: 8) {
                VStack(spacing: 3) {
                    HStack(spacing: 3) {
                        heatCell(0); heatCell(2); heatCell(3); heatCell(1)
                    }
                    HStack(spacing: 3) {
                        heatCell(1); heatCell(4); heatCell(2); heatCell(3)
                    }
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text("Git 与 CI 效能").ui(11.5, .semibold)
                    Text("提交 · 一次通过率").ui(10.5, .regular, Theme.control)
                }
            }
        }
    }

    private var accountsArt: some View {
        HStack(spacing: 10) {
            quotaCard("当前账号", percent: "14%", fill: 0.18, tone: Theme.failed)
            VStack(spacing: 2) {
                Image(systemName: "arrow.right").ui(11, .semibold, Theme.control)
                Text("自动切号").ui(10, .medium, Theme.control)
            }
            quotaCard("备用账号", percent: "96%", fill: 0.92, tone: Theme.done)
        }
    }

    private var monitorArt: some View {
        HStack(spacing: 12) {
            monitorNode("server.rack", "线上日志", Theme.control)
            flowArrow
            HStack(spacing: 6) {
                SpriteView(size: 24, poster: reduced ? 0 : nil)
                Text("AI 归因简报").ui(11.5, .medium)
            }
            .padding(.horizontal, 10).frame(height: 32)
            .surfaceCard(radius: 8, edge: Theme.lineSoft)
            flowArrow
            monitorNode("checkmark.circle.fill", "拍板派修", Theme.done)
        }
    }

    private var pipelineArt: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                ForEach([BrandLogos.antigravity, .codex, .claudeCode], id: \.rawValue) { brand in
                    BrandSymbol(brand: brand).frame(width: 15, height: 15)
                }
                Image(systemName: "arrow.right").ui(10, .medium, Theme.faint)
                stageChip("01 开发", false)
                stageChip("02 复审", false)
                stageChip("04 验收", false)
                stageChip("05 确认拍板", true)
            }
        }
    }

    private var flowArrow: some View {
        Image(systemName: "arrow.right").ui(11, .medium, Theme.faint)
    }

    private func miniBar(_ height: CGFloat, _ color: Color) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous).fill(color).frame(width: 6, height: height)
    }

    private func heatCell(_ level: Int) -> some View {
        RoundedRectangle(cornerRadius: 2, style: .continuous)
            .fill(Theme.heat[min(level, Theme.heat.count - 1)])
            .frame(width: 8, height: 8)
    }

    private func quotaCard(_ title: String, percent: String, fill: CGFloat, tone: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                Text(title).ui(10.5, .medium, Theme.ink2)
                Spacer(minLength: 6)
                Text(percent).ui(10.5, .semibold, tone)
            }
            GeometryReader { bar in
                ZStack(alignment: .leading) {
                    Capsule().fill(Theme.segTrack)
                    Capsule().fill(tone).frame(width: max(8, bar.size.width * fill))
                }
            }
            .frame(height: 5)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(width: 126)
        .surfaceCard(radius: 8, edge: Theme.lineSoft)
    }

    private func monitorNode(_ icon: String, _ title: String, _ tone: Color) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).ui(13, .medium, tone)
            Text(title).ui(11.5, .medium)
        }
        .padding(.horizontal, 10).frame(height: 32)
        .surfaceCard(radius: 8, edge: Theme.lineSoft)
    }

    private func stageChip(_ title: String, _ highlight: Bool) -> some View {
        Text(title)
            .ui(10.5, highlight ? .semibold : .medium, highlight ? Theme.waiting : Theme.ink2)
            .padding(.horizontal, 7).frame(height: 22)
            .insetWell(radius: 6, color: highlight ? Theme.waiting.opacity(0.14) : Theme.canvas)
            .hairline(radius: 6, color: highlight ? Theme.waiting.opacity(0.35) : Theme.lineSoft)
    }
}
