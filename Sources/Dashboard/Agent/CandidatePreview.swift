import SwiftUI
import Instrument
import WorkbenchCore

enum CandidatePreviewLayout {
    enum Side: Equatable { case trailing, leading }

    struct Placement: Equatable {
        let cardRect: CGRect
        let panelFrame: CGRect
        let side: Side
    }

    static let cardWidth: CGFloat = 304
    static let gap: CGFloat = 8
    static let shadowInset: CGFloat = 24
    static let screenMargin: CGFloat = 12
    static let minCardHeight: CGFloat = 104
    static let maxCardHeight: CGFloat = 220

    static func place(anchor: CGRect, cardHeight: CGFloat, screen: CGRect?) -> Placement {
        let height = min(max(cardHeight.rounded(.up), minCardHeight), maxCardHeight)
        let width = cardWidth
        let side: Side
        var cardX = anchor.maxX + gap
        if let screen {
            if cardX + width <= screen.maxX - screenMargin {
                side = .trailing
            } else if anchor.minX - gap - width >= screen.minX + screenMargin {
                cardX = anchor.minX - gap - width
                side = .leading
            } else {
                side = .trailing
                cardX = min(max(cardX, screen.minX + screenMargin), screen.maxX - screenMargin - width)
            }
        } else {
            side = .trailing
        }

        // AppKit screen coordinates grow upwards; align top edge with the candidate dropdown.
        var cardY = anchor.maxY - height
        if let screen {
            let minY = screen.minY + screenMargin
            let maxY = screen.maxY - screenMargin - height
            if maxY >= minY {
                cardY = min(max(cardY, minY), maxY)
            }
        }

        let cardRect = CGRect(x: cardX.rounded(), y: cardY.rounded(), width: width, height: height)
        let panelFrame = cardRect.insetBy(dx: -shadowInset, dy: -shadowInset)
        return Placement(cardRect: cardRect, panelFrame: panelFrame, side: side)
    }
}

final class CandidateListAnchorView: NSView {
    weak var state: AgentState?

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        MainActor.assumeIsolated { state?.repositionPreviewPanel() }
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        MainActor.assumeIsolated {
            state?.candidateListView = window == nil ? nil : self
            if window == nil { state?.clearPreview(releaseCache: false) }
            else { state?.syncPreviewPanel() }
        }
    }
}

struct CandidateListAnchor: NSViewRepresentable {
    let state: AgentState

    func makeNSView(context: Context) -> CandidateListAnchorView {
        let view = CandidateListAnchorView()
        view.state = state
        return view
    }

    func updateNSView(_ view: CandidateListAnchorView, context: Context) {
        view.state = state
        if view.window != nil { state.candidateListView = view }
    }
}

@MainActor final class CandidatePreviewPanel: NSPanel {
    private let controller: NSHostingController<CandidatePreviewSurface>
    private weak var hostParent: NSWindow?
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    init() {
        let inset = CandidatePreviewLayout.shadowInset
        controller = NSHostingController(rootView: CandidatePreviewSurface(candidate: nil, turn: nil, loading: false, inset: inset))
        controller.sizingOptions = []
        controller.safeAreaRegions = []
        let initial = CGSize(width: CandidatePreviewLayout.cardWidth + inset * 2,
                             height: CandidatePreviewLayout.minCardHeight + inset * 2)
        super.init(contentRect: CGRect(origin: .zero, size: initial),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        isMovable = false
        isRestorable = false
        animationBehavior = .none
        controller.view.frame = CGRect(origin: .zero, size: initial)
        contentView = controller.view
    }

    func present(candidate: RouterCandidate, turn: ConversationTurnPreview?, loading: Bool,
                 anchoredTo anchor: NSView, in parent: NSWindow) {
        let inset = CandidatePreviewLayout.shadowInset
        let totalWidth = CandidatePreviewLayout.cardWidth + inset * 2
        controller.rootView = CandidatePreviewSurface(candidate: candidate, turn: turn, loading: loading, inset: inset)
        let measured = controller.sizeThatFits(in: CGSize(width: totalWidth, height: .greatestFiniteMagnitude))
        let fitted = measured.height - inset * 2
        let anchorInWindow = anchor.convert(anchor.bounds, to: nil)
        let anchorOnScreen = parent.convertToScreen(anchorInWindow)
        let screen = (parent.screen ?? NSScreen.main)?.visibleFrame
        let layout = CandidatePreviewLayout.place(anchor: anchorOnScreen, cardHeight: fitted, screen: screen)
        level = parent.level
        collectionBehavior = parent.collectionBehavior
        if frame != layout.panelFrame {
            setFrame(layout.panelFrame, display: true)
            controller.view.frame = CGRect(origin: .zero, size: layout.panelFrame.size)
        }
        if hostParent !== parent {
            hostParent?.removeChildWindow(self)
            parent.addChildWindow(self, ordered: .above)
            hostParent = parent
        }
        if !isVisible {
            orderFrontRegardless()
            order(.above, relativeTo: parent.windowNumber)
        }
        controller.view.layoutSubtreeIfNeeded()
        displayIfNeeded()
    }

    func hide() {
        hostParent?.removeChildWindow(self)
        hostParent = nil
        orderOut(nil)
        contentView = nil
    }
}

private struct PreviewShadowLayer: NSViewRepresentable {
    let radius: CGFloat

