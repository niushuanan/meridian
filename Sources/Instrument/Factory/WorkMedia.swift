import Foundation

package enum WorkMediaKind: String, Codable, Sendable {
    case gif, image
}

package struct WorkMedia: Codable, Equatable, Sendable, Identifiable {
    package let path: String
    package let kind: WorkMediaKind
    package let caption: String
    package var id: String { path }

    package init(path: String, caption: String = "") {
        let file = URL(fileURLWithPath: path)
        self.path = path
        kind = file.pathExtension.lowercased() == "gif" ? .gif : .image
        let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
        self.caption = text.isEmpty ? file.deletingPathExtension().lastPathComponent : text
    }
}

extension Array where Element == WorkMedia {
    package mutating func include(_ files: [WorkMedia]) {
        for file in files where !contains(where: { $0.path == file.path }) { append(file) }
    }
}
