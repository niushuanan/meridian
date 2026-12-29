import Foundation
import AppKit
import Darwin
@testable import Instrument

// The menu extra owns its own window process. Exercise it over the same two pipes the app uses.
struct SampleProcessExecutor: Sendable {
    let work: URL
    let executable: URL

    // Inject the fixture-only host. Neither the ordinary resident nor a user application is a valid target.
    func run(_ process: Process) throws {
        let args = process.arguments ?? []
        try require(work.path == FileManager.default.currentDirectoryPath &&
                    work.lastPathComponent == "work" && process.executableURL == executable &&
                    executable.lastPathComponent == "Meridian" &&
                    (args == ["--sample"] || (args.count == 2 && args[0] == "--capture-qa" &&
                        URL(fileURLWithPath: args[1]).deletingLastPathComponent().path == work.path)),
                    "Refusing a non-fixture launch")
        process.currentDirectoryURL = work
        process.environment = ["HOME": work.path, "CODEX_HOME": work.appending(path: ".codex").path,
                               "TMPDIR": work.path + "/", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        try process.run()
    }
}

final class ResidentProbe {
    let process = Process()
    private let input = Pipe(), output = Pipe()
    private var pending = Data()
    private let ended = DispatchSemaphore(value: 0)
    var pid: pid_t { process.processIdentifier }

    init(executable: URL, root: URL? = nil, controlled: Bool = false, executor: SampleProcessExecutor? = nil) throws {
        process.executableURL = executable
        process.arguments = root.map { ["--measure-root", $0.path] } ?? ["--sample"]
        if controlled { process.arguments?.append("--controlled") }
        process.standardInput = input
        process.standardOutput = output
        process.terminationHandler = { [ended] _ in ended.signal() }
        if let executor { try executor.run(process) }
        else if root != nil { try process.run() }
        else { throw Problem("Missing sample executor") }
    }

    func command(_ action: Message.Action, _ page: Page? = nil, id: String = "") throws {
        var bytes = try JSONEncoder().encode(Message(action, page, id: id))
        bytes.append(10)
        try input.fileHandleForWriting.write(contentsOf: bytes)
    }

    func next(_ action: Message.Action, timeout: Int32 = 12) throws -> Message {
        let file = output.fileHandleForReading
        while !pending.contains(10) {
            var descriptor = pollfd(fd: file.fileDescriptor, events: Int16(POLLIN), revents: 0)
            try require(poll(&descriptor, 1, timeout * 1000) == 1, "Timed out waiting for \(action)")
            let part = file.availableData
            try require(!part.isEmpty, "Resident exited before \(action)")
            pending.append(part)
        }
        let index = pending.firstIndex(of: 10)!
        let reply = try JSONDecoder().decode(Message.self, from: pending[..<index])
        pending.removeSubrange(...index)
        try require(reply.action == action, "Expected \(action), received \(reply.action) \(reply.id)")
        return reply
    }

    func openPanel() throws {
        // Wait for the status item's first real position in the menu bar.
        Thread.sleep(forTimeInterval: 0.55)
        try command(.activity)
        try require(try next(.activity).id == "visible", "AppKit popover did not open")
        Thread.sleep(forTimeInterval: 0.35)
    }

    func requireNoChildren() throws {
        var pids = [pid_t](repeating: 0, count: 8)
        let deadline = Date().addingTimeInterval(12)
        repeat {
            let count = pids.withUnsafeMutableBytes { proc_listchildpids(pid, $0.baseAddress, Int32($0.count)) }
            if count == 0 { return }
            Thread.sleep(forTimeInterval: 0.1)
        } while Date() < deadline
        throw Problem("Window or menu helper still resident")
    }

    func dashboard(_ page: Page = .token) throws -> pid_t {
        try command(.open, page)
        let result = try next(.ready)
        try require(result.page == page && result.sequence > 0,
                    "Expected \(page), got \(String(describing: result.page)), sequence \(result.sequence)")
        let helper = pid_t(result.sequence)
        try require(helper != pid && ProcessSample(helper) != nil, "Dashboard is not a separate live process")
        let executable = NSRunningApplication(processIdentifier: helper)?.executableURL
        try require(executable?.lastPathComponent == "MeridianDashboard", "Unexpected dashboard executable")
        return helper
    }

    func close(_ helper: pid_t) throws {
        try command(.close)
        let done = try next(.close)
        try require(done.sequence == UInt64(helper) && done.id == "0", "Helper did not exit normally")
        try require(ProcessSample(helper) == nil && process.isRunning, "Helper is still resident after window close")
        try requireNoChildren()
    }

    func finish(from helper: pid_t? = nil) throws {
        try command(.quit)
        if let helper {
            try require(try next(.quit).sequence == UInt64(helper), "No quit request from the paired dashboard")
            let closed = try next(.close)
            try require(closed.sequence == UInt64(helper) && closed.id == "0", "Unclean helper shutdown")
        }
        try require(ended.wait(timeout: .now() + 20) == .success, "Resident did not stop")
        try require(process.terminationStatus == 0, "Resident did not exit normally")
        if process.arguments?.contains("--measure-root") == true {
            // Errors arriving during the 60-second idle sample must also fail the release check.
            let trailing = try output.fileHandleForReading.readToEnd()
            try require(pending.isEmpty && (trailing?.isEmpty ?? true), "Resident reported an error after closing the dashboard")
        }
    }