    final class ShadowView: NSView {
        var radius: CGFloat = 16
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func layout() {
            super.layout()
            let path = CGMutablePath()
            path.addRoundedRect(in: bounds, cornerWidth: radius, cornerHeight: radius)
            layer?.shadowPath = path
        }
    }

    func makeNSView(context: Context) -> ShadowView {
        let view = ShadowView()
        view.radius = radius
        view.wantsLayer = true
        if let layer = view.layer {
            layer.masksToBounds = false
            layer.shadowColor = NSColor(rgb: 0x05060A).cgColor
            layer.shadowOpacity = 0.24
            layer.shadowRadius = 16
            layer.shadowOffset = CGSize(width: 0, height: -6)
        }
        return view
    }

    func updateNSView(_ view: ShadowView, context: Context) {
        view.radius = radius
        view.needsLayout = true
    }
}

private struct CandidatePreviewSurface: View {
    let candidate: RouterCandidate?
    let turn: ConversationTurnPreview?
    let loading: Bool
    let inset: CGFloat

    var body: some View {
        Group {
            if let candidate {
                CandidatePreviewCard(candidate: candidate, turn: turn, loading: loading)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(inset)
        .fixedSize(horizontal: false, vertical: true)
    }
}

private struct CandidatePreviewCard: View {
    let candidate: RouterCandidate
    let turn: ConversationTurnPreview?
    let loading: Bool

    private var ago: String {
        guard candidate.updatedAt != .distantPast else { return "" }
        let minutes = Int(-candidate.updatedAt.timeIntervalSinceNow / 60)
        if minutes < 1 { return "刚刚" }
        if minutes < 60 { return "\(minutes)m 前" }
        if minutes < 1440 { return "\(minutes / 60)h 前" }
        return "\(minutes / 1440) 天前"
    }

    private var replyTitle: String {
        guard let turn else { return "回答" }
        switch turn.replyKind {
        case .answer, .pending: return "回答"
        case .progress: return "进展"
        case .thinking: return "思维链"
        }
    }

    private var replyTag: String? {
        guard let turn else { return nil }
        switch turn.replyKind {
        case .progress: return "进行中"
        case .thinking: return "思考中"
        case .answer, .pending: return nil
        }
    }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .circular)
        let questionText = turn?.question ?? (candidate.lastUserQuestion.isEmpty ? candidate.summaryText : candidate.lastUserQuestion)
        VStack(alignment: .leading, spacing: 9) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("提问").ui(10.5, .medium, HudPalette.muted)
                    Spacer(minLength: 4)
                    if !ago.isEmpty {
                        Text(ago).ui(10.5, .regular, HudPalette.faint).fixedSize()
                    }
                }
                Text(verbatim: questionText)
                    .ui(12.5, .medium, HudPalette.primary)
                    .lineSpacing(3)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Hairline(color: Color.white.opacity(0.07))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(replyTitle).ui(10.5, .medium, replyTag == nil ? HudPalette.muted : HudPalette.soft)
                    if let tag = replyTag {
                        Text(tag)
                            .ui(10, .medium, HudPalette.soft)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(HudPalette.soft.opacity(0.14), in: Capsule())
                    }
                    Spacer(minLength: 0)
                }
                replyBody
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(width: CandidatePreviewLayout.cardWidth, alignment: .leading)
        .background(HudPalette.elevated, in: shape)
        .overlay {
            shape.strokeBorder(Color.white.opacity(0.09), lineWidth: Theme.pixel)
                .allowsHitTesting(false)
        }
        .background { PreviewShadowLayer(radius: 16) }
        .controlID("agent-candidate-preview")
    }

    @ViewBuilder private var replyBody: some View {
        if turn == nil {
            Text(loading ? "正在读取最近对话" : "正在准备预览")
                .ui(12, .regular, HudPalette.faint)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else if let turn, turn.replyKind != .pending, !turn.reply.isEmpty {
            let color = turn.replyKind == .thinking ? HudPalette.muted : HudPalette.detail
            Text(verbatim: turn.reply)
                .ui(12, .regular, color)
                .lineSpacing(3.5)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true)
        } else {
            let notice = turn?.hasHistory == false ? "暂无本地对话记录" : "尚未回复，等待对方回应"
            Text(notice)
                .ui(12, .regular, HudPalette.faint)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
