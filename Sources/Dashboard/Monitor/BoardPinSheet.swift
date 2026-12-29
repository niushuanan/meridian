import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct BoardPinSheet: View {
    let state: BoardState
    let entry: BoardPinEntry
    let openPipeline: (String) -> Void
    @State private var noteMode = false
    @State private var declineMode = false
    @State private var userNote = ""
    @State private var declineReason = ""
    @State private var showRawSample = false
    @State private var mediaIndex = 0
    @State private var player = MediaPlayer()

    private var pin: BoardPin { entry.pin }
    private var currentMedia: WorkMedia? {
        guard !pin.media.isEmpty else { return nil }
        return pin.media[min(mediaIndex, pin.media.count - 1)]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(pin.title).ui(17, .semibold).fixedSize(horizontal: false, vertical: true)
                    evidenceBlock
                    if !pin.origin.isEmpty { originBlock }
                    visualStage
                    if showRawSample && !pin.rawSample.isEmpty {
                        Text(pin.rawSample).ui(11.5, .regular, Theme.control)
                            .textSelection(.enabled).padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .insetWell(radius: 8, color: Theme.inset)
                    }
                    if let flow = entry.flow {
                        flowBanner(flow)
                    }
                }.padding(20)
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(maxHeight: pin.media.isEmpty ? 340 : 450)
            Hairline()
            decisionFooter
        }
        .frame(width: 720)
        .fixedSize(horizontal: false, vertical: true)
        .surfaceCard(radius: 14).contentShape(Rectangle())
        .controlID("board-pin-sheet")
        .onChange(of: currentMedia?.path, initial: true) { _, _ in
            if let file = currentMedia {
                player.load(file, pixels: 1360, animate: false, autoplay: false)
            } else { player.clear() }
        }
        .onDisappear { player.clear() }
    }

    private var header: some View {
        let wash = pin.kind == .frontend ? WorkState.needsYou.wash : BoardPalette.indigoWash
        let ink = pin.kind == .frontend ? WorkState.needsYou.ink : BoardPalette.indigoInk
        return HStack(spacing: 10) {
            Text("\(pin.kind.label) · \(pin.environment)")
                .ui(11.5, .medium, ink).padding(.horizontal, 8).frame(height: 22)
                .insetWell(radius: 6, color: wash)
            Text("\(BoardClock.shortLabel(pin.day, today: state.snapshot.today)) 03:00 推送")
                .ui(12, .regular, Theme.muted)
            Spacer(minLength: 0)
            if let file = currentMedia {
                ActionButton("在访达显示", icon: "folder", kind: .outline) { state.reveal(file.path) }
            }
            ActionButton("", icon: "xmark") { state.selectedPinID = nil }.controlLabel("关闭画板详情")
        }.padding(.horizontal, 18).frame(height: 46).ruled()
    }

    private var evidenceBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !pin.metrics.isEmpty {
                HStack(spacing: 18) {
                    ForEach(pin.metrics) { metric in
                        HStack(spacing: 5) {
                            Text(metric.value).ui(13.5, .semibold, Theme.ink)
                            Text(metric.label).ui(12, .regular, Theme.control)
                        }
                    }
                }
            }
            if !pin.evidence.isEmpty {
                Text(pin.evidence).ui(12.5, .regular, Theme.ink2).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .insetWell(radius: 10, color: Theme.inset)
    }

    private var originBlock: some View {
        HStack(alignment: .top, spacing: 10) {
            Text("代码溯源")
                .ui(11, .medium, Theme.control).padding(.horizontal, 7).frame(height: 21)
                .insetWell(radius: 5, color: Theme.inset)
            Text(pin.origin).ui(12.5, .regular, Theme.ink2).lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .surfaceCard(radius: 10)
    }

    @ViewBuilder
    private var visualStage: some View {
        VStack(alignment: .leading, spacing: 10) {
            if pin.media.count > 1 {
                HStack(spacing: 6) {
                    ForEach(pin.media.indices, id: \.self) { idx in
                        let selected = idx == mediaIndex
                        Button { mediaIndex = idx } label: {
                            Text(pin.media[idx].caption).ui(11.5, selected ? .semibold : .regular, selected ? Theme.ink : Theme.control)
                                .padding(.horizontal, 9).frame(height: 24)
                                .insetWell(radius: 6, color: selected ? Theme.canvas : .clear)
                        }.buttonStyle(.plain).focusEffectDisabled()
                    }
                }.padding(3).insetWell(radius: 8, color: Theme.inset)
            }
            if let image = player.image {
                Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: 230)
                    .padding(8).surfaceCard(radius: 10)
            } else if pin.kind == .backend {
                backendDiagram
            } else if !pin.proposal.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("优化方案摘要").ui(12, .semibold, Theme.ink)
                    Text(pin.proposal).ui(12.5, .regular, Theme.ink2).lineSpacing(3)
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading).surfaceCard(radius: 10)
            }
            if !pin.modules.isEmpty {
                Text("涉及模块：" + pin.modules).ui(11.5, .regular, Theme.muted)
            } else if pin.kind == .frontend && !pin.media.isEmpty {
                Text("✓ 已预生成设计基准，点击执行将跳过重复出图").ui(11.5, .regular, Theme.control)
            }
        }
    }

    private var backendDiagram: some View {
        let steps = pin.proposal.split(separator: "→").map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("当前卡点").ui(11, .medium, BoardPalette.roseInk)
                    .padding(.horizontal, 8).frame(height: 22).insetWell(radius: 6, color: BoardPalette.roseWash)
                Text(pin.evidence.isEmpty ? pin.summary : pin.evidence)
                    .ui(12, .regular, Theme.ink2).lineLimit(2)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .surfaceCard(radius: 8, edge: BoardPalette.roseEdge)
            }
            HStack {
                Spacer()
                Text("↓ 拟改架构思路").ui(11, .regular, Theme.muted)
                Spacer()
            }
            HStack(spacing: 8) {
                Text("拟改方案").ui(11, .medium, Theme.done)
                    .padding(.horizontal, 8).frame(height: 22).insetWell(radius: 6, color: WorkState.done.wash)
                if steps.count >= 2 {
                    ForEach(steps.indices, id: \.self) { i in
                        Text(steps[i]).ui(11.5, .medium, Theme.ink).lineLimit(2)
                            .padding(.horizontal, 9).padding(.vertical, 7)
                            .frame(maxWidth: .infinity)
                            .surfaceCard(radius: 8, edge: i == steps.count - 1 ? Theme.done.opacity(0.45) : Theme.line)
                        if i < steps.count - 1 {
                            Image(systemName: "arrow.right").ui(10, .medium, Theme.muted)
                        }
                    }
                } else {
                    Text(pin.proposal.isEmpty ? "对照源码定位根因并补充回归单测" : pin.proposal)
                        .ui(12, .medium, Theme.ink).padding(.horizontal, 10).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .surfaceCard(radius: 8, edge: Theme.done.opacity(0.45))
                }
            }
        }
        .padding(14).insetWell(radius: 10, color: BoardPalette.canvasBg).hairline(radius: 10)
    }

    private func flowBanner(_ flow: BoardFlowLink) -> some View {
        HStack(spacing: 10) {
            ClientLine(sources: flow.sources, size: 16)
            Text("已汇入交付流水线 · \(flow.stageLabel) · \(flow.statusLine)").ui(12, .medium, Theme.done)
            Spacer()
            ActionButton("在交付流水线查看", icon: "arrow.up.right", kind: .outline) { openPipeline(flow.taskID) }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .insetWell(radius: 9, color: WorkState.done.wash)
    }

    private var decisionFooter: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                ActionButton("OK，直接执行", brand: .antigravity, kind: noteMode ? .outline : .primary) {
                    state.execute(pin)
                }.controlID("board-act-direct")
                ActionButton("采纳并补充意见", icon: "text.bubble", kind: .outline) {
                    declineMode = false
                    noteMode.toggle()
                }.controlID("board-act-note")
                ActionButton("不同意", kind: .ghost, tint: Theme.control) {
                    noteMode = false
                    declineMode.toggle()
                }.controlID("board-act-decline")
                Spacer()
                if !pin.rawSample.isEmpty {
                    ActionButton(showRawSample ? "收起原始样本" : "查看脱敏错误样本", icon: "doc.text", kind: .ghost) {
                        showRawSample.toggle()
                    }
                }
            }
            if noteMode {
                HStack(spacing: 8) {
                    WorkbenchTextField("输入你的补充意见（例如：把按钮收到右侧，先只改主组件）",
                                       text: $userNote, height: 32, focusOnAppear: true,
                                       submit: { state.execute(pin, note: userNote) },
                                       cancel: { noteMode = false })
                    ActionButton("发给新 Antigravity 对话", icon: "arrow.up.right", kind: .primary, height: 32) {
                        state.execute(pin, note: userNote)
                    }.controlID("board-send-note")
                }
            } else if declineMode {
                HStack(spacing: 8) {
                    WorkbenchTextField("留一句不同意的理由，下次巡检自动避开同类建议（可选）",
                                       text: $declineReason, height: 32, focusOnAppear: true,
                                       submit: { state.decline(pin, reason: declineReason) },
                                       cancel: { declineMode = false })
                    ActionButton("确认不同意", kind: .remove, height: 32) {
                        state.decline(pin, reason: declineReason)
                    }.controlID("board-confirm-decline")
                }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 12)
    }
}
