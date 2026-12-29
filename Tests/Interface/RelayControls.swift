import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testRelayControls() async throws {
        let fixture = try RelayFixture(), store = fixture.store
        defer { try? FileManager.default.removeItem(at: fixture.root) }
        let preferences = UserDefaults(suiteName: fixture.root.lastPathComponent)!
        preferences.setVolatileDomain(["switch-policy": "退出后自动切换"], forName: UserDefaults.argumentDomain)
        let model = Workspace(profile: fixture.root, root: store.vault.deletingLastPathComponent(), preferences: preferences)
        let state = model.accounts
        await state.load()
        try require(!store.policyFile.exists && state.policy == .later, "Missing legacy switch preference")
        model.navigate(.accounts)
        let controller = DashboardWindow(model), window = controller.window
        let previous = NSWorkspace.shared.frontmostApplication
        defer { window.close(); if NSApp.isActive { previous?.activate() } }
        // Keep the panel in the test window. Request focus only for the backdrop gesture below.
        controller.show(activate: false)
        Capture.isolatePointer(in: window)
        try await Capture.settle(window)

        func click(_ key: String) async throws { try await Capture.click(window, key) }
        func checkDialog(_ id: String, above button: CGRect?) throws {
            guard let panel = Capture.frame(window, "relay-removal-dialog"),
                  let cancel = Capture.frame(window, "cancel-relay-removal"),
                  let confirm = Capture.frame(window, "confirm-relay-removal") else { throw Problem("Missing removal dialog") }
            try require(state.relayRemovePrompt?.id == id && panel.width == 396 &&
                        abs(panel.midX - window.frame.width / 2) <= 0.25 && abs(panel.midY - window.frame.height / 2) <= 0.25,
                        "Removal dialog is not centered in the window")
            try require(cancel.maxX + 8 == confirm.minX && confirm.maxX == panel.maxX - 22 &&
                        cancel.height == 32 && confirm.height == 32 && button != nil &&
                        Capture.frame(window, "remove-relay-" + id) == button, "Dialog actions or underlying page shifted")
        }
        func menu(_ id: String) throws -> NSMenu {
            let center = try Capture.center(window, "remove-relay-" + id)
            let point = NSPoint(x: center.x - 170, y: window.frame.height - center.y)
            let event = NSEvent.mouseEvent(with: .rightMouseDown, location: point, modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 1, clickCount: 1, pressure: 1)!
            var target = window.contentView?.hitTest(point)
            while let view = target {
                if let menu = view.menu(for: event) { return menu }
                target = view.superview
            }
            throw Problem("Missing relay context menu for \(id)")
        }
        func select(_ id: String, _ title: String) async throws {
            let menu = try menu(id)
            let index = menu.indexOfItem(withTitle: title)
            try require(index >= 0 && menu.items[index].isEnabled, "Missing menu action \(title)")
            menu.performActionForItem(at: index)
            try await Capture.settle(window)
        }

        let db = FileStamp(store.catalog.database)
        try await click("auto-switch")
        try require(Capture.frame(window, "auto-floor-current") == nil, "Unsaved login exposed a floor")
        try await click("自动切号")
        try await click("10%")
        try await click("auto-floor-" + fixture.bobID)
        guard let editor = window.firstResponder as? NSTextView else { throw Problem("Missing saved login editor") }
        editor.insertText("20", replacementRange: editor.selectedRange())
        try await click("page-0")
        await state.load()
        let policy = try store.settings()
        try require(policy.switchMode == .later, "First auto-switch edit reset the legacy switch preference")
        try require(state.settings == policy && policy.autoSwitchOnLimit && policy.switchThresholdPercent == 10 &&
                    policy.accountQuotaFloors == [fixture.bobID: 20], "Policy did not survive a vault reload")
        try await select("limix", "设为首选兜底")
        try require(try store.settings().preferredRelayID == "limix", "Preferred relay was not saved")
        try await select("limix", "取消首选兜底")
        try require(try store.settings().preferredRelayID.isEmpty, "Preferred relay was not cleared")
        let proxy = try menu("chat")
        try require(proxy.item(withTitle: "切换至此中转站")?.isEnabled == false &&
                    proxy.item(withTitle: "设为首选兜底") == nil, "Proxy appeared as a direct route")
        state.pending = "limix"
        try await Capture.settle(window)
        try await click("remove-relay-chat")
        try require(!state.prompting, "A reservation allowed another relay to be removed")
        state.pending = ""
        state.note = "已取消预约。"
        try await Capture.settle(window)
        let row = Capture.frame(window, "remove-relay-chat")
        try await click("remove-relay-chat")
        try checkDialog("chat", above: row)
        try await click("cancel-relay-removal")
        try require(!state.prompting && state.note == "已取消预约。", "Cancel changed the page")
        try await select("chat", "移除中转站")
        try checkDialog("chat", above: row)
        try await Capture.focusForGesture(window)
        try await click("page-0")
        try require(model.page == .accounts, "Backdrop click reached the sidebar")
        try require(!state.prompting, "Backdrop click did not dismiss the removal dialog")
        try await click("remove-relay-chat")
        NSApp.sendEvent(key("\u{1B}", code: 53, cmd: false, window))
        try await Capture.settle(window)
        try require(!state.prompting && FileStamp(store.catalog.database) == db, "Escape or cancel wrote to cc-switch")

        try await click("remove-relay-chat")
        try await click("confirm-relay-removal")
        await state.finish()
        try require(!state.prompting && state.list.relays.map(\.id) == ["other", "limix"] &&
                    state.note == "已从 cc-switch 永久移除 chat。", "Proxy removal did not refresh the list")
        try await click("卡片")
        let tile = Capture.frame(window, "remove-relay-limix")
        try await select("limix", "移除中转站")
        try checkDialog("limix", above: tile)
        try await click("confirm-relay-removal")
        await state.finish()
        try fixture.sql(store.catalog.database, "UPDATE providers SET is_current = 1 WHERE id = 'other'")
        try await click("remove-relay-other")
        try await click("confirm-relay-removal")
        await state.finish()
        try require(!state.prompting && state.note.contains("cc-switch 中仍为当前启用渠道") &&
                    state.list.relays.count == 1, "Refusal must leave the channel and show the reason")
        try fixture.sql(store.catalog.database, "UPDATE providers SET is_current = 0 WHERE id = 'other'")
        try await click("remove-relay-other")
        try await click("confirm-relay-removal")
        await state.finish()
        try require(state.list.relays.isEmpty && store.discover().relays.isEmpty &&
                    Capture.frame(window, "remove-relay-other") == nil, "Empty relay section still visible")
        print("PASS Relay UI · native list/card menus, preference, centered dialog, stable layout, cancel, backdrop, Esc, refusal, delete and reload")
    }
}
