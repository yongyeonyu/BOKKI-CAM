import Darwin
import Foundation

/// AUDIT1113 (B3): the process's memory as the system counts it against the app's limit (`phys_footprint`,
/// what Xcode's memory gauge and jetsam use) and its high-water mark since launch. Two `task_info` calls;
/// cheap enough to read around each merge.
public struct ProcessMemoryFootprint: Equatable, Sendable {
    public let footprintBytes: UInt64
    public let lifetimePeakBytes: UInt64

    public var footprintMegabytes: Double { Double(footprintBytes) / 1_048_576 }
    public var lifetimePeakMegabytes: Double { Double(lifetimePeakBytes) / 1_048_576 }

    /// Zero when the kernel does not answer.
    public static func current() -> ProcessMemoryFootprint {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return ProcessMemoryFootprint(footprintBytes: 0, lifetimePeakBytes: 0) }
        return ProcessMemoryFootprint(
            footprintBytes: info.phys_footprint,
            lifetimePeakBytes: UInt64(max(0, info.ledger_phys_footprint_peak))
        )
    }
}
