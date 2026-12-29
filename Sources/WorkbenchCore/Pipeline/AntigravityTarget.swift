import Foundation
import Instrument

// The sidebar exposes conversation links with /c/<uuid> URLs. The picker exposes
// a selected row with separate labels for the title, project and conversation ID.
package struct AntigravityTarget {
    let title: String
    let id: String
    let hasUUID: Bool

    package init(_ source: WorkSource) {
        title = source.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = source.conversation.trimmingCharacters(in: .whitespacesAndNewlines)
        if let uuid = UUID(uuidString: raw) {
            id = uuid.uuidString.lowercased()
            hasUUID = true
        } else {
            id = raw
            hasUUID = false
        }
    }

    var queries: [String] {
        if hasUUID { return [id] }
        return title.isEmpty ? [id] : [title]
    }

    package var copiesID: Bool { hasUUID || title.isEmpty }
    var clipboardText: String { copiesID ? id : title }

    static func conversationID(from url: URL?) -> String? {
        guard let url else { return nil }
        let parts = url.pathComponents
        guard parts.count == 3, parts[1] == "c", let uuid = UUID(uuidString: parts[2]) else { return nil }
        return uuid.uuidString.lowercased()
    }

    func matches(url: URL?) -> Bool {
        hasUUID && Self.conversationID(from: url) == id
    }

    func sidebarIndex(urls: [URL?], titles: [String]) -> Int? {
        if hasUUID {
            let exact = urls.indices.filter { Self.conversationID(from: urls[$0]) == id }
            return exact.count == 1 ? exact[0] : nil
        }
        return sidebarIndex(titles)
    }

    func sidebarIndex(_ titles: [String]) -> Int? {
        guard !title.isEmpty else { return nil }
        let exact = titles.indices.filter { titles[$0] == title }
        if !exact.isEmpty { return exact.count == 1 ? exact[0] : nil }
        func stem(_ value: String) -> (text: String, shortened: Bool) {
            let count = value.hasSuffix("…") ? 1 : value.hasSuffix("...") ? 3 : 0
            return (value.dropLast(count).trimmingCharacters(in: .whitespacesAndNewlines), count > 0)
        }
        let wanted = stem(title)
        let partial = titles.indices.filter {
            let shown = stem(titles[$0])
            guard !shown.text.isEmpty, !wanted.text.isEmpty else { return false }
            return (shown.shortened && wanted.text.hasPrefix(shown.text)) ||
                (wanted.shortened && shown.text.hasPrefix(wanted.text))
        }
        return partial.count == 1 ? partial[0] : nil
    }

    func matchesFirst(_ labels: [String], query: String, selected: Bool, focused: Bool) -> Bool {
        guard selected, focused, !query.isEmpty else { return false }
        if hasUUID && query == id { return labels.contains { $0.lowercased() == id } }
        if query == title { return labels.first == title }
        return query == id && labels.contains(id)
    }

    func isOpen(_ page: String, url: URL? = nil, expectedTitle: String) -> Bool {
        if hasUUID, let current = Self.conversationID(from: url) { return current == id }
        func matches(_ name: String) -> Bool {
            !name.isEmpty && (page == name || page.hasPrefix(name + " - "))
        }
        if matches(expectedTitle) { return true }
        // A shortened sidebar label can open a page showing the full saved title.
        return (expectedTitle.hasSuffix("…") || expectedTitle.hasSuffix("...")) &&
            sidebarIndex([expectedTitle]) == 0 && matches(title)
    }
}
