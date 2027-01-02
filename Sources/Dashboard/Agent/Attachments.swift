import SwiftUI
import Instrument
import WorkbenchCore

// Finder drops and screenshots use the same pasteboard path in both windows.
final class AgentHost<Content: View>: NSHostingView<Content> {
    weak var agent: AgentState? {
        didSet { registerForDraggedTypes([.fileURL, .png, .tiff]) }
    }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    private var isHud: Bool { window is AgentHudPanel }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        guard let agent else { return [] }
        if isHud {
            guard !agent.locked, agent.floating else { return [] }
            let p = convert(sender.draggingLocation, from: nil)
            agent.dragPoint = CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y)
            return .copy
        }
        guard agent.workspace?.coordinator.canAttach == true else { return [] }
        agent.workspace?.coordinator.dragging = true
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        if isHud { agent?.dragPoint = nil }
        else { agent?.workspace?.coordinator.dragging = false }
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        draggingExited(sender)
        if isHud { return agent?.attach(sender.draggingPasteboard) == true }
        return agent?.workspace?.coordinator.attach(sender.draggingPasteboard) == true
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
    let files: [RouterAttachment]
    let capturing: Bool
    let locked: Bool
    var light = false
    let open: (RouterAttachment) -> Void
    let remove: (String) -> Void

    init(state: AgentState, light: Bool = false) {
        files = state.attachments
        capturing = state.windowCapture != nil
        locked = state.locked
        self.light = light
        open = { state.openAttachmentPreview($0) }
        remove = { state.removeAttachment($0) }
    }

    init(files: [RouterAttachment], capturing: Bool, locked: Bool, light: Bool = true,
         open: @escaping (RouterAttachment) -> Void, remove: @escaping (String) -> Void) {
        self.files = files
        self.capturing = capturing
        self.locked = locked
        self.light = light
        self.open = open
        self.remove = remove
    }

    var body: some View {
        let tall = capturing || files.contains(where: \.isImage)
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(files.enumerated()), id: \.element.id) { index, file in
                    AttachmentChip(file: file, index: index, light: light,
                                   open: file.isImage ? { open(file) } : nil,
                                   remove: { remove(file.id) })
                }
                if capturing {
                    Text("截图中").ui(11, .medium, light ? Theme.muted : HudPalette.muted)
                        .frame(width: 72, height: 48)
                        .insetWell(radius: 10, color: light ? Theme.inset : HudPalette.hover)
                        .accessibilityLabel("正在截取窗口")
                }
            }
        }
        .frame(height: tall ? 48 : 32)
        .allowsHitTesting(!locked)
    }
}

private struct AttachmentChip: View {
    let file: RouterAttachment
    let index: Int
    let light: Bool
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
        let ink = light ? Theme.ink : HudPalette.primary
        let muted = light ? Theme.muted : HudPalette.muted
        let fill = light ? Theme.inset : HudPalette.hover
        Group {
            if file.isImage {
                let width = imageWidth
                ZStack(alignment: .topTrailing) {
                    Button { open?() } label: {
                        Group {
                            if let thumbnail {
                                Image(decorative: thumbnail, scale: 2).resizable().interpolation(.high)
                                    .scaledToFill().frame(width: width, height: 48)
                            } else {
                                Image(systemName: "photo").foregroundStyle(muted)
                                    .frame(width: width, height: 48)
                                    .background(fill)
                            }
                        }
                        .opacity(hovered ? 0.86 : 1)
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
                    Text(file.name).ui(11.5, .medium, ink).lineLimit(1)
                    if hovered {
                        Button(action: remove) {
                            Image(systemName: "xmark").ui(9, .bold, muted)
                                .frame(width: 18, height: 22).contentShape(Rectangle())
                        }.accessibilityLabel("移除" + file.name)
                    } else {
                        Text(ByteCountFormatter.string(fromByteCount: file.bytes, countStyle: .file))
                            .ui(10.5, .regular, muted).fixedSize()
                    }
                }
                .padding(.horizontal, 9).frame(maxWidth: 168, minHeight: 32)
                .insetWell(radius: 9, color: fill)
            }
        }
        .buttonStyle(.plain).focusEffectDisabled().onHover { hovered = $0 }
        .help(file.isImage ? "点击查看大图 · " + file.name : file.name)
        .accessibilityAction(named: "移除" + file.name, remove)
    }
}

extension CoordinatorState {
    func openAttachment(_ file: RouterAttachment) {
        guard file.isImage, let delivery = workspace?.delivery else { return }
        let media = WorkMedia(path: file.url.path, caption: file.name)
        var update = WorkUpdate()
        update.id = "attachment-" + file.id; update.title = file.name; update.project = "附件"
        update.client = .antigravity; update.stage = delivery.workflow.terminal; update.state = .done; update.progress = 100; update.media = [media]
        if let event = try? update.event(after: [], at: Date(), workflow: delivery.workflow), let item = WorkItem([event]) {
            delivery.present(item, file: media)
        }
    }

    func chooseFiles() {
        let picker = NSOpenPanel()
        picker.allowsMultipleSelection = true; picker.canChooseDirectories = false; picker.prompt = "添加"
        picker.begin { [weak self] result in if result == .OK { self?.add(picker.urls) } }
    }

    func attach(_ board: NSPasteboard) -> Bool {
        if let paths = board.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !paths.isEmpty { add(paths) }
        else if let data = board.data(forType: .png) { add([], image: data) }
        else if let data = board.data(forType: .tiff) { add([], image: data, convert: true) }
        else { return false }
        return true
    }

    func add(_ urls: [URL], image: Data? = nil, convert: Bool = false) {
        guard let store else { return }
        issue = ""; fileBatches.append((urls, image, convert))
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
                } catch { if !Task.isCancelled { issue = error.localizedDescription } }
            }
            importing = nil
        }
    }
}
