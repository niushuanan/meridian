import Foundation
@testable import Instrument
@testable import WorkbenchCore

extension Core {
    // Exercise the real subprocess arguments and stdin without connecting to a desktop thread.
    func testCodexDelivery(_ profile: URL) throws {
        let directory = profile.appending(path: ".gemini/config/skills/codex-relay/scripts")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let thread = UUID().uuidString.lowercased()
        let script = directory.appending(path: "codex_relay.py")
        let trace = directory.appending(path: "calls")
        let stub = #"""
        import sys, json
        from pathlib import Path
        folder = Path(__file__).parent
        args = sys.argv[1:]
        assert args[-1] == "--json"
        with (folder / "calls").open("a") as f:
            f.write(args[0] + "\n")
        if args[0] == "status":
            assert args == ["status", "--thread", "\#(thread)", "--json"]
            print(json.dumps({"status": "running" if (folder / "busy").exists() else "idle"}))
        else:
            assert sys.stdin.read() == "先复核\n再继续"
            assert args[-5:] == ["--mode", "execute", "--message", "-", "--json"]
            if args[0] == "new":
                assert args[:-5] == ["new", "--project", "Meridian", "--method", "app-server", "--no-wait"]
                print(json.dumps({"ok": True, "thread_id": "created"}))
            else:
                assert args[:-5] == ["steer", "--thread", "\#(thread)"]
                queued = (folder / "busy").exists()
                print(json.dumps({"ok": True, "via": "desktop_queue", "queued_in_ui": queued,
                                  "delivered": "queued_fallback" if queued else "started_immediately"}))
        """#
        try stub.write(to: script, atomically: true, encoding: .utf8)
        func relay(_ action: String) -> HarnessCall {
            let body = #"{"thread":"\#(thread)","project":"Meridian","action":"\#(action)","mode":"execute","message":"先复核\n再继续"}"#
            return HarnessCall("call", "meridian_codex_relay", input: body)
        }
        let resume = relay("resume")
        equal(resume.approvalText(in: profile), "续跑 \(thread) · 允许执行\n先复核\n再继续")
        let started = try CodexRelay(resume.arguments).deliver(profile: profile)
        equal(started.text("delivered"), "started_immediately")
        equal(started.text("via"), "desktop_queue")
        equal(started["queued_in_ui"] as? Bool, false)
        try Data().write(to: directory.appending(path: "busy"))
        do {
            _ = try CodexRelay(resume.arguments).deliver(profile: profile)
            preconditionFailure("Resume posted to a busy thread")
        } catch let error as Problem { precondition(error.localizedDescription.contains("THREAD_BUSY")) }
        let steer = relay("steer")
        equal(steer.approvalText(in: profile), "引导 \(thread) · 允许执行\n先复核\n再继续")
        let queued = try CodexRelay(steer.arguments).deliver(profile: profile)
        equal(queued.text("delivered"), "queued_fallback")
        equal(queued["queued_in_ui"] as? Bool, true)
        let new = relay("new")
        equal(new.approvalText(in: profile), "新建 Meridian · 允许执行\n先复核\n再继续")
        let created = try CodexRelay(new.arguments).deliver(profile: profile)
        equal(created.text("project"), "Meridian")
        equal(created.text("thread_id"), "created")
        equal(created["thread"] as? String, nil)
        equal(try String(contentsOf: trace, encoding: .utf8), "status\nsteer\nstatus\nsteer\nnew\n")
    }
}
