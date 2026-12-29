import Foundation
import Instrument

extension WorkMedia {
    init(argument: String) {
        let parts = argument.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false)
        self.init(path: String(parts[0]), caption: parts.count == 2 ? String(parts[1]) : "")
    }

    var record: [String: String] { ["path": path, "kind": kind.rawValue, "caption": caption] }
    var safeRecord: [String: String] {
        ["path": path, "kind": kind.rawValue, "caption": Output.safe(caption)]
    }
}
