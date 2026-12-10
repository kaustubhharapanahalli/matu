import CoreGraphics
import Darwin
import Foundation

/// Page counts from the kernel's memory statistics.
struct MemoryPages: Equatable {
    var free: UInt32
    var inactive: UInt32
    var speculative: UInt32
    var purgeable: UInt32
    var pageSize: UInt64

    /// Memory macOS can hand out without first swapping an app out: pages
    /// that are free, not in recent use, read ahead, or marked as
    /// discardable. Compressed and wired memory are not counted.
    var availableBytes: UInt64 {
        (UInt64(free) + UInt64(inactive) + UInt64(speculative) + UInt64(purgeable)) * pageSize
    }
}

/// Reads free memory and the time since the user last typed or moved the
/// mouse, for the summary schedule. Needs no permission.
public struct SystemConditionsReader: Sendable {
    /// Creates a reader.
    public init() {}

    /// Bytes of memory macOS can hand out without swapping; `nil` if the
    /// kernel does not answer.
    public func availableMemory() -> UInt64? {
        var stats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &stats) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { return nil }
        var pageSize: vm_size_t = 0
        guard host_page_size(mach_host_self(), &pageSize) == KERN_SUCCESS else { return nil }
        return MemoryPages(free: stats.free_count, inactive: stats.inactive_count,
                           speculative: stats.speculative_count, purgeable: stats.purgeable_count,
                           pageSize: UInt64(pageSize)).availableBytes
    }

    /// Seconds since the last keyboard, mouse or trackpad input in this
    /// login session.
    public func idleSeconds() -> TimeInterval {
        // ~0 is "any input event", as documented for this call.
        let anyInput = CGEventType(rawValue: ~0)!
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: anyInput)
    }
}
