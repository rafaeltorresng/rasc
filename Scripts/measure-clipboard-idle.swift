// Idle cost of Clipboard History's watcher, on a private pasteboard nothing writes to.
//
//   swiftc -O -parse-as-library Rasc/Features/Clipboard/ClipboardWatcher.swift \
//     Scripts/measure-clipboard-idle.swift -o .derivedData/clipboard-idle && .derivedData/clipboard-idle [seconds]
import AppKit

@main
@MainActor
struct MeasureClipboardIdle {
    static func usage() -> rusage_info_v4 {
        var info = rusage_info_v4()
        _ = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) {
                proc_pid_rusage(getpid(), RUSAGE_INFO_V4, $0)
            }
        }
        return info
    }

    static func measure(_ label: String, seconds: Double) {
        var timebase = mach_timebase_info_data_t()
        mach_timebase_info(&timebase)
        let before = usage()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        let after = usage()
        let ticks = (after.ri_user_time + after.ri_system_time) - (before.ri_user_time + before.ri_system_time)
        let cpu = Double(ticks) * Double(timebase.numer) / Double(timebase.denom) / 1e9
        print(String(
            format: "%@: CPU %.3f%% of one core, %.2f interrupt wake-ups/s, %.2f idle wake-ups/s", label,
            cpu / seconds * 100,
            Double(after.ri_interrupt_wkups - before.ri_interrupt_wkups) / seconds,
            Double(after.ri_pkg_idle_wkups - before.ri_pkg_idle_wkups) / seconds
        ))
    }

    static func main() {
        let seconds = CommandLine.arguments.dropFirst().first.flatMap(Double.init) ?? 60
        let pasteboard = NSPasteboard.withUniqueName()
        defer { pasteboard.releaseGlobally() }
        // A run loop with nothing in it returns at once.
        RunLoop.main.add(Port(), forMode: .default)
        let watcher = ClipboardWatcher(pasteboard: pasteboard) { _ in }
        measure("off", seconds: seconds)
        watcher.start()
        measure("on ", seconds: seconds)
        watcher.stop()
    }
}
