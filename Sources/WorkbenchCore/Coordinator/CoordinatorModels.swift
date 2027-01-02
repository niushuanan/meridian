import Foundation
import Instrument

package enum CoordinatorSegmentStatus: String, Equatable, Sendable { case active, archived }

package struct CoordinatorSegment: Equatable, Sendable, Identifiable {
    package let id: String
    package var parentID, acpSessionID: String?
    package var handoffHeader: String
    package var coveredThroughSeq: Int64
    package var status: CoordinatorSegmentStatus
    package var estTokens, turnCount: Int
    package var createdAtMs, updatedAtMs: Int64
    init(id: String, parentID: String? = nil, acpSessionID: String? = nil, handoffHeader: String = "",
         coveredThroughSeq: Int64 = 0, status: CoordinatorSegmentStatus = .active, estTokens: Int = 0,
         turnCount: Int = 0, createdAtMs: Int64, updatedAtMs: Int64) {
        self.id = id; self.parentID = parentID; self.acpSessionID = acpSessionID; self.handoffHeader = handoffHeader
        self.coveredThroughSeq = coveredThroughSeq; self.status = status; self.estTokens = estTokens
        self.turnCount = turnCount; self.createdAtMs = createdAtMs; self.updatedAtMs = updatedAtMs
    }
}

package enum CoordinatorRole: String, Equatable, Sendable { case user, assistant, event, compaction }

package struct CoordinatorAttachment: Equatable, Sendable, Identifiable {
    package var id: String { path }
    package let path, name, caption: String
    package let sizeBytes: Int64
    package let isImage: Bool
    package init(path: String, name: String = "", caption: String = "", sizeBytes: Int64 = 0, isImage: Bool? = nil) {
        let url = URL(fileURLWithPath: path)
        self.path = path; self.name = name.isEmpty ? url.lastPathComponent : name
        self.caption = caption; self.sizeBytes = sizeBytes
        self.isImage = isImage ?? ["png", "jpg", "jpeg", "gif", "webp", "heic", "svg"].contains(url.pathExtension.lowercased())
    }
}

package enum CoordinatorCardKind: String, Equatable, Sendable { case milestone, decision, approval }

package struct CoordinatorCard: Equatable, Sendable {
    package var kind: CoordinatorCardKind
    package var taskID, project, title, summary, state, client, conversation: String
    package var approvalID, commandPreview, decisionNote: String
    package var media: [WorkMedia]
    package init(kind: CoordinatorCardKind, taskID: String = "", project: String = "", title: String,
                 summary: String = "", state: String = "", client: String = "", conversation: String = "",
                 approvalID: String = "", commandPreview: String = "", decisionNote: String = "", media: [WorkMedia] = []) {
        self.kind = kind; self.taskID = taskID; self.project = project; self.title = title; self.summary = summary
        self.state = state; self.client = client; self.conversation = conversation; self.approvalID = approvalID
        self.commandPreview = commandPreview; self.decisionNote = decisionNote; self.media = media
    }
}

package struct CoordinatorDispatchLeg: Equatable, Sendable, Identifiable {
    package let id: String
    package var client, target, taskID, conversation, summary, status: String
    package init(id: String = UUID().uuidString, client: String, target: String, taskID: String = "",
                 conversation: String = "", summary: String = "", status: String = "running") {
        self.id = id; self.client = client; self.target = target; self.taskID = taskID
        self.conversation = conversation; self.summary = summary; self.status = status
    }
}

package struct CoordinatorTrace: Equatable, Sendable {
    package var summary: String
    package var toolCount: Int
    package var legs: [CoordinatorDispatchLeg]
    package var inProgress: Bool
    package init(summary: String = "", toolCount: Int = 0, legs: [CoordinatorDispatchLeg] = [], inProgress: Bool = false) {
        self.summary = summary; self.toolCount = toolCount; self.legs = legs; self.inProgress = inProgress
    }
}

package struct CoordinatorMessage: Equatable, Sendable, Identifiable {
    package let seq: Int64
    package let id, segmentID: String
    package let role: CoordinatorRole
    package var text: String
    package var attachments: [CoordinatorAttachment]
    package var card: CoordinatorCard?
    package var trace: CoordinatorTrace?
    package var estTokens: Int
    package let createdAtMs: Int64
    package var createdAt: Date { Date(timeIntervalSince1970: Double(createdAtMs) / 1000) }
    package init(seq: Int64, id: String, segmentID: String, role: CoordinatorRole, text: String,
                 attachments: [CoordinatorAttachment] = [], card: CoordinatorCard? = nil,
                 trace: CoordinatorTrace? = nil, estTokens: Int = 0, createdAtMs: Int64) {
        self.seq = seq; self.id = id; self.segmentID = segmentID; self.role = role; self.text = text
        self.attachments = attachments; self.card = card; self.trace = trace; self.estTokens = estTokens; self.createdAtMs = createdAtMs
    }
}

