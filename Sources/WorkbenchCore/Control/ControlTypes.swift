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
    package var client: String
    package var workspace: String
    package var session: String
    package var message: String
    package var mode: ControlMode
    package var delivery: ControlDelivery
    package var model: String
    package var effort: String
    package var speedTier: String
    package var title: String
    package var images: [String]
    package var focus: Bool
    package var questionID: String
    package var allQueued: Bool
    package var dedup: Bool
    package var wait: Bool
    package var limit: Int
    package var allMessages: Bool

    package init(
        client: String = "",
        workspace: String = "",
        session: String = "",
        message: String = "",
        mode: ControlMode = .execute,
        delivery: ControlDelivery = .steer,
        model: String = "",
        effort: String = "",
        speedTier: String = "",
        title: String = "",
        images: [String] = [],
        focus: Bool = false,
        questionID: String = "",
        allQueued: Bool = false,
        dedup: Bool = true,
        wait: Bool = true,
        limit: Int = 16,
        allMessages: Bool = false
    ) {
        self.client = client
        self.workspace = workspace
        self.session = session
        self.message = message
        self.mode = mode
        self.delivery = delivery
        self.model = model
        self.effort = effort
        self.speedTier = speedTier
        self.title = title
        self.images = images
        self.focus = focus
        self.questionID = questionID
        self.allQueued = allQueued
        self.dedup = dedup
        self.wait = wait
        self.limit = limit
        self.allMessages = allMessages
    }
}

package struct CodexThreadMeta: Sendable, Equatable {
    package let id, cwd, title, source, model, effort, logPath: String
    package let updatedAt: Int
    package var isDesktop: Bool {
        let low = source.lowercased()
        if low.isEmpty { return true }
        return low == "vscode" || low == "desktop" || low.contains("vscode") || low.contains("desktop")
    }
}

package struct CodexQueuedRow: Sendable, Equatable {
    package let id: String
    package let index: Int
    package let text, preview: String
    package let textOnly: Bool
}

package struct CodexPendingQuestion: Sendable, Equatable {
    package let itemID, callID, kind, title: String
    package let options: [String]
    package let customRowNumber: Int

    package var record: [String: Any] {
        ["questionItemId": itemID, "callId": callID, "kind": kind,
         "title": Evidence.redact(title), "options": options.map(Evidence.redact),
         "customRowNumber": customRowNumber]
    }
}

package struct CodexAXOutcome: Sendable, Equatable {
    package var ok: Bool
    package var code: String
    package var error: String
    package var clickedLabel: String
    package var clickedCount: Int
    package var remainingQueued: Int?
    package var deletedDuplicates: Int
    package var appName: String

    package init(
        ok: Bool, code: String = "", error: String = "", clickedLabel: String = "",
        clickedCount: Int = 0, remainingQueued: Int? = nil, deletedDuplicates: Int = 0, appName: String = ""
    ) {
        self.ok = ok
        self.code = code
        self.error = error
        self.clickedLabel = clickedLabel
        self.clickedCount = clickedCount
        self.remainingQueued = remainingQueued
        self.deletedDuplicates = deletedDuplicates
        self.appName = appName
    }
}

package struct CodexUIStatus: Sendable, Equatable {
    package let available: Bool
    package let accessibilityTrusted: Bool
    package let appName, windowTitle, webTitle, followUpMode: String
    package let queuedCount: Int
    package let questionVisible, questionHasCustomInput: Bool

    package var record: [String: Any] {
        ["available": available, "accessibilityTrusted": accessibilityTrusted, "app": appName,
         "windowTitle": Evidence.redact(windowTitle), "webTitle": Evidence.redact(webTitle),
         "followUpMode": followUpMode, "queuedCount": queuedCount,
         "questionCardVisible": questionVisible, "questionHasCustomInput": questionHasCustomInput]
    }
}

package protocol CodexDesktopBridge: Sendable {
    var accessibilityTrusted: Bool { get }
    func ensureRunning(binary: URL, cwd: String)
    func openThread(_ id: String, focus: Bool) -> Bool
    func inspect(thread: String, expectedTitle: String, focus: Bool) -> CodexUIStatus
    func clickSteer(
        thread: String, expectedTitle: String, matchSnippet: String, exactIndex: Int?,
        beforeCount: Int?, steerAll: Bool, dedup: Bool, waitSeconds: Double, focus: Bool
    ) -> CodexAXOutcome
    func answerQuestionRow3(
        thread: String, expectedTitle: String, answers: [String], focus: Bool
    ) -> CodexAXOutcome
}
