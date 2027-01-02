import AppKit
import Instrument

@MainActor package enum BrandArt {
    // The resident lives in MacOS, the dashboard in Helpers. Both use the same Resources.
    private static func asset(_ file: String) -> URL {
        let own = Bundle.main.executableURL!.deletingLastPathComponent()
        let packaged = own.deletingLastPathComponent().appending(path: "Resources/Icons/\(file)")
        if own.lastPathComponent == "Helpers" || own.lastPathComponent == "MacOS" { return packaged }
        // Unbundled SwiftPM builds and the isolated interface runner.
        var directory = own
        while directory.path != "/" {
            if directory.lastPathComponent == ".build" {
                return directory.deletingLastPathComponent().appending(path: "Packaging/Assets/module-icons/\(file)")
            }
            directory.deleteLastPathComponent()
        }
        return packaged
    }

    private static var loaded: [(String, NSImage)] = []

    package static func image(_ name: String) -> NSImage {
        if let item = loaded.first(where: { $0.0 == name }) { return item.1 }
        let file = asset(name + ".png")
        let icon = NSImage(contentsOf: file) ?? NSImage(size: NSSize(width: 18, height: 18))
        loaded.append((name, icon))
        return icon
    }

    package static let emblem: BrandArtwork = {
        let left = try! SVGPath.parse("M 96 174 L 228 174 L 390 336 L 390 524 L 228 362 L 228 764 L 96 896 Z")
        let right = try! SVGPath.parse("M 928 174 L 796 174 L 634 336 L 634 524 L 796 362 L 796 764 L 928 896 Z")
        let axis = try! SVGPath.parse("M 512 120 L 566 174 L 566 850 L 512 904 L 458 850 L 458 174 Z")
        let ink = BrandLayer.Paint.solid(BrandColor(0x1C1C21))
        return BrandArtwork(width: 1024, height: 1024, layers: [
            BrandLayer(left, ink), BrandLayer(right, ink), BrandLayer(axis, .solid(BrandColor(0x7089B0)))
        ])
    }()

    package static let menuMark: NSImage = {
        let source = try? String(contentsOf: asset("menubar-mark.svg"), encoding: .utf8)
        let data = source?.components(separatedBy: " d=\"").last?.prefix { $0 != "\"" }
        let shape = data.flatMap { try? SVGPath.parse(String($0)) }
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            guard let shape, let context = NSGraphicsContext.current?.cgContext else { return false }
            context.scaleBy(x: 18 / 1024, y: 18 / 1024)
            context.addPath(shape)
            context.setFillColor(NSColor.black.cgColor)
            context.fillPath(using: .evenOdd)
            return true
        }
        image.isTemplate = true
        return image
    }()
}
