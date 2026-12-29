import AppKit

package struct MemoryTile: Sendable {
    package enum Density: String, Sendable { case normal, small, tiny }
    package let app: ApplicationUsage
    // The split uses display points. Only the output frame is normalized.
    package let frame: CGRect
    package let density: Density

    package static func layout(_ apps: [ApplicationUsage], width: CGFloat, height: CGFloat) -> [Self] {
        guard width > 0, height > 0 else { return [] }
        let items = apps.filter { $0.bytes > 0 }
        var tiles = [Self]()
        func split(_ range: Range<Int>, _ rect: CGRect, _ total: Double) {
            guard let first = range.first else { return }
            if range.count == 1 {
                let tiny = rect.width < 75 || rect.height < 58
                let small = rect.width < 150 || rect.height < 105
                let normalized = CGRect(x: rect.minX / width, y: rect.minY / height,
                                        width: rect.width / width, height: rect.height / height)
                tiles.append(Self(app: items[first], frame: normalized, density: tiny ? .tiny : small ? .small : .normal))
                return
            }
            var pivot = first + 1
            var bytes = Double(items[first].bytes)
            while pivot < range.upperBound - 1 {
                let next = bytes + Double(items[pivot].bytes)
                guard abs(next - total / 2) < abs(bytes - total / 2) else { break }
                bytes = next
                pivot += 1
            }
            let wide = rect.width >= rect.height
            let (left, right) = rect.divided(atDistance: max(rect.width, rect.height) * bytes / total,
                                             from: wide ? .minXEdge : .minYEdge)
            split(first..<pivot, left, bytes)
            split(pivot..<range.upperBound, right, total - bytes)
        }
        split(items.indices, CGRect(x: 0, y: 0, width: width, height: height), items.reduce(0) { $0 + Double($1.bytes) })
        return tiles
    }
}

@MainActor package final class MemoryArtwork {
    package static let shared = MemoryArtwork()
    private static let brands: [String: UInt32] = [
        "com.google.Chrome": 0x4285f4, "com.openai.codex": 0x648c82, "com.openai.chat": 0x10a37f,
        "com.tencent.xinWeChat": 0x07ad51, "com.electron.lark": 0x3370ff, "com.docker.docker": 0x2496ed,
        "com.microsoft.VSCode": 0x007acc, "com.apple.Safari": 0x13a6e8, "com.apple.Terminal": 0x66716c,
        "com.figma.Desktop": 0xa259ff, "com.kingsoft.wpsoffice.mac": 0xe54d42, "com.apple.finder": 0x20a1e9
    ]
    private var icons = [String: NSImage]()
    private var colors = [String: UInt32]()

    package func icon(for app: ApplicationUsage) -> NSImage {
        let path = app.background ? "/System/Applications/Utilities/Activity Monitor.app" : app.path
        if let cached = icons[path] { return cached }
        let image = NSWorkspace.shared.icon(forFile: path)
        icons[path] = image
        return image
    }

    package func color(for app: ApplicationUsage) -> UInt32 {
        if app.background { return 0x77818b }
        if let rgb = Self.brands[app.bundleID] ?? colors[app.path] { return rgb }
        let rgb = Self.dominant(icon(for: app))
        colors[app.path] = rgb
        return rgb
    }

    static func dominant(_ icon: NSImage) -> UInt32 {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 256, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return 0x64748b }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        icon.draw(in: CGRect(x: 0, y: 0, width: 64, height: 64), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        var bins = Array(repeating: SIMD4<Double>.zero, count: 12)
        for y in 0..<64 {
            for x in 0..<64 {
                guard let c = bitmap.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                      c.alphaComponent >= 0.7, c.saturationComponent >= 0.2,
                      (0.2...0.99).contains(c.brightnessComponent) else { continue }
                let bin = min(11, Int(c.hueComponent * 12))
                let weight = c.alphaComponent * c.saturationComponent
                bins[bin] += SIMD4(c.redComponent, c.greenComponent, c.blueComponent, 1) * weight
            }
        }
        guard let top = bins.max(by: { $0.w < $1.w }), top.w > 0 else { return 0x64748b }
        let rgb = top * 255 / top.w
        return UInt32(rgb.x) << 16 | UInt32(rgb.y) << 8 | UInt32(rgb.z)
    }
}
