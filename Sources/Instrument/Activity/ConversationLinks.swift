import Foundation

package struct CodexLink: Equatable, Sendable {
    package let id: String
    package var url: URL { URL(string: "codex://threads/" + id)! }

    package init?(_ thread: String) {
        guard thread.utf8.count == 36, let uuid = UUID(uuidString: thread),
              uuid.uuidString.lowercased() == thread.lowercased() else { return nil }
        self.id = uuid.uuidString.lowercased()
    }
}

package struct AntigravityLink: Equatable, Sendable {
    package let id: String

    package init?(_ value: String) {
        guard let uuid = UUID(uuidString: value), value.utf8.count == 36,
              uuid.uuidString.lowercased() == value.lowercased(),
              uuid.uuid.6 >> 4 == 4, uuid.uuid.8 >> 6 == 2 else { return nil }
        id = uuid.uuidString.lowercased()
    }
}
