import AppKit
import SwiftUI
import Instrument
import WorkbenchCore

extension AgentState {
    var imageAttachments: [RouterAttachment] { attachments.filter(\.isImage) }

    var previewAttachment: RouterAttachment? {
        guard let previewAttachmentID else { return nil }
        return imageAttachments.first { $0.id == previewAttachmentID }
    }

    func openAttachmentPreview(_ file: RouterAttachment) {
        guard file.isImage else { return }
        expanded = false
        presetMenuOpen = false
        clearPreview()
        previewAttachmentID = file.id
        if floating {
            if attachmentPanel == nil { attachmentPanel = AttachmentPreviewPanel(self) }
            attachmentPanel?.present()
        }
    }

    func closeAttachmentPreview() {
        previewAttachmentID = nil
        attachmentPanel?.hide()
        attachmentPanel = nil
        if floating { panel?.resume() }
    }

    func stepAttachmentPreview(_ delta: Int) {
        let images = imageAttachments
        guard images.count > 1, let id = previewAttachmentID,
              let index = images.firstIndex(where: { $0.id == id }) else { return }
        let next = (index + delta + images.count) % images.count
        previewAttachmentID = images[next].id
    }

    func removeAttachment(_ id: String) {
        guard !locked else { return }
        let images = imageAttachments
        let index = images.firstIndex { $0.id == id }
        attachments.removeAll { $0.id == id }
        guard previewAttachmentID == id else { return }
        let remaining = imageAttachments
        if let index, !remaining.isEmpty {
            previewAttachmentID = remaining[min(index, remaining.count - 1)].id
        } else {
            closeAttachmentPreview()
        }
    }
}

struct AttachmentLightbox: View {
    let state: AgentState
    let file: RouterAttachment
    var roundedPanel = false
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var player = MediaPlayer()

    private var images: [RouterAttachment] { state.imageAttachments }
    private var currentIndex: Int { images.firstIndex(where: { $0.id == file.id }) ?? 0 }

    private var caption: String {
        var parts = [file.name]
        if images.count > 1 { parts.append("\(currentIndex + 1) / \(images.count)") }
        if let info = player.info { parts.append("\(info.width)×\(info.height)") }
        parts.append(ByteCountFormatter.string(fromByteCount: file.bytes, countStyle: .file))
        return parts.joined(separator: " · ")
    }

    var body: some View {
        GeometryReader { area in
            ZStack {
                Color.black.opacity(roundedPanel ? 0.84 : 0.72).contentShape(Rectangle())
                    .onTapGesture { state.closeAttachmentPreview() }
                if let image = player.image {
                    Image(decorative: image, scale: 2).resizable().interpolation(.high).scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .controlID("agent-image-full")
                        .padding(.horizontal, images.count > 1 ? 72 : 56).padding(.vertical, 54)
                } else if player.failed {
                    Text("图片暂时无法打开，请重新截取或添加。").ui(14, .medium, .white)
                }
            }
            .overlay {
                if images.count > 1 {
                    HStack {
                        stepButton("chevron.left", "上一张", -1).controlID("agent-image-prev")
                        Spacer()
                        stepButton("chevron.right", "下一张", 1).controlID("agent-image-next")
                    }.padding(.horizontal, 16)
                }
            }
            .overlay(alignment: .topTrailing) {
                Button { state.closeAttachmentPreview() } label: {
                    Image(systemName: "xmark").ui(15, .medium, .white)
                        .frame(width: 34, height: 34).contentShape(Rectangle())
                }.buttonStyle(.plain).focusEffectDisabled().accessibilityLabel("关闭大图")
                    .controlID("agent-image-close").padding(14)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 12) {
                    Text(caption).ui(12.5, .medium, .white).lineLimit(1)
                    if !player.failed {
                        Button("在访达显示") { NSWorkspace.shared.activateFileViewerSelecting([file.url]) }
                            .ui(12, .medium, .white.opacity(0.86)).buttonStyle(.plain).focusEffectDisabled()
                    }
                    if !state.locked {
                        Button("移除") { state.removeAttachment(file.id) }
                            .ui(12, .medium, HudPalette.warning).buttonStyle(.plain).focusEffectDisabled()
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 6)
                .background(Color.black.opacity(0.46), in: Capsule())
                .padding(.horizontal, 48).padding(.bottom, 14)
            }
            .clipShape(RoundedRectangle(cornerRadius: roundedPanel ? 18 : 0, style: .continuous))
            .onChange(of: file.url.path, initial: true) { _, path in
                let pixels = max(960, Int(max(area.size.width, area.size.height) * 2))
                player.load(WorkMedia(path: path), pixels: pixels, animate: !reduced, autoplay: !reduced)
            }
            .onDisappear { player.clear() }
        }
    }

    private func stepButton(_ icon: String, _ label: String, _ delta: Int) -> some View {
        Button { state.stepAttachmentPreview(delta) } label: {
            Image(systemName: icon).ui(15, .semibold, .white)
                .frame(width: 36, height: 36)
                .background(Color.black.opacity(0.42), in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(.plain).focusEffectDisabled().accessibilityLabel(label)
    }
}

@MainActor final class AttachmentPreviewPanel: NSPanel {
    private let state: AgentState
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init(_ state: AgentState) {
        self.state = state
        super.init(contentRect: CGRect(x: 0, y: 0, width: 960, height: 640),
                   styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isMovable = false
        isRestorable = false
        animationBehavior = .none
        level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 1)
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle]
        contentView = NSHostingView(rootView: FloatingAttachmentHost(state: state).workbenchStyle())
    }

    func present() {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let width = floor(min(1180, visible.width * 0.84))
            let height = floor(min(780, visible.height * 0.84))
            setFrame(CGRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height), display: true)
        }
        makeKeyAndOrderFront(nil)
    }

    override func sendEvent(_ event: NSEvent) {
        if event.type == .keyDown {
            switch event.keyCode {
            case 53, 49: state.closeAttachmentPreview(); return
            case 123: state.stepAttachmentPreview(-1); return
            case 124: state.stepAttachmentPreview(1); return
            default: break
            }
        }
        super.sendEvent(event)
    }

    func hide() {
        orderOut(nil)
        contentView = nil
    }
}

private struct FloatingAttachmentHost: View {
    let state: AgentState

    var body: some View {
        if let file = state.previewAttachment {
            AttachmentLightbox(state: state, file: file, roundedPanel: true)
        }
    }
}
