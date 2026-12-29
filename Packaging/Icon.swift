import AppKit

// iconutil creates the ten representations and metadata. macOS also supports transparent
// JPEG 2000 for the large ICNS slots. Keep the small pixel-aligned PNG/ARGB slots intact.
@main @MainActor enum Icon {
    static func main() throws {
        let url = URL(fileURLWithPath: CommandLine.arguments[1])
        if CommandLine.arguments.count == 4 && CommandLine.arguments[2] == "--compact" {
            try compact(url, directory: URL(fileURLWithPath: CommandLine.arguments[3]))
            return
        }
        // Read back the ICNS itself. No access to the master is needed here.
        guard let icon = NSImage(contentsOf: url), icon.isValid else { throw CocoaError(.fileReadCorruptFile) }
        let sizes = icon.representations.map(\.pixelsWide)
        guard sizes.sorted() == [16, 32, 32, 64, 128, 256, 256, 512, 512, 1024] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let bitmap = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 1024, pixelsHigh: 1024,
                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 32)!
        bitmap.size = NSSize(width: 512, height: 512)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: bitmap)!
        icon.draw(in: NSRect(origin: .zero, size: bitmap.size))
        NSGraphicsContext.restoreGraphicsState()
        guard let png = bitmap.representation(using: .png, properties: [:]),
              let center = bitmap.colorAt(x: 512, y: 512), center.alphaComponent > 0.9,
              let corner = bitmap.colorAt(x: 0, y: 0), corner.alphaComponent < 0.1 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try png.write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
        print("PASS AppIcon · \(sizes.sorted()) · transparent 1024 × 1024 preview")
    }

    private static func compact(_ file: URL, directory: URL) throws {
        let input = try Data(contentsOf: file)
        var output = Data(input.prefix(8))
        func size(_ count: Int) -> Data { withUnsafeBytes(of: UInt32(count).bigEndian) { Data($0) } }
        var cursor = 8
        while cursor + 8 <= input.count {
            let type = input[cursor..<(cursor + 4)]
            let length = input[(cursor + 4)..<(cursor + 8)].reduce(0) { $0 * 256 + Int($1) }
            guard length >= 8, cursor + length <= input.count else { throw CocoaError(.fileReadCorruptFile) }
            let side: Int? = switch String(decoding: type, as: UTF8.self) {
            case "ic07": 128
            case "ic08", "ic13": 256
            case "ic09", "ic14": 512
            case "ic10": 1024
            default: nil
            }
            let bytes = try side.map { try Data(contentsOf: directory.appending(path: "\($0).jp2")) }
            if let bytes, bytes.count + 8 < length {
                output.append(type)
                output.append(size(bytes.count + 8))
                output.append(bytes)
            } else {
                output.append(input[cursor..<(cursor + length)])
            }
            cursor += length
        }
        guard cursor == input.count else { throw CocoaError(.fileReadCorruptFile) }
        output.replaceSubrange(4..<8, with: size(output.count))
        try output.write(to: file, options: .atomic)
    }
}
