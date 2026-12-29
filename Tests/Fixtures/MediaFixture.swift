import Foundation
import ImageIO
@testable import Instrument

struct MediaFixture {
    let gif, png: URL

    init(_ directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        gif = directory.appending(path: "walkthrough.gif")
        png = directory.appending(path: "关键 截图.PNG")
        guard let context = CGContext(data: nil, width: 320, height: 200, bitsPerComponent: 8,
                                      bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue),
              let motion = CGImageDestinationCreateWithURL(gif as CFURL, "com.compuserve.gif" as CFString, 6, nil),
              let still = CGImageDestinationCreateWithURL(png as CFURL, "public.png" as CFString, 1, nil)
        else { throw Problem("无法创建媒体样本") }
        for i in 0..<6 {
            context.setFillColor(gray: 1, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 320, height: 200))
            context.setFillColor(red: 0.2, green: 0.45, blue: 0.3, alpha: 1)
            context.fill(CGRect(x: 10, y: 90, width: (i + 1) * 50, height: 20))
            guard let frame = context.makeImage() else { throw Problem("缺少样本画面") }
            CGImageDestinationAddImage(motion, frame, [
                kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: i == 0 ? 0.1 : 0.2]
            ] as CFDictionary)
            if i == 5 { CGImageDestinationAddImage(still, frame, nil) }
        }
        try require(CGImageDestinationFinalize(motion) && CGImageDestinationFinalize(still), "样本图片写入失败")
    }

    func discardOriginals() throws {
        try FileManager.default.removeItem(at: gif)
        try FileManager.default.removeItem(at: png)
    }
}
