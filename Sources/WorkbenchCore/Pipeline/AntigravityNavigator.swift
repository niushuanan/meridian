import AppKit
import ApplicationServices
import Instrument

// All AX work runs off the UI thread and only during an explicit open request.
struct AntigravityNavigator: Sendable {
    static let bundle = "com.google.antigravity"
    let pid: pid_t
    private let target: AntigravityTarget

    init(pid: pid_t, source: WorkSource) {
        self.pid = pid
        target = AntigravityTarget(source)
    }

    static func hasVisibleWindow(_ pid: pid_t) -> Bool {
        let app = AXNode(element: AXUIElementCreateApplication(pid))
        AXUIElementSetMessagingTimeout(app.element, 0.35)
        guard let windows = app.attribute(kAXWindowsAttribute) as? [AXUIElement] else { return false }
        return windows.contains { window in
            AXUIElementSetMessagingTimeout(window, 0.35)
            return AXNode(element: window).attribute(kAXMinimizedAttribute) as? Bool == false
        }
    }

    private var frontmost: Bool {
        let app = NSWorkspace.shared.frontmostApplication
        return app?.processIdentifier == pid && app?.bundleIdentifier == Self.bundle
    }

    private func checkFocus() throws {
        try Task.checkCancellation()
        guard frontmost else { throw Problem("前台应用已切换，已停止打开对话。") }
    }

    private func press(_ key: CGKeyCode, flags: CGEventFlags = []) throws {
        try checkFocus()
        for down in [true, false] {
            guard let event = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else {
                throw Problem("无法向 Antigravity 发送快捷键。")
            }
            event.flags = flags
            event.postToPid(pid)
        }
    }

    func open() async throws {
        let app = AXNode(element: AXUIElementCreateApplication(pid))
        AXUIElementSetMessagingTimeout(app.element, 0.5)
        guard let page = try await wait({ frontmost ? app.page : nil }) else {
            throw Problem("没有找到 Antigravity 的对话窗口，请打开客户端后重试。")
        }
        if target.matches(url: page.url) {
            if app.picker != nil { try? press(53) }
            return
        }
        if app.picker == nil {
            let links = page.sidebarLinks
            if let index = target.sidebarIndex(urls: links.map(\.url), titles: links.map(\.title)) {
                try checkFocus()
                if AXUIElementPerformAction(links[index].node.element, kAXPressAction as CFString) == .success,
                   try await confirmed(app, title: links[index].title) { return }
            }
            try press(40, flags: .maskCommand)
        }
        guard let picker = try await wait({ app.picker }) else {
            throw Problem("对话选择器没有打开，请在 Antigravity 按 ⌘K 搜索。")
        }
        for query in target.queries where !query.isEmpty {
            try checkFocus()
            // The actual search combo box accepts AXValue and triggers filtering.
            // Leave all pasteboard types and their ownership untouched.
            let previous = picker.search.text("AXValue")
            guard picker.fill(query) else { throw Problem("无法填写对话搜索框，请检查辅助功能权限。") }
            let match = try await wait { () throws -> String? in
                try checkFocus()
                let text = picker.search.text("AXValue")
                if text == previous && previous != query { return nil }
                guard text == query else {
                    throw Problem("搜索内容已变化，已停止切换对话。")
                }
                return picker.match(target, query: query)
            }
            guard let title = match else { continue }
            guard let current = app.picker, current.search.text("AXValue") == query,
                  current.match(target, query: query) == title else { break }
            try press(36)
            if try await confirmed(app, title: title) { return }
            throw Problem("未能确认已打开目标对话，请核对 Antigravity 窗口。")
        }
        throw Problem("没有找到唯一匹配的对话，请在 Antigravity 核对标题或会话 ID。")
    }

    private func confirmed(_ app: AXNode, title: String) async throws -> Bool {
        try await wait {
            try checkFocus()
            guard app.picker == nil, let page = app.page,
                  target.isOpen(page.text("AXTitle"), url: page.url, expectedTitle: title)
            else { return nil }
            return true
        } ?? false
    }

