import SwiftUI
import Instrument
import WorkbenchCore

extension DeliveryState {
    var filteredStage: Int? {
        guard tab == .factory, layout == 0 else { return nil }
        let matches = queue
        if filter == .done || (filter == nil && matches.isEmpty && !completedToday.isEmpty) {
            return WorkStage.allCases.firstIndex(of: .delivered)
        }
        return WorkStage.allCases.firstIndex { stage in matches.contains { $0.latest.stage == stage } }
    }

    func resetQueue() {
        dismissPreview()
        filter = nil
        selected = nil
        stageFocus = filteredStage
    }

    func focus(_ state: WorkState) {
        if tab != .factory && tab != .timeline { tab = .factory }
        if tab == .timeline { compactPage = 0 }
        selected = nil
        filter = filter == state ? nil : state
        if tab == .factory { stageFocus = filteredStage }
    }

    func projectName(_ name: String) -> String {
        let value = WorkProject(name)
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
            let next = (stageFocus ?? firstVisibleStage) + (event.keyCode == 123 ? -1 : 1)
            stageFocus = min(WorkStage.allCases.count - 1, max(0, next))
            return true
        }
        let key = event.charactersIgnoringModifiers ?? ""
        if let n = Int(key), let tab = DeliveryTab(rawValue: n - 1) { self.tab = tab; return true }
        if key == "r" { reload(); return true }
        return false
    }
}
