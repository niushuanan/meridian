import SwiftUI
import WorkbenchCore

struct AgentIdleDeck: View {
    let model: Workspace
    @Environment(\.tourShowcasing) private var demo
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var cache: (revision: Int, items: [AgentIdleFeed.Card])?

    var body: some View {
        let state = model.agent
        if state.stage == .idle && !state.floating {
            let visible = model.agentPageVisible && !model.tourActive && !model.commands.visible && !state.routing.presented
            let frozen = demo || state.poster != nil
            let revision = state.routing.revision
            let request = visible && !frozen && state.profile != nil ? revision : nil
            let items = if let cache, !frozen, cache.revision == revision {
                cache.items
            } else {
                AgentIdleFeed(scope: state.routing.overview.scope, workspaces: model.config.value.workspaces,
                              profile: state.profile).fallback
            }
            IdleCarousel(items: items, visible: visible, still: frozen || reduced) { card in
                state.manual(preferred: card.target)
            }
            .task(id: request, priority: .utility) {
                guard let request, let profile = state.profile, cache?.revision != request else { return }
                do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
                // One catalog read supplies both the page's enabled-folder count and the cards.
                let snapshot = await ContextSnapshot.capture(profile: profile)
                guard !Task.isCancelled else { return }
                let feed = AgentIdleFeed(scope: snapshot.scope, workspaces: model.config.value.workspaces, profile: profile)
                let items = await feed.load(snapshot.candidates)
                guard !Task.isCancelled, state.routing.revision == request else { return }
                state.routing.overview.scope = snapshot.scope
                cache = (request, items)
            }
        }
    }
}

private struct IdleCarousel: View {
    let items: [AgentIdleFeed.Card]
    let visible: Bool
    let still: Bool
    let choose: (AgentIdleFeed.Card) -> Void
    @State private var index = 0
    @State private var hovered: AgentIdleFeed.Card?

    var body: some View {
        let position = still ? 0 : index % items.count
        let card = hovered ?? items[position]
        let running = visible && !still && hovered == nil && items.count > 1
        Button { choose(card) } label: {
            ZStack {
                VStack(alignment: .leading, spacing: 10) {
                    if !card.folder.isEmpty {
                        HStack(spacing: 6) {
                            Image(systemName: "folder")
                            Text(verbatim: card.folder).lineLimit(1)
                        }
                        .ui(12, .regular, Theme.faint)
                    }
                    Text(verbatim: card.text)
                        .ui(16, .regular, Theme.muted).lineSpacing(5).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                .padding(.horizontal, 22)
                .frame(maxWidth: .infinity, alignment: .leading).frame(height: 112)
                .surfaceCard(radius: 16)
                .scrollTargetFrame("agent-idle-item-\(position)")
                .id(card.text)
                .transition(still ? .identity : .asymmetric(
                    insertion: .offset(y: 18).combined(with: .opacity),
                    removal: .offset(y: -18).combined(with: .opacity)))
            }
            .animation(still ? nil : .easeInOut(duration: 0.38), value: card.text)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .scrollTargetFrame(card.target == nil ? "" : "agent-idle-conversation")
        .controlID("agent-idle-card")
        .onHover { [held = $hovered, card] inside in
            // The background read may finish while the user is deciding whether to click.
            held.wrappedValue = inside ? card : nil
        }
        .task(id: running ? items.count : 0) {
            guard running else { return }
            do {
                while !Task.isCancelled {
                    try await Task.sleep(for: .seconds(2.8))
                    index = (index + 1) % items.count
                }
            } catch { return }
        }
    }
}
