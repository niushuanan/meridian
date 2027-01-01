import Foundation
import Instrument

package enum ControlDelivery: String, Sendable {
    case steer
    case queue
}

package enum ControlMode: String, Sendable {
    case plan
    case execute
}

package struct ControlRequest: Sendable {
    package var client, workspace, session, message, model, effort, speedTier, title, questionID: String
    package var mode: ControlMode
    package var delivery: ControlDelivery
    package var images: [String]
    package var focus, allQueued, dedup, wait, allMessages: Bool
    package var limit: Int

    package init(
        client: String = "", workspace: String = "", session: String = "", message: String = "",
        mode: ControlMode = .execute, delivery: ControlDelivery = .steer,
        model: String = "", effort: String = "", speedTier: String = "", title: String = "",
        images: [String] = [], focus: Bool = false, questionID: String = "",
        allQueued: Bool = false, dedup: Bool = true, wait: Bool = true,
        limit: Int = 16, allMessages: Bool = false
    ) {
        self.client = client; self.workspace = workspace; self.session = session; self.message = message
        self.mode = mode; self.delivery = delivery; self.model = model; self.effort = effort
        self.speedTier = speedTier; self.title = title; self.images = images; self.focus = focus
        self.questionID = questionID; self.allQueued = allQueued; self.dedup = dedup
        self.wait = wait; self.limit = limit; self.allMessages = allMessages
    }
}

struct CodexThreadMeta: Sendable {
    let id, cwd, title, source, model, effort, logPath: String
    let updatedAt: Int
    var isDesktop: Bool {
        let low = source.lowercased()
        return low.isEmpty || low == "vscode" || low == "desktop" || low.contains("vscode") || low.contains("desktop")
    }
}

struct CodexQueuedRow: Sendable {
    let id: String
    let index: Int
    let text, preview: String
    let textOnly: Bool
}

struct CodexPendingQuestion: Sendable {
    let itemID, callID, kind, title: String
    let options: [String]
    let customRowNumber: Int
    var record: [String: Any] {
        ["questionItemId": itemID, "callId": callID, "kind": kind,
         "title": Evidence.redact(title), "options": options.map(Evidence.redact), "customRowNumber": customRowNumber]
    }
}

struct CodexAXOutcome: Sendable {
    var ok: Bool
    var code, error, clickedLabel, appName: String
    var clickedCount, deletedDuplicates: Int
    var remainingQueued: Int?

    init(ok: Bool, code: String = "", error: String = "", clickedLabel: String = "",
         clickedCount: Int = 0, remainingQueued: Int? = nil, deletedDuplicates: Int = 0, appName: String = "") {
        self.ok = ok; self.code = code; self.error = error; self.clickedLabel = clickedLabel
        self.clickedCount = clickedCount; self.remainingQueued = remainingQueued
        self.deletedDuplicates = deletedDuplicates; self.appName = appName
    }
}

struct CodexUIStatus: Sendable {
    let available, accessibilityTrusted: Bool
    let appName, windowTitle, webTitle, followUpMode: String
    let queuedCount: Int
    let questionVisible, questionHasCustomInput: Bool

    var record: [String: Any] {
        ["available": available, "accessibilityTrusted": accessibilityTrusted, "app": appName,
         "windowTitle": Evidence.redact(windowTitle), "webTitle": Evidence.redact(webTitle),
         "followUpMode": followUpMode, "queuedCount": queuedCount,
         "questionCardVisible": questionVisible, "questionHasCustomInput": questionHasCustomInput]
    }
}

protocol CodexDesktopBridge: Sendable {
    var accessibilityTrusted: Bool { get }
    func ensureRunning(binary: URL, cwd: String)
    func openThread(_ id: String, focus: Bool) -> Bool
    func inspect(thread: String, expectedTitle: String, focus: Bool) -> CodexUIStatus
    func clickSteer(
        thread: String, expectedTitle: String, matchSnippet: String, exactIndex: Int?,
        beforeCount: Int?, steerAll: Bool, dedup: Bool, waitSeconds: Double, focus: Bool
    ) -> CodexAXOutcome
    func answerQuestionRow3(thread: String, expectedTitle: String, answers: [String], focus: Bool) -> CodexAXOutcome
}

enum ControlUtil {
    static func formatPrompt(_ text: String, mode: ControlMode, images: [String]) -> String {
        let base = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return "" }
        return appendImages(mode == .plan ? "[仅规划模式 · 只读不修改代码]\n\n" + base : base, images: images)
    }

    static func appendImages(_ text: String, images: [String]) -> String {
        let missing = images.filter { !text.contains($0) }
        guard !missing.isEmpty else { return text }
        return text + "\n\n附带图片：\n" + missing.map { "- \($0)" }.joined(separator: "\n")
    }

    static func run(
        _ bin: URL, args: [String], cwd: String = "", env: [String: String]? = nil,
        stdin: Data? = nil, timeout: Double = 60
    ) throws -> (status: Int32, out: Data, err: String) {
        let proc = Process(), out = Pipe(), err = Pipe()
        proc.executableURL = bin
        proc.arguments = args
        if let env { proc.environment = env }
        if !cwd.isEmpty && FileManager.default.fileExists(atPath: cwd) {
            proc.currentDirectoryURL = URL(fileURLWithPath: cwd, isDirectory: true)
        }
        proc.standardOutput = out
        proc.standardError = err
        if let stdin {
            let input = Pipe()
            proc.standardInput = input
            try proc.run()
            let w = input.fileHandleForWriting
            _ = fcntl(w.fileDescriptor, F_SETNOSIGPIPE, 1)
            try? w.write(contentsOf: stdin)
            try? w.close()
        } else {
            proc.standardInput = FileHandle.nullDevice
            try proc.run()
        }
        let killer = DispatchWorkItem { if proc.isRunning { proc.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: killer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errText = String(decoding: err.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        proc.waitUntilExit()
        killer.cancel()
        return (proc.terminationStatus, data, errText)
    }

    static func runChecked(
        _ bin: URL, args: [String], cwd: String = "", env: [String: String]? = nil,
        stdin: Data? = nil, timeout: Double = 120
    ) throws -> Data {
        let r = try run(bin, args: args, cwd: cwd, env: env, stdin: stdin, timeout: timeout)
        guard r.status == 0 else {
            throw Problem(r.err.isEmpty ? "命令退出码 \(r.status)" : Evidence.redact(String(r.err.prefix(400))))
        }
        return r.out
    }
}
