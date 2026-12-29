import Foundation
import Darwin

// The app's virtual address space, which every crash report of the overnight and analysis crashes shows used up:
// the Neural Engine had reserved 3 to 5 GB of it, 7.3 to 9.7 GB were mapped in all, and the kernel refused the next
// large allocation while the app's own memory (its footprint) was only 0.4 to 0.85 GB. `os_proc_available_memory`
// measures the footprint and cannot see this, so the analysis also checks the address space before each photo.

/// A snapshot of the process's address space and threads. Taken once per photo (it walks the memory map and the
/// thread list: about a millisecond), never per stage.
struct AddressSpaceSnapshot: Equatable, Sendable {
    /// Bytes mapped or reserved, without the one large guard region iOS places above the usable space.
    var mappedBytes: UInt64
    /// The usable span the kernel allows this process (`max_address − min_address`), when it says.
    var spanBytes: UInt64?
    var threads: Int
    /// Threads named like the Neural Engine's service threads.
    var neuralEngineThreads: Int

    var mappedMB: Int { Int(clamping: mappedBytes / 1_048_576) }
}

enum AddressSpace {
    /// The name the Neural Engine gives its service threads ("ANEServicesThread").
    static let neuralEngineThreadPrefix = "ANEServices"
    /// A single region at least this large is the guard region above the usable space, not something mapped.
    static let guardRegionMinimum: UInt64 = 64 << 30

    /// The crash reports' figures: 7.3 to 9.7 GB mapped when allocations failed. Analysis pauses before that.
    static let defaultLimitBytes: UInt64 = 6_800 << 20
    /// Left free under the ceiling when the kernel says where it is.
    static let ceilingMargin: UInt64 = 2_560 << 20

    /// The limit for a process whose usable span is `span` (nil: not known): the default, or less when the span
    /// says the ceiling is lower; never below 3 GB (the libraries alone take about 2).
    static func limitBytes(span: UInt64?) -> UInt64 {
        guard let span, span > ceilingMargin else { return defaultLimitBytes }
        return max(3 << 30, min(defaultLimitBytes, span - ceilingMargin))
    }

    /// Whether address space is nearly used up (a photo must not start). Unknown counts as enough.
    static func isNearlyFull(_ snapshot: AddressSpaceSnapshot?, limit: UInt64? = nil) -> Bool {
        guard let snapshot else { return false }
        return snapshot.mappedBytes >= (limit ?? limitBytes(span: snapshot.spanBytes))
    }

    /// The snapshot now (nil when the kernel does not answer).
    static func snapshot() -> AddressSpaceSnapshot? {
        guard let mapped = mappedBytes() else { return nil }
        let threads = threadCounts()
        return AddressSpaceSnapshot(mappedBytes: mapped, spanBytes: span(), threads: threads.total,
                                    neuralEngineThreads: threads.neuralEngine)
    }

    /// One line for the log: "1,234 MB mapped, 171 threads (157 Neural Engine)".
    static func logLine(_ snapshot: AddressSpaceSnapshot?) -> String {
        guard let snapshot else { return "address space unknown" }
        return "\(snapshot.mappedMB.formatted()) MB mapped, \(snapshot.threads) threads (\(snapshot.neuralEngineThreads) Neural Engine)"
    }

    // MARK: Kernel queries

