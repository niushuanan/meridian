import Foundation
import Instrument

package enum MemoryDimension: Int, CaseIterable, Sendable {
    case application, agent, task
    package var title: String {
        switch self {
        case .application: "按应用"
        case .agent: "按 Agent"
        case .task: "按任务"
        }
    }
}

package enum MemoryGroup: Equatable, Sendable {
    case agent(WorkClient)
    case task(AgentAttribution.TaskLink)
    case shared(WorkClient)

    package var key: String {
        switch self {
        case .agent(let client): "agent:" + client.rawValue
        case .task(let task): "task:" + task.id
        case .shared(let client): "shared:" + client.rawValue
        }
    }

    var title: String {
        switch self {
        case .agent(let client): client.name
        case .task(let task): task.title
        case .shared: key
        }
    }
}

extension MemorySample {
    package func groups(by dimension: MemoryDimension) -> [ApplicationUsage] {
        guard dimension != .application else { return apps }
        var groups = [String: (group: MemoryGroup, members: [MemoryProcess], source: ApplicationUsage?)]()
        var result = [ApplicationUsage]()
        for app in apps {
            var rest = [MemoryProcess]()
            for process in app.processes {
                guard let owner = process.attribution else { rest.append(process); continue }
                let group: MemoryGroup = dimension == .agent ? .agent(owner.client)
                    : owner.task.map(MemoryGroup.task) ?? .shared(owner.client)
                groups[group.key, default: (group, [], app)].members.append(process)
                if groups[group.key]?.source?.path != app.path { groups[group.key]?.source = nil }
            }
            if rest.count == app.processes.count { result.append(app) }
            else if !rest.isEmpty {
                result.append(ApplicationUsage(name: app.name, path: app.path, bundleID: app.bundleID,
                                               pid: app.pid, processes: rest))
            }
        }
        for (group, members, source) in groups.values {
            // Only an intact, single application can expose group-level quit and copy-path actions.
            let app = dimension == .agent && source?.processes.count == members.count ? source : nil
            result.append(ApplicationUsage(name: group.title, path: app?.path ?? "", bundleID: group.key,
                                           pid: app?.pid ?? 0, processes: members, canQuit: app?.canQuit ?? false, group: group))
        }
        return result.sorted { lhs, rhs in
            if dimension == .agent, (lhs.group == nil) != (rhs.group == nil) { return lhs.group != nil }
            return lhs.bytes == rhs.bytes ? lhs.id < rhs.id : lhs.bytes > rhs.bytes
        }
    }
}

// Require two consecutive warning or recovery samples. Critical pressure is visible immediately.
package struct MemoryPressure: Sendable {
    private var active = false
    private var muted = false
    private var transitioning = false
    package var visible: Bool { active && !muted }
    package init() {}

    package mutating func update(_ level: Int32) {
        guard level > 0 else { return }
        let raised = level >= 2
        guard active != raised else { transitioning = false; return }
        if transitioning || level >= 4 {
            active = raised
            muted = false
            transitioning = false
        } else { transitioning = true }
    }

    package mutating func ignore() { muted = active }
}
