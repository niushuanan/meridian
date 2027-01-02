import SwiftUI
import Instrument
import MenuPanel
import WorkbenchCore

struct BorderlessApprovalBox: View {
    let id, title, statusText, command: String
    var directory: String?
    var brand: BrandLogos?
    var compact = false
    var approveTitle = "批准执行"
    var approveID, rejectID, controlKey: String
    var enabled = true
    var fill = Theme.canvas
    var onApprove: () -> Void
    var onReject: () -> Void

    var body: some View {
        let pad: CGFloat = compact ? 11 : 14
        let height: CGFloat = compact ? 24 : 28
        VStack(alignment: .leading, spacing: compact ? 7 : 9) {
            HStack(spacing: 6) {
                if let brand { BrandSymbol(brand: brand).frame(width: 14, height: 14) }
                else if !compact { MeridianMark(size: 14) }
                Text(verbatim: title).ui(compact ? 12 : 13, .semibold, Theme.ink).lineLimit(1).help(title)
                Spacer(minLength: 4)
                if !statusText.isEmpty { Text(statusText).ui(11, .medium, Theme.muted).fixedSize() }
            }
            VStack(alignment: .leading, spacing: 4) {
                if let directory {
                    Text(verbatim: "工作目录  " + directory).ui(11, .regular, Theme.control).fixedSize(horizontal: false, vertical: true)
                }
                Text(verbatim: command)
                    .font(.system(size: compact ? 11.5 : 12, design: .monospaced)).foregroundStyle(compact ? Theme.ink2 : Theme.ink)
                    .lineLimit(compact ? 2 : nil).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            }
            .padding(compact ? 0 : 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .insetWell(radius: 9, color: compact ? .clear : Theme.inset)
            HStack(spacing: 6) {
                ActionButton(approveTitle, kind: .primary, tint: Theme.merged, height: height, action: onApprove).controlID(approveID)
                ActionButton("拒绝", kind: .ghost, height: height, action: onReject).controlID(rejectID)
                Spacer(minLength: 0)
            }.disabled(!enabled)
        }
        .padding(pad).frame(maxWidth: .infinity, alignment: .leading)
        .insetWell(radius: compact ? 12 : 14, color: fill).controlID(controlKey)
    }
}

struct SuperadminEventCard: View {
    let messageID: String
    let card: CoordinatorCard
    let createdAt: Date
    let delivery: DeliveryState
    let approvals: ApprovalCenter
    let onInspectTask: (String) -> Void
    let onReplyDecision: (CoordinatorCard) -> Void

    var body: some View {
        if card.kind == .approval {
            ApprovalEventCardView(messageID: messageID, card: card, approvals: approvals)
        } else {
            TaskEventCardView(messageID: messageID, card: card, createdAt: createdAt, delivery: delivery,
                              onInspectTask: onInspectTask, onReplyDecision: onReplyDecision)
        }
    }
}

private struct TaskEventCardView: View {
    let messageID: String
    let card: CoordinatorCard
    let createdAt: Date
    let delivery: DeliveryState
    let onInspectTask: (String) -> Void
    let onReplyDecision: (CoordinatorCard) -> Void

    private var matchingTask: WorkItem? {
        card.taskID.isEmpty ? nil : delivery.data.tasks.first { $0.id == card.taskID }
    }
    private var sources: [WorkSource] {
        if let item = matchingTask, !item.sources.isEmpty { return item.sources }
        return card.client.isEmpty ? [] : [WorkSource(WorkClient(rawValue: card.client), card.conversation)]
    }

