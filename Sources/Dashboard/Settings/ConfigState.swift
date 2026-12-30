import Foundation
import Observation
import Instrument
import WorkbenchCore

@Observable @MainActor final class ConfigState {
    private(set) var value: WorkbenchConfig
    private(set) var error = ""
    let store: ConfigStore?
    @ObservationIgnored var onChange: ((WorkbenchConfig) -> Void)?
    @ObservationIgnored private var observer: NSObjectProtocol?

    init(profile: URL?, root: URL?, initial: WorkbenchConfig? = nil) {
        if let profile, let root {
            let store = ConfigStore(profile: profile, root: root)
            self.store = store
            self.value = initial ?? ((try? store.load()) ?? WorkbenchConfig())
        } else {
            self.store = nil
            self.value = initial ?? WorkbenchConfig()
        }
    }

    func start() {
        guard observer == nil, let store else { return }
        observer = DistributedNotificationCenter.default().addObserver(
            forName: ConfigFile.changed, object: store.root.path, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.reload() }
        }
    }

    func stop() {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
        observer = nil
    }

    func reload() {
        guard let store else { return }
        do {
            let next = try store.load()
            error = ""
            if next != value {
                value = next
                if store.root.path == LedgerPulse.root.path { WorkbenchConfig.present(next) }
                onChange?(next)
            }
        } catch {
            self.error = error.localizedDescription
        }
    }

    @discardableResult
    func save(_ edit: (inout WorkbenchConfig) throws -> Void) -> Bool {
        do {
            let next: WorkbenchConfig
            if let store {
                next = try store.update(edit)
            } else {
                var draft = value
                try edit(&draft)
                next = draft
            }
            error = ""
            if next != value {
                value = next
                if let store, store.root.path == LedgerPulse.root.path { WorkbenchConfig.present(next) }
                onChange?(next)
            }
            return true
        } catch {
            self.error = error.localizedDescription
            return false
        }
    }
}
