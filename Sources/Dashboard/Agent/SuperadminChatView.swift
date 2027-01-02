import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct SuperadminChatView: View {
    let model: Workspace
    let coordinator: CoordinatorState
    let proseMax, horizontalInset: CGFloat
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(spacing: 0) {
            if !coordinator.activeConstraints.isEmpty || coordinator.preferencesOpen {
                PreferencesTrayView(coordinator: coordinator)
                    .frame(maxWidth: proseMax)
                    .padding(.horizontal, horizontalInset).padding(.top, 8).frame(maxWidth: .infinity)
            }
            if coordinator.messages.isEmpty && !coordinator.streaming && coordinator.pendingApprovals.isEmpty {
                SuperadminEmptyStage(name: model.agentName, coordinator: coordinator,
                                     proseMax: proseMax, horizontalInset: horizontalInset)
            } else { stream }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity).background(Theme.grouped).controlID("superadmin-chat")
    }

    private var stream: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 15) {
                    if coordinator.hasOlder {
                        HStack {
                            Spacer(minLength: 0)
                            ActionButton(coordinator.loadingOlder ? "正在加载…" : "加载更早对话", kind: .ghost, height: 26, action: coordinator.loadOlder)
                                .disabled(coordinator.loadingOlder).controlID("chat-load-older")
                            Spacer(minLength: 0)
                        }
                    }
                    ForEach(coordinator.messages) { msg in
                        if msg.id != coordinator.streamingMessageID {
                            messageRow(msg).id(msg.id)
                        }
                    }
                    ForEach(coordinator.pendingApprovals) { req in
                        BorderlessApprovalBox(
                            id: req.id, title: req.call.title, statusText: "待批准",
                            command: req.call.copyText.isEmpty ? req.call.input : req.call.copyText,
                            approveID: "chat-approve-" + req.id, rejectID: "chat-reject-" + req.id,
                            controlKey: "event-live-approval-" + req.id,
                            onApprove: { coordinator.answerApproval(req, decision: .once) },
                            onReject: { coordinator.answerApproval(req, decision: .reject) }
                        )
                    }
                    if coordinator.streaming {
                        StreamingTurnView(stream: coordinator.stream, name: model.agentName,
                                          agent: model.agent, scrollBottom: { reader.scrollTo("chat-bottom", anchor: .bottom) })
                            .id("streaming-turn")
                    }
                    Color.clear.frame(height: 4).id("chat-bottom")
                }.frame(maxWidth: proseMax, alignment: .leading)
                    .padding(.horizontal, horizontalInset).padding(.top, 10).padding(.bottom, 8).frame(maxWidth: .infinity)
            }.scrollBounceBehavior(.basedOnSize)
                .onAppear { scrollToBottom(reader) }
                .onChange(of: coordinator.messages.last?.id) { _, _ in scrollToBottom(reader, animated: true) }
                .onChange(of: coordinator.quoted != nil) { _, _ in scrollToBottom(reader) }
                .onChange(of: coordinator.attachments.count) { _, _ in scrollToBottom(reader) }
                .onChange(of: coordinator.preferencesOpen) { _, _ in scrollToBottom(reader) }
        }
    }

    private func scrollToBottom(_ reader: ScrollViewProxy, animated: Bool = false) {
        let jump = { reader.scrollTo("chat-bottom", anchor: .bottom) }
        if animated && !reduced { withAnimation(.easeOut(duration: 0.16), jump) } else { jump() }
        DispatchQueue.main.async { jump() }
    }

    @ViewBuilder private func messageRow(_ msg: CoordinatorMessage) -> some View {
        switch msg.role {
        case .user:
            UserBubbleView(message: msg, maxWidth: proseMax * 0.76) { path in
                let url = URL(fileURLWithPath: path)
                coordinator.openAttachment(RouterAttachment(url: url, name: url.lastPathComponent, mimeType: "image/png", bytes: 0))
            }
        case .assistant:
            AssistantProseView(name: model.agentName, text: msg.text, createdAt: msg.createdAt,
                               trace: msg.trace, agent: model.agent, delivery: model.delivery)
        case .event:
            if let card = msg.card {
                SuperadminEventCard(messageID: msg.id, card: card, createdAt: msg.createdAt, delivery: model.delivery,
                                    approvals: model.approvals, onInspectTask: { model.delivery.selected = $0 },
                                    onReplyDecision: coordinator.quoteCard)
            }
        case .compaction:
            Text(msg.text).ui(11, .regular, Theme.muted)
                .frame(maxWidth: .infinity, alignment: .center).padding(.vertical, 2).controlID("chat-compaction-" + msg.id)
        }
    }
}

