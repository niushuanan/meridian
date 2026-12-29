import SwiftUI
import Instrument
import MenuPanel

struct WorkspaceView: View {
    let model: Workspace
    let titlebarHeight: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        let removal = model.accounts.relayRemovePrompt
        let preview = model.delivery.preview
        let finish = model.delivery.finishPrompt
        let covered = removal != nil || model.commands.visible || preview != nil || finish != nil
        ZStack {
            HStack(spacing: 0) {
                Sidebar(model: model, titlebarHeight: titlebarHeight)
                    .frame(width: Theme.sidebarWidth).background(Theme.grouped)
                    .overlay(alignment: .trailing) { Hairline(axis: .vertical, color: Theme.line) }
                WorkbenchPages(model: model)
            }
            .background(Theme.canvas)
            .allowsHitTesting(!covered)
            .accessibilityHidden(covered)
            if let preview {
                MediaLightbox(state: model.delivery, preview: preview)
                    .allowsHitTesting(finish == nil)
                    .accessibilityHidden(finish != nil)
                    .transition(reduced ? .identity : .opacity)
            }
            if let finish { FinishConfirmation(state: model.delivery, item: finish) }
            else if let removal { RelayRemoval(state: model.accounts, relay: removal) }
            else if model.commands.visible { CommandPalette(model: model) }
        }
        .animation(reduced ? nil : .easeOut(duration: 0.16), value: preview != nil)
        .frame(minWidth: DashboardWindow.compact.width, minHeight: DashboardWindow.compact.height)
        .ignoresSafeArea()
        .workbenchStyle()
    }
}

extension View {
    func workbenchStyle() -> some View {
        font(.ui()).foregroundStyle(Theme.ink).buttonStyle(.plain)
            .focusEffectDisabled().tint(Theme.graphite)
            .transformEnvironment(\.accessibilityEnabled) { if Capture.needsControlFrames { $0 = true } }
            .environment(\.colorScheme, .light).environment(\.locale, Locale(identifier: "zh_CN"))
    }

}

// Keep the four hosting trees mounted at the same size. Switching pages changes native
// visibility once, without propagating a new SwiftUI layout through the hidden charts.
private struct MountedPages: NSViewRepresentable {
    let model: Workspace
    let selected: Page

    final class Stack: NSView {
        private var active: NSView?

        func mount(_ body: some View) {
            let page = NSHostingView(rootView: body.workbenchStyle())
            page.sizingOptions = []
            page.safeAreaRegions = []
            page.wantsLayer = true
            page.frame = bounds
            page.autoresizingMask = [.width, .height]
            page.alphaValue = 0
            addSubview(page)
        }

        override func hitTest(_ point: NSPoint) -> NSView? {
            active?.hitTest(convert(point, from: superview))
        }

        override func accessibilityChildren() -> [Any]? { active.map { [$0] } }

        func show(_ page: Page) {
            let target = subviews[page.rawValue]
            guard target !== active else { return }
            if let active {
                if let editor = window?.firstResponder as? NSTextView, editor.isDescendant(of: active) {
                    window?.makeFirstResponder(nil)
                }
                let fade = CABasicAnimation(keyPath: "opacity")
                fade.duration = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 0.12
                fade.timingFunction = CAMediaTimingFunction(name: .easeOut)
                fade.fromValue = 1
                fade.toValue = 0
                active.alphaValue = 0
                active.layer?.add(fade, forKey: "page")
                fade.fromValue = 0
                fade.toValue = 1
                target.layer?.add(fade, forKey: "page")
            }
            target.alphaValue = 1
            active = target
        }
    }

    func makeNSView(context: Context) -> Stack {
        let stack = Stack()
        stack.wantsLayer = true
        stack.mount(TokenMonitor(state: model.token))
        stack.mount(AccountsView(state: model.accounts))
        stack.mount(PipelineView(state: model.delivery))
        stack.mount(MemoryBoardView(state: model.memory))
        return stack
    }

    func updateNSView(_ view: Stack, context: Context) { view.show(selected) }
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
            .task(id: model.page) { await model.activate(model.page) }
    }
}

private struct Sidebar: View {
    let model: Workspace
    let titlebarHeight: CGFloat

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                MeridianMark(size: 22).scrollTargetFrame("sidebar-mark")
                Text("Meridian").ui(14.5, .semibold).tracking(-0.29).scrollTargetFrame("sidebar-name")
            }
            .allowsHitTesting(false)
            .padding(.horizontal, 18).frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, titlebarHeight + 8).padding(.bottom, 14)
            .background { WindowHandle() }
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
            .padding(.horizontal, 10).padding(.bottom, 12)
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

    var body: some View {
        Button { model.navigate(page) } label: {
            HStack(spacing: 9) {
                NavIcon(page: page, selected: selected).frame(width: 16, height: 16)
                Text(page.title).ui(13, selected ? .medium : .regular, selected ? Theme.ink : Theme.ink2)
                Spacer(minLength: 0)
                if page == .pipeline { badge(String(model.delivery.activeCount)) }
                if page == .memory, let sample = model.memory.snapshot {
                    badge(String(format: "%.1fG", Double(sample.system.used) / 1_073_741_824))
                }
            }
            .padding(.horizontal, 9).frame(height: Theme.rowHeight)
            .insetWell(radius: Theme.rowRadius, color: selected ? Theme.canvas : hovered ? Theme.pillHover : .clear)
            .overlay { if selected { Color.clear.hairline(color: Theme.lineSoft) } }
            .contentShape(Rectangle())
        }
        .focusEffectDisabled()
        .controlID("page-\(page.rawValue)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
        .onHover { hovered = $0 }
    }

    private func badge(_ value: String) -> some View {
        Text(value).ui(11.5, .medium, Theme.control).fixedSize()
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
                    } else { Text(accounts.legacyLogin ? "API 密钥登录" : "Codex 未登录") }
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
