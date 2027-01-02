import AppKit
import Instrument
import WorkbenchCore

extension AgentState {
    var imageAttachments: [RouterAttachment] { attachments.filter(\.isImage) }

    var previewAttachment: RouterAttachment? {
        guard let previewAttachmentID else { return nil }
        return imageAttachments.first { $0.id == previewAttachmentID }
    }

    func previewCaption(_ file: RouterAttachment) -> String {
        let images = imageAttachments
        var parts = [file.name]
        if images.count > 1, let index = images.firstIndex(where: { $0.id == file.id }) {
            parts.append("\(index + 1) / \(images.count)")
        }
        parts.append(ByteCountFormatter.string(fromByteCount: file.bytes, countStyle: .file))
        return parts.joined(separator: " · ")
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
        previewAttachmentID = images[(index + delta + images.count) % images.count].id
        attachmentPanel?.refresh()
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
            attachmentPanel?.refresh()
        } else {
            closeAttachmentPreview()
        }
    }
}

// Pure AppKit panel keeps floating HUD previews crisp and full-sized without extra SwiftUI view types.
@MainActor final class AttachmentPreviewPanel: NSPanel {
    private let state: AgentState
    private let imageView = NSImageView()
    private let captionField = NSTextField(labelWithString: "")
    private let closeButton = NSButton()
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
        let root = NSView(frame: CGRect(x: 0, y: 0, width: 960, height: 640))
        root.wantsLayer = true
        root.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.84).cgColor
        root.layer?.cornerRadius = 16
        root.layer?.masksToBounds = true
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.imageAlignment = .alignCenter
        imageView.autoresizingMask = [.width, .height]
        imageView.frame = CGRect(x: 48, y: 48, width: 864, height: 544)
        captionField.font = .systemFont(ofSize: 12.5, weight: .medium)
        captionField.textColor = .white
        captionField.alignment = .center
        captionField.maximumNumberOfLines = 1
        captionField.autoresizingMask = [.width, .maxYMargin]
        captionField.frame = CGRect(x: 48, y: 14, width: 864, height: 22)
        closeButton.isBordered = false
        closeButton.focusRingType = .none
        closeButton.image = NSImage(systemSymbolName: "xmark", accessibilityDescription: "关闭大图")
        closeButton.contentTintColor = .white
        closeButton.target = self
        closeButton.action = #selector(dismissPanel)
        closeButton.autoresizingMask = [.minXMargin, .minYMargin]
        closeButton.frame = CGRect(x: 912, y: 592, width: 34, height: 34)
        root.addSubview(imageView)
        root.addSubview(captionField)
        root.addSubview(closeButton)
        contentView = root
    }

    @objc private func dismissPanel() { state.closeAttachmentPreview() }

    func present() {
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let width = floor(min(1180, visible.width * 0.84))
            let height = floor(min(780, visible.height * 0.84))
            setFrame(CGRect(x: visible.midX - width / 2, y: visible.midY - height / 2, width: width, height: height), display: true)
        }
        refresh()
        makeKeyAndOrderFront(nil)
    }

    func refresh() {
        guard let file = state.previewAttachment else { return }
        imageView.image = NSImage(contentsOf: file.url)
        captionField.stringValue = state.previewCaption(file)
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
        if event.type == .leftMouseDown,
           !closeButton.frame.contains(event.locationInWindow) {
            state.closeAttachmentPreview()
            return
        }
        super.sendEvent(event)
    }

    func hide() {
        imageView.image = nil
        orderOut(nil)
    }
}
