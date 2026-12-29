import SwiftUI
import Instrument
import WorkbenchCore

@Observable @MainActor final class MediaPreview {
    private(set) var item: WorkItem
    let player = MediaPlayer()
    private(set) var index: Int
    var current: WorkMedia { item.media[index] }

    init(item: WorkItem, index: Int) {
        self.item = item
        self.index = index
    }

    func refresh(_ updated: WorkItem) {
        let path = current.path
        index = updated.media.firstIndex { $0.path == path } ?? 0
        item = updated
    }

    func select(_ target: Int) {
        guard item.media.indices.contains(target), target != index else { return }
        player.clear()
        index = target
    }

    func shortcut(_ code: UInt16) -> Bool {
        switch code {
        case 49: player.toggle()
        case 123, 124:
            let delta = code == 123 ? -1 : 1
            if item.media.count == 1 { player.step(delta) }
            else { select(index + delta) }
        case 43: player.step(-1)
        case 47: player.step(1)
        default: return false
        }
        return true
    }
}

extension DeliveryState {
    func present(_ item: WorkItem, file: WorkMedia) {
        guard let index = item.media.firstIndex(where: { $0.path == file.path }) else { return }
        launch = nil
        preview = MediaPreview(item: item, index: index)
    }

    func dismissPreview() {
        preview?.player.clear()
        preview = nil
    }
}
