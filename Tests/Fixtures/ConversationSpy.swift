import Foundation
@testable import Instrument
@testable import WorkbenchCore

@MainActor final class ConversationSpy: ConversationExecutor {
    var opened: URL?, command: URL?, folder: URL?
    var bundle = "", clipboard = ""
    var accessibilityTrusted = false
    var chosen: WorkSource?
    var match = true
    func open(_ url: URL) -> Bool { opened = url; return true }
    func openApplicationURL(_ url: URL, bundleID: String) async throws { opened = url; bundle = bundleID }
    func openTerminal(_ url: URL) async throws { command = url }
    func activate(bundleID: String) async throws -> pid_t { bundle = bundleID; return 77 }
    func select(_ source: WorkSource, pid: pid_t) async throws {
        precondition(bundle == "com.google.antigravity" && pid == 77)
        guard match else { throw Problem("没有匹配的对话") }
        chosen = source
    }
    func copy(_ text: String) { clipboard = text }
    func reveal(_ folder: URL) { self.folder = folder }
}