private struct PreferencesTrayView: View {
    let coordinator: CoordinatorState
    @State private var newRule = ""

    var body: some View {
        let items = coordinator.activeConstraints
        let summary = coordinator.preferencesOpen
            ? (items.isEmpty ? "偏好与约束" : "生效的偏好与约束 · \(items.count)")
            : (items.isEmpty ? "偏好与约束" : items.prefix(3).map(\.text).joined(separator: " · "))
        VStack(alignment: .leading, spacing: 6) {
            Button { coordinator.preferencesOpen.toggle() } label: {
                HStack(spacing: 7) {
                    Image(systemName: "slider.horizontal.3").ui(11.5, .medium, Theme.control)
                    Text(summary).ui(11.5, .regular, Theme.control).lineLimit(1)
                    Spacer(minLength: 8)
                    Text(coordinator.preferencesOpen ? "收起" : "管理").ui(11.5, .medium, Theme.ink2).fixedSize()
                }.padding(.horizontal, 4).frame(height: 30).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().controlID("preferences-summary")
            SectionFold(expanded: coordinator.preferencesOpen) {
                VStack(alignment: .leading, spacing: 10) {
                    if items.isEmpty {
                        Text("暂无生效偏好或约束，添加后会自动带入主对话与并行任务。").ui(12, .regular, Theme.muted)
                    } else { ForEach(items) { constraintRow($0) } }
                    HStack(spacing: 8) {
                        WorkbenchTextField("添加一条偏好或约束，回车保存…", text: $newRule, icon: nil,
                                           height: 28, size: 12, plain: true, submit: submitRule)
                            .padding(.horizontal, 10).insetWell(radius: 8, color: Theme.inset).controlID("preferences-input")
                        ActionButton("添加", kind: .ghost, height: 28, action: submitRule)
                            .disabled(newRule.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty).controlID("preferences-add")
                    }
                }.padding(14).frame(maxWidth: .infinity, alignment: .leading)
                    .insetWell(radius: 14, color: Theme.canvas).controlID("preferences-tray")
            }
        }
    }

    private func constraintRow(_ entry: WorkingStateEntry) -> some View {
        let label = entry.kind == .correction ? "纠正" : entry.kind == .openQuestion ? "待确认" : "约束"
        let tint = entry.kind == .correction ? Theme.merged : entry.kind == .openQuestion ? WorkState.needsYou.ink : Theme.ink2
        return HStack(alignment: .top, spacing: 8) {
            Text(label).ui(11, .semibold, tint).frame(width: 36, alignment: .leading).padding(.top, 1.5)
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.text).ui(12.5, .regular, Theme.ink).fixedSize(horizontal: false, vertical: true)
                let scope = entry.scope == "global" ? "" : entry.scope.replacingOccurrences(of: "project:", with: "")
                let exp = entry.expiresAtMs.map { "至 " + Display.date(Date(timeIntervalSince1970: Double($0) / 1000), "MM/dd") } ?? ""
                let meta = [scope, exp].filter { !$0.isEmpty }.joined(separator: " · ")
                if !meta.isEmpty { Text(meta).ui(11, .regular, Theme.muted) }
            }
            Spacer(minLength: 4)
            Button { coordinator.dismissConstraint(entry.id) } label: {
                Image(systemName: "xmark").ui(10, .semibold, Theme.muted).frame(width: 20, height: 20).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled().controlID("pref-dismiss-" + entry.id).accessibilityLabel("移除规则")
        }
    }

