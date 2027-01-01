import Foundation
import Instrument

package struct FactorySnapshot: Sendable {
    package private(set) var tasks = [WorkItem]()
    package private(set) var projects = [String]()
    package private(set) var feed = [WorkEvent]()
    package var earliestDate: Date? { feed.last?.date }
    private var names: WorkProject.Names
    private let rules: [ProjectRule]
    private var workflow: WorkflowConfig?
    private var file: FileStamp?
    private var sequence: Int64 = 0
    // Keep the original project spellings for future aliases. Unchanged arrays share WorkItem storage.
    private var records = [String: [WorkEvent]]()

    package func regrouped(by rules: [ProjectRule], terminal: WorkStage) -> Self {
        let terminalChanged = workflow.map { $0.terminal != terminal } ??
            tasks.contains { $0.state == .done && $0.latest.stage != terminal }
        guard rules != self.rules || terminalChanged else { return self }
        let histories = Array(records.values)
        var next = Self(histories.map { $0.withTerminal(terminal) }, rules: rules)
        if !terminalChanged {
            next.workflow = workflow
            next.sequence = sequence
            next.file = file
        }
        return next
    }

    package func refreshed(from ledger: FactoryLedger) throws -> Self {
        guard let stamp = FileStamp(ledger.file), stamp.size > 0 else { return Self() }
        let config = try ConfigFile(root: ledger.directory.deletingLastPathComponent()).read()
        let rules = config?.projects ?? []
        let same = rules == self.rules && config?.workflow == workflow &&
            file?.device == stamp.device && file?.inode == stamp.inode && stamp.size >= (file?.size ?? 0)
        if same && file == stamp { return self }
        let groups = try ledger.histories(afterSeq: same ? sequence : nil)
        // Dispatch receipts share this database. No new events means no changes to the cards or feed.
        var next = same ? self : Self(rules: rules)
        if !groups.isEmpty { next.add(groups) }
        next.workflow = config?.workflow
        next.file = stamp
        return next
    }

    package init(_ histories: [[WorkEvent]] = [], rules: [ProjectRule] = WorkbenchConfig.current.projects) {
        self.rules = rules
        names = WorkProject.Names(rules: rules)
        add(histories)
    }

    private mutating func add(_ groups: [[WorkEvent]]) {
        var changed = [String: Int]()
        for group in groups {
            guard let end = group.last else { continue }
            for event in group { names.include(event.project) }
            records[end.taskID, default: []].append(contentsOf: group)
            sequence = max(sequence, end.id)
            changed[end.taskID, default: 0] += group.count
        }
        var renamed = [String: Bool]()
        tasks.removeAll { item in
            let project = names.displayName(for: records[item.id]![0].project)
            if project != item.project {
                renamed[item.id] = true
                changed[item.id] = records[item.id]?.count
            }
            return changed[item.id] != nil
        }
        let updates = changed.keys.compactMap { WorkItem(records[$0]!, names: names) }
        tasks.append(contentsOf: updates)
        tasks.sort { WorkEvent.attention($0.entered, $1.entered) }
        projects = tasks.reduce(into: [String]()) { list, task in
            if !list.contains(task.project) { list.append(task.project) }
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }

        if !renamed.isEmpty { feed.removeAll { renamed[$0.taskID] == true } }
        let additions = updates.flatMap { $0.events.suffix(changed[$0.id]!).map(\.activity) }.sorted(by: Self.newer)
        guard !feed.isEmpty else { feed = additions; return }
        var merged = [WorkEvent]()
        merged.reserveCapacity(feed.count + additions.count)
        var prior = feed[...]
        for event in additions {
            while let first = prior.first, Self.newer(first, event) { merged.append(prior.removeFirst()) }
            merged.append(event)
        }
        merged.append(contentsOf: prior)
        feed = merged
    }

    private static func newer(_ a: WorkEvent, _ b: WorkEvent) -> Bool {
        a.date == b.date ? a.id > b.id : a.date > b.date
    }

    package func items(project: String) -> [WorkItem] {
        guard let filter = WorkProject.filter(project, rules: rules) else { return tasks }
        return tasks.filter { filter.matches($0.project) }
    }

    package func recent(_ window: DigestWindow, project: String) -> [WorkEvent] {
        let filter = WorkProject.filter(project, rules: rules)
        return feed.filter { window.includes($0.date) && (filter?.matches($0.project) ?? true) }
    }

    // Select only the events inside the requested period. A task completed tomorrow
    // must not turn yesterday's question into a delivery.
    package func summary(_ window: DigestWindow, project: String) -> [WorkItem] {
        items(project: project).compactMap { $0.summary(window, project: "") }.sorted { $0.latest.date > $1.latest.date }
    }
}