    /// Sum of every region's size, skipping a guard-sized one.
    static func mappedBytes() -> UInt64? {
        let task = mach_task_self_
        var address: vm_address_t = 0
        var total: UInt64 = 0
        var regions = 0
        while regions < 200_000 {
            var size: vm_size_t = 0
            var info = vm_region_basic_info_data_64_t()
            var count = mach_msg_type_number_t(MemoryLayout<vm_region_basic_info_data_64_t>.size / MemoryLayout<Int32>.size)
            var object: mach_port_t = 0
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: Int32.self, capacity: Int(count)) {
                    vm_region_64(task, &address, &size, VM_REGION_BASIC_INFO_64, $0, &count, &object)
                }
            }
            guard result == KERN_SUCCESS else { break }
            if UInt64(size) < guardRegionMinimum { total &+= UInt64(size) }
            let (next, overflow) = address.addingReportingOverflow(size)
            if overflow || size == 0 { break }
            address = next
            regions += 1
        }
        return regions > 0 ? total : nil
    }

    /// `max_address − min_address` from TASK_VM_INFO, when the kernel reports it.
    static func span() -> UInt64? {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        guard result == KERN_SUCCESS, info.max_address > info.min_address else { return nil }
        return UInt64(info.max_address - info.min_address)
    }

    /// All threads, and those whose name starts with the Neural Engine's service-thread prefix.
    static func threadCounts() -> (total: Int, neuralEngine: Int) {
        var list: thread_act_array_t?
        var count: mach_msg_type_number_t = 0
        guard task_threads(mach_task_self_, &list, &count) == KERN_SUCCESS, let list else { return (0, 0) }
        defer {
            for index in 0..<Int(count) { mach_port_deallocate(mach_task_self_, list[index]) }
            vm_deallocate(mach_task_self_, vm_address_t(UInt(bitPattern: list)),
                          vm_size_t(Int(count) * MemoryLayout<thread_t>.stride))
        }
        var engine = 0
        for index in 0..<Int(count) {
            var info = thread_extended_info_data_t()
            var infoCount = mach_msg_type_number_t(MemoryLayout<thread_extended_info_data_t>.size / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) { pointer in
                pointer.withMemoryRebound(to: integer_t.self, capacity: Int(infoCount)) {
                    thread_info(list[index], thread_flavor_t(THREAD_EXTENDED_INFO), $0, &infoCount)
                }
            }
            guard result == KERN_SUCCESS else { continue }
            let name = withUnsafeBytes(of: info.pth_name) { raw -> String in
                String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
            }
            if name.hasPrefix(neuralEngineThreadPrefix) { engine += 1 }
        }
        return (Int(count), engine)
    }
}

/// Whether the address space is nearly used up, for the analysis gates (`AnalysisLoad.shouldPause`,
/// `AnalysisLoad.waitForMemory`, the horizon detector). The map is walked at most once a second; the first time it
/// is found nearly full, one line goes to the log. In the Simulator the Mac's own layout says nothing about a
/// device, so the shared gate never reports full there (tests inject a snapshot).
final class AddressSpaceGate: @unchecked Sendable {
    static let shared = AddressSpaceGate()

    private let lock = NSLock()
    private let snapshot: @Sendable () -> AddressSpaceSnapshot?
    private let limit: UInt64?
    private let interval: TimeInterval
    private let log: @Sendable (String) -> Void
    private var last: (time: TimeInterval, full: Bool, snapshot: AddressSpaceSnapshot?)?
    private var reportedFull = false

    init(snapshot: @escaping @Sendable () -> AddressSpaceSnapshot? = {
             #if targetEnvironment(simulator)
             return nil
             #else
             return AddressSpace.snapshot()
             #endif
         },
         limit: UInt64? = nil, interval: TimeInterval = 1,
         log: @escaping @Sendable (String) -> Void = { ImportLog.shared.append($0) }) {
        self.snapshot = snapshot
        self.limit = limit
        self.interval = interval
        self.log = log
    }

    /// The latest snapshot the gate took (nil before the first check, or when unknown).
    var lastSnapshot: AddressSpaceSnapshot? {
        lock.lock()
        defer { lock.unlock() }
        return last?.snapshot
    }

    func isNearlyFull(now: TimeInterval = ProcessInfo.processInfo.systemUptime) -> Bool {
        lock.lock()
        if let last, now - last.time < interval, now >= last.time {
            lock.unlock()
            return last.full
        }
        lock.unlock()
        let taken = snapshot()
        let full = AddressSpace.isNearlyFull(taken, limit: limit)
        lock.lock()
        last = (now, full, taken)
        let firstFull = full && !reportedFull
        if full { reportedFull = true } else { reportedFull = false }
        lock.unlock()
        if firstFull {
            log("Photo analysis paused: the app's address space is nearly used up (" + AddressSpace.logLine(taken)
                + "). Nothing is lost; the rest is analyzed later.")
        }
        return full
    }
}
