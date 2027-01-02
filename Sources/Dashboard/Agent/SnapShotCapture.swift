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
        let frame = window.frame.width > 1 && window.frame.height > 1 ? window.frame : target.bounds
        let size = WindowTarget.pixelSize(for: frame, scale: CGFloat(filter.pointPixelScale))
        let config = SCStreamConfiguration()
        config.width = Int(size.width)
        config.height = Int(size.height)
        config.captureResolution = .best
        config.scalesToFit = true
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
        var excluded = [getpid()]
        if let id = Bundle.main.bundleIdentifier {
            excluded.append(contentsOf: NSRunningApplication.runningApplications(withBundleIdentifier: id).map(\.processIdentifier))
        }
        captureWindow(WindowTarget.frontmost(foreground, excluding: excluded), onPage: !floating)
    }

    func captureWindow(_ target: WindowTarget?, onPage: Bool,
                       image: @escaping @Sendable (WindowTarget) async throws -> Data = SnapShotCapture.image) {
        let toCoordinator = !floating && onPage ? workspace?.coordinator : nil
        guard !locked, !fading, windowCapture == nil, let store else {
            toCoordinator?.awaitingCapture = false
            return
        }
        routing.close()
        if let toCoordinator {
            guard let target else {
                toCoordinator.awaitingCapture = false
                toCoordinator.issue = "找不到可截取的窗口，请选中目标窗口后按 \(recorder.captureBinding.label)。"
                return
            }
            toCoordinator.issue = ""
            toCoordinator.awaitingCapture = true
            windowCapture = Task {
                defer {
                    windowCapture = nil
                    toCoordinator.awaitingCapture = false
                }
                do {
                    let data = try await image(target)
                    try Task.checkCancellation()
                    let file = try await Task.detached(priority: .userInitiated) {
                        try store.save(data, name: "窗口截图.png")
                    }.value
                    guard !Task.isCancelled else { return }
                    toCoordinator.appendAttachments([file])
                } catch {
                    guard !Task.isCancelled else { return }
                    toCoordinator.issue = error.localizedDescription
                }
            }
            return
        }
        let present = !onPage && !floating
        if present { floating = true }
        if stage == .idle { manual(focus: false) }
        if present { showHud() }
        else if floating { panel?.resume() }
        guard let target else {
            issue = "找不到可截取的窗口，请选中目标窗口后按 \(recorder.captureBinding.label)。"
            return
        }
        issue = ""
        windowCapture = Task {
            do {
                let data = try await image(target)
                try Task.checkCancellation()
                let file = try await Task.detached(priority: .userInitiated) {
                    try store.save(data, name: "窗口截图.png")
                }.value
                guard !Task.isCancelled else { return }
                attachments.append(file)
                windowCapture = nil
                if stage == .composing { pose = .catchDrop }
            } catch {
                guard !Task.isCancelled else { return }
                windowCapture = nil
                issue = error.localizedDescription
            }
        }
    }
}
