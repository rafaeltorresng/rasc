import Darwin
import Foundation

/// Lightweight resource sampler using `task_vm_info` (physical footprint) and `getrusage` (CPU time).
public final class ProcessMetricsSampler: @unchecked Sendable {
    private let lock = NSLock()
    private var startWall: ContinuousClock.Instant
    private var startCPUSeconds: Double
    private var lastWall: ContinuousClock.Instant
    private var lastCPUSeconds: Double
    private var peakMemoryMB: Double = 0
    private var maxCpuPercent: Double = 0

    public init() {
        let now = ContinuousClock.now
        let cpu = Self.currentCPUSeconds()
        startWall = now
        startCPUSeconds = cpu
        lastWall = now
        lastCPUSeconds = cpu
        peakMemoryMB = Self.currentMemoryMB()
    }

    public func sample() {
        let now = ContinuousClock.now
        let cpu = Self.currentCPUSeconds()
        let mem = Self.currentMemoryMB()
        lock.withLock {
            if mem > peakMemoryMB { peakMemoryMB = mem }
            let elapsed = Self.seconds(lastWall.duration(to: now))
            if elapsed >= 0.25 {
                let cpuDelta = max(0, cpu - lastCPUSeconds)
                let percent = (cpuDelta / elapsed) * 100.0
                if percent > maxCpuPercent { maxCpuPercent = percent }
                lastWall = now
                lastCPUSeconds = cpu
            }
        }
    }

    public func snapshot() -> (peakMemoryMB: Double, avgCpuPercent: Double, maxCpuPercent: Double) {
        sample()
        let now = ContinuousClock.now
        let cpu = Self.currentCPUSeconds()
        return lock.withLock {
            let totalWall = max(0.001, Self.seconds(startWall.duration(to: now)))
            let avg = (max(0, cpu - startCPUSeconds) / totalWall) * 100.0
            let maxCpu = max(maxCpuPercent, avg)
            return (peakMemoryMB, avg, maxCpu)
        }
    }

    private static func currentMemoryMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { ptr in
            ptr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), intPtr, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return Double(info.phys_footprint) / (1024.0 * 1024.0)
    }

    private static func currentCPUSeconds() -> Double {
        var usage = rusage()
        guard getrusage(RUSAGE_SELF, &usage) == 0 else { return 0 }
        let user = Double(usage.ru_utime.tv_sec) + Double(usage.ru_utime.tv_usec) / 1_000_000.0
        let sys = Double(usage.ru_stime.tv_sec) + Double(usage.ru_stime.tv_usec) / 1_000_000.0
        return user + sys
    }

    private static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }
}
