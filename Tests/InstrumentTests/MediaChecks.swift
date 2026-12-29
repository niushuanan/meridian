import Foundation
import ImageIO
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    func testMedia(_ request: WorkUpdate, root: URL) throws {
        let ledger = FactoryLedger(root: root)
        let files = try MediaFixture(root)
        var input = request
        input.id = "review"
        let gif = WorkMedia(path: files.gif.path, caption: "切换看板")
        let png = WorkMedia(path: files.png.path)
        let invalid = root.appending(path: "broken.png")
        try Data("不是图片".utf8).write(to: invalid)
        input.media = [gif, WorkMedia(path: invalid.path)]
        do {
            try ledger.append(input)
            preconditionFailure("无效图片不应写入")
        } catch let error as Problem { try require(error.localizedDescription.contains("broken.png"), "未指出无效附件") }
        equal(try ledger.histories().count, 0)
        let folder = ledger.directory.appending(path: "media/review")
        equal(try FileManager.default.contentsOfDirectory(atPath: folder.path), [])
        input.id = "../outside"
        input.media = [gif]
        do {
            try ledger.append(input)
            preconditionFailure("非法归档目录")
        } catch is Problem {}
        input.id = "review"
        let first = try ledger.append(input)
        input.media = [gif]
        input.deliverable = files.png.path
        let second = try ledger.append(input)
        equal(second.media.map(\.kind), [.gif, .image])
        equal(second.media.first, first.media.first)
        equal(second.media.last?.caption, "关键 截图")
        let file = folder.resolvingSymlinksInPath().appending(path: "1-walkthrough.gif")
        equal(first.media.first?.path, file.path)
        let mode = try FileManager.default.attributesOfItem(atPath: folder.path)[.posixPermissions] as? NSNumber
        equal(mode?.intValue, 0o700)
        input.media = []
        input.step = "验收"
        input.deliverable = files.png.path
        let automatic = try ledger.append(input)
        equal(automatic.media, Array(second.media.suffix(1)))
        input.media = [png]
        equal(try ledger.append(input).media, automatic.media)
        try files.discardOriginals()
        try checkReplay(file)
        let task = try FactorySnapshot(ledger.histories()).tasks.first
        equal(task?.media, second.media)
        equal(task?.steps.map(\.media), [second.media, automatic.media])
        print("PASS Media · rollback, safe paths, ordered steps, automatic deliverable and playback after source removal")
    }

    private func checkReplay(_ file: URL) throws {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) == 6,
              CGImageSourceCreateImageAtIndex(source, 5, nil) != nil else { throw Problem("删掉原件后回放失败") }
    }
}
