import Foundation
import Darwin

package struct PhysicalMemory: Sendable {
    package let total, appMemory, wired, compressed, used, cached, free: UInt64
    package let swapUsed, swapTotal: UInt64?
    package let pressureLevel: Int32
    package let generatedAt = Date()
    package var remainingBytes: UInt64 { total - used }
    package var pressure: String {
        switch pressureLevel {
        case 1: "充裕"
        case 2: "偏紧"
        case 4: "紧张"
        default: "未知"
        }
    }

    package init(total: UInt64, page: UInt64, internalPages: UInt64, purgeable: UInt64,
                 wiredPages: UInt64, compressedPages: UInt64, externalPages: UInt64,
                 swapUsed: UInt64?, swapTotal: UInt64?, pressure: Int32) {
        self.total = total
        appMemory = (internalPages - min(internalPages, purgeable)) * page
        wired = wiredPages * page
        compressed = compressedPages * page
        used = min(total, appMemory + wired + compressed)
        cached = min(total - used, (externalPages + purgeable) * page)
        free = total - used - cached
        self.swapUsed = swapUsed
        self.swapTotal = swapTotal
        pressureLevel = pressure
    }

    package static func read() throws -> Self {
        var total: UInt64 = 0, length = MemoryLayout<UInt64>.size
        guard sysctlbyname("hw.memsize", &total, &length, nil, 0) == 0 else { throw Problem("无法读取物理内存。") }
        var vm = vm_statistics64()
        var n = mach_msg_type_number_t(MemoryLayout.size(ofValue: vm) / MemoryLayout<integer_t>.size)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let result = withUnsafeMutablePointer(to: &vm) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(n)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &n)
            }
        }
        guard result == KERN_SUCCESS else { throw Problem("无法读取当前内存用量。") }
        var level: Int32 = 0
        length = MemoryLayout.size(ofValue: level)
        _ = sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &length, nil, 0)
        var swap = xsw_usage()
        length = MemoryLayout.size(ofValue: swap)
        let hasSwap = sysctlbyname("vm.swapusage", &swap, &length, nil, 0) == 0
        return Self(total: total, page: UInt64(getpagesize()),
                    internalPages: UInt64(vm.internal_page_count), purgeable: UInt64(vm.purgeable_count),
                    wiredPages: UInt64(vm.wire_count), compressedPages: UInt64(vm.compressor_page_count),
                    externalPages: UInt64(vm.external_page_count), swapUsed: hasSwap ? swap.xsu_used : nil,
                    swapTotal: hasSwap ? swap.xsu_total : nil, pressure: level)
    }
}
