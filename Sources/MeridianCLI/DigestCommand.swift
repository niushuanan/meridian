import Foundation
import Instrument
import WorkbenchCore

extension Meridian {
    func digest() throws -> Record {
        let window: DigestWindow
        if let raw = args["hours"] {
            guard let hours = Int(raw), DigestWindow.supportedHours.contains(hours) else { throw Failure.usage }
            window = .rolling(hours: hours)
        } else {
            guard let period = DigestGranularity(rawValue: args.action),
                  let offset = Int(args["offset"] ?? "0"), (-999...0).contains(offset) else { throw Failure.usage }
            window = DigestWindow(period, offset: offset)
        }
        let project = args["project"] ?? ""
        let items = try FactorySnapshot(ledger.histories()).summary(window, project: project)
        let lines = items.map { item in
            let text = item.deliverable.isEmpty ? item.latest.headline : item.deliverable
            return "\(item.project) · \(item.title) · \(item.state.label)　\(text)"
        }
        return ["window": window.key, "start": window.start.formatted(.iso8601), "end": window.end.formatted(.iso8601),
                "tasks": items.map { task($0, at: min(window.end, Date())) }, "completed": items.count { $0.state == .done },
                "text": ([window.title()] + (lines.isEmpty ? ["这段时间还没有打卡。"] : lines)).joined(separator: "\n")]
    }
}
