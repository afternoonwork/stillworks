import FilmKit
import Foundation
import ScanKit
import Testing
@testable import RollKit

/// A strip of four pictures in a holder with dust on it, at 300 dpi. Drawn, because no real scan may be in this repository.
enum Sample {
    static let dpi = 300.0, first = 23.0

    static let film: (colour: RawScan, infrared: RawScan) = {
        let mm = dpi / 25.4, w = Int(60 * mm), h = Int(200 * mm)
        var colour = RawScan(width: w, height: h, channels: 3, values: [UInt16](repeating: 280, count: w * h * 3)), infrared = colour
        var state: UInt32 = 7
        func random() -> Float { state = state &* 1_664_525 &+ 1_013_904_223; return Float(state >> 8) / Float(1 << 24) }
        let clear: [Float] = [27000, 12000, 7000], empty: [Float] = [57000, 56000, 56500]
        for y in 0..<h { for x in 0..<w {
            let px = Double(x) / mm - 15, py = Double(y) / mm
            guard px >= 0, px < 24.6, py >= 22, py < 195 else { continue }
            let along = (py - first).truncatingRemainder(dividingBy: 38), picture = py > first && py < first + 4 * 38 && along < 36, film = py < first + 4 * 38 + 1
            for c in 0..<3 {
                let light = 0.5 + 0.3 * sin(px / 4 + Double(c)) * cos(along / 5) + 0.1 * sin(px * 1.7) * sin(along * 1.3)
                let value = !film ? empty[c] : picture ? clear[c] * Float(pow(10, -1.2 * light - 0.15)) : clear[c]
                colour[x, y, c] = UInt16(value * (0.99 + 0.02 * random()))
                infrared[x, y, c] = UInt16(45000 + 300 * random())
            }
        } }
        for _ in 0..<900 {
            let x = Int(Float(w) * random()), y = Int(Float(h) * random())
            for i in 0..<Int(2 + 5 * random()) where x + i < w && infrared[x + i, y] > 1000 {
                for c in 0..<3 { colour[x + i, y, c] /= 2; infrared[x + i, y, c] = 18000 }
            }
        }
        return (colour, infrared)
    }()

    /// What a film scanner sees: one picture lying flat, or the clear film before it, with a sliver of the frame around the film.
    static func one(picture: Bool) -> RecordedScanner {
        let mm = dpi / 25.4, w = Int(37 * mm), h = Int(25 * mm), clear: [Float] = [27000, 12000, 7000]
        var film = RawScan(width: w, height: h, channels: 3, values: [UInt16](repeating: 280, count: w * h * 3))
        for y in 4..<h - 4 { for x in 4..<w - 4 { for c in 0..<3 {
            let light = 0.5 + 0.35 * sin(Double(x) / mm / 5 + Double(c)) * cos(Double(y) / mm / 5)
            film[x, y, c] = UInt16(picture ? clear[c] * Float(pow(10, -1.2 * light - 0.15)) : clear[c])
        } } }
        return RecordedScanner(film: film, dpi: dpi)
    }

    /// A white page in the corner of the glass under a grey lid.
    static let glass: RawScan = {
        let mm = 150 / 25.4, w = Int(216 * mm), h = Int(297 * mm)
        var glass = RawScan(width: w, height: h, channels: 3, values: [UInt16](repeating: 25000, count: w * h * 3))
        for y in 0..<Int(210 * mm) { for x in 0..<Int(148 * mm) { for c in 0..<3 { glass[x, y, c] = y > 300 && y % 40 < 12 && x > 100 && x < 700 ? 4000 : 57000 } } }
        return glass
    }()

    static func scanner(dust: Bool = true, seconds: Double = 0) -> RecordedScanner {
        RecordedScanner(film: film.colour, infrared: dust ? film.infrared : nil, dpi: dpi, seconds: seconds)
    }
}