struct CoordinatorMessageInput: Sendable {
    var id, segmentID: String?
    var role: CoordinatorRole
    var text, project, taskID: String
    var attachments: [CoordinatorAttachment]
    var card: CoordinatorCard?
    var trace: CoordinatorTrace?
    var indexInSearch: Bool
    init(id: String? = nil, segmentID: String? = nil, role: CoordinatorRole, text: String,
         attachments: [CoordinatorAttachment] = [], card: CoordinatorCard? = nil, trace: CoordinatorTrace? = nil,
         project: String = "", taskID: String = "", indexInSearch: Bool? = nil) {
        self.id = id; self.segmentID = segmentID; self.role = role; self.text = text; self.attachments = attachments
        self.card = card; self.trace = trace; self.project = project; self.taskID = taskID
        self.indexInSearch = indexInSearch ?? (role != .compaction)
    }
}

package struct CoordinatorHotSnapshot: Sendable {
    package let messages: [CoordinatorMessage]
    package let hasOlder: Bool
    package let workingState: [WorkingStateEntry]
}

package struct CoordinatorMessagePage: Sendable {
    package let messages: [CoordinatorMessage]
    package let hasMore: Bool
}

package enum WorkingStateKind: String, Equatable, Sendable, CaseIterable {
    case correction, constraint, openQuestion = "open_question"
}
package enum WorkingStateStatus: String, Equatable, Sendable { case active, superseded, done }
package enum WorkingStateCloseReason: String, Equatable, Sendable { case done, answered, withdrawn, expired }
package enum WorkingStateActor: String, Equatable, Sendable { case front, compactor, user, system }

package struct WorkingStateEntry: Equatable, Sendable, Identifiable {
    package let id: String
    package var kind: WorkingStateKind; package var scope, text: String
    package var replaces, supersedes, closeNote, sourceMessageID: String?
    package var expiresAtMs, handoffAtMs, closedAtMs: Int64?
    package var status: WorkingStateStatus; package var closeReason: WorkingStateCloseReason?
    package var author, updatedBy: WorkingStateActor; package var inferred: Bool
    package var createdAtMs, updatedAtMs: Int64
    package init(id: String, kind: WorkingStateKind, scope: String = "global", text: String, replaces: String? = nil,
                 expiresAtMs: Int64? = nil, supersedes: String? = nil, status: WorkingStateStatus = .active,
                 closeReason: WorkingStateCloseReason? = nil, closeNote: String? = nil, sourceMessageID: String? = nil,
                 author: WorkingStateActor = .user, inferred: Bool = false, updatedBy: WorkingStateActor? = nil,
                 handoffAtMs: Int64? = nil, createdAtMs: Int64, updatedAtMs: Int64, closedAtMs: Int64? = nil) {
        self.id = id; self.kind = kind; self.scope = scope; self.text = text; self.replaces = replaces
        self.expiresAtMs = expiresAtMs; self.supersedes = supersedes; self.status = status
        self.closeReason = closeReason; self.closeNote = closeNote; self.sourceMessageID = sourceMessageID
        self.author = author; self.inferred = inferred; self.updatedBy = updatedBy ?? author
        self.handoffAtMs = handoffAtMs; self.createdAtMs = createdAtMs; self.updatedAtMs = updatedAtMs; self.closedAtMs = closedAtMs
    }
}

package struct WorkingStateInput: Sendable {
    package var id, replaces, supersedes, sourceMessageID, operationID: String?
    package var kind: WorkingStateKind; package var scope, text: String
    package var expiresAtMs: Int64?; package var author: WorkingStateActor; package var inferred: Bool
    package init(id: String? = nil, kind: WorkingStateKind, scope: String = "global", text: String, replaces: String? = nil,
                 expiresAtMs: Int64? = nil, supersedes: String? = nil, sourceMessageID: String? = nil,
                 author: WorkingStateActor = .user, inferred: Bool = false, operationID: String? = nil) {
        self.id = id; self.kind = kind; self.scope = scope; self.text = text; self.replaces = replaces
        self.expiresAtMs = expiresAtMs; self.supersedes = supersedes; self.sourceMessageID = sourceMessageID
        self.author = author; self.inferred = inferred; self.operationID = operationID
    }
}

