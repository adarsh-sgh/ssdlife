import Foundation
import IOKit

enum Counters {
    private enum Failure: LocalizedError {
        case boot, unavailable, multiple

        var errorDescription: String? {
            switch self {
            case .boot: return "Unable to identify the current macOS boot session."
            case .unavailable: return "Internal SSD write statistics are unavailable."
            case .multiple: return "Multiple internal SSDs detected. Monitoring is paused."
            }
        }
    }

    static func read() throws -> Reading {
        let boot = try bootSession()
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault,
                                           IOServiceMatching("IOBlockStorageDriver"),
                                           &iterator) == KERN_SUCCESS else {
            throw Failure.unavailable
        }
        defer { IOObjectRelease(iterator) }

        var disk: (id: UInt64, bytes: UInt64)?
        while case let driver = IOIteratorNext(iterator), driver != 0 {
            defer { IOObjectRelease(driver) }
            guard isInternalSSD(driver) else { continue }
            guard disk == nil else { throw Failure.multiple }

            // The registry ID follows this driver instance for the duration of
            // the boot. A driver reload must break counter continuity too.
            var id: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(driver, &id) == KERN_SUCCESS,
                  let bytes = property(driver, "Statistics")?["Bytes (Write)"] as? NSNumber
            else { throw Failure.unavailable }
            disk = (id, bytes.uint64Value)
        }
        guard IOIteratorIsValid(iterator) != 0, let disk else { throw Failure.unavailable }
        return Reading(boot: boot, device: String(disk.id), bytes: disk.bytes, swap: swapOuts())
    }

    private static func isInternalSSD(_ driver: io_registry_entry_t) -> Bool {
        var provider: io_registry_entry_t = 0
        guard IORegistryEntryGetParentEntry(driver, kIOServicePlane, &provider) == KERN_SUCCESS
        else { return false }
        defer { IOObjectRelease(provider) }

        // The built-in SD reader can also report "Internal", even with a removable card.
        guard IOObjectConformsTo(provider, "IOBlockStorageDevice") != 0,
              let link = property(provider, "Protocol Characteristics"),
              link["Physical Interconnect Location"] as? String == "Internal",
              link["Physical Interconnect"] as? String != "Secure Digital"
        else { return false }
        return property(provider, "Device Characteristics")?["Medium Type"] as? String == "Solid State"
    }

    private static func property(_ entry: io_registry_entry_t, _ key: String) -> [String: Any]? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?
            .takeRetainedValue() as? [String: Any]
    }

    private static func bootSession() throws -> String {
        var buffer = [CChar](repeating: 0, count: 64)
        var length = buffer.count
        guard sysctlbyname("kern.bootsessionuuid", &buffer, &length, nil, 0) == 0,
              let uuid = UUID(uuidString: String(cString: buffer)) else { throw Failure.boot }
        return uuid.uuidString
    }

    private static func swapOuts() -> UInt64? {
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        var stats = vm_statistics64_data_t()
        let capacity = MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        var count = mach_msg_type_number_t(capacity)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: capacity) {
                host_statistics64(host, HOST_VM_INFO64, $0, &count)
            }
        }
        return result == KERN_SUCCESS ? stats.swapouts : nil
    }
}