@MainActor @Suite(.serialized) final class RollKitTests {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: home) }

    func bench(_ device: RecordedScanner = Sample.scanner(), dpi: Int = 600, kind: FilmKind = .colour) async throws -> Workbench {
        let w = Workbench(device: device)
        try w.create(home.appendingPathComponent("Lake"), kind: kind)
        w.set(\.dpi, dpi)
        await w.preview()
        return w
    }
    func files() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: home.appendingPathComponent("Lake/Raw").path).sorted() }
    func until(_ done: () -> Bool) async throws {
        for _ in 0..<1000 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(done())
    }

    @Test func blackAndWhiteFilmScannedAsColourIsLeftAsItIs() async throws {
        let w = try await bench(RecordedScanner(film: Sample.film.colour, infrared: Sample.film.colour, dpi: Sample.dpi))
        await w.scanPictures()
        let scans = w.roll!.pictures.compactMap(\.scan)
        #expect(w.problem == nil && scans.count == 4 && scans.allSatisfy { $0.dustLeft == .silver && $0.clean == nil })
    }

    @Test func aWholeRoll() async throws {
        let w = try await bench()
        #expect(w.problem == nil && w.currentStrip?.pictures.count == 4 && w.toScan.count == 4 && w.previewImage != nil)
        try await until { w.images.count == 4 }
        let last = try #require(w.toScan.last)
        w.change(last.id, "Leave out") { $0.wanted = false }
        await w.scanPictures()
        #expect(w.problem == nil && w.activity == nil && w.toScan.isEmpty)
        #expect(try files() == ["01-clean.tif", "01-infrared.tif", "01.tif", "02-clean.tif", "02-infrared.tif", "02.tif", "03-clean.tif", "03-infrared.tif", "03.tif", "preview-01.tif"])
        let scans = w.roll!.pictures.compactMap(\.scan)
        #expect(scans.count == 3 && scans.allSatisfy { $0.dustLeft == nil && $0.crop.left > 0 && $0.crop.bottom < 1 })

        // the same roll again, as after a new start of the app
        let folder = try #require(w.folder), document = w.roll
        w.close()
        #expect(w.roll == nil && w.images.isEmpty)
        let again = Workbench()
        try again.open(folder)
        #expect(again.roll == document)
        try await until { again.images.count == 4 && again.previewImage != nil }

        // files for others
        let target = home.appendingPathComponent("Out")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        var kinds = Export()
        (kinds.tiff, kinds.raw, kinds.infrared) = (true, true, true)
        let ids = again.roll!.pictures.map(\.id)
        #expect(await again.export(ids, as: kinds, to: target).count == 12)
        #expect(await again.export([ids[0]], as: Export(), to: target).map(\.lastPathComponent) == ["Lake 01 (2).jpg"])
        #expect(try Data(contentsOf: target.appendingPathComponent("Lake 02 raw.tif")) == Data(contentsOf: folder.file("02.tif")))
        #expect(try Data(contentsOf: target.appendingPathComponent("Lake 02 infrared.tif")) == Data(contentsOf: folder.file("02-infrared.tif")))
        #expect(await again.export([ids[1]], as: Export(), to: target, named: " ").map(\.lastPathComponent) == ["02.jpg"])  // without a name only the number
        #expect(await again.export([ids[0]], as: Export(), to: target, named: "../a:b").map(\.lastPathComponent) == ["-a-b 01.jpg"])

        // the next batch goes on after the last number, and keeps its numbers when it is exported again
        for other in ["Lake 2026.jpg", "Lake 50 notes.txt", "Lakeside 70.jpg"] { try Data().write(to: target.appendingPathComponent(other)) }
        var next = again.roll!
        next.exportedAfter = nil
        try folder.save(next)
        let second = Workbench()
        try second.open(folder)
        #expect(await second.export([ids[1]], as: Export(), to: target, named: "Lake").map(\.lastPathComponent) == ["Lake 05.jpg"])
        #expect(await second.export(ids, as: Export(), to: target, named: "Lake").map(\.lastPathComponent) == ["Lake 04.jpg", "Lake 05 (2).jpg", "Lake 06.jpg"])
    }

    @Test func aPrintWithoutFilmLight() async throws {
        let w = Workbench(device: RecordedScanner(glass: Sample.glass, dpi: 150))
        try w.begin(in: home.appendingPathComponent("Work"))
        try await until { w.roll?.kind == .print }  // the scanner can do nothing else
        #expect(w.kinds == [.print] && w.roll?.dpi == 300 && w.resolutions == [300, 600] && !w.canRemoveDust)
        await w.preview()
        let page = try #require(w.toScan.first)
        #expect(w.problem == nil && w.toScan.count == 1 && page.look.turns == 0 && abs(page.frame.width - 148) < 2.5 && abs(page.frame.height - 210) < 2.5)
        await w.scanPictures()
        let scan = try #require(w.roll?[page.id]?.scan)
        #expect(w.problem == nil && scan.dpi == 300 && scan.crop == Crop() && scan.infrared == nil)
        await w.preview()  // the next page
        #expect(w.roll?.strips.count == 2 && w.toScan.count == 1 && !w.canChangeKind)
        let target = home.appendingPathComponent("Out")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let file = try #require(await w.export([page.id], as: Export(), to: target, named: "Letter").first), out = try RawScan.read(file).scan
        #expect(file.lastPathComponent == "Letter 01.jpg" && out.height > out.width && out[600, 100, 1] > 55000)  // upright, and paper is white
    }

    @Test func changingBetweenFilmAndPrint() async throws {
        let film = Sample.film.colour, w = Workbench(device: RecordedScanner(film: film, glass: Sample.glass, dpi: 300))
        try w.begin(in: home.appendingPathComponent("Work"))
        #expect(w.kinds == FilmKind.allCases && w.roll?.kind == .colour)
        await w.preview()
        #expect(w.toScan.count == 4)
        await w.setKind(.print)
        #expect(w.roll?.strips.isEmpty == true && w.previewScan == nil && w.roll?.dpi == 300)  // seen in another light
        await w.setKind(.slide)
        #expect(w.roll?.dpi == 2400 && w.problem == nil)
        #expect(Workbench(device: Sample.scanner()).kinds == [.colour, .blackWhite, .slide])
    }

    /// Some scanners send infrared only together with the colours.
    @Test func dustFromOneScan() async throws {
        let w = try await bench(RecordedScanner(film: Sample.film.colour, infrared: Sample.film.infrared, dpi: Sample.dpi, together: true))
        w.set(\.dpi, 600)
        #expect(w.canRemoveDust)
        await w.scanPictures()
        let scans = w.roll?.pictures.compactMap(\.scan) ?? []
        #expect(w.problem == nil && scans.count == 4 && scans.allSatisfy { $0.clean != nil && $0.infrared != nil })
    }

    @Test func dustOnlyWhereItCanBeFound() async throws {
        let w = try await bench(dpi: 300)
        #expect(!w.canRemoveDust && w.dustResolution == 600)
        for p in w.toScan.dropFirst() { w.change(p.id, "Leave out") { $0.wanted = false } }
        await w.scanPictures()
        #expect(try w.problem == nil && files() == ["01.tif", "preview-01.tif"])
        w.set(\.dpi, 600)
        #expect(w.canRemoveDust && w.roll?.dust == true)  // the wish is kept
        w.set(\.kind, .blackWhite)
        #expect(!w.canRemoveDust)
        #expect(!Workbench(device: Sample.scanner(dust: false)).canRemoveDust)
    }

    @Test func theWorkingFolderHoldsOneRoll() async throws {
        let place = home.appendingPathComponent("Work"), target = home.appendingPathComponent("Out"), other = home.appendingPathComponent("Mine.txt")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try Data("mine".utf8).write(to: other)
        func rolls() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: place.path) }
        let w = Workbench(device: Sample.scanner())
        try w.begin(in: place)
        w.set(\.dpi, 600)
        await w.preview()
        await w.setKind(.slide)
        #expect(w.roll?.kind == .slide && w.roll?.strips.count == 1 && w.problem == nil)
        await w.setKind(.colour)
        #expect(w.toScan.count == 4 && w.unsaved.isEmpty)
        for p in w.toScan.dropFirst(2) { w.change(p.id, "Leave out") { $0.wanted = false } }
        await w.scanPictures()
        #expect(w.unsaved.count == 2 && !w.canChangeKind)
        await w.setKind(.slide)
        #expect(w.roll?.kind == .colour)

        // after a crash the scans are there again
        let after = Workbench()
        try after.begin(in: place)
        #expect(after.roll == w.roll && after.unsaved.count == 2)

        // exported is what was exported, not what was changed since
        var infrared = Export()
        (infrared.jpeg, infrared.infrared) = (false, true)
        let ids = w.unsaved.map(\.id), undo = UndoManager()
        w.undo = undo
        #expect(await w.export(ids, as: infrared, to: target).count == 2 && w.unsaved.count == 2)
        #expect(await w.export(ids, as: Export(), to: target).count == 2 && w.unsaved.isEmpty)
        w.change(ids[0], "Light") { $0.look.exposure = 0.5 }
        #expect(w.unsaved.map(\.id) == [ids[0]])
        w.change(ids[0], "Light") { $0.look.exposure = 0 }
        #expect(w.unsaved.isEmpty)

        // the next roll: nothing is left but its settings, and nothing outside is touched
        let old = try #require(w.folder)
        try w.newRoll(in: place)
        #expect(try rolls() == [w.folder!.name] && w.folder != old && w.roll?.dpi == 600 && w.roll?.strips.isEmpty == true && w.images.isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: w.folder!.url.appendingPathComponent("Raw").path).isEmpty)
        #expect(try FileManager.default.contentsOfDirectory(atPath: target.path).count == 4 && String(contentsOf: other, encoding: .utf8) == "mine")

        // a roll that cannot be read is not simply deleted
        try Data("{".utf8).write(to: w.folder!.url.appendingPathComponent("roll.json"))
        var discarded: [URL] = []
        let last = Workbench()
        try last.begin(in: place) { discarded.append($0); try FileManager.default.removeItem(at: $0) }
        #expect(discarded.map(\.lastPathComponent) == [w.folder!.name] && last.problem != nil && last.roll != nil)
    }

    @Test func thePictureFollowsAPulledSlider() async throws {
        let w = try await bench()
        await w.scanPictures()
        let id = try #require(w.roll?.pictures.first?.id)
        try await until { w.images.count == 4 }
        var last = w.images[id], seen = 0
        for i in 1...60 {
            w.change(id, "Exposure") { $0.look.exposure = Double(i) / 100 }
            try await Task.sleep(nanoseconds: 5_000_000)
            if w.images[id] !== last { (last, seen) = (w.images[id], seen + 1) }
        }
        #expect(seen > 1, "drawn while it is pulled, not only at the end")
        let calm = try #require(w.roll?[id])
        try await Task.sleep(nanoseconds: 500_000_000)
        let shown = try #require(w.images[id]?.dataProvider?.data), right = try #require(await w.image(calm)?.dataProvider?.data)
        #expect(shown == right && w.problem == nil, "the last setting is what stays")
    }

    @Test func stoppingKeepsWhatIsThere() async throws {
        let w = try await bench(Sample.scanner(dust: false, seconds: 0.4))
        let running = Task { await w.scanPictures() }
        try await until { w.activity?.number == 2 && w.activity?.progress != nil }
        w.stop()
        #expect(w.activity?.stopping == true)
        let left = try #require(w.activity?.ends).timeIntervalSinceNow
        #expect(left > 0 && left < 60)  // one of four is done
        await running.value
        #expect(w.problem == nil && w.activity == nil && w.toScan.count == 3)
        #expect(try files() == ["01.tif", "preview-01.tif"])
        await w.scanPictures()
        #expect(w.toScan.isEmpty)
        #expect(try files().count == 5)
    }

    @Test func undoNeverLosesAScan() async throws {
        let w = try await bench(Sample.scanner(dust: false)), undo = UndoManager()
        w.undo = undo
        undo.groupsByEvent = false
        func step(_ work: () -> Void) { undo.beginUndoGrouping(); work(); undo.endUndoGrouping() }
        let picture = try #require(w.toScan.first), id = picture.id
        step { w.change(id, "Light") { $0.look.exposure = 0.5 } }
        step { w.change(id, "Move") { $0.frame.y += 0.5 } }
        await w.scanPictures()
        undo.undo()
        undo.undo()
        #expect(w.roll?[id]?.look == picture.look && w.roll?[id]?.frame == picture.frame && w.roll?[id]?.scan != nil)
        undo.redo()
        #expect(w.roll?[id]?.look.exposure == 0.5)
        step { w.remove(id, "Remove") }
        #expect(w.roll?.pictures.count == 3)
        undo.undo()
        #expect(w.roll?.pictures.first?.id == id && w.roll?[id]?.scan != nil)
        undo.redo()
        #expect(w.roll?[id] == nil)
    }

    @Test func aNewPreviewKeepsScannedPictures() async throws {
        let w = try await bench(Sample.scanner(dust: false))
        await w.preview()
        #expect(w.roll?.strips.count == 1)  // nothing was scanned from the first one
        w.change(w.toScan.dropFirst().map { var p = $0; p.wanted = false; return p }, "Leave out")
        await w.scanPictures()
        w.findFrames(.small)
        #expect(w.currentStrip?.pictures.count == 4 && w.currentStrip?.pictures.count { $0.scan != nil } == 1)
        await w.preview()
        #expect(w.roll?.strips.count == 2 && w.roll?.pictures.count == 8)
    }

    @Test func blackAndWhiteIsNeverCleaned() async throws {
        let w = try await bench(kind: .blackWhite)
        await w.scanPictures()
        #expect(w.problem == nil && w.roll?.pictures.allSatisfy { $0.scan != nil && $0.scan?.clean == nil } == true)
        #expect(try !files().contains { $0.contains("infrared") })
    }

    @Test func pickingAndMoving() async throws {
        let w = try await bench(Sample.scanner(dust: false))
        w.pickClearFilm(x: 27, y: Sample.first + 37)
        #expect(w.problem == nil && w.currentStrip?.pictures.count == 4)
        w.pickClearFilm(x: 27, y: Sample.first + 15)
        #expect(w.problem as? FilmError == .partOfPicture)
        await w.scanPictures()
        let id = try #require(w.roll?.pictures.first?.id)
        await w.pickNeutral(id, x: 0.4, y: 0.6, "Grey")
        #expect(w.roll?[id]?.look.temperature != 0)
    }

    @Test func largeSheetsUseTheOtherArea() async throws {
        let wide = RawScan(width: 800, height: 1000, channels: 3, values: (0..<2_400_000).map { [20000, 9000, 5000][$0 % 3] })
        let w = try await bench(RecordedScanner(film: Sample.film.colour, infrared: Sample.film.infrared, wideFilm: wide, dpi: Sample.dpi))
        #expect(w.formats.contains(.sheet810) && w.canRemoveDust && w.currentStrip != nil)
        w.findFrames(.sheet810)
        #expect(w.currentStrip == nil && w.roll?.strips.isEmpty == true && !w.canRemoveDust)
        await w.preview()
        if w.currentStrip?.base == nil { w.pickClearFilm(x: 30, y: 30) }
        #expect(w.currentStrip?.wide == true && w.toScan.count == 1 && w.problem == nil)
        await w.scanPictures()
        let scan = try #require(w.roll?.pictures.first?.scan)
        #expect(scan.infrared == nil && abs(scan.frame.width - 800 / Sample.dpi * 25.4) < 0.2)

        w.findFrames(nil)  // back to the holder, and the scanned sheet stays
        #expect(w.currentStrip == nil && w.roll?.strips.count == 1)
        await w.preview()
        #expect(w.roll?.strips.count == 2 && w.currentStrip?.wide == nil && w.canRemoveDust)
        await w.choose(try #require(w.roll?.strips.first?.id))
        #expect(w.roll?.format == .sheet810 && !w.canRemoveDust)
    }

    @Test func otherScannersDoNotOfferLargeSheets() async throws {
        let w = try await bench()
        #expect(!w.formats.contains(.sheet810) && w.formats.contains(.sheet45) && Workbench().formats.contains(.sheet810))
    }

    @Test func aFilmScannerWithOnePictureInView() async throws {
        let w = try await bench(Sample.one(picture: true))
        let guess = try #require(w.currentStrip?.base)
        #expect(w.problem == nil && w.toScan.count == 1 && w.previewScan?.single == true)
        let thinnest = 27000 * Float(pow(10, -1.2 * 0.15 - 0.15))  // the darkest part of the drawn picture, as no clear film is in view
        #expect(abs(guess[0] / thinnest - 1) < 0.05)
        await w.scanPictures()
        let scan = try #require(w.roll?.pictures.first?.scan), crop = scan.crop
        #expect(w.problem == nil && w.roll?.pictures.first?.look.turns == 0)
        #expect(crop.right - crop.left > 0.93 && crop.bottom - crop.top > 0.9)
    }

    @Test func clearFilmIsRememberedForTheNextPicture() async throws {
        let first = try await bench(Sample.one(picture: false)), folder = try #require(first.folder)
        first.close()
        let w = Workbench(device: Sample.one(picture: true))
        try w.open(folder)
        await w.preview()
        #expect(w.problem == nil && abs((w.currentStrip?.base?[0] ?? 0) - 27000) < 300)
    }

    @Test func foldersInUseAreRefused() async throws {
        let w = try await bench()
        #expect(throws: (any Error).self) { try w.create(self.home.appendingPathComponent("Lake"), kind: .slide) }
        #expect(w.roll?.kind == .colour && w.roll?.pictures.count == 4)
        #expect(throws: (any Error).self) { try w.open(RollFolder(self.home.appendingPathComponent("Nothing"))) }
        #expect(w.roll != nil)
        await Workbench().preview()  // nothing open: nothing happens
    }

    @Test func aScannerThatIsGone() async throws {
        let w = Workbench()
        try w.create(home.appendingPathComponent("Lake"), kind: .colour)
        await w.preview()
        #expect(w.problem as? ScanError == .notFound && w.activity == nil)
    }

    @Test func areasAndResolutions() {
        let s = Sample.scanner().abilities.source(.film)!, a = s.area(around: Frame(x: -3, y: 190, width: 30, height: 38))
        #expect(a.x == 0 && a.width == 27 && a.y + a.height <= s.height)
        #expect(s.fitting(2400) == 1200 && s.fitting(1200) == 1200 && s.fitting(600) == 1200 && s.fitting(300) == nil)
    }
}
