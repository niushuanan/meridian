import Foundation

// Disposable projections only. A changed input or a missing cache always uses the original ledger.
package struct LedgerCache<Value: Codable> {
    private struct Entry: Codable {
        let inputs: [FileStamp?]
        let value: Value
    }

    private let url: URL
    private let inputs: [FileStamp?]

    package init(_ url: URL, inputs: [FileStamp?]) {
        self.url = url
        self.inputs = inputs
    }

    package func read() -> Value? {
        guard let saved = try? url.decode(Entry.self), saved.inputs == inputs else { return nil }
        return saved.value
    }

    // Read-only profiles can use the computed value without saving it.
    package func save(_ value: Value) {
        let folder = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                  attributes: [.posixPermissions: 0o700])
        try? JSONEncoder().encode(Entry(inputs: inputs, value: value)).write(to: url, options: .atomic)
    }
}

extension URL {
    package var ledgerCache: URL { appending(path: "Library/Caches/app.bigbrother.mac") }
}
