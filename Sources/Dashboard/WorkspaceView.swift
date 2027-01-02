import SwiftUI
import Instrument
import WorkbenchCore

struct WorkspaceView: View {
    let model: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let finish = model.delivery.finishPrompt
        let accountPrompt = model.accounts.prompt
        let relaySwitch = model.accounts.relayPrompt
        let removal = model.accounts.relayRemovePrompt
        let memoryQuit = model.memory.quitting
        let preview = model.delivery.preview
        let request = model.board.production
        let image = model.board.preview
        let attachment = model.agent.floating ? nil : model.agent.previewAttachment
        let covered = model.tourActive || finish != nil || accountPrompt != nil || relaySwitch != nil || removal != nil
            || memoryQuit != nil || model.commands.visible || preview != nil || request != nil || image != nil || attachment != nil
        ZStack {
            WorkbenchCanvas(model: model)
                .allowsHitTesting(!covered)
                .accessibilityHidden(covered)
            if let preview {
                MediaLightbox(state: model.delivery, preview: preview)
                    .allowsHitTesting(finish == nil)
                    .accessibilityHidden(finish != nil)
                    .transition(reduced ? .identity : .opacity)
            }
            if let request {
                BoardProdConfirmDialog(environment: request.pin.environment, production: request.pin.prodAction,
                                       development: request.pin.resolvedSteps.joined(separator: " → "),
                                       codeOnly: { model.board.confirm(codeOnly: true) },
                                       cancel: { model.board.production = nil },
                                       confirm: { model.board.confirm(codeOnly: false) })
                    .onAppear { NSApp.keyWindow?.makeFirstResponder(nil) }
            } else if let image {
                BoardImageViewer(file: image, visible: model.board.visible) { model.board.preview = nil }
            } else if let attachment {
                attachmentViewer(attachment)
            } else if let finish { FinishConfirmation(state: model.delivery, item: finish) }
            else if let accountPrompt { AccountPromptDialog(state: model.accounts, card: accountPrompt) }
            else if let relaySwitch { RelaySwitchDialog(state: model.accounts, relay: relaySwitch) }
            else if let removal { RelayRemoval(state: model.accounts, relay: removal) }
            else if let memoryQuit { MemoryQuitDialog(state: model.memory, app: memoryQuit) }
            else if model.commands.visible { CommandPalette(model: model) }
        }
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: preview != nil)
        .frame(minWidth: DashboardWindow.compact.width, minHeight: DashboardWindow.compact.height)
        .allowsHitTesting(!model.tourActive)
        .accessibilityHidden(model.tourActive)
        .overlayPreferenceValue(TourSpotKey.self) { spots in
            if model.tourActive { TourOverlay(model: model, spots: spots) }
        }
        .ignoresSafeArea()
        .environment(model)
        .workbenchStyle()
    }

    private func attachmentViewer(_ file: RouterAttachment) -> BoardImageViewer {
        let agent = model.agent
        let media = WorkMedia(path: file.url.path, caption: agent.previewCaption(file))
        let step: ((Int) -> Void)? = agent.imageAttachments.count > 1 ? { agent.stepAttachmentPreview($0) } : nil
        return BoardImageViewer(file: media, visible: true, fullID: "agent-image-full",
                                closeID: "agent-image-close", step: step) { agent.closeAttachmentPreview() }
    }
}

struct WorkbenchCanvas: View {
    let model: Workspace
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        // Resize mounted hosts once. Only the sidebar slides over the new canvas.
        WorkbenchPages(model: model)
            .padding(.leading, model.sidebarCollapsed ? 0 : Theme.sidebarWidth)
            .background(Theme.grouped)
            .overlay(alignment: .topLeading) {
                ZStack(alignment: .topLeading) {
                    if !model.sidebarCollapsed {
                        Sidebar(model: model)
                            .frame(width: Theme.sidebarWidth).background(Theme.grouped)
                            .overlay(alignment: .trailing) { Hairline(axis: .vertical, color: Theme.line) }
                            .transition(reduced ? .identity : .move(edge: .leading))
                    }
                    SidebarHeader(model: model)
                }
                .animation(reduced ? nil : .easeInOut(duration: 0.18), value: model.sidebarCollapsed)
            }
    }
}

