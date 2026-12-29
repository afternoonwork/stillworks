import Testing
@testable import FilmKit

/// Each drawn picture must lie inside its frame, with at most this much around it in mm.
func expect(_ found: FilmPreview.Found, _ x: Double, _ width: Double, _ pictures: [(top: Double, height: Double)], spare: Double = 1.9, _ here: SourceLocation = #_sourceLocation) {
    let frames = found.frames.filter { abs($0.x + $0.width / 2 - x - width / 2) < 2 }
    #expect(frames.count == pictures.count, "\(frames)", sourceLocation: here)
    for (f, p) in zip(frames, pictures) {
        #expect(f.y < p.top + 0.3 && f.y > p.top - spare && f.y + f.height > p.top + p.height - 0.3 && f.y + f.height < p.top + p.height + spare, "\(f) for \(p)", sourceLocation: here)
        #expect(abs(f.width - width) < 1.6, sourceLocation: here)
    }
}

@Suite struct FramesTests {
    @Test(arguments: [FilmKind.colour, .blackWhite, .slide], [100.0, 150, 200]) func strips(_ kind: FilmKind, dpi: Double) throws {
        var film = DrawnFilm(kind, dpi: dpi)
        film.opening(40, 22, 24.6, 226)
        film.opening(80, 22, 24.6, 226)
        film.film(40, 22, 24.6, 155)
        film.film(80, 22, 24.6, 116)
        let first = (0..<4).map { (top: 23.0 + 38 * Double($0), height: 36.0) }, second = (0..<3).map { (top: 24.5 + 38 * Double($0), height: 36.0) }
        for p in first { film.picture(40, p.top, 24.6, 36) }
        for p in second { film.picture(80, p.top, 24.6, 36) }
        let found = try film.found()
        #expect(found.format == .small && !found.hidden)
        expect(found, 40, 24.6, first)
        expect(found, 80, 24.6, second)
    }

    @Test func aHolderWithBars() throws {  // three openings above each other, as in many Epson holders
        var film = DrawnFilm(.colour), all: [(top: Double, height: Double)] = []
        for i in 0..<3 {
            let y = 20 + 80 * Double(i)
            film.film(60, y, 24, 76)
            for p in [y + 1, y + 39] { film.picture(60, p, 24, 36); all.append((p, 36)) }
        }
        #expect(film.preview().openings.count == 3)
        expect(try film.found(), 60, 24, all)
    }

    /// Film scanners look at one picture after the other. Their driver program lays them one below the other with dark bars between them.
    @Test(arguments: [FilmKind.colour, .blackWhite, .slide], [290.0, 400]) func aStripInPieces(_ kind: FilmKind, dpi: Double) throws {
        let piece = 37.84, bar = 5.0
        var film = DrawnFilm(kind, dpi: dpi, width: 25.06, height: 6 * (piece + bar) - bar), all: [(top: Double, height: Double)] = []
        film.fill(0, 0, 26, 8) { _, _, _ in 0 }
        for i in 0..<6 {
            let y = Double(i) * (piece + bar), top = y + [0.9, 0.4, 1.5, 0.9, 0.1, 1.7][i]
            film.film(0, y, 25.06, piece)
            film.picture(0.5, top, 24, 36)
            all.append((top, 36))
        }
        let p = film.preview(), base = kind == .slide ? p.empty : try p.thinnestFilm()
        #expect(p.inPieces && !p.single)
        #expect(kind == .slide || zip(base, film.clear).allSatisfy { abs($0 / $1 - 1) < 0.05 })
        let found = p.frames(Roll(kind: kind, empty: p.empty, base: base))
        #expect(found.format == .small)
        expect(found, 0.5, 24, all, spare: piece - 36 + 0.4)  // the whole piece
    }

    @Test func bareFilmOnTheGlass() throws {  // without a holder the sprocket holes show and all around is light
        var film = DrawnFilm(.colour, lit: true)
        film.film(60, 40, 35, 155)
        for i in 0..<32 { let y = 41 + 4.75 * Double(i); film.opening(62, y, 2.8, 2); film.opening(90.2, y, 2.8, 2) }
        let pictures = (0..<4).map { (top: 41.0 + 38 * Double($0), height: 36.0) }
        for p in pictures { film.picture(65.5, p.top, 24, 36) }
        expect(try film.found(), 65.2, 24.6, pictures)
    }

