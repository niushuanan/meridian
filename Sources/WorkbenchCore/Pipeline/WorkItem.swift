import Foundation
import Instrument

package struct WorkStep: Identifiable, Sendable {
    package let id: Int64
    package let name: String
    package let stage: WorkStage
    package let source: WorkSource
    package let start: Date
    package var end: Date?
    package var outcome: StepOutcome
    package var note: String
    package var rework: Bool
    package var media = [WorkMedia]()

    package func seconds(at now: Date) -> TimeInterval { max(0, (end ?? now).timeIntervalSince(start)) }

    // A handoff ends the preceding active step. A return to a rejected step
    // starts a new attempt, even when both reports have the same step name.
    static func track(_ events: [WorkEvent]) -> [Self] {
        var steps = [Self]()
        for event in events {
            let index = steps.count - 1
            if let last = steps.last, last.stage == event.stage, last.name == event.step, last.source.client == event.client,
               last.source.conversation == event.source.conversation,
               last.end == nil || (last.outcome == .done && event.state == .done) {
                steps[index].note = event.note
                steps[index].outcome = event.outcome
                steps[index].rework = last.rework || event.rework
            } else {
                if index >= 0 && steps[index].end == nil {
                    steps[index].end = event.date
                    steps[index].outcome = .done
                }
                steps.append(Self(id: event.id, name: event.step, stage: event.stage, source: event.source, start: event.date,
                                  outcome: event.outcome, note: event.note, rework: event.rework))
            }
            let current = steps.count - 1
            steps[current].media.include(event.media)
            if steps[current].end == nil && (event.outcome == .done || event.outcome == .rejected) {
                steps[current].end = event.date
            }
        }
        return steps
    }
}

// Consecutive updates and client handoffs in one stage share a clock.
// Returning to an earlier stage starts another visit.
package struct StageVisit: Sendable {
    package let stage: WorkStage
    package let start: Date
    package var end: Date?

    package func seconds(at now: Date) -> TimeInterval { max(0, (end ?? now).timeIntervalSince(start)) }

    static func group(_ events: [WorkEvent]) -> [Self] {
        var visits = [Self]()
        for event in events {
            if visits.last?.stage != event.stage {
                if !visits.isEmpty { visits[visits.count - 1].end = event.date }
                visits.append(Self(stage: event.stage, start: event.date))
            }
            if event.state == .done { visits[visits.count - 1].end = event.date }
        }
        return visits
    }

    package static func average(_ stage: WorkStage, in visits: [Self]) -> TimeInterval? {
        var total = 0.0, count = 0
        for visit in visits where visit.stage == stage {
            guard let end = visit.end, end > visit.start else { continue }
            total += end.timeIntervalSince(visit.start)
            count += 1
        }
        return count == 0 ? nil : total / Double(count)
    }
}

package struct WorkItem: Identifiable, Sendable {
    package let events: [WorkEvent]
    package let latest: WorkEvent
    package let sources: [WorkSource]
    package let steps: [WorkStep]
    package let media: [WorkMedia]
    package let visits: [StageVisit]
    package var id: String { latest.taskID }
    package var state: WorkState { latest.state }
    package var title: String { latest.title }
    package var project: String { events[0].project }
    package let started: Date
    package var deliverable: String { events.last { !$0.deliverable.isEmpty }?.deliverable ?? "" }
    package var reworked: Bool { events.contains(where: \.rework) }
    package var elapsed: TimeInterval { max(0, latest.date.timeIntervalSince(started)) }

    package init?(_ history: [WorkEvent], origins: ArraySlice<WorkEvent>? = nil, names: WorkProject.Names = .init()) {
        let events = names.resolved(history)
        let historyToDate = origins ?? events[...]
        guard let latest = events.last, let first = historyToDate.first else { return nil }
        self.started = first.date
        self.events = events
        self.latest = latest
        self.steps = WorkStep.track(events)
        self.media = events.reduce(into: [WorkMedia]()) { $0.include($1.media) }
        self.visits = StageVisit.group(events)
        var sources = [WorkSource]()
        var seen = [String: [String: Bool]]()
        for event in historyToDate.reversed() {
            let client = event.client.rawValue, window = event.source.conversation
            guard seen[client]?[window] == nil else { continue }
            seen[client, default: [:]][window] = true
            sources.append(event.source)
        }
        self.sources = sources
    }

    // Keep earlier collaborators reachable, without showing notes or clients from a later period.
    package func summary(_ window: DigestWindow, project: String) -> WorkItem? {
        if let filter = WorkProject.filter(project), !filter.matches(self.project) { return nil }
        let matches = events.indices.filter { window.includes(events[$0].date) }
        guard let last = matches.last else { return nil }
        if matches.count == events.count { return self }
        return WorkItem(matches.map { events[$0] }, origins: events[...last])
    }
}

