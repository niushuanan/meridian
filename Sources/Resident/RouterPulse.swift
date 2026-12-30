import Foundation
import Instrument

// Run on the existing minute tick. The resident never loads the model, transcript reader or search index.
@MainActor final class RouterPulse {
    private var minutes = 0
    private var job: Process?

    func tick(_ link: WindowLink) {
        let config = WorkbenchConfig.current
        guard link.arguments.isEmpty, config.runtime.provider(for: .summarize) != nil,
              config.routeAgents.contains(where: { config.routing.contextSources.contains($0.id) }) else { return }
        minutes += 1
        guard minutes >= 5 else { return }
        minutes = 0
        guard job?.isRunning != true else { return }
        job = nil
        if link.running && !link.closing {
            link.notify(Message(.routerSync))
            return
        }
        let helper = WindowSession.helper.deletingLastPathComponent().appending(path: "meridian")
        let executable = Bundle.main.executableURL!.deletingLastPathComponent().appending(path: "meridian")
        let sync = Process()
        sync.executableURL = helper.exists ? helper : executable
        sync.arguments = ["router", "sync"]
        sync.standardInput = FileHandle.nullDevice
        sync.standardOutput = FileHandle.nullDevice
        sync.qualityOfService = .utility
        do { try sync.run(); job = sync }
        catch { NSLog("无法启动对话摘要更新 · %@", error.localizedDescription) }
    }
}