    private func submitRule() {
        let clean = newRule.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        newRule = ""; coordinator.addConstraint(clean)
    }
}

private struct SuperadminEmptyStage: View {
    private static let starters = [
        "帮我看下今天各项目的交付进展，列出需要我拍板的事项。",
        "整理今天合入的主要改动，生成一份清晰的回归验收清单。",
        "查一下最近一次构建或任务卡点的原因，给出下一步修复建议。"
    ]
    let name: String
    let coordinator: CoordinatorState
    let proseMax, horizontalInset: CGFloat

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 24)
            MeridianMark(size: 32)
            VStack(spacing: 5) {
                Text(name).ui(18, .semibold, Theme.ink)
                Text("直接说想法、查进展，或派给并行 Agent").ui(13, .regular, Theme.control)
            }
            VStack(spacing: 8) {
                ForEach(Array(Self.starters.enumerated()), id: \.offset) { index, prompt in
                    Button { coordinator.draft = prompt; coordinator.focusEditor() } label: {
                        HStack(spacing: 10) {
                            Text(prompt).ui(12.5, .regular, Theme.ink).lineLimit(2)
                                .multilineTextAlignment(.leading).frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "arrow.up.right").ui(11, .medium, Theme.muted)
                        }.padding(.horizontal, 14).padding(.vertical, 11).insetWell(radius: 12, color: Theme.canvas).contentShape(Rectangle())
                    }.buttonStyle(.plain).focusEffectDisabled().controlID("starter-\(index)")
                }
            }.frame(maxWidth: min(460, proseMax))
            Spacer(minLength: 24)
        }.padding(.horizontal, horizontalInset).frame(maxWidth: .infinity, maxHeight: .infinity).controlID("superadmin-empty")
    }
}

// Isolated leaf view: ONLY this view observes StreamBuffer so streaming never re-renders the 60-row chat list.
private struct StreamingTurnView: View {
    let stream: StreamBuffer
    let name: String
    let agent: AgentState
    let scrollBottom: () -> Void
    @State private var lastScroll = Date.distantPast

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                MeridianMark(size: 14)
                Text(name).ui(12, .semibold, Theme.ink)
                MatchingArc(state: agent, compact: true)
                Spacer(minLength: 0)
            }
            if let summary = stream.trace?.summary, !summary.isEmpty {
                HStack(spacing: 6) {
                    MatchingArc(state: agent, compact: true)
                    Text(summary).ui(12, .medium, Theme.ink2)
                }
            }
            if !stream.text.isEmpty {
                Text(verbatim: stream.text).ui(13.5, .regular, Theme.ink).lineSpacing(5)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("正在思考…").ui(13, .regular, Theme.muted)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onChange(of: stream.text.count) { _, _ in
            let now = Date()
            if now.timeIntervalSince(lastScroll) >= 0.15 {
                lastScroll = now
                scrollBottom()
            }
        }
    }
}