    @Test func mountedSlides() throws {
        var film = DrawnFilm(.slide)
        let upright = [30.0, 85, 140], lying = [30.0, 85]
        for y in upright { film.picture(40, y, 24, 36) }
        for y in lying { film.picture(100, y, 36, 24) }
        let found = try film.found()
        expect(found, 40, 24, upright.map { ($0, 36) })
        expect(found, 100, 36, lying.map { ($0, 24) })
    }

    @Test(arguments: [(FilmFormat.f645, 41.5, 4), (.f66, 56, 3), (.f67, 69.5, 3), (.f69, 84, 2), (.f612, 112, 1)]) func mediumFormat(_ format: FilmFormat, length: Double, count: Int) throws {
        var film = DrawnFilm(.colour)
        film.opening(60, 25, 56.8, 220)
        let pictures = (0..<count).map { (top: 29 + (length + 4.3) * Double($0), height: length) }
        film.film(60, 25, 56.8, pictures.last!.top + length + 5 - 25)
        for p in pictures { film.picture(60, p.top, 56.8, length) }
        let found = try film.found()
        #expect(found.format == format && !found.hidden)
        expect(found, 60, 56.8, pictures)
    }

    @Test(arguments: [FilmKind.colour, .slide]) func sheets(_ kind: FilmKind) throws {
        var film = DrawnFilm(kind)
        for x in [5.0, 108] {
            film.film(x, 25, 96, 121)
            film.picture(x + 3, 28, 90, 115)
        }
        let p = film.preview(), roll = Roll(kind: kind, empty: p.empty, base: kind == .slide ? p.empty : DrawnFilm.base)
        let found = p.frames(roll, wanted: .sheet45)
        #expect(found.format == .sheet45 && found.frames.count == 2)
        for (f, x) in zip(found.frames, [5.0, 108]) {  // the whole sheet; a slide's border is as black as the holder, so there at least the picture
            let border = kind == .slide ? 3.0 : 0
            #expect(abs(f.x + 0.5 - x - border) < 0.6 && abs(f.width - 97 + 2 * border) < 1 && abs(f.y - 24.5 - border) < 0.6 && abs(f.height - 122 + 2 * border) < 1.2)
        }

        let f = try #require(found.frames.first), c = p.picture(in: p.scan(of: f), frame: f, dpi: film.dpi, roll: roll)
        #expect(c.left < 0.03 && c.top < 0.03 && c.right > 0.97 && c.bottom > 0.97)  // only the holder goes
    }

    @Test func aSheetOverTheWholeArea() throws {
        var film = DrawnFilm(.colour, width: 203, height: 254)
        film.film(0, 0, 203, 254)
        film.picture(5, 5, 193, 244)
        let p = film.preview(), roll = Roll(kind: .colour, empty: p.empty, base: try p.clearFilm(x: 2, y: 100))
        let f = try #require(p.frames(roll, wanted: .sheet810).frames.first)
        #expect(abs(f.width - 203) < 0.5 && abs(f.height - 254) < 0.5)
        #expect(p.picture(in: p.raw, frame: f, dpi: film.dpi, roll: roll) == Crop())
    }

    @Test func aGapWithALightLeak() throws {  // a leak darkens half of each gap on the negative, the pictures must still not be joined
        var film = DrawnFilm(.colour, dpi: 150)
        film.film(60, 25, 56.8, 186)
        let tops = [28.0, 88, 148]
        for y in tops { film.picture(60, y, 56.8, 56) }
        for y in tops.dropLast() { film.fill(60, y + 56, 20, 4) { DrawnFilm.base[$2] * (0.4 + Float($0) / 50) } }
        let found = try film.found()
        #expect(found.format == .f66)
        expect(found, 60, 56.8, tops.map { ($0, 56) })
    }

    @Test func aPictureUnderTheHolder() throws {
        var film = DrawnFilm(.colour)
        film.film(60, 25, 56.8, 130)
        film.picture(60, 25, 56.8, 40)
        film.picture(60, 69, 56.8, 56)
        #expect(try film.found(.f66).hidden)
    }

