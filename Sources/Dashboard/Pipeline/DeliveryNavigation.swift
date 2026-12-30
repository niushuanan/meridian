import SwiftUI
import Instrument
import WorkbenchCore

extension DeliveryState {
    var filteredStageID: String? {
        guard tab == .factory, layout == 0 else { return nil }
        let matches = overviewItems
        let active = matches.filter { $0.state != .done }
        let terminal = workflow.terminal
        if active.isEmpty, matches.contains(where: { $0.latest.stage == terminal }) {
            return terminal.rawValue
        }
        var occupied = [String: Bool]()
        for item in active.isEmpty ? matches : active { occupied[item.latest.stage.rawValue] = true }
        return workflow.columns(for: matches).first { occupied[$0.id] == true }?.id
    }

    func resetQueue() {
        dismissPreview()
        filter = nil
        selected = nil
        stageFocusID = filteredStageID
    }

    func focus(_ state: WorkState) {
        if tab != .factory && tab != .timeline { tab = .factory }
        if tab == .timeline { compactPage = 0 }
        selected = nil
        filter = filter == state ? nil : state
        if tab == .factory { stageFocusID = filteredStageID }
    }

    func projectName(_ name: String) -> String {
        let value = WorkProject(name, rules: projects)
        return data.projects.first(where: value.matches) ?? value.displayName
    }

    func openSummary(_ id: String) {
        tab = .digest
        let parts = id.split(separator: ":", maxSplits: 4, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 5 else { return }
        project = projectName(parts[4])
        let hours = DigestWindow.supportedHours
        if let hour = Int(parts[3]), let index = hours.firstIndex(of: hour) {
            period = index
            offset = 0
        } else {
            period = hours.count + (DigestGranularity.allCases.firstIndex { $0.rawValue == parts[1] } ?? 0)
            offset = max(-999, min(0, Int(parts[2]) ?? 0))
        }
    }

    func shortcut(_ event: NSEvent) -> Bool {
        if let preview {
            if event.keyCode == 53 { dismissPreview(); return true }
            if preview.shortcut(event.keyCode) { return true }
        }
        if event.keyCode == 53 {
            if launch != nil { launch = nil }
            else if selected != nil { selected = nil }
            else if tab == .history && !query.isEmpty { query = "" }
            else if filter != nil { resetQueue() }
            else { return false }
            return true
        }
        if tab == .factory, layout == 0, selected == nil, !event.modifierFlags.contains(.shift),
           event.keyCode == 123 || event.keyCode == 124 {
            let columns = workflow.columns(for: overviewItems)
            guard !columns.isEmpty else { return false }
            let current = columns.firstIndex { $0.id == (stageFocusID ?? firstVisibleStageID) } ?? 0
            let next = current + (event.keyCode == 123 ? -1 : 1)
            stageFocusID = columns[min(columns.count - 1, max(0, next))].id
            return true
        }
        let key = event.charactersIgnoringModifiers ?? ""
        if let n = Int(key), let tab = DeliveryTab(rawValue: n - 1) { self.tab = tab; return true }
        if key == "r" { reload(); return true }
        return false
    }
}
