import Darwin

/// Gives memory that live translation freed back to macOS.
///
/// Reading frames and translating allocate a lot in small blocks. Measured 2026-12-13:
/// - After a user's run (peak 369 MB, Hindi subtitles, Apple engine), TransPop stayed at 104 MB in
///   Activity Monitor for over 20 minutes with about 36 MB in use: the allocator kept the freed pages
///   for reuse (79 MB of dirty "Malloc Small"). macOS takes such pages back under memory pressure only.
/// - After 2-minute test runs, memory went back to ~45 MB within 2 s by itself, and this call had
///   nothing left to return.
/// - After another user run (peak 359 MB) with this call in place, 88 MB stayed with ~22 MB in use:
///   it couldn't return pages that still hold a few live blocks.
/// Kept anyway (decided 2026-12-13): it only returns pages that are entirely free and touches no live
/// data (no cache, model or setting), so it is harmless, and it helps whenever whole pages are free.
/// Asking every malloc zone to release its free pages (`malloc_zone_pressure_relief`, the documented
/// call for this) returns such pages at once. It runs once per stop, after the run's last work has
/// finished, and takes well under a millisecond.
nonisolated enum MemoryRelief {
    /// Returns the footprint before and after, in bytes.
    @discardableResult
    static func returnFreedMemory() -> (before: UInt64, after: UInt64) {
        let before = footprint()
        malloc_zone_pressure_relief(nil, 0)
        return (before, footprint())
    }

    /// The process's physical footprint, the "Memory" Activity Monitor shows.
    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? info.phys_footprint : 0
    }
}
