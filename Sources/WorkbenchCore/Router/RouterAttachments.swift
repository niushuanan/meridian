import Foundation
import Instrument
import UniformTypeIdentifiers

package struct RouterAttachment: Sendable, Equatable, Identifiable {
    package let url: URL
    package let name: String
    package let mimeType: String
    package let bytes: Int64
    package var window: WindowContext?
    package var id: String { url.path }
    package var isImage: Bool { mimeType.hasPrefix("image/") }
    var record: [String: String] {
        ["path": url.path, "mimeType": mimeType, "kind": isImage ? "image" : "file"]
    }

    package init(url: URL, name: String, mimeType: String, bytes: Int64) {
        self.url = url
        self.name = name
        self.mimeType = mimeType
        self.bytes = bytes
    }
}

package struct RouterAttachmentStore: Sendable {
    private let folder: URL
    package init(root: URL) { folder = root.appending(path: "Router/attachments") }

    package func add(file: URL) throws -> RouterAttachment {
        let source = file.resolvingSymlinksInPath()
        guard file.isFileURL, try source.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile == true else {
            throw Problem("请拖入图片或文件。")
        }
        let data = try Data(contentsOf: source, options: .mappedIfSafe)
        return try save(data, name: file.lastPathComponent)
    }

    package func save(_ data: Data, name: String) throws -> RouterAttachment {
        let ext = (name as NSString).pathExtension
        let type = UTType(filenameExtension: ext)?.preferredMIMEType ?? "application/octet-stream"
        let id = UUID().uuidString.lowercased()
        let url = folder.appending(path: ext.isEmpty ? id : id + "." + ext)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try PrivateFile.replace(url, with: data)
        return RouterAttachment(url: url, name: name, mimeType: type, bytes: Int64(data.count))
    }

    package func prune() {
        guard let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil,
                                                                       options: .skipsHiddenFiles) else { return }
        let entries = files.compactMap { file -> (URL, FileStamp)? in
            guard UUID(uuidString: file.deletingPathExtension().lastPathComponent) != nil, let stamp = FileStamp(file) else { return nil }
            return (file, stamp)
        }.sorted { $0.1.seconds > $1.1.seconds }
        var total: Int64 = 0
        let cutoff = Int(Date().timeIntervalSince1970) - 7 * 86_400
        for (file, stamp) in entries {
            if stamp.seconds < cutoff || total + stamp.size > 100_000_000 {
                try? FileManager.default.removeItem(at: file)
            } else { total += stamp.size }
        }
    }
}
