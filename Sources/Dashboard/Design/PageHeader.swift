import SwiftUI
import Instrument
import MenuPanel

// Keep one handle above the moving sidebar. Only its distance from the window edge changes.
struct SidebarHeader: View {
    static let compactWidth: CGFloat = 180
    let model: Workspace
    @State private var hover = false

    var body: some View {
        let collapsed = model.sidebarCollapsed
        let action = collapsed ? "展开目录" : "收起目录"
        HStack(spacing: 0) {
            if collapsed {
                ActionButton("⌘K", icon: "magnifyingglass", kind: .outline, tint: Theme.control, height: 26, action: model.showCommands)
                    .controlLabel("搜索或提问").help("搜索或提问 ⌘K")
            } else {
                HStack(spacing: 5) {
                    MeridianMark(size: 18).scrollTargetFrame("sidebar-mark")
                    Text("Meridian").ui(14, .semibold).tracking(-0.28).scrollTargetFrame("sidebar-name")
                }.fixedSize().allowsHitTesting(false)
            }
            Spacer(minLength: 4)
            Button { model.sidebarCollapsed.toggle() } label: {
                Image(systemName: collapsed ? "rectangle.split.2x1" : "rectangle.lefthalf.filled")
                    .ui(14, .medium, hover ? Theme.ink : Theme.control)
                    .frame(width: 28, height: 28)
                    .insetWell(radius: Theme.rowRadius, color: hover ? Theme.pillHover : .clear)
                    .contentShape(Rectangle())
            }
            .focusEffectDisabled().onHover($hover)
            .accessibilityLabel(action).controlID("sidebar-toggle").help(action + " ⌘\\")
        }
        .padding(.leading, 78).padding(.trailing, 8)
        .frame(width: collapsed ? Self.compactWidth : Theme.sidebarWidth, height: Theme.headerHeight)
        .overlay(alignment: .trailing) {
            if collapsed { Hairline(axis: .vertical, color: Theme.line).frame(height: 14).scrollTargetFrame("sidebar-separator") }
        }
        .background { WindowHandle() }
    }
}

struct PageHeader<Controls: View>: View {
    let page: Page
    @ViewBuilder let controls: (_ compact: Bool) -> Controls
    @Environment(Workspace.self) private var model

    var body: some View {
        GeometryReader { bounds in
            let collapsed = model.sidebarCollapsed
            let leading = collapsed ? SidebarHeader.compactWidth : 0
            // The toolbar shares space with search, while the body gets the full canvas.
            let compact = bounds.size.width - leading < 910
            let inset: CGFloat = (page == .pipeline || page == .board || page == .agent) ? (compact ? 12 : 20) : 24
            HStack(spacing: compact ? 8 : 12) {
                if collapsed {
                    let primary = page == .pipeline && !model.sidebarPages.contains(.pipeline)
                        ? model.sidebarPages + [.pipeline] : model.sidebarPages
                    let pages = (primary + [.settings]).map {
                        SelectOption($0, model.title(for: $0), detail: model.badge(for: $0))
                    }
                    SelectMenu(value: page, options: pages, pageTitle: true) { model.navigate($0) }
                        .controlID("page-switcher")
                        .overlay {
                            if page == .agent { ArrivalDestination(flight: model.agent.flight) }
                        }
                } else {
                    if page == .accounts {
                        BrandSymbol(brand: .codex).frame(width: 18, height: 18).allowsHitTesting(false)
                    }
                    Text(model.title(for: page)).ui(14, .semibold).fixedSize().allowsHitTesting(false)
                        .scrollTargetFrame("page-title")
                }
                controls(compact)
            }
            .frame(maxWidth: collapsed || page == .pipeline || page == .board || page == .agent ? .infinity : Theme.maxPageWidth)
            .padding(.leading, collapsed ? leading + 4 : inset).padding(.trailing, inset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(height: Theme.headerHeight)
        .background {
            ZStack {
                Theme.canvas.allowsHitTesting(false)
                WindowHandle()
            }
        }.ruled().scrollTargetFrame("page-header")
    }
}
