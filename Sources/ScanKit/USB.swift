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

    /// Says so whenever something is plugged in or out, and once at the start.
    public static func changes() -> AsyncStream<Void> {
        AsyncStream { stream in
            let watch = Watch { stream.yield() }
            stream.onTermination = { _ in watch.stop() }
        }
    }

    private final class Watch: @unchecked Sendable {  // nothing changes after init, and macOS allows ports on any thread
        private let port = IONotificationPortCreate(kIOMainPortDefault)
        let changed: @Sendable () -> Void

        init(_ changed: @escaping @Sendable () -> Void) {
            self.changed = changed
            IONotificationPortSetDispatchQueue(port, DispatchQueue(label: "usb"))
            let me = Unmanaged.passRetained(self).toOpaque()  // given back in stop()
            for kind in [kIOFirstMatchNotification, kIOTerminatedNotification] {
                var iterator: io_iterator_t = 0
                let heard: IOServiceMatchingCallback = { me, iterator in
                    while case let service = IOIteratorNext(iterator), service != 0 { IOObjectRelease(service) }  // the next message comes only when all are read
                    Unmanaged<Watch>.fromOpaque(me!).takeUnretainedValue().changed()
                }
                if IOServiceAddMatchingNotification(port, kind, IOServiceMatching("IOUSBHostDevice"), heard, me, &iterator) == KERN_SUCCESS { heard(me, iterator) }
            }
        }

        func stop() {
            IONotificationPortDestroy(port)
            Unmanaged.passUnretained(self).release()
        }
    }
}
