import Darwin
import Foundation

public enum MemoryPressure: String, Sendable, Hashable {
    case normal, warning, critical, unknown
}

public struct MemorySnapshot: Hashable, Sendable {
    public let total: UInt64
    public let appMemory: UInt64      // internal - purgeable pages
    public let wired: UInt64
    public let compressed: UInt64
    public let cachedFiles: UInt64    // external pages
    public let swapUsed: UInt64
    public let pressure: MemoryPressure

    public var used: UInt64 { appMemory + wired + compressed }
}

public struct ProcessMemory: Identifiable, Hashable, Sendable {
    public let id: Int32              // pid
    public let name: String
    public let footprint: UInt64      // ri_phys_footprint
}

/// Read-only memory numbers. No function here frees, purges or kills anything.
public enum MemoryStatus {
    public static func snapshot() -> MemorySnapshot? {
        var stats = vm_statistics64_data_t()
        let capacity = MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS, let page = pageSize(), let swap = swapUsed() else { return nil }
        let internalPages = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        return MemorySnapshot(
            total: ProcessInfo.processInfo.physicalMemory,
            appMemory: (internalPages > purgeable ? internalPages - purgeable : 0) * page,
            wired: UInt64(stats.wire_count) * page,
            compressed: UInt64(stats.compressor_page_count) * page,
            cachedFiles: UInt64(stats.external_page_count) * page,
            swapUsed: swap,
            pressure: pressure(level: pressureLevel())
        )
    }

    /// The largest processes by memory footprint. Processes that cannot be read (other users) are skipped.
    public static func topProcesses(limit: Int = 10) -> [ProcessMemory] {
        let found = proc_listallpids(nil, 0)
        guard found > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(found) + 32)
        let filled = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return [] }
        let processes: [ProcessMemory] = pids.prefix(min(Int(filled), pids.count)).compactMap { pid in
            guard pid > 0, let footprint = footprint(of: pid) else { return nil }
            return ProcessMemory(id: pid, name: name(of: pid), footprint: footprint)
        }
        let sorted = processes.sorted { lhs, rhs in
            lhs.footprint != rhs.footprint ? lhs.footprint > rhs.footprint : lhs.id < rhs.id
        }
        return Array(sorted.prefix(max(0, limit)))
    }

    /// 1 -> normal, 2 -> warning, 4 -> critical, else unknown.
    public static func pressure(level: Int32) -> MemoryPressure {
        switch level {
        case 1: .normal
        case 2: .warning
        case 4: .critical
        default: .unknown
        }
    }

    private static func pageSize() -> UInt64? {
        var value: Int64 = 0
        var size = MemoryLayout<Int64>.size
        guard sysctlbyname("hw.pagesize", &value, &size, nil, 0) == 0, value > 0 else { return nil }
        return UInt64(value)
    }

    private static func swapUsed() -> UInt64? {
        var usage = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        guard sysctlbyname("vm.swapusage", &usage, &size, nil, 0) == 0 else { return nil }
        return usage.xsu_used
    }

    private static func pressureLevel() -> Int32 {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return 0 }
        return level
    }

    private static func footprint(of pid: pid_t) -> UInt64? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        guard result == 0 else { return nil }
        return info.ri_phys_footprint
    }

    private static func name(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "Process \(pid)" }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
