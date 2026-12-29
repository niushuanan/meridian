import Foundation
@testable import Dashboard
@testable import Instrument
@testable import WorkbenchCore

extension InterfaceChecks {
    func testVisibility(_ work: URL) async throws {
        let root = work.appending(path: "visibility")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let vault = root.appending(path: "Accounts")
        try PrivateFile.directory(vault)
        let ticket = Reservation(from: nil, target: "saved", reopen: false, relay: nil)
        try PrivateFile.replace(vault.appending(path: "pending.json"), with: JSONEncoder().encode(ticket))
        let silent = Workspace(profile: root, root: root)
        silent.setWindowVisible(false)
        await silent.start()
        silent.stop()
        try require(silent.accounts.pending == ticket.target && silent.accounts.awaitingList,
                    "Silent launch missed a reservation or loaded the full account list")
        var empty = Bytes()
        empty.put("2026-12-15")
        empty.put(UInt32(0))
        empty.put(UInt32(0))
        try empty.frame(1, 1, 0).write(to: root.appending(path: "history.bin"))
        try Data().write(to: root.appending(path: "usage.log"))
        let model = Workspace(profile: nil, root: root)
        model.setWindowVisible(false)
        await model.start()
        defer { model.stop() }
        func waitFor(_ label: String, until done: () -> Bool) async throws {
            for _ in 0..<200 {
                if done() { return }
                try await Task.sleep(for: .milliseconds(25))
            }
            throw Problem(label + model.token.failure + model.delivery.notice)
        }
        let ledger = FactoryLedger(root: root)
        var input = WorkUpdate()
        input.client = .codex
        input.project = "运行验证"
        input.title = "复核门店交付"
        let completed = try ledger.append(input)
        try await ledger.finish(completed.taskID)
        input.title = "核对门店库存"
        let entry = try ledger.append(input)
        func batch() {
            for i in 1...6 { model.handle(Message(.batch, sequence: UInt64(i))) }
        }
        batch()
        try await Task.sleep(for: .milliseconds(150))
        try require(model.token.report == nil && model.token.failure.isEmpty && model.delivery.activeCount == 0,
                    "Hidden dashboard processed updates")
        model.setWindowVisible(true)
        try await waitFor("Missing initial report or badge") {
            model.token.generation == 1 && model.delivery.activeCount == 1
        }
        try require(model.delivery.data.tasks.isEmpty && model.choices.contains { $0.action == .task(entry.taskID) },
                    "Sidebar loaded full history or lost its task link")
        batch()
        try await Task.sleep(for: .milliseconds(150))
        try require(model.token.generation == 1, "Batch bypassed foreground limit")
        let delivery = model.delivery
        model.commands.answer = "查看已交付的任务"
        model.commands.recommendation = "work:" + completed.taskID
        guard let link = model.choices.first(where: { $0.action == .task(completed.taskID) }),
              link.title == "查看任务详情" else { throw Problem("Missing cold completed-task recommendation") }
        model.execute(link)
        try await waitFor("Cold delivery link did not open") {
            delivery.tab == .history && delivery.selected == completed.taskID
        }
        let reading = delivery.reload()
        delivery.showTask(entry.taskID)
        model.navigate(.pipeline, id: "digest:day:0::")
        await reading.value
        try require(delivery.tab == .digest && delivery.selected == nil, "Stale task link replaced the summary")
        let reloading = delivery.reload()
        delivery.showTask(completed.taskID)
        delivery.selected = entry.taskID
        await reloading.value
        try require(delivery.selected == entry.taskID, "Stale task link replaced a newer selection")
        batch()
        try await ledger.finish(entry.taskID)
        try await waitFor("Completion notification lost") { model.delivery.activeCount == 0 }
        try require(model.token.generation == 1, "Inactive token page refreshed")
        model.navigate(.token)
        try await waitFor("Missing tab catch-up") { model.token.generation == 2 }
        model.setWindowVisible(false)
        batch()
        try await Task.sleep(for: .milliseconds(150))
        try require(model.token.generation == 2, "Hidden token page refreshed")
        var summary: Message?
        model.token.forecast = { summary = $0 }
        model.handle(Message(.refresh, .token))
        try await waitFor("Menu lost its usage and cost while minimized") { summary?.totals != nil }
        try require(summary?.cost == 0 && model.token.generation == 2 && !model.token.visible,
                    "Menu-only refresh changed the hidden page")
        model.setWindowVisible(true)
        try await waitFor("Missing visibility catch-up") { model.token.generation == 3 }
        print("PASS Visibility · background freeze, sidebar-only check-in, cold task link, burst limit and single catch-up")
    }
}
