import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    // Exercise native Swift CodexControl (app-server + queue + AX bridge) without touching the real desktop.
    func testCodexDelivery(_ root: URL) throws {
        let profile = root.appending(path: "codex-delivery-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        let thread = UUID().uuidString.lowercased()
        let createdID = UUID().uuidString.lowercased()
        let codexBin = try CodexControlFixture.installCodexCLI(in: profile, newThreadID: createdID)
        let log = try CodexControlFixture.seedThread(
            in: profile, id: thread, cwd: profile.path, title: "协作线程", running: false
        )
        let desktop = StubCodexDesktop(
            steer: CodexAXOutcome(ok: false, code: "ACCESSIBILITY_DENIED", error: "需要授权")
        )
        func relay(_ action: String) -> HarnessCall {
            let body = #"{"thread":"\#(thread)","project":"Meridian","action":"\#(action)","mode":"execute","message":"先复核\n再继续"}"#
            return HarnessCall("call", "meridian_codex_relay", input: body)
        }
        let resume = relay("resume")
        equal(resume.approvalText(in: profile), "续跑 \(thread) · 允许执行\n先复核\n再继续")
        let started = try CodexRelay(resume.arguments).deliver(profile: profile, desktop: desktop)
        equal(started.text("delivered"), "started_immediately")
        equal(started.text("via"), "desktop_queue")
        equal(started["queued_in_ui"] as? Bool, false)
        equal(desktop.steerCalls, 0)

        let runningEvent = #"{"type":"event_msg","payload":{"type":"task_started","turn_id":"t-2"}}"# + "\n"
        let handle = try FileHandle(forWritingTo: log)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(runningEvent.utf8))
        try handle.close()

        do {
            _ = try CodexRelay(resume.arguments).deliver(profile: profile, desktop: desktop)
            preconditionFailure("Resume posted to a busy thread")
        } catch let error as Problem { precondition(error.localizedDescription.contains("THREAD_BUSY")) }

        let steer = relay("steer")
        equal(steer.approvalText(in: profile), "引导 \(thread) · 允许执行\n先复核\n再继续")
        let queued = try CodexRelay(steer.arguments).deliver(profile: profile, desktop: desktop)
        equal(queued.text("delivered"), "queued_fallback")
        equal(queued["queued_in_ui"] as? Bool, true)
        equal(desktop.steerCalls, 1)

        desktop.steerOutcome = CodexAXOutcome(ok: true, clickedLabel: "引导", clickedCount: 1, remainingQueued: 0)
        desktop.onSteer = { _, _ in try? CodexControlFixture.appendUserMessage(to: log, text: "先复核\n再继续") }
        let steered = try CodexRelay(steer.arguments).deliver(profile: profile, desktop: desktop)
        equal(steered.text("delivered"), "steered")
        equal(steered["verified_in_rollout"] as? Bool, true)
        equal(steered["queued_in_ui"] as? Bool, false)

        let new = relay("new")
        equal(new.approvalText(in: profile), "新建 Meridian · 允许执行\n先复核\n再继续")
        let created = try CodexRelay(new.arguments).deliver(profile: profile, desktop: desktop)
        equal(created.text("project"), "Meridian")
        equal(created.text("thread_id"), createdID)
        equal(created.text("via"), "codex_app_server_then_queue")
        equal(created["thread"] as? String, nil)
        let trace = try String(contentsOf: codexBin.deletingLastPathComponent().appending(path: "codex.calls"), encoding: .utf8)
        precondition(trace.contains("\"app-server\"") && trace.contains("\"queue\""))
    }
}