private struct AssistantProseView: View {
    let name, text: String
    let createdAt: Date
    let trace: CoordinatorTrace?
    let agent: AgentState
    let delivery: DeliveryState
    @State private var traceOpen = false
    @State private var copiedBlock: Int?
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                MeridianMark(size: 14)
                Text(name).ui(12, .semibold, Theme.ink)
                Text(FactoryStyle.ago(createdAt, now: delivery.now)).ui(11, .regular, Theme.muted)
                Spacer(minLength: 0)
            }
            if let trace, !trace.summary.isEmpty || !trace.legs.isEmpty { traceBlock(trace) }
            if !text.isEmpty {
                ForEach(Array(Self.splitBlocks(text).enumerated()), id: \.offset) { idx, seg in
                    if seg.2 { codeBlock(seg.0, language: seg.1, index: idx) } else { proseBlock(seg.0) }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func proseBlock(_ raw: String) -> some View {
        let clean = raw.trimmingCharacters(in: .newlines)
        if !clean.isEmpty {
            let attributed = try? AttributedString(markdown: clean, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
            Group { if let attributed { Text(attributed) } else { Text(verbatim: clean) } }
                .ui(13.5, .regular, Theme.ink).lineSpacing(5).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func codeBlock(_ code: String, language: String, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                if !language.isEmpty { Text(language).ui(10.5, .medium, Theme.muted) }
                Spacer(minLength: 0)
                ActionButton(copiedBlock == index ? "已复制" : "复制", icon: copiedBlock == index ? "checkmark" : "doc.on.doc", kind: .ghost, height: 22) {
                    NSPasteboard.general.clearContents(); NSPasteboard.general.setString(code, forType: .string); copiedBlock = index
                }
            }
            ScrollView(.horizontal) {
                Text(verbatim: code).font(.system(size: 12, design: .monospaced)).foregroundStyle(Theme.ink).lineSpacing(3).textSelection(.enabled)
            }.scrollBounceBehavior(.basedOnSize)
        }.padding(12).frame(maxWidth: .infinity, alignment: .leading).insetWell(radius: 12, color: Theme.canvas)
    }

    private func traceBlock(_ trace: CoordinatorTrace) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { traceOpen.toggle() } label: {
                HStack(spacing: 6) {
                    if trace.inProgress { MatchingArc(state: agent, compact: true) }
                    else { Image(systemName: "checkmark").ui(10.5, .semibold, Theme.done) }
                    Text(trace.summary.isEmpty ? "正在派发…" : trace.summary).ui(12, .medium, Theme.ink2)
                    if !trace.legs.isEmpty {
                        Image(systemName: "chevron.down").ui(9.5, .medium, Theme.muted)
                            .rotationEffect(.degrees(traceOpen ? 0 : -90)).animation(reduced ? nil : FoldMotion.move, value: traceOpen)
                    }
                    Spacer(minLength: 0)
                }.frame(minHeight: 22).contentShape(Rectangle())
            }.buttonStyle(.plain).focusEffectDisabled()
            SectionFold(expanded: traceOpen && !trace.legs.isEmpty) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(trace.legs) { leg in
                        HStack(spacing: 7) {
                            AgentLogo(agent: delivery.agents.identity(WorkClient(rawValue: leg.client)), size: 14)
                            Text(leg.target).ui(12, .semibold, Theme.ink).lineLimit(1)
                            if !leg.summary.isEmpty { Text(leg.summary).ui(12, .regular, Theme.control).lineLimit(1) }
                            Spacer(minLength: 4)
                            if !leg.conversation.isEmpty {
                                ActionButton("打开对话 ↗", kind: .ghost, height: 22) { delivery.open(WorkSource(WorkClient(rawValue: leg.client), leg.conversation)) }
                            } else if !leg.taskID.isEmpty {
                                ActionButton("查看", kind: .ghost, height: 22) { delivery.selected = leg.taskID }
                            }
                        }
                    }
                }.padding(.leading, 16).padding(.vertical, 2)
            }
        }
    }

    private static func splitBlocks(_ source: String) -> [(String, String, Bool)] {
        var out = [(String, String, Bool)](), buf = [String](), inCode = false, lang = ""
        for line in source.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if !buf.isEmpty { out.append((buf.joined(separator: "\n"), lang, inCode)); buf.removeAll() }
                inCode.toggle(); lang = inCode ? String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces) : ""
            } else { buf.append(line) }
        }
        if !buf.isEmpty { out.append((buf.joined(separator: "\n"), lang, inCode)) }
        return out
    }
}
