import Foundation
@testable import FilmKit

/// The same numbers in every run.
struct Dice: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// A film area with a holder and film in it, drawn in mm. No real scan may be in this repository.
struct DrawnFilm {
    static let empty: [Float] = [57000, 56000, 56500], base: [Float] = [27000, 12000, 7000], clearBlackWhite: [Float] = [25000, 25000, 28000]
    let kind: FilmKind, dpi: Double
    var raw: RawScan
    private var dice = Dice(state: 1)

    init(_ kind: FilmKind, dpi: Double = 100, width: Double = 216, height: Double = 260, lit: Bool = false) {
        (self.kind, self.dpi) = (kind, dpi)
        let w = Int(width * dpi / 25.4), h = Int(height * dpi / 25.4)
        raw = RawScan(width: w, height: h, channels: 3, values: [UInt16](repeating: 280, count: w * h * 3))
        fill(0, 0, width, lit ? height : 8) { _, _, c in Self.empty[c] }  // where the scanner measures its lamp
    }

    var clear: [Float] { kind == .colour ? Self.base : Self.clearBlackWhite }

    mutating func fill(_ x: Double, _ y: Double, _ width: Double, _ height: Double, _ value: (Double, Double, Int) -> Float) {
        let mm = dpi / 25.4
        for j in max(Int(y * mm), 0)..<min(Int((y + height) * mm), raw.height) { for i in max(Int(x * mm), 0)..<min(Int((x + width) * mm), raw.width) {
            for c in 0..<3 { raw[i, j, c] = UInt16(min(max(value(Double(i) / mm - x, Double(j) / mm - y, c) * Float.random(in: 0.99...1.01, using: &dice), 0), 65535)) }
        } }
    }

    mutating func opening(_ x: Double, _ y: Double, _ width: Double, _ height: Double) { fill(x, y, width, height) { Self.empty[$2] } }

    mutating func film(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        let clear = clear, kind = kind
        fill(x, y, width, height) { kind == .slide ? 200 : clear[$2] }
    }

    mutating func picture(_ x: Double, _ y: Double, _ width: Double, _ height: Double) {
        let clear = clear, kind = kind
        fill(x, y, width, height) { px, py, c in
            let light = 0.5 + 0.3 * sin(px / 4 + Double(c)) * cos(py / 5) + 0.1 * sin(px * 1.7) * sin(py * 1.3)  // from 0.1 to 0.9
            return kind == .slide ? Self.empty[c] * Float(0.6 * light * light + 0.01) : clear[c] * Float(pow(10, -1.2 * light - 0.15))
        }
    }

    func preview(measured: [Float]? = nil) -> FilmPreview { FilmPreview(raw, dpi: dpi, kind: kind, empty: measured) }

    func found(_ wanted: FilmFormat? = nil) throws -> FilmPreview.Found {
        let p = preview()
        return p.frames(Roll(kind: kind, empty: p.empty, base: kind == .slide ? p.empty : try p.clearFilm()), wanted: wanted)
    }
}
