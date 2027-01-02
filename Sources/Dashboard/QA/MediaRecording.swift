#if !RELEASE_BUNDLE
import AppKit
import ImageIO
import Instrument

// A native capture of the isolated Dashboard window, without screen recording permissions.
@MainActor final class MediaRecording {
    private let destination: CGImageDestination
    private let window: NSWindow

    init(_ url: URL, window: NSWindow, count: Int) throws {
        self.window = window
        guard let writer = CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, count, nil)
        else { throw Problem("无法创建验收动图") }
        destination = writer
        CGImageDestinationSetProperties(writer, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ] as CFDictionary)
    }

    func frame(_ duration: Double, png: URL? = nil) throws {
        try autoreleasepool {
            guard let view = window.contentView, let image = try Capture.raster(view).cgImage,
                  let context = CGContext(data: nil, width: image.width / 2, height: image.height / 2,
                                          bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
                throw Problem("无法取得验收画面")
            }
            context.interpolationQuality = .high
            context.draw(image, in: CGRect(origin: .zero, size: view.bounds.size))
            guard let frame = context.makeImage() else { throw Problem("验收画面为空") }
            CGImageDestinationAddImage(destination, frame, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: duration]
            ] as CFDictionary)
            if let png {
                guard let writer = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)
                else { throw Problem("无法创建验收截图") }
                CGImageDestinationAddImage(writer, image, nil)
                try require(CGImageDestinationFinalize(writer), "无法写入验收截图")
            }
        }
    }

    func finish() throws {
        try require(CGImageDestinationFinalize(destination), "无法写入验收动图")
    }
}
#endif
