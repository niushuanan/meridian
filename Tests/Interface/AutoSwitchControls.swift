import AppKit
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func checkAutoSwitchPanel(_ controller: DashboardWindow) async throws {
        let window = controller.window, state = controller.model.accounts
        func click(_ id: String) async throws { try await Capture.click(window, id) }
        func press(_ value: String, _ code: UInt16) async throws {
            NSApp.sendEvent(key(value, code: code, cmd: false, window))
            try await Capture.settle(window)
        }
        func open() async throws {
            try await Capture.settle(window)
            guard let trigger = Capture.frame(window, "auto-switch"),
                  let policy = Capture.frame(window, "switch-policy") else { throw Problem("Missing policy bar") }
            try require(trigger.height == 28 && trigger.maxX < policy.minX && trigger.midY == policy.midY &&
                        trigger.midY == window.frame.height - 22 && Capture.frame(window, "官方耗尽时中转兜底") == nil,
                        "Expected two single-line controls in the 44pt footer")
            try await click("auto-switch")
            guard let rect = SelectSurface.current(in: window)?.optionsRect else { throw Problem("Missing auto switch panel") }
            try require(rect.width == 364 && abs(rect.maxX - trigger.maxX) < 0.5 &&
                        abs(trigger.minY - rect.maxY - 6) < 0.5 && rect.minY > 48 &&
                        Capture.frame(window, "auto-threshold")?.width == 58, "Panel bounds \(rect), trigger \(trigger)")
        }
        @discardableResult
        func edit(_ id: String, _ text: String) async throws -> NSTextField {
            try await click(id)
            guard let editor = window.firstResponder as? NSTextView, let field = editor.delegate as? NSTextField,
                  field.focusRingType == .none else { throw Problem("Cannot edit \(id) without focus glow") }
            editor.insertText(text, replacementRange: editor.selectedRange())
            try await Capture.settle(window)
            return field
        }

        try await open()
        try await click("30%")
        try await click("auto-threshold")
        try require(state.settings == SwitchSettings() && !(window.firstResponder is NSTextView), "Disabled controls edited policy")
        try await click("自动切号")
        try await click("10%")
        try require(state.settings.switchThresholdPercent == 10, "Preset did not save")
        let field = try await edit("auto-threshold", "07")
        try require(state.settings.switchThresholdPercent == 10, "Draft was persisted while typing")
        try await press("\r", 36)
        try require(state.settings.switchThresholdPercent == 7 && field.stringValue == "7", "Return must normalize a percent")
        try await edit("auto-threshold", "100")
        try await press("\r", 36)
        try require(state.settings.switchThresholdPercent == 7, "Accepted invalid percentage")
        try await edit("auto-threshold", "15")
        try await edit("auto-floor-main", "20")
        try require(state.settings.switchThresholdPercent == 15, "Moving focus lost the custom threshold")
        try await click("官方耗尽时中转兜底")
        try require(state.settings.floor(for: "main") == 20 && state.settings.fallbackToRelay, "Floor or fallback not saved")
        try await click("自动切号")
        try await click("全部清零")
        try await click("30%")
        try require(!state.settings.autoSwitchOnLimit && state.settings.switchThresholdPercent == 15 &&
                    state.settings.floor(for: "main") == 20 && state.settings.fallbackToRelay, "Disabling lost saved rules")
        try await click("自动切号")
        try await edit("auto-floor-main", "25")
        try await click("全部清零")
        try require(state.settings.accountQuotaFloors.isEmpty && state.settings.switchThresholdPercent == 15,
                    "Reset must clear only account floors")
        try await edit("auto-threshold", "21")
        try await click("5%")
        try await press("\u{1b}", 53)
        try require(SelectSurface.current(in: window) == nil && state.settings.switchThresholdPercent == 5,
                    "Esc did not dismiss or stale draft overwrote the preset")

        let saved = state.list
        state.list.saved = Scenes.accounts().saved
        window.setContentSize(DashboardWindow.compact)
        try await open()
        try require(Capture.frame(window, "auto-floor-main")?.width == 56, "Account percent field width")
        try await Capture.scroll(window, at: "auto-floor-main", dy: 70)
        try await edit("auto-floor-editor", "99")
        try await click("page-0")
        try require(SelectSurface.current(in: window) == nil && state.settings.floor(for: "editor") == 99 &&
                    controller.model.page == .accounts, "Outside click lost the last row or reached the sidebar")
        state.list.saved = []
        state.list.relays = saved.relays.filter(\.needsProxy)
        try await open()
        try await click("官方耗尽时中转兜底")
        try require(state.settings.fallbackToRelay && Capture.frame(window, "auto-floor-main") == nil,
                    "Empty accounts or direct relay state")
        try await edit("auto-threshold", "12")
        try await press("\u{1b}", 53)
        try require(SelectSurface.current(in: window) == nil && state.settings.switchThresholdPercent == 12,
                    "Esc in an editor did not end editing and close")
        state.list = saved
        state.updatePolicy { $0.accountQuotaFloors = [:] }
        window.setContentSize(DashboardWindow.standard)
        try await Capture.settle(window)
        print("PASS Auto switch UI · 364pt, 6pt gap, presets, Return, blur, reset, disabled, scroll, outside click and Esc")
    }
}
