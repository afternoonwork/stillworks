import Foundation
import ImageIO
import Testing
@testable import FilmKit

@Suite struct ColourTests {
    let colour = Roll(kind: .colour, empty: DrawnFilm.empty, base: DrawnFilm.base)

    func scan(_ kind: FilmKind, blue: Float = 1) -> RawScan {
        var film = DrawnFilm(kind, width: 60, height: 60)
        film.picture(0, 0, 60, 60)
        for i in stride(from: 2, to: film.raw.values.count, by: 3) { film.raw.values[i] = UInt16(Float(film.raw.values[i]) * blue) }
        return film.raw
    }

    @Test func shares() {
        #expect(percentiles([4, 1, 3, 2], [0, 0.5, 1]) == [1, 2.5, 4])
        #expect(percentiles([], [0.5]) == [0])
    }

    @Test(arguments: [FilmKind.colour, .blackWhite, .slide]) func aPictureUsesTheWholeRange(_ kind: FilmKind) {
        let raw = scan(kind), small = raw.small()
        var roll = Roll(kind: kind, empty: DrawnFilm.empty, base: kind == .colour ? DrawnFilm.base : DrawnFilm.clearBlackWhite).measured([small])
        roll = roll.leaned(to: small)
        let out: Raster<UInt8> = roll.developed(raw, roll.points(small), as: UInt8.self)
        #expect(out.channels == (kind == .blackWhite ? 1 : 3))
        #expect(out.values.min()! < 40 && out.values.max()! > 190)
    }

    @Test func aNegativeIsTurnedAround() {
        let dark = RawScan(width: 1, height: 1, channels: 3, values: [5000, 2000, 1200]), light = RawScan(width: 1, height: 1, channels: 3, values: [24000, 11000, 6500])
        let a: Raster<UInt8> = colour.developed(dark, Points(), as: UInt8.self), b: Raster<UInt8> = colour.developed(light, Points(), as: UInt8.self)
        #expect(zip(a.values, b.values).allSatisfy { $0 > $1 })
    }

    @Test func eachControlDoesWhatItSays() {
        let raw = scan(.colour), small = raw.small(), roll = colour.measured([small]), p = roll.points(small)
        func mean(_ change: (inout Look) -> Void) -> [Double] {
            var look = Look()
            change(&look)
            let v = roll.developed(raw, p, look: look, as: UInt8.self).values
            return (0..<3).map { c in stride(from: c, to: v.count, by: 3).reduce(0) { $0 + Double(v[$1]) } / Double(v.count / 3) }
        }
        let same = mean { _ in }, light = mean { $0.exposure = 0.5 }, warm = mean { $0.temperature = 0.5 }, pink = mean { $0.tint = 0.5 }
        let shadows = mean { $0.shadows = 0.5 }, highlights = mean { $0.highlights = 0.5 }
        #expect(zip(light, same).allSatisfy { $0 > $1 + 5 } && zip(highlights, same).allSatisfy { $0 > $1 } && zip(shadows, same).allSatisfy { $0 > $1 })
        #expect(warm[0] > same[0] + 5 && warm[2] < same[2] - 5 && abs(warm[1] - same[1]) < 0.01)
        #expect(pink[1] < same[1] - 5 && pink[0] > same[0] && pink[2] > same[2])
    }

    @Test func thePickedSpotTurnsGrey() {
        let raw = RawScan(width: 4, height: 4, channels: 3, values: (0..<16).flatMap { _ in [9000, 5000, 3300] as [UInt16] })
        let (temperature, tint) = colour.neutral(raw.smaller(1), Points())
        var look = Look()
        (look.temperature, look.tint) = (temperature, tint)
        let v = colour.developed(raw, Points(), look: look, as: UInt16.self).values
        #expect(abs(Int(v[0]) - Int(v[1])) < 40 && abs(Int(v[1]) - Int(v[2])) < 40)
    }

