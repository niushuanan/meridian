import Foundation
import Instrument

package struct StageSummary: Sendable {
    package let stage: WorkStage
    package private(set) var items = [WorkItem]()
    private var seconds = 0.0
    private var count = 0
    package var average: TimeInterval? { count == 0 ? nil : seconds / Double(count) }

    // Displayed cards and the period used for timing can have different filters.
    package static func group(stages: [WorkStage], tasks: [WorkItem], visits: [StageVisit]) -> [Self] {
        var columns = stages.map { Self(stage: $0) }
        var indices = [String: Int]()
        for i in stages.indices { indices[stages[i].rawValue] = i }
        for task in tasks {
            if let i = indices[task.latest.stage.rawValue] { columns[i].items.append(task) }
        }
        for visit in visits {
            guard let i = indices[visit.stage.rawValue], let end = visit.end, end > visit.start else { continue }
            columns[i].seconds += end.timeIntervalSince(visit.start)
            columns[i].count += 1
        }
        return columns
    }
}