package struct FactorySnapshot: Sendable {
    package let tasks: [WorkItem]
    package let projects: [String]
    package let feed: [WorkEvent]
    package var earliestDate: Date? { feed.last?.date }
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
        let histories = records.isEmpty ? tasks.map(\.events) : Array(records.values)
        var next = Self(histories.map { $0.withTerminal(terminal) }, rules: rules)
        next.records = records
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
        var groups = try ledger.histories(afterSeq: same ? sequence : nil)
        if same && groups.isEmpty && file == stamp { return self }
        let append = same && !groups.isEmpty
        if same && !append { groups = try ledger.histories() }
        var histories = append ? records : [:]
        var last = append ? sequence : 0
        for group in groups {
            guard let end = group.last else { continue }
            histories[end.taskID, default: []].append(contentsOf: group)
            last = max(last, end.id)
        }
        let prior = append ? Dictionary(uniqueKeysWithValues: tasks.map { ($0.id, $0) }) : [:]
        var next = Self(Array(histories.values), reusing: prior, rules: rules)
        next.workflow = config?.workflow
        next.records = histories
        next.sequence = last
        next.file = stamp
        return next
    }

    package init(_ histories: [[WorkEvent]] = [], reusing prior: [String: WorkItem] = [:],
                 rules: [ProjectRule] = WorkbenchConfig.current.projects) {
        self.rules = rules
        var names = WorkProject.Names(rules: rules)
        for event in histories.joined() { names.include(event.project) }
        tasks = histories.compactMap { history -> WorkItem? in
            guard let first = history.first, let last = history.last else { return nil }
            if let item = prior[last.taskID], item.latest.id == last.id,
               item.project == names.displayName(for: first.project) { return item }
            return WorkItem(history, names: names)
        }.sorted { WorkEvent.attention($0.latest, $1.latest) }
        feed = tasks.flatMap(\.events).sorted { $0.date == $1.date ? $0.id > $1.id : $0.date > $1.date }
        projects = tasks.reduce(into: [String]()) { list, task in
            if !list.contains(task.project) { list.append(task.project) }
        }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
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

package struct FactoryStats: Sendable {
    package let completed, previous, reworked, needsYou: Int
    package let averageSeconds: Double?
    package var change: Double? { previous == 0 ? nil : Double(completed - previous) / Double(previous) }
    package var reworkRate: Double? { completed == 0 ? nil : Double(reworked) / Double(completed) }

    package init(_ tasks: [WorkItem], days: Int = 7, now: Date = Date()) {
        let period = Double(days) * 86400
        let start = now.addingTimeInterval(-period)
        let before = start.addingTimeInterval(-period)
        let done = tasks.filter { $0.state == .done && $0.latest.date <= now }
        let current = done.filter { $0.latest.date > start }
        completed = current.count
        previous = done.count { $0.latest.date > before && $0.latest.date <= start }
        reworked = current.count(where: \.reworked)
        averageSeconds = current.isEmpty ? nil : current.reduce(0) { $0 + $1.elapsed } / Double(current.count)
        needsYou = tasks.count { $0.state == .needsYou }
    }
}
