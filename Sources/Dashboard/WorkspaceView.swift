import SwiftUI
import Instrument
import MenuPanel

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
        let covered = finish != nil || accountPrompt != nil || relaySwitch != nil || removal != nil
            || memoryQuit != nil || model.commands.visible || preview != nil || request != nil || image != nil
        ZStack {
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
                BoardImageViewer(state: model.board, file: image)
            } else if let finish { FinishConfirmation(state: model.delivery, item: finish) }
            else if let accountPrompt { AccountPromptDialog(state: model.accounts, card: accountPrompt) }
            else if let relaySwitch { RelaySwitchDialog(state: model.accounts, relay: relaySwitch) }
            else if let removal { RelayRemoval(state: model.accounts, relay: removal) }
            else if let memoryQuit { MemoryQuitDialog(state: model.memory, app: memoryQuit) }
            else if model.commands.visible { CommandPalette(model: model) }
        }
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: preview != nil)
        .frame(minWidth: DashboardWindow.compact.width, minHeight: DashboardWindow.compact.height)
        .ignoresSafeArea()
        .environment(model)
        .workbenchStyle()
    }
}

extension View {
    func workbenchStyle() -> some View {
        font(.ui()).foregroundStyle(Theme.ink).buttonStyle(.plain)
            .focusEffectDisabled().tint(Theme.graphite).scrollIndicators(.never)
            .transformEnvironment(\.accessibilityEnabled) { if Capture.needsControlFrames { $0 = true } }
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

private struct WorkbenchPages: View {
    let model: Workspace
    var body: some View {
        MountedPages(model: model, selected: model.page)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.canvas)
    }
}

private struct Sidebar: View {
    let model: Workspace

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button { model.showCommands() } label: {
                HStack(spacing: 7) {
                    Text("搜索或提问")
                    Spacer(minLength: 0)
                    Text("⌘K").font(.system(size: 12))
                }
                .ui(12.5, .regular, Theme.control).padding(.horizontal, 10)
                .frame(height: 28).insetWell(radius: Theme.rowRadius, color: Theme.canvas).hairline()
                .contentShape(Rectangle())
            }
            .focusEffectDisabled().controlLabel("搜索或提问")
            .padding(.horizontal, 10).padding(.top, Theme.headerHeight + 8).padding(.bottom, 12)
            VStack(spacing: 2) {
                ForEach(Page.allCases, id: \.rawValue) { page in
                    SidebarItem(model: model, page: page, selected: model.page == page)
                }
            }
            .padding(.horizontal, 10)
            Spacer()
            Hairline(color: Theme.line).padding(.horizontal, 10)
            SidebarAccount(model: model)
        }
    }
}

private struct SidebarItem: View {
    let model: Workspace
    let page: Page
    let selected: Bool
    @State private var hovered = false

    private var icon: some View {
        NavIcon(page: page, selected: selected, hovered: page == .agent && hovered,
                visible: page != .agent || model.delivery.windowVisible)
            .frame(width: 16, height: 16)
    }

    var body: some View {
        if page == .agent, model.agentNameDraft != nil {
            HStack(spacing: 9) {
                icon
                WorkbenchTextField(Page.agent.title, text: Binding(
                    get: { model.agentNameDraft ?? "" }, set: { model.agentNameDraft = $0 }
                ), icon: nil, height: 22, size: 13, plain: true, focusOnAppear: true, submitOnBlur: true,
                   submit: model.saveAgentName, cancel: { model.agentNameDraft = nil })
                    .padding(.horizontal, 4).insetWell(radius: 5, color: Theme.canvas)
                    .hairline(radius: 5).controlID("agent-name-field")
            }
            .padding(.horizontal, 9).frame(height: Theme.rowHeight)
            .insetWell(radius: Theme.rowRadius, color: Theme.selection)
            .onDisappear { model.saveAgentName() }
        } else {
            navigation
        }
    }

    private var navigation: some View {
        Button {
            if page == .agent, let event = NSApp.currentEvent, event.type == .leftMouseUp, event.clickCount == 2 {
                model.agentNameDraft = model.agentName
            } else { model.navigate(page) }
        } label: {
            HStack(spacing: 9) {
                icon
                Text(model.title(for: page)).ui(13, selected ? .medium : .regular, selected ? Theme.ink : Theme.ink2)
                    .lineLimit(1)
                Spacer(minLength: 0)
                SidebarBadge(model: model, page: page)
            }
            .padding(.horizontal, 9).frame(height: Theme.rowHeight)
            .insetWell(radius: Theme.rowRadius, color: selected ? Theme.canvas : hovered ? Theme.pillHover : .clear)
            .hairline(color: selected ? Theme.lineSoft : .clear)
            // Keep the row on one layer so selection never rebuilds the window's layer tree.
            .drawingGroup()
            .contentShape(Rectangle())
        }
        .focusEffectDisabled()
        .controlID("page-\(page.rawValue)")
        .help(page == .agent ? "\(model.agentName) · 双击改名" : page.title)
        .overlay { if page == .pipeline { ArrivalDestination(flight: model.agent.flight) } }
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .onHover { hovered = $0 }
    }
}

private struct SidebarBadge: View {
    let model: Workspace
    let page: Page
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let badge = model.badge(for: page)
        if !badge.isEmpty {
            Text(badge).ui(11.5, .medium, Theme.control).fixedSize()
                .contentTransition(reduced ? .identity : .numericText())
                .animation(reduced ? nil : .easeOut(duration: 0.28), value: badge)
        }
    }
}

private struct SidebarAccount: View {
    let model: Workspace

    var body: some View {
        Button { model.navigate(.accounts) } label: {
            let accounts = model.accounts.list
            HStack(spacing: 7) {
                if let active = accounts.activeRelayID {
                    let route = accounts.relays.first { $0.id == active }
                    let name = route?.name ?? accounts.activeRelayHost ?? "中转站"
                    Image(systemName: "arrow.left.arrow.right.circle").ui(14, .medium, Theme.control)
                    ViewThatFits(in: .horizontal) {
                        Text(name).fixedSize()
                        Text("中转站")
                    }.help(name)
                    Spacer(minLength: 0)
                    Text("当前中转").foregroundStyle(Theme.done).fixedSize().controlID("sidebar-relay-current")
                } else {
                    BrandSymbol(brand: .codex).frame(width: 15, height: 15)
                    if let card = accounts.current {
                        let label = (model.accounts.aliases[card.id] ?? card.name) + " · " + card.plan
                        ViewThatFits(in: .horizontal) {
                            Text(label).fixedSize()
                            Text(model.accounts.aliases[card.id] ?? card.name).fixedSize()
                            Text(card.summary.title + " · " + card.plan).fixedSize()
                            Text("官方账号")
                        }.help(label)
                    } else if model.accounts.awaitingList { Text("正在读取账号") }
                    else { Text(accounts.legacyLogin ? "API 密钥登录" : "Codex 未登录") }
                    Spacer(minLength: 0)
                    if let quota = accounts.current?.readings(at: model.accounts.now).first {
                        Text(quota.label + " " + Display.percent(quota.remaining))
                            .foregroundStyle(Color(nsColor: Daylight.quota(quota.remaining))).fixedSize()
                    }
                }
            }.ui(12, .medium).padding(.horizontal, 18).frame(height: 44).contentShape(Rectangle())
        }.focusEffectDisabled()
    }
}
