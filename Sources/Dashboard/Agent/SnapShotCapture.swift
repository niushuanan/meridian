import AppKit
import ImageIO
import Instrument
import ScreenCaptureKit
import WorkbenchCore

enum SnapShotCapture {
    static func image(_ target: WindowTarget) async throws -> Data {
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw Problem("请在系统设置的“屏幕与系统录音”中允许 Meridian 截取窗口。")
        }
        let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        guard let window = content.windows.first(where: {
            $0.windowID == target.id && $0.owningApplication?.processID == target.pid
        }) else { throw Problem("目标窗口已关闭或隐藏，请重新选中再截图。") }
        let filter = SCContentFilter(desktopIndependentWindow: window)
        let size = target.pixelSize(scale: CGFloat(filter.pointPixelScale))
        let config = SCStreamConfiguration()
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.showsCursor = false
        config.ignoreShadowsSingleWindow = true
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        let bytes = NSMutableData()
        guard let output = CGImageDestinationCreateWithData(bytes, "public.png" as CFString, 1, nil) else {
            throw Problem("无法创建窗口截图。")
        }
        CGImageDestinationAddImage(output, image, nil)
        guard CGImageDestinationFinalize(output) else { throw Problem("无法保存窗口截图。") }
        return bytes as Data
    }
}

extension AgentState {
    func attachWindow() {
        let foreground = NSWorkspace.shared.frontmostApplication?.processIdentifier
        captureWindow(WindowTarget.frontmost(foreground, excluding: [getpid()]), onPage: true)
    }

    func captureWindow(_ target: WindowTarget?, onPage: Bool,
                       image: @escaping @Sendable (WindowTarget) async throws -> Data = SnapShotCapture.image,
                       accessibility: @escaping @Sendable (WindowTarget) async -> WindowContext? = WindowAccessibility.read) {
        guard !locked, !fading, windowCapture == nil, let store else { return }
        routing.close()
        let present = !onPage && !floating
        if present { floating = true }
        if stage == .idle { manual(focus: false) }
        if present { showHud() }
        guard let target else {
            issue = "找不到可截取的窗口，请选中目标窗口后按 ⌥⌘S。"
            return
        }
        issue = ""
        windowCapture = Task {
            do {
                let data = try await image(target)
                try Task.checkCancellation()
                async let context = accessibility(target)
                var file = try await Task.detached(priority: .userInitiated) {
                    try store.save(data, name: "窗口截图.png")
                }.value
                guard !Task.isCancelled else { return }
                file.window = WindowContext()
                attachments.append(file)
                windowCapture = nil
                if stage == .composing { pose = .catchDrop }
                // Sending is available as soon as the image is ready. Late text belongs only to this image.
                if let details = await context, !locked,
                   let index = attachments.firstIndex(where: { $0.id == file.id }) {
                    attachments[index].window = details
                }
            } catch {
                guard !Task.isCancelled else { return }
                windowCapture = nil
                issue = error.localizedDescription
            }
        }
    }
}