    @Test func turningAndMirroring() {
        let raw = RawScan(width: 3, height: 2, channels: 3, values: (0..<6).flatMap { [UInt16](repeating: UInt16(500 + 5000 * $0), count: 3) })
        let slide = Roll(kind: .slide, empty: [57000, 57000, 57000], base: [])
        func rows(_ turns: Int, _ mirrored: Bool = false) -> [[Int]] {
            var look = Look()
            (look.turns, look.mirrored) = (turns, mirrored)
            let flat = slide.developed(raw, Points(), as: UInt16.self).values, out = slide.developed(raw, Points(), look: look, as: UInt16.self)
            return (0..<out.height).map { y in (0..<out.width).map { x in flat.firstIndex(of: out[x, y])! / 3 } }
        }
        #expect(rows(0) == [[0, 1, 2], [3, 4, 5]])
        #expect(rows(1) == [[3, 0], [4, 1], [5, 2]])
        #expect(rows(2) == [[5, 4, 3], [2, 1, 0]])
        #expect(rows(3) == [[2, 5], [1, 4], [0, 3]])
        #expect(rows(-1) == rows(3) && rows(5) == rows(1))
        #expect(rows(0, true) == [[2, 1, 0], [5, 4, 3]])
        #expect(rows(1, true) == [[5, 2], [4, 1], [3, 0]])  // mirrored first, then turned
    }

    @Test func placesInTheScanAndOnTheScreen() {
        let crop = Crop(left: 0.1, top: 0.2, right: 0.6, bottom: 0.9)
        for turns in -1...4 { for mirrored in [false, true] {
            var look = Look()
            (look.turns, look.mirrored) = (turns, mirrored)
            let a = crop.inScan(0.3, 0.8, look), b = crop.shown(a.x, a.y, look)
            #expect(abs(b.x - 0.3) < 1e-9 && abs(b.y - 0.8) < 1e-9)
            // the same pixel as in the developed picture
            let raw = RawScan(width: 30, height: 20, channels: 3, values: (0..<600).flatMap { [UInt16](repeating: UInt16(500 + 60 * $0), count: 3) })
            let slide = Roll(kind: .slide, empty: [57000, 57000, 57000], base: []), out = slide.developed(raw, Points(), look: look, as: UInt16.self)
            let flat = slide.developed(raw, Points(), as: UInt16.self), p = Crop().inScan((4 + 0.5) / Double(out.width), (7 + 0.5) / Double(out.height), look)
            #expect(out[4, 7] == flat[Int(p.x * 30), Int(p.y * 20)])
        } }
    }

    @Test func aBlueFrameGetsLessBlue() {
        let roll = colour.measured([scan(.colour).small()]), blue = scan(.colour, blue: 0.75).small()  // less light through blue means more blue in the picture
        let off = roll.points(blue, haze: 0).power, some = roll.points(blue, haze: 0.5).power, all = roll.points(blue, haze: 1).power
        #expect(off[0] == off[2] && some[2] > off[2] && all[2] > some[2])
    }

    @Test func oneFrameLeansOnlyPartly() {
        let roll = colour.measured([scan(.colour).small()]), other = roll.leaned(to: scan(.colour, blue: 0.7).small())
        #expect(other.low[2] > roll.low[2] && other.low[2] < roll.low[2] + 0.15)
        #expect(abs(roll.leaned(to: scan(.colour).small()).low[2] - roll.low[2]) < 0.01)
    }

    @Test func aFlatFrameDoesNotBreak() {
        let raw = RawScan(width: 40, height: 40, channels: 3, values: (0..<1600).flatMap { _ in [27000, 12000, 7000] as [UInt16] }), small = raw.small()
        let roll = colour.measured([small]).leaned(to: small), p = roll.points(small)
        #expect(p.white > p.black && p.power.allSatisfy(\.isFinite))
        #expect(colour.measured([]) == colour)
    }

    @Test func unevenLightIsTakenOut() {
        let map = LightMap(step: 10, width: 3, height: 3, values: [0.8, 0.9, 1, 0.8, 0.9, 1, 0.8, 0.9, 1])
        let raw = RawScan(width: 30, height: 30, channels: 3, values: [UInt16](repeating: 18000, count: 2700)), out = map.evened(raw, x: 0, y: 0, dpi: 25.4)
        #expect(out[0, 0] == 22500 && out[29, 29] == 18000 && out[15, 3] < 20100 && out[15, 3] > 19700)
        #expect(map.evened(raw, x: 500, y: -500, dpi: 25.4)[0, 0] == 18000)  // outside the map its edge counts
    }
}

