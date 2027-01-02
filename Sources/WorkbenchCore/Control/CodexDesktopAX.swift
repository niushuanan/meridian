import AppKit
import ApplicationServices
import Foundation
import Instrument

// Native macOS Accessibility controller for running Codex Desktop threads (Steer & Question Card Row-3).
struct MacCodexDesktop: CodexDesktopBridge {
    let profile: URL
    init(profile: URL) { self.profile = profile }

    var accessibilityTrusted: Bool { !isIsolatedProfile && AXIsProcessTrusted() }

    private var isIsolatedProfile: Bool {
        profile.resolvingSymlinksInPath() != home.resolvingSymlinksInPath()
            || ProcessInfo.processInfo.environment["MERIDIAN_DISABLE_AX"] == "1"
    }

    func ensureRunning(binary: URL, cwd: String) {
        if isIsolatedProfile || CodexAXTree.findRunningApp() != nil { return }
        if !cwd.isEmpty && FileManager.default.fileExists(atPath: cwd) {
            _ = try? ControlUtil.run(binary, args: ["app", cwd], timeout: 10)
        } else {
            _ = try? ControlUtil.run(URL(fileURLWithPath: "/usr/bin/open"), args: ["-a", "ChatGPT"], timeout: 10)
        }
        let deadline = Date().addingTimeInterval(6)
        while Date() < deadline {
            if CodexAXTree.findRunningApp() != nil { Thread.sleep(forTimeInterval: 1.0); return }
            Thread.sleep(forTimeInterval: 0.3)
        }
    }

    @discardableResult
    func openThread(_ id: String, focus: Bool) -> Bool {
        if isIsolatedProfile { return false }
        let args = (focus ? [] : ["-g"]) + ["codex://threads/\(id)"]
        guard (try? ControlUtil.run(URL(fileURLWithPath: "/usr/bin/open"), args: args, timeout: 10).status) == 0 else { return false }
        if focus {
            // Chromium 159 (Codex Aperitif) detaches AXWebArea while backgrounded; explicitly activate.
            activateCodex()
            Thread.sleep(forTimeInterval: 0.35)
        }
        return true
    }

    func inspect(thread: String, expectedTitle: String, focus: Bool) -> CodexUIStatus {
        guard accessibilityTrusted else {
            return CodexUIStatus(available: false, accessibilityTrusted: false, appName: "", windowTitle: "",
                                 webTitle: "", followUpMode: "", queuedCount: 0, questionVisible: false, questionHasCustomInput: false)
        }
        return withLock {
            let (snap, focused, prev) = hydratedScan(thread: thread, expectedTitle: expectedTitle, focus: focus)
            defer { if focused && !focus { restoreApp(prev) } }
            guard let snap else {
                return CodexUIStatus(available: false, accessibilityTrusted: true, appName: "", windowTitle: "",
                                     webTitle: "", followUpMode: "", queuedCount: 0, questionVisible: false, questionHasCustomInput: false)
            }
            return CodexUIStatus(
                available: true, accessibilityTrusted: true, appName: snap.appName, windowTitle: snap.windowTitle,
                webTitle: snap.webTitle, followUpMode: snap.followUpMode, queuedCount: snap.queuedItems.count,
                questionVisible: !snap.questionRadios.isEmpty || snap.questionInputEl != nil,
                questionHasCustomInput: snap.questionInputEl != nil
            )
        }
    }

