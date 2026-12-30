import SwiftUI
import Instrument

struct Sidebar: View {
    let model: Workspace
    @Environment(\.tourShowcasing) private var demo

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
                ForEach(model.visiblePrimaryPages, id: \.rawValue) { page in
                    SidebarItem(model: model, page: page, selected: model.page == page)
                        .tourCue(page == .pipeline ? .pipeline : nil)
                        .opacity(demo && page != model.page ? 0.48 : 1)
                }
            }
            .padding(.horizontal, 10)
            Spacer()
            SidebarAccountSection(model: model)
                .opacity(demo && model.page != .accounts ? 0.48 : 1)
            SidebarFooter(model: model, isSettingsSelected: model.page == .settings)
                .opacity(demo && model.page != .settings ? 0.48 : 1)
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
                SidebarTitle(title: model.title(for: page), selected: selected)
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
        .onHover($hovered)
    }
}

// Lay out both font weights once so changing selection only swaps the visible title.
struct SidebarTitle: View {
    let title: String
    let selected: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            Text(title).ui(13, .regular, Theme.ink2).opacity(selected ? 0 : 1)
            Text(title).ui(13, .medium, Theme.ink).opacity(selected ? 1 : 0)
        }
        .lineLimit(1)
        .accessibilityElement(children: .ignore).accessibilityLabel(title)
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
