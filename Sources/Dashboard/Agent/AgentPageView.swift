import SwiftUI
import Instrument
import WorkbenchCore

struct AgentPageView: View {
    static let heroSize: CGFloat = 240
    let model: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let state = model.agent
        let coordinator = model.coordinator
        VStack(spacing: 0) {
            PageHeader(page: .agent) { compactHeader in
                SuperadminHeaderControls(model: model, compactHeader: compactHeader)
            }
            GeometryReader { area in
                let width = area.size.width
                let compact = width < 860
                let dockWidth = Self.dockWidth(for: width)
                let chatInset: CGFloat = compact ? 14 : (width >= 1100 ? 28 : 24)
                let proseMax: CGFloat = !coordinator.dockOpen
                    ? min(740, max(360, width - 48))
                    : (compact ? 472 : (width >= 1100 ? 740 : 640))
                HStack(spacing: 0) {
                    if coordinator.dockOpen {
                        DeliveryDockView(
                            state: model.delivery,
                            approvals: model.approvals,
                            compact: compact,
                            onQuoteTask: coordinator.quoteTask,
                            onOpenFull: { model.navigate(.pipeline) },
                            onOpenHistory: { model.delivery.tab = .history; model.navigate(.pipeline) },
                            onOpenDigest: { model.navigate(.pipeline, id: "digest") }
                        )
                        .frame(width: dockWidth)
                        .transition(reduced ? .identity : .move(edge: .leading))
                    }
                    ZStack(alignment: .trailing) {
                        VStack(spacing: 0) {
                            SuperadminChatView(model: model, coordinator: coordinator,
                                               proseMax: proseMax, horizontalInset: chatInset)
                            SuperadminComposer(model: model, coordinator: coordinator, compact: compact,
                                               maxWidth: proseMax, horizontalInset: chatInset)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background(Theme.grouped)
                        .accessibilityHidden(model.delivery.inspected != nil)
                        if let item = model.delivery.inspected {
                            Theme.ink.opacity(0.055).contentShape(Rectangle())
                                .onTapGesture { model.delivery.selected = nil }
                                .transition(.opacity).accessibilityHidden(true)
                            DecisionDrawer(state: model.delivery, item: item, embedded: true)
                                .frame(width: min(Theme.inspectorWidth, max(320, width - (coordinator.dockOpen ? dockWidth : 0))))
                                .transition(reduced ? .identity : .move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .clipped()
                }
                .animation(reduced ? nil : .easeInOut(duration: 0.2), value: coordinator.dockOpen)
                .animation(reduced ? nil : FactoryStyle.motion, value: model.delivery.selected)
                .overlay(alignment: .bottom) {
                    if model.delivery.preview == nil, let feedback = model.delivery.launch {
                        LaunchToast(feedback: feedback, state: model.delivery)
                            .id(feedback.id).padding(.bottom, model.delivery.inspected == nil ? 24 : 72)
                            .transition(reduced ? .identity : .opacity.combined(with: .offset(y: 16)))
                    }
                }
                .animation(reduced ? nil : .spring(duration: 0.34, bounce: 0.14), value: model.delivery.launch?.id)
                .overlay {
                    if state.routing.presented {
                        ZStack {
                            Theme.canvas.contentShape(Rectangle()).onTapGesture { state.routing.close() }
                            RouterScopePanel(state: state.routing, height: area.size.height)
                        }
                    }
                }
                .environment(\.factoryAnimating,
                             model.delivery.visible && model.delivery.windowVisible && model.delivery.preview == nil && !reduced)
            }
        }
        .background(Theme.grouped)
        .onChange(of: model.config.value, initial: true) {
            state.workspace = model
            state.configure(model.config.value)
            coordinator.configure(model.config.value)
        }
    }

    static func dockWidth(for width: CGFloat) -> CGFloat {
        if width < 860 { return 248 }
        if width < 964 { return 284 }
        if width < 1100 { return 296 }
        if width < 1210 { return 316 }
        return 320
    }
}

private struct SuperadminHeaderControls: View {
    let model: Workspace
    let compactHeader: Bool

    var body: some View {
        let state = model.agent
        let coordinator = model.coordinator
        let routing = state.routing
        let prefCount = coordinator.activeConstraints.count
        let scopeTitle = compactHeader ? (routing.count > 0 ? "\(routing.count)" : "") : (routing.count > 0 ? "路由范围 · \(routing.count)" : "路由范围")
        let activeCount = model.delivery.activeCount
        let dockTitle = coordinator.dockOpen ? "" : (activeCount > 0 ? "交付 · \(activeCount)" : "交付")
        HStack(spacing: 6) {
            if coordinator.streaming {
                MatchingArc(state: state, compact: true)
                Text(coordinator.statusText).ui(11.5, .medium, Theme.ink2).fixedSize()
            } else {
                Text(coordinator.statusText).ui(11.5, .regular, Theme.muted).fixedSize()
            }
        }
        .allowsHitTesting(false)
        Spacer(minLength: 4)
        ActionButton(prefCount > 0 ? "偏好 · \(prefCount)" : "偏好", icon: "slider.horizontal.3",
                     tint: coordinator.preferencesOpen ? Theme.ink : nil, height: 26) {
            coordinator.preferencesOpen.toggle()
        }
        .controlID("agent-preferences").help("管理生效的长期偏好与约束")
        ActionButton(scopeTitle, icon: compactHeader ? "folder" : nil, height: 26) {
            state.recorder.cancel()
            if routing.presented { routing.close() } else { routing.presented = true }
        }
        .controlID("agent-scope").help("配置 Agent 路由范围")
        ActionButton(dockTitle, icon: "sidebar.left", kind: dockTitle.isEmpty ? .icon : .ghost, height: 26) {
            coordinator.dockOpen.toggle()
        }
        .controlID("agent-dock-toggle")
        .accessibilityLabel(coordinator.dockOpen ? "收起左侧交付栏" : "展开左侧交付栏")
        .help(coordinator.dockOpen ? "收起左侧交付栏 ⌘⇧D" : "展开左侧交付栏 ⌘⇧D")
        SuperadminHeaderActions(model: model, compactHeader: compactHeader)
    }
}

private struct SuperadminHeaderActions: View {
    private enum HeaderAction: Equatable { case none, capture, newChat, fullBoard, captureKey, wakeKey }
    let model: Workspace
    let compactHeader: Bool

    var body: some View {
        let coordinator = model.coordinator
        let recorder = model.agent.recorder
        if compactHeader {
            let options: [SelectOption<HeaderAction>] = [
                SelectOption(.newChat, "新建对话"),
                SelectOption(.capture, "截取窗口", detail: recorder.captureBinding.label),
                SelectOption(.fullBoard, "完整交付看板"),
                SelectOption(.captureKey, recorder.recordingCapture ? "按下截图组合键" : "修改截图快捷键", detail: recorder.captureBinding.label),
                SelectOption(.wakeKey, recorder.recordingWake ? "按下唤醒新键" : "修改唤醒快捷键", detail: recorder.binding.label)
            ]
            SelectMenu(value: HeaderAction.none, options: options, prompt: "更多操作", actions: true) { action in
                switch action {
                case .none: break
                case .newChat: coordinator.startNewConversation()
                case .capture: coordinator.captureWindow()
                case .fullBoard: model.navigate(.pipeline)
                case .captureKey: recorder.begin(.capture)
                case .wakeKey: recorder.begin(.wake)
                }
            }
            .controlID("agent-more")
        } else {
            let captureTint: Color? = recorder.recordingCapture ? Theme.merged : recorder.savedCapture ? Theme.done : nil
            let wakeTint: Color? = recorder.recordingWake ? Theme.merged : recorder.saved ? Theme.done : nil
            HStack(spacing: 6) {
                ActionButton("", icon: "square.and.pencil", kind: .icon, height: 26) {
                    coordinator.startNewConversation()
                }
                .controlID("agent-new-chat").accessibilityLabel("新建对话").help("新建对话")
                ActionButton(recorder.recordingCapture ? "按下组合键" : "截图 \(recorder.captureBinding.label)",
                             tint: captureTint, height: 26) { recorder.begin(.capture) }
                    .accessibilityLabel("修改截取窗口快捷键").help("点击修改截取窗口快捷键").controlID("agent-capture-key")
                ActionButton(recorder.recordingWake ? "按下新键" : recorder.binding.label,
                             tint: wakeTint, height: 26) { recorder.begin(.wake) }
                    .accessibilityLabel("修改全局唤醒快捷键").help("点击修改唤醒快捷键").controlID("agent-key")
            }
        }
    }
}