@Suite struct FileTests {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) }

    @Test func finishedPicturesNameTheirColours() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        for (channels, profile) in [(3, "sRGB IEC61966-2.1"), (1, "Generic Gray Gamma 2.2 Profile")] { for type in ["jpg", "tif"] {
            let url = folder.appendingPathComponent("\(channels).\(type)")
            try Raster<UInt8>(width: 40, height: 30, channels: channels, values: [UInt8](repeating: 90, count: 1200 * channels)).write(url, dpi: 1200)
            if type == "jpg" { #expect(try Data(contentsOf: url).range(of: Data("ICC_PROFILE".utf8)) != nil) }  // ImageIO also reports a profile that is not there
            let image = try #require(CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCreateImageAtIndex($0, 0, nil) })
            let info = CGImageSourceCreateWithURL(url as CFURL, nil).flatMap { CGImageSourceCopyPropertiesAtIndex($0, 0, nil) } as? [CFString: Any]
            #expect(image.width == 40 && info?[kCGImagePropertyProfileName] as? String == profile && info?[kCGImagePropertyDPIWidth] as? Double == 1200)
        } }
    }

    @Test func rawScansSurviveUnchanged() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        var dice = Dice(state: 3)
        let raw = RawScan(width: 31, height: 17, channels: 3, values: (0..<31 * 17 * 3).map { _ in UInt16.random(in: 0...65535, using: &dice) }), url = folder.appendingPathComponent("a.tif")
        try raw.write(url, dpi: 2400, raw: true)
        let (back, dpi) = try RawScan.read(url)
        #expect(back.values == raw.values && back.width == 31 && abs(dpi - 2400) < 0.01)
        #expect(throws: FilmError.exists) { try raw.write(url, dpi: 300) }
        #expect(try RawScan.read(url).scan.values == raw.values)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["a.tif"])
        #expect(throws: FilmError.unreadable) { try RawScan.read(folder.appendingPathComponent("none.tif")) }
    }

    @Test func picturesCarryTheirProfile() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        for (channels, name) in [(1, "Gamma 2.2"), (3, "sRGB")] { for type in ["jpg", "tif"] {
            let url = folder.appendingPathComponent("\(channels).\(type)")
            try Raster<UInt8>(width: 8, height: 4, channels: channels, values: [UInt8](repeating: 128, count: 32 * channels)).write(url, dpi: 2400)
            let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil)), info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
            let profile = info?[kCGImagePropertyProfileName] as? String ?? "none"
            #expect(profile.contains(name), "\(url.lastPathComponent) has \(profile)")
            #expect(info?[kCGImagePropertyDPIWidth] as? Double == 2400)
        } }
    }

    @Test func eightBitScansAreStretched() throws {
        defer { try? FileManager.default.removeItem(at: folder) }
        let url = folder.appendingPathComponent("8.tif")
        try Raster<UInt8>(width: 2, height: 1, channels: 3, values: [0, 1, 2, 100, 200, 255]).write(url, dpi: 300)
        #expect(try RawScan.read(url).scan.values == [0, 257, 514, 25700, 51400, 65535])
    }
}