    var body: some View {
        let decision = card.kind == .decision
        let blocked = decision && card.state == WorkState.blocked.rawValue
        let badge = decision ? (blocked ? "遇到卡点" : "等你拍板") : "已交付"
        let tone = decision ? (blocked ? Theme.failed : WorkState.needsYou.ink) : Theme.done
        let key = card.taskID.isEmpty ? messageID : card.taskID
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                if !card.client.isEmpty { ClientEmblem(agent: delivery.agents.identity(WorkClient(rawValue: card.client)), size: 15) }
                if !card.project.isEmpty { Text(card.project).ui(11.5, .medium, Theme.control).lineLimit(1) }
                Text(badge).ui(11.5, .semibold, tone).fixedSize()
                Spacer(minLength: 4)
                Text(FactoryStyle.ago(createdAt, now: delivery.now)).ui(11, .regular, Theme.muted).fixedSize()
            }
            Text(card.title).ui(13.5, .semibold, Theme.ink).fixedSize(horizontal: false, vertical: true)
            if !card.summary.isEmpty {
                Text(card.summary).ui(12.5, decision ? .medium : .regular, decision ? tone : Theme.ink2)
                    .lineSpacing(3).lineLimit(decision ? nil : 3).fixedSize(horizontal: false, vertical: true)
            }
            if let item = matchingTask ?? syntheticItem, !item.media.isEmpty {
                MediaStrip(state: delivery, item: item, compact: false, borderless: true)
            }
            HStack(spacing: 6) {
                if decision {
                    ActionButton("在对话中回复", kind: .primary, tint: Theme.ink, height: 26) { onReplyDecision(card) }
                        .controlID("event-reply-" + key)
                }
                if !card.taskID.isEmpty {
                    ActionButton("查看详情", kind: .ghost, height: decision ? 26 : 24) { onInspectTask(card.taskID) }
                        .controlID("event-inspect-" + card.taskID)
                }
                if !sources.isEmpty {
                    ConversationButtons(state: delivery, sources: sources, style: .inline, key: "event-" + key)
                }
                Spacer(minLength: 0)
            }.padding(.leading, decision ? 0 : -7)
        }
        .padding(14).frame(maxWidth: .infinity, alignment: .leading)
        .insetWell(radius: 14, color: decision ? FactoryStyle.warmTop : Theme.canvas)
        .controlID((decision ? "event-decision-" : "event-milestone-") + key)
    }

    private var syntheticItem: WorkItem? {
        guard !card.media.isEmpty else { return nil }
        var update = WorkUpdate()
        update.id = card.taskID.isEmpty ? messageID : card.taskID; update.title = card.title.isEmpty ? "交付物" : card.title
        update.project = card.project.isEmpty ? "Meridian" : card.project
        update.client = card.client.isEmpty ? .antigravity : WorkClient(rawValue: card.client)
        update.stage = delivery.workflow.terminal; update.state = .done; update.progress = 100
        update.note = card.summary; update.media = card.media
        guard let event = try? update.event(after: [], at: createdAt, workflow: delivery.workflow) else { return nil }
        return WorkItem([event])
    }
}

private struct ApprovalEventCardView: View {
    let messageID: String
    let card: CoordinatorCard
    let approvals: ApprovalCenter

    private var liveApproval: ApprovalItem? {
        card.approvalID.isEmpty ? nil : approvals.items.first { $0.id == card.approvalID }
    }

    var body: some View {
        if let live = liveApproval, live.status.active {
            let heading = [live.source, live.project, live.call.title].filter { !$0.isEmpty }.joined(separator: " · ")
            BorderlessApprovalBox(
                id: live.id, title: heading.isEmpty ? card.title : heading, statusText: live.statusText,
                command: live.text.preview, directory: live.directory?.preview,
                brand: BrandLogos.provider(live.source),
                approveID: "chat-approve-" + live.id, rejectID: "chat-reject-" + live.id,
                controlKey: "event-approval-" + live.id, enabled: live.status == .pending,
                onApprove: { approvals.decide(live.id, .once) }, onReject: { approvals.decide(live.id, .reject) }
            )
        } else {
            ApprovalReceiptRow(messageID: messageID, card: card, live: liveApproval)
        }
    }
}

private struct ApprovalReceiptRow: View {
    let messageID: String
    let card: CoordinatorCard
    let live: ApprovalItem?

    var body: some View {
        let approved = live?.status == .approved
        let statusText = live?.status.label ?? (card.decisionNote.isEmpty ? "已处理" : card.decisionNote)
        let preview = live?.text.preview ?? card.commandPreview
        HStack(spacing: 7) {
            Image(systemName: "checkmark").ui(11, .semibold, approved ? Theme.done : Theme.muted)
            Text(statusText).ui(12, .medium, Theme.ink2).fixedSize()
            Text("·").ui(12, .regular, Theme.faint)
            Text(verbatim: preview.isEmpty ? card.title : preview).ui(12, .regular, Theme.muted).lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9).frame(maxWidth: .infinity, alignment: .leading)
        .insetWell(radius: 12, color: Theme.canvas)
        .controlID("event-approval-receipt-" + (card.approvalID.isEmpty ? messageID : card.approvalID))
    }
}

struct UserBubbleView: View {
    let message: CoordinatorMessage
    let maxWidth: CGFloat
    let openImage: (String) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let images = message.attachments.filter(\.isImage)
            if !images.isEmpty {
                HStack(spacing: 6) {
                    ForEach(images) { file in UserAttachmentThumb(path: file.path, name: file.name) { openImage(file.path) } }
                }
            }
            if !message.text.isEmpty {
                Text(verbatim: message.text).ui(13.5, .regular, Theme.ink).lineSpacing(4.5)
                    .textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .insetWell(radius: 16, color: Theme.pillHover)
        .frame(maxWidth: maxWidth, alignment: .trailing)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .controlID("chat-user-" + message.id)
    }
}

private struct UserAttachmentThumb: View {
    let path, name: String
    let open: () -> Void
    @State private var image: CGImage?
    var body: some View {
        Button(action: open) {
            Group {
                if let image { Image(decorative: image, scale: 2).resizable().scaledToFill() }
                else { Image(systemName: "photo").foregroundStyle(Theme.muted) }
            }.frame(width: 68, height: 48).background(Theme.inset).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }.buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("查看 " + name).task(id: path) {
            let decoder = MediaDecoder()
            if await decoder.open(WorkMedia(path: path), animated: false) != nil { image = await decoder.image(0, pixels: 192) }
        }
    }
}