    func disconnect() {
        if !process.isRunning { return }
        try? input.fileHandleForWriting.close()
        if ended.wait(timeout: .now() + 10) == .timedOut && process.isRunning {
            process.terminate()
            process.waitUntilExit()
        }
    }

    static func check(_ executor: SampleProcessExecutor) throws {
        let probe = try ResidentProbe(executable: executor.executable, executor: executor)
        defer { probe.disconnect() }
        _ = try probe.next(.ready)
        try probe.openPanel()
        let first = try probe.dashboard()
        try require(try probe.dashboard(.pipeline) == first, "Page change spawned another helper")
        try probe.command(.open)
        let reopened = try probe.next(.ready)
        try require(reopened.page == .pipeline && reopened.sequence == UInt64(first), "Reopen reset the page or helper")
        try probe.command(.assistant)
        let palette = try probe.next(.ready)
        try require(palette.page == .pipeline && palette.id == "commands", "Command bar not attached to the active page")
        try probe.command(.account, .accounts, id: "standby")
        let confirmation = try probe.next(.ready)
        try require(confirmation.page == .accounts && confirmation.id == "standby", "Account target was lost")
        try probe.close(first)
        try probe.openPanel()
        let second = try probe.dashboard(.memory)
        try require(first != second, "Expected a fresh helper after closing")
        try probe.finish(from: second)
        try require(ProcessSample(second) == nil, "Quit left a helper running")
        print("PASS Processes · AppKit menu, page-preserving reopen, account confirmation, close, helper-requested quit")
    }
}

struct IdleSample {
    let wall = mach_absolute_time()
    let cpu: UInt64
    let memory: ProcessSample

    init(_ pid: pid_t, label: String) throws {
        var stats = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &stats) {
            proc_pid_rusage(pid, RUSAGE_INFO_V4, UnsafeMutableRawPointer($0).assumingMemoryBound(to: rusage_info_t?.self))
        }
        guard result == 0, let reading = ProcessSample(pid) else { throw Problem("No running process \(pid)") }
        cpu = stats.ri_user_time + stats.ri_system_time
        memory = reading
        print(label, pid, String(format: "FP %.2f MB · RSS %.2f MB", Double(reading.footprint) / 1e6, Double(reading.rss) / 1e6))
        fflush(nil)
    }

    func cpuPercent(since start: Self) -> Double {
        100 * Double(cpu - start.cpu) / Double(wall - start.wall)
    }

    static func measure(_ executable: URL) throws {
        let fm = FileManager.default
        let root = URL(fileURLWithPath: fm.currentDirectoryPath).appending(component: "meridian-measure.\(UUID().uuidString)")
        try fm.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        let names = ["history.bin", "index.bin", "usage.log"]
        defer {
            for name in names { unlink(root.appending(path: name).path) }
            rmdir(root.path)
        }
        for name in names {
            try fm.copyItem(at: LedgerPulse.root.appending(path: name), to: root.appending(path: name))
        }
        try run(executable, root, controlled: false)
        try Check.replay(root)
        try run(executable, root, controlled: true)
        print("PASS Release · original ledger untouched, replay verified on private copy")
    }

    private static func run(_ executable: URL, _ root: URL, controlled: Bool) throws {
        let probe = try ResidentProbe(executable: executable, root: root, controlled: controlled)
        defer { probe.disconnect() }
        let ready = try probe.next(.ready, timeout: 180)
        try require(NSRunningApplication(processIdentifier: probe.pid)?.activationPolicy == .regular,
                    "Measure the Dock host with regular activation")
        let mode = controlled ? "idle" : "live"
        print("Release · \(mode), private checkpoint", ready.sequence)
        _ = try Self(probe.pid, label: "Ready")
        try probe.openPanel()
        try probe.requireNoChildren()
        _ = try Self(probe.pid, label: "Menu open, refresh helper gone")
        let helper = try probe.dashboard()
        try require(NSRunningApplication(processIdentifier: helper)?.activationPolicy == .accessory,
                    "Dashboard must not add a second Dock icon")
        Thread.sleep(forTimeInterval: 2)
        _ = try Self(helper, label: "Dashboard open")
        _ = try Self(probe.pid, label: "Resident with dashboard")
        try probe.close(helper)
        print("Dock regular · dashboard accessory", helper, "exit 0, probe absent")
        Thread.sleep(forTimeInterval: 10)
        let start = try Self(probe.pid, label: "Closed +10s")
        Thread.sleep(forTimeInterval: 60)
        let end = try Self(probe.pid, label: "Closed +70s")
        try probe.requireNoChildren()
        try require(end.memory.footprint < 35_000_000, "\(mode) resident over 35 MB after 70 seconds")
        let percent = end.cpuPercent(since: start)
        print(mode, String(format: "60s mean %.4f%% of one core", percent), "· writes", end.memory.written - start.memory.written)
        if controlled {
            let reopened = try probe.dashboard(.pipeline)
            try probe.command(.open)
            let reply = try probe.next(.ready)
            try require(reply.page == .pipeline && reply.sequence == UInt64(reopened), "Dock reopen lost the live page")
            try probe.finish(from: reopened)
            try require(ProcessSample(reopened) == nil, "Signed helper remained alive after quitting")
            print("PASS Signed pair · regular host · reopen kept pipeline · helper quit and both exited normally")
        } else { try probe.finish() }
    }
}
