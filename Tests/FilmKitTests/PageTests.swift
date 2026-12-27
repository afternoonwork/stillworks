import Testing
@testable import FilmKit

@Suite struct PageTests {
    static let whole = Frame(x: 0, y: 0, width: 216, height: 297)

    /// The glass with a lid of this brightness, darker towards the right and with a black end, and perhaps a printed page on it.
    static func glass(lid: Float, page: Frame?, paper: Float = 56000) -> FilmPreview {
        var film = DrawnFilm(.document, width: 216, height: 297)
        film.fill(0, 0, 216, 297) { x, _, _ in lid * Float(1 - 0.3 * x / 216) }
        film.fill(209, 0, 7, 297) { _, _, _ in 800 }
        if let p = page {
            film.fill(p.x - 0.5, p.y - 0.5, p.width + 1, p.height + 1) { _, _, _ in lid * 0.6 }  // the shadow around paper
            film.fill(p.x, p.y, p.width, p.height) { x, y, c in
                let text = x > 15 && x < p.width - 15 && y > 15 && y < p.height - 60 && y.truncatingRemainder(dividingBy: 6) < 3 && x.truncatingRemainder(dividingBy: 9) < 7
                return text ? 5000 : y > p.height - 50 && y < p.height - 20 && x > 20 && x < 70 ? [40000, 12000, 9000][c] : paper
            }
        }
        return film.preview()
    }
    static func found(_ p: FilmPreview) -> Frame { p.frames(Roll(kind: .document, empty: p.empty, base: p.empty)).frames[0] }

    @Test(arguments: [Float(1500), 25000, 52000], [Frame(x: 0, y: 0, width: 148, height: 210), Frame(x: 40, y: 60, width: 100, height: 150), Frame(x: 0, y: 0, width: 105, height: 40)])
    func aPageIsFoundOnAnyLid(lid: Float, page: Frame) {
        let f = Self.found(Self.glass(lid: lid, page: page))
        for (got, should) in [(f.x, page.x), (f.y, page.y), (f.x + f.width, page.x + page.width), (f.y + f.height, page.y + page.height)] {
            #expect(abs(got - should) < 2.5, "\(f)")
        }
        #expect(f.x <= page.x && f.y <= page.y && f.x + f.width >= page.x + page.width && f.y + f.height >= page.y + page.height, "cuts into the page: \(f)")
    }

    @Test func withoutEdgesItIsTheWholeGlass() {
        var letter = DrawnFilm(.document, width: 216, height: 297)
        letter.fill(0, 0, 216, 297) { x, _, _ in x < 210 ? 56000 : 25000 }
        letter.fill(25, 45, 70, 25) { _, y, _ in y.truncatingRemainder(dividingBy: 5) < 3 ? 20000 : 56000 }  // address
        letter.fill(25, 100, 160, 70) { x, y, _ in y.truncatingRemainder(dividingBy: 5) < 3 && (y < 30 || y > 38) && (y < 62 || x < 60) ? 20000 : 56000 }
        for p in [letter.preview(), Self.glass(lid: 52000, page: nil), Self.glass(lid: 25000, page: Frame(x: 0, y: 0, width: 210, height: 297))] {
            let f = Self.found(p)
            #expect(f.x == 0 && f.y == 0 && abs(f.width - 216) < 0.5 && abs(f.height - 297) < 0.5, "\(f)")
        }
    }

    @Test func aScanThatIsAlreadyBrightStaysAsItIs() {
        let raw = RawScan(width: 1, height: 1, channels: 3, values: [30000, 30000, 30000])
        var roll = Roll(kind: .document, empty: [1, 1, 1], base: [1, 1, 1])
        #expect(roll.developed(raw, Points(), as: UInt8.self).values[0] > 170)
        roll.curved = true
        #expect(roll.developed(raw, Points(), as: UInt8.self).values[0] == 117 && raw.onLightTable(curved: true).values[0] == 117)
    }
}