package struct WorkingStateDeltaOp: Sendable {
    package var op: String
    package var targetID, scope, text, replaces, closeNote, sourceMessageID: String?
    package var kind: WorkingStateKind?; package var expiresAtMs: Int64?
    package var closeReason: WorkingStateCloseReason?; package var inferred: Bool?
    init(op: String, targetID: String? = nil, kind: WorkingStateKind? = nil, scope: String? = nil, text: String? = nil,
         replaces: String? = nil, expiresAtMs: Int64? = nil, closeReason: WorkingStateCloseReason? = nil,
         closeNote: String? = nil, sourceMessageID: String? = nil, inferred: Bool? = nil) {
        self.op = op; self.targetID = targetID; self.kind = kind; self.scope = scope; self.text = text; self.replaces = replaces
        self.expiresAtMs = expiresAtMs; self.closeReason = closeReason; self.closeNote = closeNote
        self.sourceMessageID = sourceMessageID; self.inferred = inferred
    }
}

struct WorkingStateRendered: Sendable { let markdown: String; let includedIDs: [String]; let staleOpenQuestionCount, estTokens: Int }
struct WorkingStateDelta: Sendable { let changed: [WorkingStateEntry]; let silentlyAdvancedIDs: [String] }

struct TaskBaselineItem: Equatable, Sendable {
    let taskID, project, title, stage, headline, deliverable: String
    let state: WorkState; let progress: Int; let seq: Int64
    init(taskID: String, project: String, title: String, state: WorkState, stage: String,
         progress: Int, headline: String, deliverable: String = "", seq: Int64 = 0) {
        self.taskID = taskID; self.project = project; self.title = title; self.state = state
        self.stage = stage; self.progress = progress; self.headline = headline; self.deliverable = deliverable; self.seq = seq
    }
    init(event: WorkEvent) {
        self.init(taskID: event.taskID, project: event.project, title: event.title, state: event.state,
                  stage: event.stage.rawValue, progress: event.progress, headline: event.headline,
                  deliverable: event.deliverable, seq: event.id)
    }
}

struct TaskBaselineDelta: Sendable { let changed: [TaskBaselineItem]; let undeliveredCount: Int }

package enum CoordinatorInboxType: String, Equatable, Sendable {
    case userMessage = "user_message", taskEvent = "task_event", approvalEvent = "approval_event", mainTurnEnded = "main_turn_ended"
}
package enum CoordinatorInboxStatus: String, Equatable, Sendable { case pending, claimed, done, skipped, expired, abandoned }
package struct CoordinatorInboxItem: Sendable, Identifiable {
    package var id: Int64 { seq }
    package let seq, notBeforeMs, createdAtMs, updatedAtMs: Int64; package let claimUntilMs: Int64?
    package let type: CoordinatorInboxType; package let status: CoordinatorInboxStatus
    package let source, payloadJSON, dedupeKey: String; package let taskID: String?
    package let awaitingIdle: Bool; package let attempts: Int
}
struct CoordinatorOutboxItem: Equatable, Sendable, Identifiable {
    var id: Int64 { seq }
    let seq, createdAtMs: Int64; let kind, segmentID, dedupeKey, payloadJSON: String; let messageID: String?
}
package struct FactoryIngestResult: Sendable {
    package let lastSeq: Int64; package let wakeItems: [CoordinatorInboxItem]
    package let silentEvents: [WorkEvent]; package let publishedCards: [CoordinatorMessage]
}
package struct CoordinatorSearchHit: Sendable, Identifiable {
    package var id: String { messageID }
    package let messageID, segmentID, role, project, taskID, snippet: String; package let createdAtMs: Int64; package let score: Double
}
package struct CoordinatorMonthBucket: Sendable { package let month: String; package let count: Int }
package struct CoordinatorSearchPage: Sendable {
    package let totalHits: Int; package let monthly: [CoordinatorMonthBucket]; package let hits: [CoordinatorSearchHit]; package let nextCursor: Int?
}
package struct CoordinatorReadResult: Sendable {
    package let message: CoordinatorMessage; package let excerpt: String; package let offset, totalChars: Int
    package let hasMore: Bool; package let before, after: [CoordinatorMessage]; package let attachmentPaths: [String]
}
struct CoordinatorRecallPointer: Equatable, Sendable, Identifiable {
    var id: String { messageID }
    let messageID, segmentID, excerpt: String; let createdAtMs: Int64; let matchedTerms: [String]
}
package enum DeliverableKind: String, Equatable, Sendable, CaseIterable { case document, webpage, image, spreadsheet, other }
package struct CoordinatorDeliverable: Sendable, Identifiable {
    package var id: String { taskID + "|" + path }
    package let taskID, project, title, path, caption: String
    package let kind: DeliverableKind; package let deliveredAtMs, seq: Int64
}
package struct CoordinatorDeliverablePage: Sendable {
    package let items: [CoordinatorDeliverable]; package let nextCursor: String?
}
package struct CoordinatorMaintenanceReport: Sendable {
    package let prunedInbox, prunedWorkingStateEvents: Int; package let checkpointed: Bool
}
