import Foundation
import Instrument

do {
    let folder = ProcessInfo.processInfo.environment["BB_VERIFY_DIR"].map { URL(fileURLWithPath: $0) }
    if CommandLine.arguments.contains("--memory") { try await NativeChecks.memory() }
    else if CommandLine.arguments.contains("--digest") { try await NativeChecks.digest() }
    else if CommandLine.arguments.contains("--pipeline") { try await NativeChecks.pipeline() }
    else if CommandLine.arguments.contains("--reconcile") {
        try await Reconciliation.run(root: folder ?? LedgerPulse.root, offline: CommandLine.arguments.contains("--offline"))
    } else if CommandLine.arguments.contains("--history") { try Check.history() }
    else { try Check.replay(folder ?? LedgerPulse.root) }
} catch {
    FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
    exit(1)
}
