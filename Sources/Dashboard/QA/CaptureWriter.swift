#if !RELEASE_BUNDLE
import AppKit
import ImageIO
import Instrument

// Encode Retina QA PNGs off the main actor using ImageIO and verify dimensions from the PNG header.
enum CaptureWriter {
    private final class Coordinator: @unchecked Sendable {
        let queue = DispatchQueue(label: "meridian.capture.writer", qos: .userInitiated, attributes: .concurrent)
        let group = DispatchGroup()
        let slots = DispatchSemaphore(value: 6)
        let lock = NSLock()
        var failure: Error?
    }

    private static let state = Coordinator()

    static func enqueue(_ rep: NSBitmapImageRep, url: URL, name: String, width: Int, height: Int) throws {
        guard let image = rep.cgImage else { throw Problem("无法读取截图位图 \(name)") }
        state.lock.lock()
        let existing = state.failure
        state.lock.unlock()
        if let existing { throw existing }

        state.slots.wait()
        state.group.enter()
        state.queue.async {
            defer {
                state.slots.signal()
                state.group.leave()
            }
            do {
                try write(image, to: url, name: name, width: width, height: height)
            } catch {
                state.lock.lock()
                if state.failure == nil { state.failure = error }
                state.lock.unlock()
            }
        }
    }

    static func flush() throws {
        state.group.wait()
        state.lock.lock()
        let error = state.failure
        state.failure = nil
        state.lock.unlock()
        if let error { throw error }
    }

    private static func write(_ image: CGImage, to url: URL, name: String, width: Int, height: Int) throws {
        let temp = url.deletingLastPathComponent().appending(path: ".\(name).\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: temp) }
        guard let dest = CGImageDestinationCreateWithURL(temp as CFURL, "public.png" as CFString, 1, nil) else {
            throw Problem("无法保存 \(name)")
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else { throw Problem("无法保存 \(name)") }
        _ = try FileManager.default.replaceItemAt(url, withItemAt: temp)
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              props[kCGImagePropertyPixelWidth] as? Int == width,
              props[kCGImagePropertyPixelHeight] as? Int == height else {
            throw Problem("\(name) 未能以 2× 输出")
        }
    }
}
#endif
