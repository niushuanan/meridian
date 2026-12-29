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
    private struct Artwork {
        let image: NSImage
        var color: UInt32?
    }
    private var icons = [String: Artwork]()

    package func retainIcons(for apps: [ApplicationUsage]) {
        var current = [String: Artwork]()
        for app in apps {
            if let icon = icons[app.path] { current[app.path] = icon }
        }
        icons = current
    }

    package func icon(for app: ApplicationUsage) -> NSImage {
        if let cached = icons[app.path] { return cached.image }
        let path = app.background ? "/System/Applications/Utilities/Activity Monitor.app" : app.path
        let source = NSWorkspace.shared.icon(forFile: path)
        guard let bitmap = Self.raster(source) else { return source }
        let image = NSImage(size: CGSize(width: 32, height: 32))
        bitmap.size = image.size
        image.addRepresentation(bitmap)
        icons[app.path] = Artwork(image: image)
        return image
    }

    package func color(for app: ApplicationUsage) -> UInt32 {
        if app.background { return 0x77818b }
        if let rgb = Self.brands[app.bundleID] ?? icons[app.path]?.color { return rgb }
        if icons[app.path] == nil { _ = icon(for: app) }
        guard let bitmap = icons[app.path]?.image.representations.first as? NSBitmapImageRep else { return 0x64748b }
        let rgb = Self.dominant(bitmap)
        icons[app.path]?.color = rgb
        return rgb
    }

    private static func raster(_ icon: NSImage) -> NSBitmapImageRep? {
        guard let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 64, pixelsHigh: 64,
                                            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                            colorSpaceName: .deviceRGB, bytesPerRow: 256, bitsPerPixel: 32),
              let context = NSGraphicsContext(bitmapImageRep: bitmap) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        icon.draw(in: CGRect(x: 0, y: 0, width: 64, height: 64), from: .zero, operation: .copy, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()
        return bitmap
    }

    static func dominant(_ icon: NSImage) -> UInt32 {
        raster(icon).map(dominant) ?? 0x64748b
    }

    // The device RGB bitmap stores premultiplied RGBA. Hue and saturation are
    // ratios, but brightness and the weighted channel means need straight RGB.
    private static func dominant(_ bitmap: NSBitmapImageRep) -> UInt32 {
        guard let bytes = bitmap.bitmapData else { return 0x64748b }
        return withUnsafeTemporaryAllocation(of: SIMD4<Double>.self, capacity: 12) { bins in
            bins.initialize(repeating: .zero)
            for y in 0..<64 {
                let row = bytes + y * bitmap.bytesPerRow
                for x in 0..<64 {
                    let p = row + x * 4
                    guard p[3] >= 179 else { continue }
                    let alpha = Double(p[3])
                    let r = Double(p[0]) / alpha, g = Double(p[1]) / alpha, b = Double(p[2]) / alpha
                    let high = max(r, g, b), delta = high - min(r, g, b)
                    guard (0.2...0.99).contains(high), delta / high >= 0.2 else { continue }
                    let hue: Double
                    if high == r { hue = (g - b) / delta + (g < b ? 6 : 0) }
                    else if high == g { hue = (b - r) / delta + 2 }
                    else { hue = (r - g) / delta + 4 }
                    let weight = (alpha / 255) * (delta / high)
                    bins[min(11, Int(hue * 2))] += SIMD4(r, g, b, 1) * weight
                }
            }
            guard let top = bins.max(by: { $0.w < $1.w }), top.w > 0 else { return 0x64748b }
            let rgb = top * 255 / top.w
            return UInt32(rgb.x) << 16 | UInt32(rgb.y) << 8 | UInt32(rgb.z)
        }
    }
}
