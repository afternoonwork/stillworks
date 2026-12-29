import Foundation

/// How sure we are that a scanner works. In public the first two are "Tested", the next two "Supported", see docs/dev/decisions.md.
public enum Level: String, Codable, Sendable, Comparable {
    case tested       // by us, on the real scanner
    case confirmed    // by a user
    case expected     // SANE calls it working, nobody has tried it with Stillworks
    case limited      // SANE calls it basic or minimal, or another program than SANE drives it
    case unsupported  // never started, see Reason

    private var rank: Int { [.tested, .confirmed, .expected, .limited, .unsupported].firstIndex(of: self)! }
    public static func < (a: Level, b: Level) -> Bool { a.rank < b.rank }
}

public enum Reason: String, Codable, Sendable {
    case none = "", damage, untested, unsupported, noDriver
}

/// One entry of SANE's scanner data, made by Scripts/make_scanner_list.py.
public struct KnownScanner: Codable, Sendable, Equatable {
    public let vendor: UInt16
    public let product: UInt16
    public let names: [String]
    public let driver: String  // empty when unsupported
    public let level: Level
    public let reason: Reason
    public let film: Bool  // SANE's data mention film; the driver has the last word

    public static let all: [KnownScanner] = {
        let file = Files.resource("scanners", "json")
        return try! JSONDecoder().decode([KnownScanner].self, from: Data(contentsOf: file))  // part of the app, checked by the tests
    }()

    private static let byUSB = Dictionary(uniqueKeysWithValues: all.map { (USBNumber(vendor: $0.vendor, product: $0.product), $0) })

    /// One that works before one that does not, then one with a film light, then the one we are more sure of.
    static func better(_ a: KnownScanner, _ b: KnownScanner) -> Bool {
        func rank(_ s: KnownScanner) -> (Int, Int, Level) { (s.level == .unsupported ? 1 : 0, s.film ? 0 : 1, s.level) }
        return rank(a) < rank(b)
    }

    public static func find(_ usb: USBNumber) -> KnownScanner? { byUSB[usb] }
}

public struct USBNumber: Hashable, Sendable, CustomStringConvertible {
    public let vendor: UInt16
    public let product: UInt16
    public init(vendor: UInt16, product: UInt16) { self.vendor = vendor; self.product = product }
    public var description: String { String(format: "%04x:%04x", vendor, product) }
}
