import Foundation

/// What a scanner can do in one way of scanning, in our words, with the driver's own words kept for the command.
public struct Source: Sendable, Equatable, Codable {
    public enum Light: String, Sendable, Codable { case glass, film, infrared
        case wideFilm  // a second, larger film area with a lens of its own, for 8x10 inch sheets
    }

    public let light: Light
    public let arguments: [String]  // source, mode, depth and a straight brightness curve, in the order the driver needs
    public let resolutions: [Int]
    public let left: Double, top: Double  // mm, where the area begins
    public let width: Double, height: Double  // mm
    public let perMillimetre: Double  // the driver's units in one mm: 1, or dots for drivers that count in dots
    public let bits: Int  // 8 or 16, what we ask for; the file has the last word
    public let straight: Bool  // true if the driver is known to deliver light without a brightness curve

    public init(light: Light, arguments: [String], resolutions: [Int], left: Double, top: Double, width: Double, height: Double,
                perMillimetre: Double, bits: Int, straight: Bool) {
        (self.light, self.arguments, self.resolutions, self.left, self.top) = (light, arguments, resolutions, left, top)
        (self.width, self.height, self.perMillimetre, self.bits, self.straight) = (width, height, perMillimetre, bits, straight)
    }

    /// The smallest resolution that is at least this fine, or the finest there is.
    public func resolution(atLeast dpi: Int) -> Int { resolutions.first { $0 >= dpi } ?? resolutions.last ?? dpi }
}

public struct Abilities: Sendable, Equatable, Codable {
    public let sources: [Source]
    public let together: Bool  // infrared comes with the film's colours in one scan, and only so
    public init(sources: [Source], together: Bool = false) { (self.sources, self.together) = (sources, together) }
    public func source(_ light: Source.Light) -> Source? { sources.first { $0.light == light } }
}

/// The words the drivers use. Each rule comes from the driver's source code (SANE, see build_sane.sh), not from a real scanner,
/// except pixma, which was tried on the 8800F.
enum Words {
    static let filmOnly: Set<String> = ["coolscan2", "coolscan3", "pieusb"]

    /// These drivers use a brightness curve only for 8 bits.
    static let straightAt16: Set<String> = ["pixma", "genesys", "hp3900", "sm3840"]
    /// These use none at all.
    static let alwaysStraight: Set<String> = ["mustek_usb", "sm3600"]

    /// niash brightens with a gamma of 1.6 unless told otherwise. This is the usual 2.2, in 12 bits.
    static let niashCurve = "--gamma-table=" + [0, 4, 16, 64, 128, 256, 512, 1024, 2048, 3072, 4095]
        .map { "[\($0)]\(Int((255 * pow(Double($0) / 4095, 1 / 2.2)).rounded()))" }.joined(separator: "-")

    /// Several names for film, the plainest first: positive film is never turned into a picture by the driver.
    static let film = ["Transparency Unit", "Transparency Adapter", "Transparency", "TMA Slides"]
    static let wideFilm = ["TPU8x10"]
    static let infraredSource = ["Transparency Adapter Infrared"]
    static let glass = ["Flatbed", "Normal"]
    static let colour = ["48 bits color", "Color (48 bits)", "Color", "color", "16bit Color", "12bit Color"]  // the last two for the Dual IV, which has no other

    /// Settings that keep the driver from changing brightness or colours.
    static func untouched(_ options: [Option]) -> (arguments: [String], straight: Bool) {
        var out: [String] = [], straight = false
        func set(_ name: String, _ value: String) { out.append("--\(name)=\(value)") }
        if let gamma = options["gamma-correction"]?.words {
            if let one = gamma.first(where: { $0.contains("Gamma=1.0") }) ?? gamma.first(where: { $0 == "User defined" }) {
                set("gamma-correction", one)
                straight = true
            }
        }
        if options["color-correction"]?.words.contains("None") == true { set("color-correction", "None") }
        if options["film-type"]?.words.contains("Positive Film") == true { set("film-type", "Positive Film") }
        if case .range(let r, _)? = options["gamma-value"]?.values, r.contains(1) {
            set("gamma-value", "1")
            straight = true
        }
        // Nikon's film scanners and Minolta's Dual IV focus only when asked, and are blurred otherwise. Epson's flatbeds have a setting of the same name, but no "focus"
        if options["autofocus"]?.values == .flag {
            if options["focus-on-centre"]?.values == .flag { set("focus-on-centre", "yes"); set("autofocus", "yes") } else if options["focus"] != nil { set("autofocus", "yes") }
        }
        for name in ["negative", "invert", "srgb", "clean-image"] where options[name]?.values == .flag { set(name, "no") }
        return (out, straight)
    }
}
