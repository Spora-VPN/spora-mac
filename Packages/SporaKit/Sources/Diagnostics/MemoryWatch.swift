import Foundation
import Darwin
#if os(iOS)
import os
#endif

/// This process's memory in the log, as the system's limit counts it: the
/// footprint (`phys_footprint`, what iOS compares with a process's limit
/// before it ends it), its peak since the process started (kept by the
/// kernel, so a spike between two looks is in it), and on iPhone what is
/// left under the limit (`os_proc_available_memory`). An iOS packet tunnel
/// has about 50 MB.
///
/// A line when the peak has grown by a MiB since the last line, one every
/// 15 minutes whatever it did, and one at `stop`. It looks every 10 seconds.
public final class MemoryWatch {
    public struct Snapshot {
        /// Bytes the system counts against the process now.
        public let footprint: UInt64
        /// The most it has counted since the process started.
        public let peak: UInt64
        /// Bytes left under the limit (iOS only).
        public let available: UInt64?
    }

    private static let interval: TimeInterval = 10
    private static let quietFor: TimeInterval = 15 * 60
    private static let step: UInt64 = 1 << 20

    private let tag: String
    private let queue = DispatchQueue(label: "to.spora.memory-watch")
    private var timer: DispatchSourceTimer?
    private var loggedPeak: UInt64 = 0
    private var lastLine = Date.distantPast

    public init(tag: String) {
        self.tag = tag
    }

    /// Starts looking, with a line now. Again while running: nothing.
    public func start() {
        queue.async {
            guard self.timer == nil else { return }
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + Self.interval, repeating: Self.interval, leeway: .seconds(2))
            t.setEventHandler { [weak self] in self?.look(force: false, why: nil) }
            self.timer = t
            t.resume()
            self.look(force: true, why: "start")
        }
    }

    /// A last line, then no more looking until `start`.
    public func stop() {
        queue.sync {
            guard let t = timer else { return }
            t.cancel()
            timer = nil
            look(force: true, why: "stop")
        }
    }

    private func look(force: Bool, why: String?) {
        guard let s = Self.snapshot() else { return }
        let now = Date()
        guard force || s.peak >= loggedPeak + Self.step || now.timeIntervalSince(lastLine) >= Self.quietFor else { return }
        loggedPeak = max(loggedPeak, s.peak)
        lastLine = now
        var line = "memory: footprint \(Self.mib(s.footprint)), peak \(Self.mib(s.peak))"
        if let left = s.available { line += ", \(Self.mib(left)) left under the limit" }
        if let why { line += " (\(why))" }
        SporaLog.i(tag, line)
    }

    private static func mib(_ bytes: UInt64) -> String {
        String(format: "%.1f MiB", Double(bytes) / Double(1 << 20))
    }

    /// The figures now; nil if the kernel does not answer.
    public static func snapshot() -> Snapshot? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return nil }
        #if os(iOS)
        let available: UInt64? = UInt64(os_proc_available_memory())
        #else
        let available: UInt64? = nil
        #endif
        return Snapshot(footprint: info.phys_footprint,
                        peak: max(UInt64(max(0, info.ledger_phys_footprint_peak)), info.phys_footprint),
                        available: available)
    }
}
