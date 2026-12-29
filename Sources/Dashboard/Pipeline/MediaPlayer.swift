import Foundation
import ImageIO
import Observation
import Instrument

struct MediaInfo: Sendable {
    let width, height: Int
    let ends: [Double]
    var count: Int { ends.count }
    var duration: Double { ends.last ?? 0 }

    func frame(at time: Double) -> Int {
        var low = 0, high = count - 1
        while low < high {
            let middle = (low + high) / 2
            if ends[middle] <= time { low = middle + 1 }
            else { high = middle }
        }
        return low
    }
}

// Each viewer owns one source. ImageIO decodes at display size off the main actor;
// no array of full-resolution frames is kept, even for long recordings.
actor MediaDecoder {
    private var source: CGImageSource?

    func open(_ media: WorkMedia, animated: Bool) -> MediaInfo? {
        let url = URL(fileURLWithPath: media.path)
        guard !Task.isCancelled,
              let src = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(src) > 0,
              let props = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [String: Any],
              let width = props[kCGImagePropertyPixelWidth as String] as? Int,
              let height = props[kCGImagePropertyPixelHeight as String] as? Int else { return nil }
        source = src
        var ends = [Double]()
        if animated && media.kind == .gif {
            for index in 0..<CGImageSourceGetCount(src) {
                guard !Task.isCancelled else { return nil }
                let frame = CGImageSourceCopyPropertiesAtIndex(src, index, nil) as? [String: Any]
                let gif = frame?[kCGImagePropertyGIFDictionary as String] as? [String: Any]
                let delay = gif?[kCGImagePropertyGIFUnclampedDelayTime as String] as? Double
                    ?? gif?[kCGImagePropertyGIFDelayTime as String] as? Double ?? 0.1
                ends.append((ends.last ?? 0) + max(0.02, delay))
            }
        } else { ends = [0] }
        return MediaInfo(width: width, height: height, ends: ends)
    }

    func image(_ index: Int, pixels: Int) -> CGImage? {
        guard let source, !Task.isCancelled else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: pixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, index, options as CFDictionary)
    }
}

@Observable @MainActor final class MediaPlayer {
    private(set) var info: MediaInfo?
    private(set) var image: CGImage?
    private(set) var failed = false
    private(set) var playing = false
    private(set) var index = 0
    private(set) var time = 0.0
    private(set) var rate = 1.0
    @ObservationIgnored private var decoder: MediaDecoder?
    @ObservationIgnored private var pixels = 0
    @ObservationIgnored private var work: Task<Void, Never>?

    @ObservationIgnored private var anchor = (start: 0.0, origin: 0.0)

    func load(_ media: WorkMedia, pixels: Int, animate: Bool, autoplay: Bool, at position: Double = 0) {
        clear()
        time = position
        let decoder = MediaDecoder()
        self.decoder = decoder
        self.pixels = pixels
        work = Task { [weak self] in
            let info = await decoder.open(media, animated: animate)
            let frame = info?.frame(at: position) ?? 0
            let image = await decoder.image(frame, pixels: pixels)
            guard !Task.isCancelled, let self else { return }
            guard let info, let image else { failed = true; return }
            self.info = info
            self.index = frame
            self.image = image
            if info.count == 1 { self.decoder = nil }
            if autoplay && info.count > 1 { toggle() }
        }
    }

    func suspend() {
        capturePosition()
        playing = false
        work?.cancel()
        work = nil
        decoder = nil
        image = nil
        info = nil
    }

    func clear() {
        suspend()
        index = 0
        time = 0
        failed = false
    }

    // Between frame boundaries the last displayed timestamp can be several seconds old.
    private func capturePosition() {
        guard playing, let info else { return }
        let elapsed = ProcessInfo.processInfo.systemUptime - anchor.origin
        time = (anchor.start + elapsed * rate).truncatingRemainder(dividingBy: info.duration)
    }

    func pause() {
        guard playing else { return }
        capturePosition()
        work?.cancel()
        playing = false
    }

    func toggle() {
        guard let info, info.count > 1, !failed else { return }
        if playing { pause(); return }
        playing = true
        schedule(from: time == info.duration ? 0 : time)
    }

    func speed(_ value: Double) {
        capturePosition()
        rate = value
        if playing { schedule(from: time) }
    }

    func step(_ delta: Int) {
        guard let info, info.count > 1 else { return }
        let next = min(info.count - 1, max(0, index + delta))
        seek(next == 0 ? 0 : info.ends[next - 1])
    }

    func seek(_ position: Double) {
        guard let info, info.count > 1 else { return }
        pause()
        time = min(info.duration, max(0, position))
        schedule(from: time)
    }

    // Anchor playback to uptime so a slow decode skips overdue frames instead of
    // stretching every subsequent delay. A scrub replaces any outstanding decode.
    private func schedule(from start: Double) {
        guard let info, let decoder else { return }
        work?.cancel()
        let clock = ProcessInfo.processInfo
        let origin = clock.systemUptime
        anchor = (start, origin)
        work = Task { [weak self, rate, pixels] in
            var elapsed = 0.0
            while !Task.isCancelled {
                let position = self?.playing == true
                    ? (start + elapsed * rate).truncatingRemainder(dividingBy: info.duration) : start
                let next = info.frame(at: position)
                if next != self?.index {
                    let frame = await decoder.image(next, pixels: pixels)
                    guard !Task.isCancelled else { return }
                    guard let frame else {
                        self?.failed = true
                        self?.playing = false
                        return
                    }
                    self?.image = frame
                    self?.index = next
                }
                self?.time = position
                guard self?.playing == true else { return }
                let deadline = origin + elapsed + (info.ends[next] - position) / rate
                do { try await Task.sleep(for: .seconds(max(0, deadline - clock.systemUptime))) }
                catch { return }
                elapsed = clock.systemUptime - origin
            }
        }
    }
}
