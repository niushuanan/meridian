import Darwin
import Foundation
import Instrument

extension proc_bsdinfo {
    var startMicros: UInt64 { pbi_start_tvsec * 1_000_000 + pbi_start_tvusec }
}

enum AuditSignal {
    private typealias Signal = @convention(c) (UnsafeMutablePointer<audit_token_t>, Int32) -> Int32
    private static let signal: Signal? = {
        guard let symbol = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "proc_signal_with_audittoken") else { return nil }
        return unsafeBitCast(symbol, to: Signal.self)
    }()

    private static func auditToken(_ pid: pid_t) -> audit_token_t? {
        var port = mach_port_t()
        guard task_name_for_pid(mach_task_self_, pid, &port) == KERN_SUCCESS else { return nil }
        defer { mach_port_deallocate(mach_task_self_, port) }
        var token = audit_token_t()
        let words = MemoryLayout<audit_token_t>.size / MemoryLayout<integer_t>.size
        var count = mach_msg_type_number_t(words)
        let status = withUnsafeMutablePointer(to: &token) {
            $0.withMemoryRebound(to: integer_t.self, capacity: words) {
                task_info(port, task_flavor_t(TASK_AUDIT_TOKEN), $0, &count)
            }
        }
        guard status == KERN_SUCCESS, count == words, token.val.5 == UInt32(pid) else { return nil }
        return token
    }

    static func isCurrent(_ process: MemoryProcess) -> Bool {
        process.startMicros > 0 && ProcessTree.info(process.pid)?.startMicros == process.startMicros
    }

    static func send(_ process: MemoryProcess, force: Bool) throws {
        let pid = process.pid
        guard pid > 1, pid != getpid() else { throw Problem("无法退出这个进程。") }
        // Obtain the token first, then prove it belongs to the sampled process. Never retry a rejected token by PID.
        let token = signal == nil ? nil : auditToken(pid)
        guard isCurrent(process) else { throw Problem("进程已退出或重新启动，请重新读取。") }
        let value = force ? SIGKILL : SIGTERM
        let error: Int32
        if let signal, var token {
            error = signal(&token, value)
        } else {
            error = kill(pid, value) == 0 ? 0 : errno
        }
        guard error == 0 || error == ESRCH else {
            throw Problem("未能退出进程，" + String(cString: strerror(error)))
        }
    }
}
