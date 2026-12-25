import Foundation

/// Memory this process is using.
///
/// Used by the batch runner to throttle scheduling and by long single-file
/// operations to bail out before the system kills the app.
///
/// This is the *physical footprint*: the figure the system itself goes by when it
/// decides that a process uses too much, and the one Activity Monitor shows.
/// Resident size looks like the obvious choice and is not. It keeps counting
/// pages that were freed and handed back until the system happens to reuse them,
/// so after a batch of photos it can read 900 MB for a process that holds 10.
/// Acting on that slows down work, or cuts it short, for no reason.
enum ProcessMemory {

    /// Memory in use, in bytes, or 0 if it cannot be read.
    static func usedBytes() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return 0 }
        return UInt64(info.phys_footprint)
    }

    /// Memory in use, in megabytes, or 0 if it cannot be read.
    ///
    /// Note the failure value: a caller comparing this against a budget will see
    /// "0 MB used" and therefore never throttle. That is deliberate — failing to
    /// read memory should not stall processing — but it means throttling is
    /// best-effort, not a guarantee.
    static func usedMB() -> Double {
        Double(usedBytes()) / (1024 * 1024)
    }
}
