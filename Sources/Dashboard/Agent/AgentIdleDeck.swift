import SwiftUI
import WorkbenchCore

private extension Workspace {
    var idleDeckVisible: Bool {
        agentPageVisible && !tourActive && !commands.visible && !agent.routing.presented
    }
}

struct AgentIdleDeck: View {
    let model: Workspace
    @Environment(\.tourShowcasing) private var demo
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var cache: (revision: Int, items: [AgentIdleFeed.Card])?

    var body: some View {
        let state = model.agent
        if state.stage == .idle && !state.floating {
            let frozen = demo || state.poster != nil
            let revision = state.routing.revision
            let request = model.idleDeckVisible && !frozen && state.profile != nil ? revision : nil
            let items = if let cache, !frozen, cache.revision == revision {
                cache.items
            } else {
                AgentIdleFeed(scope: state.routing.overview.scope, config: model.config.value, profile: state.profile).fallback
            }
            IdleCarousel(model: model, items: items, still: frozen || reduced)
                .task(id: request, priority: .utility) {
                    guard let request, let profile = state.profile else { return }
                    do { try await Task.sleep(for: .milliseconds(320)) } catch { return }
                    // One catalog read supplies both the page's enabled-folder count and the cards.
                    let snapshot = await ContextSnapshot.capture(profile: profile)
                    guard !Task.isCancelled else { return }
                    let feed = AgentIdleFeed(scope: snapshot.scope, config: model.config.value, profile: profile)
                    let items = await feed.load(snapshot.candidates)
                    guard !Task.isCancelled, state.routing.revision == request else { return }
                    state.routing.overview.scope = snapshot.scope
                    cache = (request, items)
                }
        }
    }
}

private struct IdleCarousel: View {
    let model: Workspace
    let items: [AgentIdleFeed.Card]
    let still: Bool
    @State private var index = 0
    @State private var hovered: AgentIdleFeed.Card?

    private var running: Bool {
        model.idleDeckVisible && !still && hovered == nil && items.count > 1
    }

    var body: some View {
        let state = model.agent
        let position = still ? 0 : index % items.count
        let card = hovered ?? items[position]
        let agent = state.routing.agents.identity(card.client)
        Button {
            // A click can precede the first catalog read. Refresh verifies the requested folder before enabling Send.
            var target = card.target
            if target == nil, state.profile != nil {
                target = RouterCandidate(client: card.client, folderPath: card.folderPath)
            }
            state.manual(preferred: target)
        } label: {
            VStack(spacing: AgentCapsules.pageSpacing) {
                RouteBar(hovered: hovered != nil) {
                    slide(card.prompt) {
                        RouteLabel(agent: agent, folder: card.folder, destination: card.destination)
                            .frame(height: AgentCapsules.pageRouteHeight)
                    }
                    Image(systemName: "chevron.down").ui(10, .semibold, HudPalette.muted).frame(width: 12)
                }
                .scrollTargetFrame("agent-idle-route")
                PromptBody(hovered: hovered != nil) {
                    slide(card.prompt) {
                        Text(verbatim: card.prompt).ui(13.5, .regular, HudPalette.secondary)
                            .lineSpacing(4).lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .frame(height: PromptEditor.pageTextHeight, alignment: .topLeading)
                    }
                }
                .scrollTargetFrame("agent-idle-prompt")
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusEffectDisabled()
        .accessibilityLabel("\(agent.name) / \(card.folder) / \(card.destination)，\(card.prompt)")
        .scrollTargetFrame("agent-idle-item-\(position)")
        .scrollTargetFrame(card.target.map { $0.isNew ? "agent-idle-new" : "agent-idle-conversation" } ?? "")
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
                    // A tick can resume before the hidden host has cancelled its SwiftUI task.
                    guard running else { return }
                    index = (index + 1) % items.count
                }
            } catch { return }
        }
    }

    private func slide<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        ZStack {
            content().id(key).transition(still ? .identity : .asymmetric(
                insertion: .offset(y: 18).combined(with: .opacity),
                removal: .offset(y: -18).combined(with: .opacity)))
        }
        .clipped()
        .animation(still ? nil : .easeInOut(duration: 0.38), value: key)
    }
}
