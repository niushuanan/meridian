import AppKit
import ImageIO
@testable import Dashboard
@testable import Instrument

// Record only our isolated AppKit views. No screen capture, live conversations or desktop images.
@MainActor final class NativeFilm {
    let file: URL
    private let frames: Int
    private let writer: CGImageDestination

    init(_ work: URL, _ name: String, frames: Int) throws {
        self.frames = frames
        file = work.appending(path: name + ".gif")
        guard let output = CGImageDestinationCreateWithURL(file as CFURL, "com.compuserve.gif" as CFString, frames, nil)
        else { throw Problem("无法生成验收动图") }
        writer = output
        CGImageDestinationSetProperties(writer, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ] as CFDictionary)
    }

    static func image(_ view: NSView, scale: Int = 2) throws -> CGImage {
        view.layoutSubtreeIfNeeded()
        view.window?.displayIfNeeded()
        CATransaction.flush()
        guard let image = try Capture.raster(view, scale: scale).cgImage else { throw Problem("无法读取隔离窗口") }
        return image
    }

    func add(_ frame: CGImage, delay: Double) {
        CGImageDestinationAddImage(writer, frame, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: delay]
        ] as CFDictionary)
    }

    func finish() throws {
        try require(CGImageDestinationFinalize(writer), "动图未完整导出")
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              CGImageSourceGetCount(source) == frames,
              let first = CGImageSourceCreateImageAtIndex(source, 0, nil) else { throw Problem("动图缺少连续帧") }
        print("PASS Film · \(file.lastPathComponent) · \(frames) frames · \(first.width) × \(first.height)")
    }
}
