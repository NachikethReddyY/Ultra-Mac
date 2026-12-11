import Darwin
import Foundation

/// Cumulative CPU time and memory of one process at one moment.
public struct ProcessTimes: Hashable, Sendable {
    public let pid: Int32
    public let name: String
    public let cpuTicks: UInt64       // ri_user_time + ri_system_time (mach ticks)
    public let footprint: UInt64

    public init(pid: Int32, name: String, cpuTicks: UInt64, footprint: UInt64) {
        self.pid = pid
        self.name = name
        self.cpuTicks = cpuTicks
        self.footprint = footprint
    }
}

/// CPU share and memory of one process over the last sampling interval.
public struct ProcessActivity: Identifiable, Hashable, Sendable {
    public let id: Int32              // pid
    public let name: String
    public let cpuPercent: Double     // per core, like Activity Monitor (can exceed 100)
    public let memory: UInt64
    public let bundleID: String?
    public let isRegularApp: Bool     // NSRunningApplication activationPolicy == .regular

    public init(id: Int32, name: String, cpuPercent: Double, memory: UInt64, bundleID: String?, isRegularApp: Bool) {
        self.id = id
        self.name = name
        self.cpuPercent = cpuPercent
        self.memory = memory
        self.bundleID = bundleID
        self.isRegularApp = isRegularApp
    }
}

/// Read-only process sampling. Nothing here signals, suspends or quits a process.
public enum ProcessSampler {
    /// Every visible process with its cumulative CPU ticks and footprint. Unreadable processes are skipped.
    public static func sample() -> [ProcessTimes] {
        let count = proc_listallpids(nil, 0)
        guard count > 0 else { return [] }
        var pids = [pid_t](repeating: 0, count: Int(count) + 32)
        let filled = pids.withUnsafeMutableBytes { proc_listallpids($0.baseAddress, Int32($0.count)) }
        guard filled > 0 else { return [] }
        return pids.prefix(min(Int(filled), pids.count)).compactMap { pid -> ProcessTimes? in
            guard pid > 0, let usage = usage(of: pid) else { return nil }
            return ProcessTimes(
                pid: pid,
                name: name(of: pid),
                cpuTicks: usage.ri_user_time &+ usage.ri_system_time,
                footprint: usage.ri_phys_footprint
            )
        }
    }

    public static func timebase() -> (numer: UInt32, denom: UInt32) {
        var info = mach_timebase_info_data_t()
        guard mach_timebase_info(&info) == KERN_SUCCESS, info.denom > 0 else { return (1, 1) }
        return (info.numer, info.denom)
    }

    /// Pure. CPU % = Δticks * numer / denom / elapsedNanos * 100. Processes missing from `before` get 0 %.
    public static func activity(
        before: [ProcessTimes],
        after: [ProcessTimes],
        elapsedNanos: UInt64,
        timebase: (numer: UInt32, denom: UInt32),
        apps: [Int32: (bundleID: String?, isRegular: Bool)]
    ) -> [ProcessActivity] {
        let previous = Dictionary(before.map { ($0.pid, $0.cpuTicks) }, uniquingKeysWith: { first, _ in first })
        return after.map { now in
            var percent = 0.0
            if let old = previous[now.pid], now.cpuTicks >= old, elapsedNanos > 0, timebase.denom > 0 {
                let ticks = Double(now.cpuTicks - old)
                let nanos = ticks * Double(timebase.numer) / Double(timebase.denom)
                percent = nanos / Double(elapsedNanos) * 100
            }
            let app = apps[now.pid]
            return ProcessActivity(
                id: now.pid,
                name: now.name,
                cpuPercent: percent,
                memory: now.footprint,
                bundleID: app?.bundleID,
                isRegularApp: app?.isRegular ?? false
            )
        }
    }

    /// Pure. Highest CPU first, then memory, then pid; at most `limit`.
    public static func top(_ list: [ProcessActivity], limit: Int) -> [ProcessActivity] {
        let sorted = list.sorted { lhs, rhs in
            if lhs.cpuPercent != rhs.cpuPercent { return lhs.cpuPercent > rhs.cpuPercent }
            if lhs.memory != rhs.memory { return lhs.memory > rhs.memory }
            return lhs.id < rhs.id
        }
        return Array(sorted.prefix(max(0, limit)))
    }

    private static func usage(of pid: pid_t) -> rusage_info_v4? {
        var info = rusage_info_v4()
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(pid, RUSAGE_INFO_V4, $0)
            }
        }
        return result == 0 ? info : nil
    }

    private static func name(of pid: pid_t) -> String {
        var buffer = [CChar](repeating: 0, count: 256)
        let length = proc_name(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return "Process \(pid)" }
        let bytes = buffer.prefix { $0 != 0 }.map { UInt8(bitPattern: $0) }
        return String(decoding: bytes, as: UTF8.self)
    }
}
