import Foundation
import Testing
@testable import FilmKit

/// Scans of nothing, of rubbish and of odd sizes. Any answer or error is fine, a crash is not.
@Suite struct NonsenseTests {
    @Test(arguments: [FilmKind.colour, .blackWhite, .slide]) func anyPicture(kind: FilmKind) throws {
        var dice = Dice(state: 5)
        for (w, h) in [(1, 1), (1, 400), (400, 1), (37, 25), (300, 450), (480, 600)] {
            let looks: [(Int, Int, Int) -> UInt16] = [
                { _, _, _ in 0 }, { _, _, _ in 65535 }, { _, _, _ in 30000 }, { x, _, _ in x % 2 == 0 ? 0 : 65535 },
                { _, y, _ in UInt16(y * 65535 / max(h, 1)) }, { x, y, c in UInt16(truncatingIfNeeded: x &* 7919 &+ y &* 104729 &+ c &* 31) },
            ]
            for look in looks {
                var values = [UInt16](repeating: 0, count: w * h * 3)
                for y in 0..<h { for x in 0..<w { for c in 0..<3 { values[(y * w + x) * 3 + c] = look(x, y, c) } } }
                let raw = RawScan(width: w, height: h, channels: 3, values: values)
                for dpi in [75.0, 100, 300] {
                    let film = FilmPreview(raw, dpi: dpi, kind: kind), base = (try? film.clearFilm()) ?? (try? film.thinnestFilm()) ?? film.empty
                    _ = try? film.clearFilm(x: .random(in: -10...300, using: &dice), y: .random(in: -10...300, using: &dice))
                    let roll = Roll(kind: kind, empty: film.empty, base: base)
                    for format in [nil] + FilmFormat.allCases.map(Optional.some) {
                        let found = film.frames(roll, wanted: format).frames, own = roll.measured(found.map(film.part))
                        for f in found.prefix(3) {
                            let scan = film.scan(of: f), small = scan.small(), crop = film.picture(in: scan, frame: f, dpi: dpi, roll: own)
                            let picture = own.leaned(to: small).developed(scan, own.points(small), crop: crop, as: UInt8.self)
                            #expect(picture.width > 0 && picture.height > 0)
                        }
                    }
                }
            }
        }
    }
}
