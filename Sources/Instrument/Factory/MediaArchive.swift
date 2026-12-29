import Foundation
import ImageIO
import UniformTypeIdentifiers

// Called inside the ledger's writer transaction. Only inspect explicitly supplied files.
struct MediaArchive {
    let directory: URL
    private(set) var copies = [URL]()
    private let files = FileManager.default

    private func localFile(_ path: String) -> URL {
        URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.resolvingSymlinksInPath()
    }

    private func type(_ suffix: String) -> UTType? {
        switch suffix.lowercased() {
        case "gif": .gif
        case "png": .png
        case "jpg", "jpeg": .jpeg
        case "webp": .webP
        default: nil
        }
    }

    private func validate(_ file: URL) throws {
        let name = file.lastPathComponent
        guard (try? file.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true,
              files.isReadableFile(atPath: file.path) else {
            throw Problem("读不到「\(name)」，请检查文件路径和读取权限。")
        }
        guard let expected = type(file.pathExtension) else { throw Problem("「\(name)」格式不支持，请选 GIF、PNG、JPG 或 WebP。") }
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              CGImageSourceGetType(source) as String? == expected.identifier,
              CGImageSourceGetCount(source) > 0,
              CGImageSourceCopyPropertiesAtIndex(source, 0, nil) != nil,
              CGImageSourceGetStatus(source) == .statusComplete else {
            throw Problem("「\(name)」无法作为图片打开，请检查文件内容和扩展名。")
        }
    }

    private func folder(_ id: String) throws -> URL {
        guard !id.isEmpty, id != ".", id != "..", !id.contains("/"), !id.contains("\\"),
              !id.contains("\0") else { throw Problem("任务 ID 不能用作归档目录，请核对打卡 ID。") }
        var parent = directory.resolvingSymlinksInPath()
        for component in ["media", id] {
            let child = parent.appendingPathComponent(component, isDirectory: true)
            if !files.fileExists(atPath: child.path) {
                try files.createDirectory(at: child, withIntermediateDirectories: false,
                                          attributes: [.posixPermissions: 0o700])
            }
            guard try child.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink == false else {
                throw Problem("验收图目录不能是链接，请检查 Factory/media。")
            }
            parent = child
        }
        return parent
    }

    private func filename(_ file: URL) -> String {
        let stem = file.deletingPathExtension().lastPathComponent
        var result = ""
        for char in stem {
            let next = char.isLetter || char.isNumber || "-_".contains(char) ? String(char) : "_"
            if result.utf8.count + next.utf8.count > 200 { break }
            result += next
        }
        return result + "." + file.pathExtension.lowercased()
    }

    private func attachments(_ update: WorkUpdate) -> [WorkMedia] {
        var input = update.media
        if let text = update.deliverable, type((text as NSString).pathExtension) != nil,
           files.fileExists(atPath: localFile(text).path) {
            input.append(WorkMedia(path: text))
        }
        return input
    }

    // A re-recording can have the same filename as an earlier delivery.
    private func archived(_ source: URL, named name: String, in existing: [WorkMedia]) -> WorkMedia? {
        existing.first {
            $0.path == source.path || ($0.path.hasSuffix("-" + name) &&
                files.contentsEqual(atPath: source.path, andPath: $0.path))
        }
    }

    func hasNewContent(_ update: WorkUpdate, history: [WorkEvent]) -> Bool {
        if let text = update.deliverable, !text.isEmpty,
           text != history.last(where: { !$0.deliverable.isEmpty })?.deliverable { return true }
        let input = attachments(update)
        guard !input.isEmpty else { return false }
        let existing = history.flatMap(\.media)
        return input.contains { item in
            let file = localFile(item.path)
            return archived(file, named: filename(file), in: existing) == nil
        }
    }

    mutating func save(_ update: WorkUpdate, task: String, history: [WorkEvent]) throws -> [WorkMedia] {
        let input = attachments(update)
        guard !input.isEmpty else { return [] }
        var existing = history.flatMap(\.media)
        var result = [WorkMedia]()
        let target = try folder(task)
        var number = existing.count
        for item in input {
            let source = localFile(item.path)
            try validate(source)
            let name = filename(source)
            let path: String
            if let previous = archived(source, named: name, in: existing) {
                path = previous.path
            } else {
                var destination: URL
                repeat {
                    number += 1
                    destination = target.appendingPathComponent("\(number)-\(name)")
                } while files.fileExists(atPath: destination.path)
                do { try files.copyItem(at: source, to: destination) }
                catch { throw Problem("没能保存「\(name)」，请检查可用空间和验收图目录权限。") }
                copies.append(destination)
                path = destination.path
            }
            let archived = WorkMedia(path: path, caption: item.caption)
            result.include([archived])
            existing.append(archived)
        }
        return result
    }
}