extension View {
    func workbenchStyle() -> some View {
        font(.ui()).foregroundStyle(Theme.ink).buttonStyle(.plain)
            .focusEffectDisabled().tint(Theme.graphite).scrollIndicators(.never)
            .transformEnvironment(\.accessibilityEnabled) { if Capture.needsControlFrames { $0 = true } }
            .transaction { if Capture.instantMotion { $0.disablesAnimations = true } }
            .environment(\.colorScheme, .light).environment(\.locale, Locale(identifier: "zh_CN"))
    }
}

// Create each native host on its first visit. Reuse it so the page keeps its scroll and input state.
struct MountedPages: NSViewRepresentable {
    let model: Workspace
    let selected: Page

    final class Stack: NSView {
        private var active: NSView?
        private var pages = [NSView?](repeating: nil, count: Page.allCases.count)

        private func host(for page: Page, in model: Workspace) -> NSView {
            if let host = pages[page.rawValue] { return host }
            func mount(_ body: some View) -> NSView {
                let content = body.environment(model).workbenchStyle()
                let host: NSHostingView = page == .agent ? AgentHost(rootView: content) : NSHostingView(rootView: content)
                if let agentHost = host as? AgentHost { agentHost.agent = model.agent }
                host.sizingOptions = []
                host.safeAreaRegions = []
                host.wantsLayer = true
                host.frame = bounds
                host.autoresizingMask = [.width, .height]
                addSubview(host)
                return host
            }
            let host = switch page {
            case .agent: mount(AgentPageView(model: model))
            case .token: mount(TokenMonitor(state: model.token))
            case .accounts: mount(AccountsView(state: model.accounts))
            case .board: mount(BoardView(state: model.board))
            case .pipeline: mount(PipelineView(state: model.delivery))
            case .memory: mount(MemoryBoardView(state: model.memory))
            case .settings: mount(SettingsView(model: model))
            }
            pages[page.rawValue] = host
            return host
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            active?.hitTest(convert(point, from: superview))
        }

        override func accessibilityChildren() -> [Any]? { active.map { [$0] } }

        func show(_ page: Page, in model: Workspace) {
            let target = host(for: page, in: model)
            guard target !== active else { return }
            let previous = active
            active = target
            target.isHidden = false
            target.alphaValue = 1
            guard let previous else { return }
            if let editor = window?.firstResponder as? NSTextView, editor.isDescendant(of: previous) {
                window?.makeFirstResponder(nil)
            }
            previous.alphaValue = 0
            guard window?.occlusionState.contains(.visible) == true,
                  !Capture.instantMotion,
                  !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else {
                previous.isHidden = true
                return
            }
            let fade = CABasicAnimation(keyPath: "opacity")
            fade.duration = 0.12
            fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
            CATransaction.begin()
            CATransaction.setCompletionBlock { [weak previous] in
                // Switching back before the fade ends supersedes this completion.
                if let previous, previous.alphaValue == 0 { previous.isHidden = true }
            }
            fade.fromValue = 1
            fade.toValue = 0
            previous.layer?.add(fade, forKey: "page")
            fade.fromValue = 0
            fade.toValue = 1
            target.layer?.add(fade, forKey: "page")
            CATransaction.commit()
        }
    }

    func makeNSView(context: Context) -> Stack {
        let stack = Stack()
        stack.wantsLayer = true
        return stack
    }

    func updateNSView(_ view: Stack, context: Context) { view.show(selected, in: model) }
    func sizeThatFits(_ proposal: ProposedViewSize, nsView: Stack, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
}

struct WorkbenchPages: View {
    let model: Workspace
    var body: some View {
        MountedPages(model: model, selected: model.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.canvas)
    }
}
