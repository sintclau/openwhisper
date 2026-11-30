import Darwin
import Foundation
import IOKit

/// CPU, memory and GPU use of OpenWhisper and of the local LLM server, sampled once a second while observed.
@MainActor
final class ResourceMonitor: ObservableObject {
    static let shared = ResourceMonitor()

    struct Usage: Equatable {
        /// Percent of one core, like Activity Monitor (can exceed 100 on several cores).
        var cpu: Double
        /// Physical footprint in bytes (includes GPU/Metal memory on Apple Silicon).
        var memory: UInt64
        /// Percent of GPU time; nil when the GPU statistics aren't readable.
        var gpu: Double?
    }

    @Published private(set) var app: Usage?
    @Published private(set) var llm: Usage?
    /// Whole-system GPU utilization (all apps), percent.
    @Published private(set) var systemGPU: Double?

    private struct Sample { var cpuNs: UInt64; var gpuNs: UInt64?; var at: UInt64 }
    private var previous: [pid_t: Sample] = [:]
    private var timer: Timer?
    private var observers = 0

    /// Call from `onAppear`/`onDisappear`; sampling only runs while something is shown.
    func begin() {
        observers += 1
        guard timer == nil else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { _ in
            Task { @MainActor in ResourceMonitor.shared.refresh() }
        }
    }

    func end() {
        observers = max(0, observers - 1)
        guard observers == 0 else { return }
        timer?.invalidate(); timer = nil
        previous = [:]
    }

    private func refresh() {
        let own = getpid()
        let server = MLXServer.shared.serverPID
        let gpu = Self.gpuTimes()
        app = usage(own, gpu: gpu)
        llm = server.flatMap { usage($0, gpu: gpu) }
        systemGPU = Self.systemGPUUtilization()
        let live = Set([own] + (server.map { [$0] } ?? []))
        previous = previous.filter { live.contains($0.key) }
    }

    private func usage(_ pid: pid_t, gpu: [pid_t: UInt64]) -> Usage? {
        var info = rusage_info_v4()
        let ok = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V4, $0) }
        }
        guard ok == 0 else { return nil }
        let now = clock_gettime_nsec_np(CLOCK_UPTIME_RAW)
        let cpuNs = Self.machToNs(info.ri_user_time + info.ri_system_time)
        let sample = Sample(cpuNs: cpuNs, gpuNs: gpu[pid], at: now)
        defer { previous[pid] = sample }
        guard let last = previous[pid], now > last.at else {
            return Usage(cpu: 0, memory: info.ri_phys_footprint, gpu: gpu[pid] == nil ? nil : 0)
        }
        let wall = Double(now - last.at)
        let cpu = Double(cpuNs &- last.cpuNs) / wall * 100
        var gpuPercent: Double?
        if let g = sample.gpuNs { gpuPercent = min(100, Double(g &- (last.gpuNs ?? g)) / wall * 100) }
        return Usage(cpu: max(0, cpu), memory: info.ri_phys_footprint, gpu: gpuPercent)
    }

    private static let timebase: mach_timebase_info_data_t = {
        var tb = mach_timebase_info_data_t()
        mach_timebase_info(&tb)
        return tb
    }()

    private static func machToNs(_ t: UInt64) -> UInt64 { t * UInt64(timebase.numer) / UInt64(timebase.denom) }

    /// Accumulated GPU time per process (ns), read from the GPU driver's user clients in the IORegistry,
    /// the same source Activity Monitor uses.
    private static func gpuTimes() -> [pid_t: UInt64] {
        var result: [pid_t: UInt64] = [:]
        var accelerators: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &accelerators) == KERN_SUCCESS
        else { return result }
        defer { IOObjectRelease(accelerators) }
        var acc = IOIteratorNext(accelerators)
        while acc != 0 {
            var clients: io_iterator_t = 0
            if IORegistryEntryGetChildIterator(acc, kIOServicePlane, &clients) == KERN_SUCCESS {
                var client = IOIteratorNext(clients)
                while client != 0 {
                    if let (pid, ns) = clientGPUTime(client) { result[pid, default: 0] += ns }
                    IOObjectRelease(client)
                    client = IOIteratorNext(clients)
                }
                IOObjectRelease(clients)
            }
            IOObjectRelease(acc)
            acc = IOIteratorNext(accelerators)
        }
        return result
    }

    private static func clientGPUTime(_ client: io_object_t) -> (pid_t, UInt64)? {
        // "pid 123, OpenWhisper"
        guard let creator = IORegistryEntryCreateCFProperty(client, "IOUserClientCreator" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? String,
              creator.hasPrefix("pid "),
              let pid = pid_t(creator.dropFirst(4).prefix { $0.isNumber }),
              let usage = IORegistryEntryCreateCFProperty(client, "AppUsage" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [[String: Any]]
        else { return nil }
        let ns = usage.reduce(UInt64(0)) { $0 + ((($1["accumulatedGPUTime"]) as? NSNumber)?.uint64Value ?? 0) }
        return (pid, ns)
    }

    private static func systemGPUUtilization() -> Double? {
        var it: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &it) == KERN_SUCCESS else { return nil }
        defer { IOObjectRelease(it) }
        var best: Double?
        var acc = IOIteratorNext(it)
        while acc != 0 {
            if let stats = IORegistryEntryCreateCFProperty(acc, "PerformanceStatistics" as CFString, kCFAllocatorDefault, 0)?
                .takeRetainedValue() as? [String: Any],
               let value = (stats["Device Utilization %"] as? NSNumber)?.doubleValue {
                best = max(best ?? 0, value)
            }
            IOObjectRelease(acc)
            acc = IOIteratorNext(it)
        }
        return best
    }

    // MARK: Model sizes

    private static var folderSizes: [URL: UInt64] = [:]

    /// Size on disk of a model folder (cached); a good estimate of the memory its weights take once loaded.
    static func folderSize(_ url: URL) -> UInt64 {
        if let cached = folderSizes[url] { return cached }
        var total: UInt64 = 0
        if let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: [.totalFileAllocatedSizeKey]) {
            for case let f as URL in e {
                total += UInt64((try? f.resourceValues(forKeys: [.totalFileAllocatedSizeKey]))?.totalFileAllocatedSize ?? 0)
            }
        }
        folderSizes[url] = total
        return total
    }

    static func bytes(_ n: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(n), countStyle: .memory)
    }
}
