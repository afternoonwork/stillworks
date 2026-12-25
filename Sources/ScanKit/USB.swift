import Foundation
import IOKit

/// What macOS says is plugged in. Reading this list does not touch the scanner.
public enum USB {
    public struct Device: Sendable, Equatable {
        public let number: USBNumber
        public let name: String
    }

    public static func devices() -> [Device] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS else { return [] }
        defer { IOObjectRelease(iterator) }
        var found: [Device] = []
        while case let service = IOIteratorNext(iterator), service != 0 {
            defer { IOObjectRelease(service) }
            func value(_ key: String) -> Any? { IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue() }
            guard let vendor = value("idVendor") as? Int, let product = value("idProduct") as? Int else { continue }
            found.append(Device(number: USBNumber(vendor: UInt16(truncatingIfNeeded: vendor), product: UInt16(truncatingIfNeeded: product)),
                                name: value("USB Product Name") as? String ?? ""))
        }
        return found
    }

    /// Scanners that are plugged in and in our list, the best supported first.
    public static func scanners() -> [KnownScanner] {
        devices().compactMap { KnownScanner.find($0.number) }.sorted { ($0.level, $0.film ? 0 : 1) < ($1.level, $1.film ? 0 : 1) }
    }
}
