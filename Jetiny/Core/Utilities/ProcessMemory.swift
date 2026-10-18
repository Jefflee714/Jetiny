import Foundation

/// Resident memory of this process.
///
/// Used by the batch runner to throttle scheduling and by long single-file
/// operations to bail out before the system kills the app. Previously this
/// `mach_task_basic_info` dance was duplicated in two services with different
/// units (MB in one, bytes in the other).
enum ProcessMemory {

    /// Resident size in bytes, or 0 if it cannot be read.
    static func usedBytes() -> UInt64 {
        var info = mach_task_basic_info()
        var count = UInt32(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return UInt64(info.resident_size)
    }

    /// Resident size in megabytes, or 0 if it cannot be read.
    ///
    /// Note the failure value: a caller comparing this against a budget will see
    /// "0 MB used" and therefore never throttle. That is deliberate — failing to
    /// read memory should not stall processing — but it means throttling is
    /// best-effort, not a guarantee.
    static func usedMB() -> Double {
        Double(usedBytes()) / (1024 * 1024)
    }
}
