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

    private let executionID: String?

    // A named execution has its own clock, even if two steps share one conversation.
    // Ordinary check-ins can overlap in a stage. Moving stages still hands off the legacy track.
    static func track(_ events: [WorkEvent]) -> [Self] {
        var steps = [Self]()
        var open = [Int]()
        for record in events {
            let event = record.activity
            var current: Int?
            for i in open {
                let step = steps[i]
                if step.executionID != nil, event.executionID == nil, event.state == .paused || event.state == .blocked {
                    steps[i].outcome = .waiting
                    steps[i].end = event.date
                    continue
                }
                let same = event.executionID.map { $0 == step.executionID } ??
                    (step.executionID == nil && step.source.client == event.client &&
                     step.source.conversation == event.source.conversation)
                if same && step.stage == event.stage && step.name == event.step {
                    current = i
                } else if same || event.state == .done ||
                            (step.executionID == nil && event.executionID == nil &&
                             (step.stage != event.stage || step.outcome == .waiting || event.state != .working)) {
                    steps[i].end = event.date
                    steps[i].outcome = .done
                }
            }
            if current == nil, event.state == .done, let last = steps.last, last.outcome == .done,
               last.stage == event.stage, last.name == event.step, last.source == event.source {
                current = steps.count - 1
            }
            let i = current ?? steps.count
            if current == nil {
                steps.append(Self(id: event.id, name: event.step, stage: event.stage, source: event.source, start: event.date,
                                  outcome: event.outcome, note: event.note, rework: event.rework, executionID: event.executionID))
                open.append(i)
            } else {
                steps[i].note = event.note
                steps[i].outcome = event.outcome
                steps[i].rework = steps[i].rework || event.rework
            }
            steps[i].media.include(event.media)
            if event.outcome == .done || event.outcome == .rejected { steps[i].end = steps[i].end ?? event.date }
            open.removeAll { steps[$0].end != nil }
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
    let entered: WorkEvent
    package let parallel: [WorkStep]
    package var deliverable: String { events.last { !$0.deliverable.isEmpty }?.deliverable ?? "" }
    package var reworked: Bool { events.contains(where: \.rework) }
    package var elapsed: TimeInterval { max(0, latest.date.timeIntervalSince(started)) }

    package init?(_ history: [WorkEvent], origins: ArraySlice<WorkEvent>? = nil, names: WorkProject.Names = .init()) {
        let events = names.resolved(history)
        let historyToDate = origins ?? events[...]
        guard let last = events.last, let first = historyToDate.first else { return nil }
        let latest = last.decisionID.flatMap { id in historyToDate.last { $0.id == id } } ?? last
        self.started = first.date
        self.events = events
        self.latest = latest
        let change = events.lastIndex { $0.state != latest.state }
        entered = events[(change ?? -1) + 1]
        self.steps = WorkStep.track(events)
        let active = steps.filter { $0.outcome == .active }
        parallel = active.count > 1 ? active : []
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
        // Pin the question's conversation. Otherwise keep the latest joiner first.
        let leads = latest.state == .needsYou ? [latest.source] : parallel.map(\.source)
        for lead in leads {
            if let index = sources.firstIndex(where: {
                $0.client == lead.client && $0.conversation == lead.conversation
            }), index != 0 {
                let source = sources.remove(at: index)
                sources.insert(source, at: 0)
            }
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