    @Test func halfFramesOnRequest() throws {
        var film = DrawnFilm(.colour, dpi: 200)
        film.film(40, 22, 24.6, 96)
        let pictures = (0..<5).map { (top: 23.0 + 19 * Double($0), height: 17.8) }
        for p in pictures { film.picture(40, p.top, 24.6, 17.8) }
        let found = try film.found(.half)
        #expect(found.format == .half)
        expect(found, 40, 24.6, pictures, spare: 2.2)
    }

    @Test func blankFilmHasNoFrames() throws {
        var film = DrawnFilm(.colour)
        film.film(40, 22, 24.6, 155)
        #expect(try film.found().frames.isEmpty)
        #expect(DrawnFilm(.colour).preview().openings.isEmpty)
        #expect(throws: FilmError.noClearFilm) { try DrawnFilm(.colour).preview().clearFilm() }
    }

    @Test func clearFilmIsFoundAndPicked() throws {
        var film = DrawnFilm(.colour)
        film.opening(40, 22, 24.6, 226)
        film.film(40, 22, 24.6, 80)
        for y in [23.0, 61] { film.picture(40, y, 24.6, 36) }
        let p = film.preview(), found = try p.clearFilm()
        for c in 0..<3 {
            #expect(abs(p.empty[c] / DrawnFilm.empty[c] - 1) < 0.01)
            #expect(abs(found[c] / DrawnFilm.base[c] - 1) < 0.02)
        }
        #expect(abs(try p.clearFilm(x: 50, y: 60)[0] / DrawnFilm.base[0] - 1) < 0.02)
        #expect(throws: FilmError.partOfPicture) { try p.clearFilm(x: 50, y: 40) }
        #expect(throws: FilmError.notClearFilm) { try p.clearFilm(x: 50, y: 200) }
        #expect(throws: FilmError.notClearFilm) { try p.clearFilm(x: 5, y: 100) }
        #expect(throws: FilmError.notClearFilm) { try p.clearFilm(x: 500, y: -20) }
    }

    @Test(arguments: [FilmKind.colour, .slide]) func theCropLeavesOutTheHolder(_ kind: FilmKind) throws {
        var film = DrawnFilm(kind)
        film.film(40, 22, 24.6, 80)
        for y in [23.0, 61] { film.picture(40.3, y, 24, 36) }
        let p = film.preview(), roll = Roll(kind: kind, empty: p.empty, base: kind == .slide ? p.empty : try p.clearFilm())
        var one = DrawnFilm(kind, dpi: 300, width: 26, height: 38.6)
        one.fill(0, 0, 26, 38.6) { _, _, _ in 280 }
        one.film(0.7, 0, 24.6, 38.6)
        one.picture(1, 1.3, 24, 36)
        let c = p.picture(in: one.raw, frame: Frame(x: 39.3, y: 59.7, width: 26, height: 38.6), dpi: 300, roll: roll)
        #expect(c.left * 26 > 0.9 && c.left * 26 < 1.8 && c.right * 26 > 24.2 && c.right * 26 < 25.1)
        #expect(c.top * 38.6 > 1.2 && c.top * 38.6 < 2.1 && c.bottom * 38.6 > 36.5 && c.bottom * 38.6 < 37.4)
    }

    @Test func aNightSlideKeepsItsBlackParts() throws {
        var film = DrawnFilm(.slide)
        film.film(40, 22, 24.6, 80)
        film.picture(40.3, 23, 24, 36)
        let p = film.preview(), roll = Roll(kind: .slide, empty: p.empty, base: p.empty)
        var one = DrawnFilm(.slide, dpi: 300, width: 24.6, height: 38.6)
        one.film(0, 0, 24.6, 38.6)
        one.picture(4, 6, 14, 26)  // only the middle has light
        let c = p.picture(in: one.raw, frame: Frame(x: 40, y: 21.7, width: 24.6, height: 38.6), dpi: 300, roll: roll)
        #expect((c.right - c.left) * 24.6 > 23 && (c.bottom - c.top) * 38.6 > 34.7)
    }
}