    func clickSteer(
        thread: String, expectedTitle: String, matchSnippet: String, exactIndex: Int?,
        beforeCount: Int?, steerAll: Bool, dedup: Bool, waitSeconds: Double, focus: Bool
    ) -> CodexAXOutcome {
        if isIsolatedProfile {
            return CodexAXOutcome(ok: false, code: "APP_OR_WINDOW_NOT_FOUND", error: "未找到运行中的 Codex/ChatGPT 桌面窗口。")
        }
        guard accessibilityTrusted else {
            return CodexAXOutcome(ok: false, code: "ACCESSIBILITY_DENIED", error: "请在系统设置 → 隐私与安全性 → 辅助功能 中授权 Meridian 后重试。")
        }
        return withLock {
            let (initial, focused, prev) = hydratedScan(
                thread: thread, expectedTitle: expectedTitle, focus: focus, waitSeconds: waitSeconds
            )
            defer { if focused && !focus { restoreApp(prev) } }
            guard var snap = initial else {
                return CodexAXOutcome(ok: false, code: "APP_OR_WINDOW_NOT_FOUND", error: "未找到运行中的 Codex/ChatGPT 桌面窗口。")
            }
            if !expectedTitle.isEmpty && !CodexAXTree.titleMatches(snap.windowTitle, expectedTitle) {
                return CodexAXOutcome(ok: false, code: "THREAD_WINDOW_MISMATCH", error: "Codex 桌面窗口未切换到目标对话，已中止点击引导。")
            }
            let deleted = dedup ? deleteDuplicates() : 0
            if deleted > 0, let refreshed = CodexAXTree.scan() { snap = refreshed }
            let deadline = Date().addingTimeInterval(max(0.8, waitSeconds))
            if steerAll {
                var clicked = 0, lastLabel = ""
                for _ in 0..<24 {
                    guard let cur = CodexAXTree.scan() else { break }
                    guard let target = cur.queuedItems.first(where: { $0.steerBtn != nil }) else {
                        return CodexAXOutcome(ok: clicked > 0 || cur.queuedItems.isEmpty, code: clicked > 0 ? "" : "NO_QUEUED_MESSAGES",
                                              clickedLabel: lastLabel, clickedCount: clicked,
                                              remainingQueued: cur.queuedItems.count, deletedDuplicates: deleted, appName: cur.appName)
                    }
                    if !target.steerEnabled && Date() < deadline { Thread.sleep(forTimeInterval: 0.15); continue }
                    guard let btn = target.steerBtn, target.steerEnabled,
                          AXUIElementPerformAction(btn, kAXPressAction as CFString) == .success else { break }
                    clicked += 1; lastLabel = target.steerLabel
                    Thread.sleep(forTimeInterval: 0.2)
                }
                let rem = CodexAXTree.scan()?.queuedItems.count
                return CodexAXOutcome(ok: clicked > 0, code: clicked > 0 ? "" : "STEER_CLICK_FAILED",
                                      error: clicked > 0 ? "" : "未能点击排队消息的「引导」按钮。",
                                      clickedLabel: lastLabel, clickedCount: clicked,
                                      remainingQueued: rem, deletedDuplicates: deleted, appName: snap.appName)
            }
            while true {
                if let cur = CodexAXTree.scan() { snap = cur }
                let matched = pickRow(snap.queuedItems, snippet: matchSnippet, index: exactIndex, beforeCount: beforeCount)
                if let item = matched, let btn = item.steerBtn, item.steerEnabled {
                    if AXUIElementPerformAction(btn, kAXPressAction as CFString) == .success {
                        Thread.sleep(forTimeInterval: 0.18)
                        return CodexAXOutcome(ok: true, clickedLabel: item.steerLabel, clickedCount: 1,
                                              remainingQueued: CodexAXTree.scan()?.queuedItems.count,
                                              deletedDuplicates: deleted, appName: snap.appName)
                    }
                } else if let resume = snap.resumeQueue, resume.enabled,
                          (matchSnippet.isEmpty || matched != nil || snap.queuedItems.isEmpty) {
                    if AXUIElementPerformAction(resume.btn, kAXPressAction as CFString) == .success {
                        Thread.sleep(forTimeInterval: 0.18)
                        return CodexAXOutcome(ok: true, clickedLabel: resume.label, clickedCount: 1,
                                              remainingQueued: CodexAXTree.scan()?.queuedItems.count,
                                              deletedDuplicates: deleted, appName: snap.appName)
                    }
                }
                if Date() >= deadline {
                    let hasDisabled = matched?.steerBtn != nil || snap.resumeQueue != nil
                    let code = hasDisabled ? "STEER_BUTTON_DISABLED"
                        : (snap.queuedItems.isEmpty ? "NO_QUEUED_MESSAGES" : "QUEUED_MATCH_NOT_FOUND")
                    let msg = hasDisabled ? "排队消息的「引导/继续」按钮当前不可点击。" : "当前排队列表未找到目标消息。"
                    return CodexAXOutcome(ok: false, code: code, error: msg,
                                          remainingQueued: snap.queuedItems.count, deletedDuplicates: deleted, appName: snap.appName)
                }
                Thread.sleep(forTimeInterval: 0.14)
            }
        }
    }

