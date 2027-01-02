import SwiftUI
import Instrument
import WorkbenchCore

// Finder drops and screenshots use the same pasteboard path in both windows.
final class AgentHost<Content: View>: NSHostingView<Content> {
    weak var agent: AgentState? {
        didSet { registerForDraggedTypes([.fileURL, .png, .tiff]) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let agent, !agent.locked, agent.floating == (window is AgentHudPanel) else { return [] }
        let p = convert(sender.draggingLocation, from: nil)
        agent.dragPoint = CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        agent?.dragPoint = nil
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggingExited(sender)
        return agent?.attach(sender.draggingPasteboard) == true
    }
}

extension AgentState {
    func dragOffset(from center: CGPoint) -> CGPoint? {
        dragPoint.map { CGPoint(x: $0.x - center.x, y: $0.y - center.y) }
    }

    func chooseFiles() {
        guard !locked else { return }
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true
        picker.canChooseDirectories = false
        picker.prompt = "添加"
        picker.begin { [weak self] result in
            if result == .OK { self?.add(picker.urls) }
        }
    }

    func attach(_ board: NSPasteboard) -> Bool {
        guard !locked else { return false }
        if let paths = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL],
           !paths.isEmpty {
            add(paths)
        } else if let data = board.data(forType: .png) {
            add([], image: data)
        } else if let data = board.data(forType: .tiff) {
            add([], image: data, convert: true)
        } else { return false }
        return true
    }

    func add(_ urls: [URL], image: Data? = nil, convert: Bool = false) {
        guard let store, !locked else { return }
        if stage == .idle { manual() }
        expanded = false
        presetMenuOpen = false
        if stage != .listening { pose = .catchDrop }
        issue = ""
        fileBatches.append((urls, image, convert))
        guard importing == nil else { return }
        importing = Task {
            while !fileBatches.isEmpty {
                let batch = fileBatches.removeFirst()
                do {
                    let files = try await Task.detached(priority: .userInitiated) {
                        if let image = batch.image {
                            let bytes = batch.convert ? NSBitmapImageRep(data: image)?.representation(using: .png, properties: [:]) : image
                            guard let bytes else { throw Problem("图片无法读取，请重新粘贴。") }
                            return [try store.save(bytes, name: "粘贴的图片.png")]
                        }
                        return try batch.urls.map { try store.add(file: $0) }
                    }.value
                    guard !Task.isCancelled else { return }
                    attachments.append(contentsOf: files)
                } catch {
                    if Task.isCancelled { return }
                    issue = error.localizedDescription
                }
            }
            importing = nil
        }
    }
}

struct AttachmentStrip: View {
    let state: AgentState

    var body: some View {
        let tall = state.windowCapture != nil || state.attachments.contains(where: \.isImage)
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(state.attachments.enumerated()), id: \.element.id) { index, file in
                    AttachmentChip(file: file, index: index,
                                   open: file.isImage ? { state.openAttachmentPreview(file) } : nil,
                                   remove: { state.removeAttachment(file.id) })
                }
                if state.windowCapture != nil {
                    HStack(spacing: 5) {
                        Image(systemName: "camera").ui(12, .medium, HudPalette.muted)
                        Text("截图中").ui(11, .medium, HudPalette.muted)
                    }
                    .frame(width: 76, height: 48)
                    .insetWell(radius: 10, color: HudPalette.hover)
                    .accessibilityLabel("正在截取窗口")
                }
            }
        }
        .frame(height: tall ? 48 : 32)
        .allowsHitTesting(!state.locked)
    }
}

private struct AttachmentChip: View {
    let file: RouterAttachment
    let index: Int
    let open: (() -> Void)?
    let remove: () -> Void
    @State private var hovered = false
    @State private var thumbnail: CGImage?

    private var imageWidth: CGFloat {
        guard let thumbnail, thumbnail.height > 0 else { return 64 }
        let ratio = CGFloat(thumbnail.width) / CGFloat(thumbnail.height)
        return min(86, max(48, (48 * ratio).rounded()))
    }

    var body: some View {
        Group {
            if file.isImage {
                let width = imageWidth
                ZStack(alignment: .topTrailing) {
                    Button { open?() } label: {
                        ZStack {
                            if let thumbnail {
                                Image(decorative: thumbnail, scale: 2).resizable().interpolation(.high)
                                    .scaledToFill().frame(width: width, height: 48)
                            } else {
                                Image(systemName: "photo").foregroundStyle(HudPalette.muted)
                                    .frame(width: width, height: 48)
                            }
                            if hovered {
                                Color.black.opacity(0.24)
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .ui(11, .semibold, .white)
                            }
                        }
                        .frame(width: width, height: 48).contentShape(Rectangle())
                    }
                    .controlID("agent-attachment-\(index)")
                    .accessibilityLabel("查看大图 " + file.name)
                    if hovered {
                        Button(action: remove) {
                            Image(systemName: "xmark").ui(8.5, .bold, .white).frame(width: 16, height: 16)
                                .background(Color.black.opacity(0.66), in: Capsule()).padding(3)
                        }.accessibilityLabel("移除" + file.name)
                    }
                }
                .frame(width: width, height: 48)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .task(id: file.url.path) {
                    let decoder = MediaDecoder()
                    if await decoder.open(WorkMedia(path: file.url.path), animated: false) != nil {
                        thumbnail = await decoder.image(0, pixels: 256)
                    }
                }
            } else {
                HStack(spacing: 6) {
                    Image(nsImage: NSWorkspace.shared.icon(forFile: file.url.path)).resizable().frame(width: 14, height: 14)
                    Text(file.name).ui(11.5, .medium, HudPalette.primary).lineLimit(1)
                    if hovered {
                        Button(action: remove) {
                            Image(systemName: "xmark").ui(9, .bold, HudPalette.muted)
                                .frame(width: 18, height: 22).contentShape(Rectangle())
                        }.accessibilityLabel("移除" + file.name)
                    } else {
                        Text(ByteCountFormatter.string(fromByteCount: file.bytes, countStyle: .file))
                            .ui(10.5, .regular, HudPalette.muted).fixedSize()
                    }
                }
                .padding(.horizontal, 9).frame(maxWidth: 168, minHeight: 32)
                .insetWell(radius: 9, color: HudPalette.hover)
            }
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
        .help(file.isImage ? "点击查看大图 · " + file.name : file.name)
        .accessibilityAction(named: "移除" + file.name, remove)
    }
}