@Suite struct DustTests {
    /// A picture with hairs and specks, and the infrared scan that shows only them, a little larger and moved.
    func scans(stretch: Double = 1.007, dust: Int = 140, k: Int = 1) -> (clean: RawScan, dusty: RawScan, infrared: RawScan) {
        var film = DrawnFilm(.colour, dpi: 600 * Double(k), width: 24, height: 36), dice = Dice(state: 9)
        film.picture(0, 0, 24, 36)
        let clean = film.raw, w = clean.width, h = clean.height
        var dusty = clean, infrared = RawScan(width: w, height: h, channels: 3, values: (0..<w * h * 3).map { _ in UInt16.random(in: 45000...45400, using: &dice) })
        for _ in 0..<dust {
            var x = Double.random(in: 20..<Double(w - 20), using: &dice), y = Double.random(in: 20..<Double(h - 20), using: &dice), turn = Double.random(in: 0..<6, using: &dice)
            for _ in 0..<Int.random(in: 3..<40, using: &dice) {
                x += cos(turn); y += sin(turn); turn += Double.random(in: -0.3..<0.3, using: &dice)
                for j in 0...1 { for i in 0...1 {
                    let px = Int(x) + i, py = Int(y) + j, ix = Int((x - Double(w) / 2) * stretch + Double(w) / 2 + 4.3) + i, iy = Int(y - 3.2) + j
                    if px >= 0, py >= 0, px < w, py < h { for c in 0..<3 { dusty[px, py, c] = clean[px, py, c] / 2 } }
                    if ix >= 0, iy >= 0, ix < w, iy < h { for c in 0..<3 { infrared[ix, iy, c] = 20000 } }
                } }
            }
        }
        return (clean, dusty, infrared)
    }

    @Test(arguments: [0.996, 1.0, 1.007]) func dustIsFoundWithoutKnowingTheStretch(_ stretch: Double) throws {
        let (clean, dusty, infrared) = scans(stretch: stretch), before = dusty.values
        let out = try Dust(cleaning: dusty, infrared: infrared, dpi: 600, infraredDpi: 600)
        func wrong(_ a: RawScan) -> Int {
            var count = 0
            for y in 15..<a.height - 15 { for x in 15..<a.width - 15 where abs(Float(a[x, y, 1]) / Float(clean[x, y, 1]) - 1) > 0.2 { count += 1 } }
            return count
        }
        #expect(wrong(dusty) > 2000 && Double(wrong(out.scan)) < 0.08 * Double(wrong(dusty)), "\(wrong(out.scan)) of \(wrong(dusty)) left")
        #expect(out.quality > 0.6 && out.share > 0.004 && out.share < 0.08)
        #expect(dusty.values == before)
        let changed = zip(out.scan.values, before).count { $0 != $1 }
        #expect(Double(changed) / Double(before.count) < out.share * 1.05)
    }

    /// Large specks still cover themselves when moved a little, so the places beside the right one fit well too.
    @Test func largeSpecksDoNotHideAGoodMatch() throws {
        var (_, dusty, infrared) = scans(stretch: 1, dust: 0)
        for (left, top) in [(150, 200), (380, 600)] { for y in top..<top + 8 { for x in left..<left + 40 { for c in 0..<3 {
            dusty[x, y, c] /= 2
            infrared[x + 4, y - 3, c] = 20000
        } } } }
        #expect(try Dust(cleaning: dusty, infrared: infrared, dpi: 600, infraredDpi: 600).quality > 0.7)
    }

    /// Black and white film scanned as colour film: the picture itself shows in infrared and must not be taken for dust.
    @Test func silverIsNotDust() {
        let s = scans()
        #expect(throws: FilmError.silver) { try Dust(cleaning: s.dusty, infrared: s.dusty, dpi: 600, infraredDpi: 600) }
    }

    @Test func aStrangeInfraredScanIsRefused() {
        let one = scans(), other = scans(dust: 150)
        #expect(throws: FilmError.noMatch) { try Dust(cleaning: one.dusty, infrared: RawScan(width: one.dusty.width, height: one.dusty.height, channels: 3, values: other.infrared.values.reversed()), dpi: 600, infraredDpi: 600) }
        #expect(throws: FilmError.tooLittleDust) { let s = scans(dust: 0); return try Dust(cleaning: s.dusty, infrared: s.infrared, dpi: 600, infraredDpi: 600) }
        #expect(throws: FilmError.resolution) { try Dust(cleaning: one.dusty, infrared: one.infrared, dpi: 1000, infraredDpi: 600) }
        #expect(throws: FilmError.resolution) { try Dust(cleaning: one.dusty, infrared: one.infrared, dpi: 300, infraredDpi: 300) }
    }
}