    func answerQuestionRow3(
        thread: String, expectedTitle: String, answers: [String], focus: Bool
    ) -> CodexAXOutcome {
        guard !answers.isEmpty else { return CodexAXOutcome(ok: false, code: "EMPTY_ANSWERS", error: "缺少自定义回复内容。") }
        if isIsolatedProfile {
            return CodexAXOutcome(ok: false, code: "APP_OR_WINDOW_NOT_FOUND", error: "未找到 Codex 桌面窗口。")
        }
        guard accessibilityTrusted else {
            return CodexAXOutcome(ok: false, code: "ACCESSIBILITY_DENIED", error: "请在系统设置 → 隐私与安全性 → 辅助功能 中授权 Meridian 后重试。")
        }
        return withLock {
            let prevApp = NSWorkspace.shared.frontmostApplication
            let prevClip = NSPasteboard.general.string(forType: .string)
            defer {
                if let prevClip {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(prevClip, forType: .string)
                }
                if !focus { restoreApp(prevApp) }
            }
            _ = openThread(thread, focus: true)
            guard var snap = waitForTitle(expectedTitle, seconds: 2.5) else {
                return CodexAXOutcome(ok: false, code: "APP_OR_WINDOW_NOT_FOUND", error: "未找到 Codex 桌面窗口。")
            }
            if !expectedTitle.isEmpty && !CodexAXTree.titleMatches(snap.windowTitle, expectedTitle) {
                return CodexAXOutcome(ok: false, code: "THREAD_WINDOW_MISMATCH", error: "Codex 桌面窗口未切换到目标对话。")
            }
            guard !snap.questionRadios.isEmpty || snap.questionInputEl != nil else {
                return CodexAXOutcome(ok: false, code: "QUESTION_CARD_NOT_VISIBLE", error: "当前窗口未检测到排队提问卡片。")
            }
            for (idx, answer) in answers.enumerated() {
                if idx > 0 {
                    Thread.sleep(forTimeInterval: 0.25)
                    guard let next = CodexAXTree.scan() else {
                        return CodexAXOutcome(ok: false, code: "QUESTION_CARD_CLOSED", error: "后续题目窗口不可用。")
                    }
                    snap = next
                }
                guard let qInput = snap.questionInputEl else {
                    return CodexAXOutcome(ok: false, code: "QUESTION_INPUT_NOT_FOUND", error: "提问卡片未展开第 3 行自定义输入框，已中止避免误贴进主输入框。")
                }
                activateCodex()
                Thread.sleep(forTimeInterval: 0.08)
                _ = AXUIElementPerformAction(qInput, kAXPressAction as CFString)
                let fErr = AXUIElementSetAttributeValue(qInput, kAXFocusedAttribute as CFString, kCFBooleanTrue)
                Thread.sleep(forTimeInterval: 0.08)
                let qFocused = CodexAXTree.flag(qInput, kAXFocusedAttribute)
                let compFocused = snap.composerEl.map { CodexAXTree.flag($0, kAXFocusedAttribute) } ?? false
                guard (qFocused || fErr == .success) && !(compFocused && !qFocused) else {
                    return CodexAXOutcome(ok: false, code: "QUESTION_INPUT_FOCUS_FAILED", error: "未能聚焦到提问卡片第 3 行输入框，已中止避免误发。")
                }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(answer, forType: .string)
                postKey(0, flags: .maskCommand, pid: snap.pid) // Cmd+A
                Thread.sleep(forTimeInterval: 0.05)
                postKey(9, flags: .maskCommand, pid: snap.pid) // Cmd+V
                Thread.sleep(forTimeInterval: 0.12)
                let subDeadline = Date().addingTimeInterval(1.2)
                var cur = snap
                while cur.questionSubmitBtn == nil || !cur.questionSubmitEnabled {
                    if Date() >= subDeadline { break }
                    Thread.sleep(forTimeInterval: 0.1)
                    if let next = CodexAXTree.scan() { cur = next }
                }
                guard let sBtn = cur.questionSubmitBtn, cur.questionSubmitEnabled else {
                    return CodexAXOutcome(ok: false, code: "QUESTION_SUBMIT_DISABLED", error: "提问卡片提交按钮未就绪。")
                }
                guard AXUIElementPerformAction(sBtn, kAXPressAction as CFString) == .success else {
                    return CodexAXOutcome(ok: false, code: "QUESTION_SUBMIT_FAILED", error: "点击提问卡片提交按钮失败。")
                }
                Thread.sleep(forTimeInterval: 0.2)
            }
            return CodexAXOutcome(ok: true, clickedLabel: snap.questionSubmitLabel, clickedCount: answers.count, appName: snap.appName)
        }
    }