    private func wait<T>(_ read: () throws -> T?) async throws -> T? {
        let deadline = ContinuousClock.now + .seconds(2)
        repeat {
            try Task.checkCancellation()
            if let value = try read() { return value }
            try await Task.sleep(for: .milliseconds(25))
        } while ContinuousClock.now < deadline
        return nil
    }
}

private struct SidebarLink {
    let node: AXNode
    let url: URL?
    let title: String
}

private struct AXNode {
    let element: AXUIElement
    func attribute(_ key: String) -> CFTypeRef? {
        var result: CFTypeRef?
        AXUIElementCopyAttributeValue(element, key as CFString, &result)
        return result
    }

    func text(_ key: String) -> String { attribute(key) as? String ?? "" }
    var url: URL? { attribute("AXURL") as? URL }
    var role: String { text("AXRole") }
    var children: [Self] { (attribute("AXChildren") as? [AXUIElement] ?? []).map(Self.init) }
    func related(_ key: String) -> Self? {
        guard let node = attribute(key), CFGetTypeID(node) == AXUIElementGetTypeID() else { return nil }
        return Self(element: node as! AXUIElement)
    }

    func find(depth: Int, _ matches: (Self) -> Bool) -> Self? {
        guard depth > 0 else { return nil }
        for child in children {
            if matches(child) { return child }
            if child.role == "AXGroup", let result = child.find(depth: depth - 1, matches) { return result }
        }
        return nil
    }

    var page: Self? {
        (related("AXFocusedWindow") ?? related("AXMainWindow"))?.find(depth: 12) {
            $0.role == "AXWebArea" && $0.text("AXTitle").hasSuffix("Antigravity")
        }
    }

    var sidebarLinks: [SidebarLink] {
        guard let sidebar = find(depth: 11, {
            $0.text("AXSubrole") == "AXLandmarkNavigation" && $0.text("AXDescription") == "Sidebar"
        }) else { return [] }
        var links = [SidebarLink]()
        func visit(_ group: Self) {
            let nodes = group.children
            if nodes.count >= 2, nodes[0].role == "AXLink",
               let label = nodes[1].children.first, label.role == "AXStaticText",
               label.text("AXValue") == nodes[0].text("AXDescription") {
                links.append(.init(node: nodes[0], url: nodes[0].url, title: nodes[0].text("AXDescription")))
                return
            }
            for node in nodes {
                if node.role == "AXLink", AntigravityTarget.conversationID(from: node.url) != nil {
                    links.append(.init(node: node, url: node.url, title: node.text("AXDescription")))
                } else if node.role == "AXGroup" { visit(node) }
            }
        }
        visit(sidebar)
        return links
    }

    var picker: ConversationPicker? {
        var node = related("AXFocusedUIElement")
        for _ in 0..<8 {
            guard let current = node else { break }
            if current.text("AXSubrole") == "AXApplicationDialog" {
                guard let input = current.find(depth: 2, {
                    $0.role == "AXComboBox" && $0.text("AXPlaceholderValue").hasPrefix("Search for conversations")
                }) else { return nil }
                return ConversationPicker(dialog: current, search: input)
            }
            node = current.related("AXParent")
        }
        return nil
    }
}

private struct ConversationPicker {
    let dialog, search: AXNode

    func fill(_ query: String) -> Bool {
        AXUIElementSetAttributeValue(search.element, kAXValueAttribute as CFString, query as CFString) == .success
    }

    func match(_ target: AntigravityTarget, query: String) -> String? {
        guard let list = dialog.children.first(where: { $0.role == "AXList" }),
              let rows = list.children.first?.children, let row = rows.first, row.role == "AXStaticText" else { return nil }
        let labels = row.children.map { $0.text("AXValue") }
        guard target.matchesFirst(labels, query: query, selected: row.attribute("AXSelected") as? Bool == true,
                                  focused: row.attribute("AXFocused") as? Bool == true) else { return nil }
        let title = labels.first ?? ""
        if target.hasUUID && query == target.id { return title }
        guard !title.isEmpty else { return nil }
        if query == target.title, rows.dropFirst().contains(where: { $0.children.first?.text("AXValue") == title }) {
            return nil
        }
        return title
    }
}
