import AppKit
import Instrument
import MenuPanel

let args = CommandLine.arguments
// Default APFS resolves both spellings to this file. Preserve the caller's spelling
// before resolving the CLI symlink, and replace the process before AppKit starts.
if (args[0] as NSString).lastPathComponent == "meridian" {
    let contents = Bundle.main.executableURL!.resolvingSymlinksInPath()
        .deletingLastPathComponent().deletingLastPathComponent()
    execv(contents.appending(path: "Helpers/meridian").path, CommandLine.unsafeArgv)
    perror("meridian")
    exit(126)
}

if let i = args.firstIndex(of: "--capture-qa") {
    guard args.indices.contains(i + 1) else { exit(2) }
    do { exit(try WindowSession.capture(args[i + 1])) }
    catch {
        FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
        exit(1)
    }
}

let application = NSApplication.shared
application.setActivationPolicy(args.contains("--sample") ? .accessory : .regular)
application.appearance = NSAppearance(named: .aqua)
let delegate = ResidentApp()
application.delegate = delegate
application.run()