    private func hydratedScan(
        thread: String, expectedTitle: String, focus: Bool, waitSeconds: Double = 4.0
    ) -> (CodexAXTree.Snapshot?, Bool, NSRunningApplication?) {
        if !expectedTitle.isEmpty && !focus, let quick = CodexAXTree.scan(),
           CodexAXTree.titleMatches(quick.windowTitle, expectedTitle) {
            return (quick, false, nil)
        }
        let prev = NSWorkspace.shared.frontmostApplication
        let focusedWait = min(max(waitSeconds * 0.45, 2.4), 4.0)
        _ = openThread(thread, focus: focus)
        var focused = focus
        var snap = waitForTitle(expectedTitle, seconds: focus ? focusedWait : 1.3)
        let mismatch: (CodexAXTree.Snapshot?) -> Bool = { s in
            guard let s else { return true }
            if s.webTitle.isEmpty { return true }
            return !expectedTitle.isEmpty && !CodexAXTree.titleMatches(s.windowTitle, expectedTitle)
        }
        if mismatch(snap) {
            _ = openThread(thread, focus: true)
            focused = true
            snap = waitForTitle(expectedTitle, seconds: focusedWait)
        }
        return (snap, focused, prev)
    }

    private func waitForTitle(_ expected: String, seconds: Double) -> CodexAXTree.Snapshot? {
        let deadline = Date().addingTimeInterval(max(0, seconds))
        var latest = CodexAXTree.scan()
        while Date() < deadline {
            if let s = latest, !s.webTitle.isEmpty && (expected.isEmpty || CodexAXTree.titleMatches(s.windowTitle, expected)) {
                return s
            }
            Thread.sleep(forTimeInterval: 0.12)
            latest = CodexAXTree.scan()
        }
        return latest
    }

    private func pickRow(
        _ items: [CodexAXTree.QueuedRow], snippet: String, index: Int?, beforeCount: Int?
    ) -> CodexAXTree.QueuedRow? {
        if !snippet.isEmpty {
            let norm = snippet.split(whereSeparator: \.isWhitespace).joined()
            if let hit = items.reversed().first(where: {
                $0.preview.contains(snippet) || (!norm.isEmpty && $0.preview.split(whereSeparator: \.isWhitespace).joined().contains(norm.prefix(24)))
            }) { return hit }
            if let bc = beforeCount, items.count > bc { return items.last }
            return nil
        }
        if let idx = index {
            let resolved = idx < 0 ? items.count + idx : idx
            return (0..<items.count).contains(resolved) ? items[resolved] : nil
        }
        if let bc = beforeCount, items.count > bc { return items.last }
        return items.first
    }

    private func deleteDuplicates() -> Int {
        var deleted = 0
        for _ in 0..<16 {
            guard let cur = CodexAXTree.scan(), cur.queuedItems.count > 1 else { break }
            var lastByKey = [String: Int]()
            for (i, item) in cur.queuedItems.enumerated() {
                let k = String(item.preview.split(whereSeparator: \.isWhitespace).joined().prefix(36))
                if !k.isEmpty { lastByKey[k] = i }
            }
            var victim: AXUIElement?
            for (i, item) in cur.queuedItems.enumerated() {
                let k = String(item.preview.split(whereSeparator: \.isWhitespace).joined().prefix(36))
                if !k.isEmpty, let keep = lastByKey[k], i != keep, let btn = item.deleteBtn {
                    victim = btn; break
                }
            }
            guard let btn = victim, AXUIElementPerformAction(btn, kAXPressAction as CFString) == .success else { break }
            deleted += 1
            Thread.sleep(forTimeInterval: 0.14)
        }
        return deleted
    }

    private func activateCodex() {
        guard let app = CodexAXTree.findRunningApp() else { return }
        if app.isHidden { app.unhide() }
        app.activate(options: .activateAllWindows)
    }

    private func restoreApp(_ app: NSRunningApplication?) {
        guard let app, !app.isTerminated else { return }
        let name = app.localizedName ?? ""
        guard name != "Codex" && name != "ChatGPT" else { return }
        app.activate(options: .activateAllWindows)
    }

    private func postKey(_ key: CGKeyCode, flags: CGEventFlags, pid: pid_t) {
        for down in [true, false] {
            guard let ev = CGEvent(keyboardEventSource: nil, virtualKey: key, keyDown: down) else { continue }
            ev.flags = flags
            ev.postToPid(pid)
        }
    }

    private func withLock<T>(_ body: () -> T) -> T {
        let dir = profile.appending(path: ".codex")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let lockPath = dir.appending(path: ".meridian-ax.lock").path
        let fd = open(lockPath, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard fd >= 0 else { return body() }
        defer { flock(fd, LOCK_UN); close(fd) }
        _ = flock(fd, LOCK_EX)
        return body()
    }
}
