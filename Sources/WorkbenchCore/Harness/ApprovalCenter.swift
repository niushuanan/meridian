import Foundation
import Instrument
import Observation

package struct ApprovalItem: Identifiable, Sendable {
    package enum Status: Equatable, Sendable {
        case pending, sending, approved, rejected, copied, failed(String)

        package var active: Bool { self == .pending || self == .sending }
        package var label: String {
            switch self {
            case .pending: "待审批"
            case .sending: "等待进程确认"
            case .approved: "已批准"
            case .rejected: "已拒绝"
            case .copied: "已复制，未执行"
            case .failed(let reason): reason
            }
        }
    }

    package var id: String { request.id }
    let request: ApprovalRequest
    package let source, project: String
    package let text: ApprovalText
    package let directory: ApprovalText?
    let command: String?
    package var status: Status
    package var writeIssue: String?
    package var statusText: String { status == .pending && writeIssue != nil ? "写入失败，请重试" : status.label }
    var decision: Approval?
    package var local: Bool { command != nil }
    package var call: HarnessCall { request.call }

    init(_ request: ApprovalRequest, source: String, project: String, workspace: URL,
         command: String? = nil, status: Status = .pending) {
        self.request = request
        self.source = source
        self.project = project
        self.command = command
        self.status = status
        let call = request.call
        if call.name == "run_command" {
            let fields = call.arguments
            let path = fields.text("Cwd")
            directory = ApprovalText(path.isEmpty ? workspace.path : URL(fileURLWithPath: path, relativeTo: workspace).path)
            text = ApprovalText(fields.text("CommandLine"))
        } else {
            directory = nil
            text = ApprovalText(call.approvalText(in: workspace), multiline: true)
        }
    }
}

@Observable @MainActor package final class ApprovalCenter {
    package let client: HarnessBridge?
    let ledger: FactoryLedger?
    package private(set) var items = [ApprovalItem]()
    package private(set) var issue = ""
    @ObservationIgnored private var observer: NSObjectProtocol?
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var command: Task<Void, Never>?

    package init(profile: URL?, root: URL?) {
        client = profile.map { HarnessBridge(home: $0) }
        ledger = root.map(FactoryLedger.init)
    }

    package func start() {
        guard let ledger, observer == nil else { return }
        observer = ledger.observe(FactoryLedger.approvalsChanged) { [weak self] in self?.refresh() }
        refresh()
    }

    package func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
        reading?.cancel()
        cancelCommand()
    }

    package func refresh() {
        guard let ledger else { return }
        reading?.cancel()
        reading = Task { [weak self] in
            repeat {
                guard let known = self?.items.filter({ !$0.local && $0.status.active }) else { return }
                do {
                    let changes = try await Task.detached { try ledger.approvals(known) }.value
                    guard !Task.isCancelled else { return }
                    self?.merge(changes)
                    self?.issue = ""
                } catch {
                    guard !Task.isCancelled else { return }
                    self?.issue = error.localizedDescription
                }
                // A killed worker cannot post its last notification. Only watch live requests.
                guard self?.items.contains(where: { !$0.local && $0.status.active }) == true else { return }
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
            } while !Task.isCancelled
        }
    }

    private func merge(_ changes: [ApprovalItem]) {
        for item in changes {
            if let i = items.firstIndex(where: { $0.id == item.id }) {
                // Only a fresh read after a failed write may reopen the buttons.
                if items[i].status.active && items[i].status != item.status &&
                    (item.status != .pending || items[i].writeIssue != nil) {
                    items[i].status = item.status
                    if item.status != .pending { items[i].writeIssue = nil }
                }
            } else { items.append(item) }
        }
    }

    // The palette is a viewer. Only an explicit stop, provider change or app shutdown cancels this task.
    package func runCommand(_ body: @escaping @MainActor () async -> Void) {
        command = Task { [previous = command] in
            await previous?.value
            guard !Task.isCancelled else { return }
            await body()
            if !Task.isCancelled { command = nil }
        }
    }

    package func cancelCommand() {
        command?.cancel()
        finishCommand()
    }

    private func finishCommand() {
        for i in items.indices where items[i].local && items[i].status.active {
            items[i].status = .failed("会话已结束，未收到确认")
        }
    }

    package func prompt(_ session: String, _ text: String, source: String, access: AgentAccess,
                        receive: @escaping HarnessBridge.Listener) async throws {
        guard let client else { throw ApprovalRequest.expired }
        defer { finishCommand() }
        try await client.prompt(session, text, access: access) { [self] event in
            switch event {
            case .permission(let request):
                items.append(.init(request, source: source, project: "", workspace: client.workspace, command: session))
            case .receipt(let id, let received):
                guard let i = items.firstIndex(where: { $0.id == id && $0.status.active }) else { return }
                if !received { items[i].status = .failed("请求已失效，未送达") }
                else if items[i].decision == .copy { items[i].status = .copied }
                else { items[i].status = items[i].decision == .reject ? .rejected : .approved }
            default: receive(event)
            }
        }
    }

    @discardableResult
    package func decide(_ id: String, _ decision: Approval) -> Bool {
        guard let i = items.firstIndex(where: { $0.id == id && $0.status == .pending }) else { return false }
        let item = items[i]
        guard item.local || decision == .once || decision == .reject else { return false }
        items[i].writeIssue = nil
        if item.local { items[i].decision = decision }
        items[i].status = .sending
        Task {
            do {
                if let session = item.command, let client {
                    try await client.answer(session, item.request, decision)
                } else if let ledger {
                    try await Task.detached { try ledger.answer(item.request, allow: decision == .once) }.value
                    refresh()
                } else { throw ApprovalRequest.expired }
            } catch {
                guard let i = items.firstIndex(where: { $0.id == id && $0.status.active }) else { return }
                if item.local { items[i].status = .failed("未送达 · " + error.localizedDescription) }
                else {
                    items[i].writeIssue = error.localizedDescription
                    refresh()
                }
            }
        }
        return true
    }

    package func clear(_ entries: [ApprovalItem]) {
        let processed = entries.filter { !$0.status.active }.map(\.id)
        items.removeAll { processed.contains($0.id) }
    }
}
