import Foundation
import Testing
@testable import ScanKit

func fixture(_ name: String) throws -> String {
    try String(contentsOf: Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: "txt")!, encoding: .utf8)
}

func folder() throws -> URL {
    let f = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks test \(UUID().uuidString)")
    try FileManager.default.createDirectory(at: f, withIntermediateDirectories: true)
    return f
}

let hasSane = FileManager.default.isExecutableFile(atPath: Files.sane.appendingPathComponent("scanimage").path)

@Suite struct ScannerList {
    @Test func theBestScannerForFilmComesFirst() {
        func one(_ name: String, _ level: Level, film: Bool) -> KnownScanner {
            KnownScanner(vendor: 1, product: 1, names: [name], driver: "", level: level, reason: .none, film: film)
        }
        let all = [one("old", .unsupported, film: true), one("office", .tested, film: false), one("film", .limited, film: true), one("better film", .expected, film: true)]
        #expect(all.sorted(by: KnownScanner.better).map { $0.names[0] } == ["better film", "film", "office", "old"])
    }

    @Test func knowsTheImportantModels() throws {
        func find(_ v: UInt16, _ p: UInt16) -> KnownScanner? { .find(USBNumber(vendor: v, product: p)) }
        #expect(find(0x04a9, 0x1901)?.level == .tested)
        #expect(find(0x04a9, 0x1908)?.level == .expected)  // 9000F
        #expect(find(0x0686, 0x400e)?.driver == Minolta.driver)  // the last model of its maker in SANE's file
        #expect(find(0x04b8, 0x012c)?.driver == "epson2")  // V700, also in the older epson driver
        for v in [0x0116, 0x0118, 0x0119, 0x0121, 0x0122, 0x012d, 0x012e, 0x012f, 0x0130, 0x0131, 0x013b, 0x0142, 0x014a, 0x080a] as [UInt16] {  // Epsons that are not in SANE
            #expect(find(0x04b8, v)?.driver == MakerScanner.driver && find(0x04b8, v)?.level == .limited && find(0x04b8, v)?.film == true)
        }
        #expect(find(0x04b8, 0x013a)?.driver == Plenka.driver && find(0x04b8, 0x013a)?.level == .limited)  // V600
        for p in [0x4000, 0x4001, 0x4002] as [UInt16] { #expect(find(0x04b0, p)?.driver == Nikon.driver && find(0x04b0, p)?.level == .limited && find(0x04b0, p)?.film == true) }
        #expect(find(0x04b0, 0x4000).flatMap(Nikon.fallback) == "coolscan3" && find(0x04b0, 0x4001).flatMap(Nikon.fallback) == "coolscan3")
        #expect(find(0x04b0, 0x4002).flatMap(Nikon.fallback) == nil)  // SANE's driver was never tried with the LS-5000
        #expect(find(0x04a9, 0x2228)?.reason == .damage)  // 4400F
        #expect(find(0x132b, 0x000a)?.driver == "avision" && find(0x132b, 0x000a)?.film == true)  // Dual IV, new after SANE 1.4.0
        #expect(find(0x07b3, 0x1825)?.level == .limited)  // the second OpticFilm 8200i
        for product: UInt16 in [0x400e, 0x0012] {  // Minolta Elite 5400 and 5400 II
            let minolta = try #require(find(product == 0x0012 ? 0x132b : 0x0686, product))
            #expect(minolta.driver == Minolta.driver && minolta.level == .limited && minolta.film)
            #expect(Minolta.fallback(minolta) == (product == 0x400e ? "avision" : nil))
        }
        let slides = find(0x05e3, 0x0142)  // one number for several slide scanners
        #expect(slides?.driver == "pieusb" && slides?.level == .limited)
        #expect(slides?.names.contains("PIE PowerSlide 5000") == true && slides?.names.contains { $0.contains("DigitDia 5000") } == false)
    }

    @Test func everyUsableScannerHasADriverAndNoOtherHas() {
        #expect(KnownScanner.all.allSatisfy { ($0.level == .unsupported) == $0.driver.isEmpty && !$0.names.isEmpty })
        #expect(KnownScanner.all.filter { $0.level <= .confirmed }.count == 1)  // only claim what was really tested
    }

    @Test func refusesDangerousScanners() throws {
        let known = try #require(KnownScanner.find(USBNumber(vendor: 0x04a9, product: 0x2228)))
        #expect(throws: ScanError.unsupported("Canon CanoScan 4400F", .damage)) { try FilmScanner.connect(known) }
    }
}

@Suite struct Options {
    @Test func readsThe8800F() throws {
        let o = Option.parse(try fixture("8800f"))
        #expect(o["resolution"]?.values == .numbers([75, 150, 300, 600, 1200, 2400, 4800]))
        #expect(o["resolution"]?.unit == "dpi")
        #expect(o["source"]?.words == ["Flatbed", "Transparency Unit"])
        #expect(o["mode"]?.value == "Color")
        #expect(o["x"]?.values == .range(0...216.069, step: 0))
        #expect(o["button-1"] == nil)  // only a sensor
        #expect(o["threshold"] == nil)  // inactive
    }

    @Test func readsThePretendScanner() throws {
        let o = Option.parse(try fixture("pretend"))
        #expect(o["resolution"]?.values == .range(1...1200, step: 1))
        #expect(o["depth"]?.values == .numbers([1, 8, 16]))
        #expect(o["hand-scanner"]?.values == .flag)
        #expect(o["test-picture"]?.words.first == "Solid black")
    }

    @Test func keepsBracketsInsideWords() {
        let o = Option.parse("    --gamma-correction User defined (Gamma=1.0)|User defined (Gamma=1.8) [User defined (Gamma=1.8)] [advanced]")
        #expect(o["gamma-correction"]?.words == ["User defined (Gamma=1.0)", "User defined (Gamma=1.8)"])
        #expect(o["gamma-correction"]?.value == "User defined (Gamma=1.8)")
        #expect(Words.untouched(o).arguments == ["--gamma-correction=User defined (Gamma=1.0)"])
        #expect(Words.untouched(o).straight)
    }

    @Test func countsNikonDotsInMillimetres() throws {
        let o = Option.parse("""
            --resolution 2900|1450|725dpi [2900]
            -l 0..2590pel (in steps of 1) [0]
            -t 0..3945pel (in steps of 1) [0]
            -x 0..2590pel (in steps of 1) [2590]
            -y 0..3945pel (in steps of 1) [3945]
        """)
        let s = try #require(Source(light: .film, arguments: [], options: o, bits: 16, straight: false))
        #expect(abs(s.width - 22.68) < 0.01 && abs(s.height - 34.55) < 0.01)
        #expect(try ScanRequest(source: s, dpi: 1450, area: Area(x: 1, y: 0, width: 10, height: 10)).arguments().suffix(8) == ["-l", "114", "-t", "0", "-x", "1141", "-y", "1141"])
    }
}

/// Texts written from the drivers' source code (SANE 1.4.0), not taken from real scanners.
@Suite struct OtherDrivers {
    let area = """
        -l 0..36mm [0]
        -t 0..24mm [0]
        -x 0..36mm [36]
        -y 0..24mm [24]
    """

    private func ask(_ driver: String, _ text: @escaping ([String]) -> String) throws -> Abilities {
        try Sane.abilities(driver) { Option.parse(text($0)) }
    }

    @Test func plustekFilmScannerWithInfrared() throws {
        let a = try ask("genesys") { _ in """
            --mode Color|Gray [Gray]
            --source Transparency Adapter|Transparency Adapter Infrared [Transparency Adapter]
            --depth 16 [16]
            --resolution 7200|3600|1800|900dpi [900]
        \(area)
        """ }
        let film = try #require(a.source(.film)), infrared = try #require(a.source(.infrared))
        #expect(a.source(.glass) == nil)
        #expect(film.arguments == ["--source=Transparency Adapter", "--mode=Color", "--depth=16"])
        #expect(infrared.arguments.first == "--source=Transparency Adapter Infrared")
        #expect(film.resolutions == [900, 1800, 3600, 7200] && film.bits == 16 && film.width == 36)
    }

    @Test func scannersWithoutFilmLight() throws {
        for (driver, source, depth, straight) in [("genesys", "Flatbed", "8|16", true), ("plustek", "Normal", "8|16", false), ("avision", "Normal", "8", false)] {
            let a = try ask(driver) { _ in """
                --mode Lineart|Gray|Color [Gray]
                --source \(source) [\(source)]
                --depth \(depth) [8]
                --resolution 75|150|300|600|1200dpi [75]
            \(area)
            """ }
            let glass = try #require(a.source(.glass))
            #expect(a.sources.count == 1 && glass.arguments.starts(with: ["--source=\(source)", "--mode=Color"]) && glass.straight == straight)
        }
    }

    /// HP's driver names film sources even for models without a film light, so they are not used.
    @Test func driversAddedForPrints() throws {
        let hp = try ask("hp3900") { _ in """
            --resolution 50|75|100|150|200|300|600|1200|2400dpi [50]
            --source Flatbed|Slide|Negative [Flatbed]
            --mode Color|Gray|Lineart [Color]
            --depth 8|16 [8]
        \(area)
        """ }
        #expect(hp.sources.count == 1 && hp.source(.glass)?.arguments == ["--source=Flatbed", "--mode=Color", "--depth=16"] && hp.source(.glass)?.straight == true)
        let samsung = try ask("xerox_mfp") { _ in """
            --resolution 75|150|300|600dpi [150]
            --mode Lineart|Halftone|Gray|Color [Color]
            --source Flatbed|ADF|Auto [Flatbed]
        \(area)
        """ }
        #expect(samsung.sources.count == 1 && samsung.source(.glass)?.arguments == ["--source=Flatbed", "--mode=Color"] && samsung.source(.glass)?.straight == false)
        let niash = try ask("niash") { _ in """
        \(area)
            --resolution 75|150|300|600dpi [75]
            --mode Color|Gray|Lineart [Color]
        """ }
        #expect(niash.sources.count == 1 && niash.source(.glass)?.arguments == ["--mode=Color", Words.niashCurve] && niash.source(.glass)?.straight == false)
    }

    @Test func oldFlatbeds() throws {
        for (driver, options, arguments, straight) in [
            ("hp", "--mode Lineart|Grayscale|Color [Color]\n--depth 8|10|12 [8]\n--source Normal|ADF|XPA [Normal]", ["--source=Normal", "--mode=Color", "--depth=12"], false),
            ("mustek_usb", "--mode Color|Gray|Lineart [Color]", ["--mode=Color"], true),
            ("umax1220u", "", [], false),
            ("rts8891", "--mode Color|Gray|Lineart [Color]", ["--mode=Color"], false),
            ("sm3840", "--mode Gray|Color|Lineart|Halftone [Color]\n--depth 8|16 [8]", ["--mode=Color", "--depth=16"], true),
            ("sm3600", "--mode color|gray|lineart|halftone [color]", ["--mode=color"], true),
            ("epsonds", "--mode Lineart|Gray|Color [Lineart]\n--depth 1|8 [8]\n--source Flatbed|ADF Front|ADF Duplex [Flatbed]", ["--source=Flatbed", "--mode=Color", "--depth=8"], false),
        ] {
            let a = try ask(driver) { _ in options.split(separator: "\n").map { "    \($0)\n" }.joined() + "    --resolution 75|150|300|600dpi [75]\n" + area }
            let glass = try #require(a.source(.glass), "\(driver)")
            #expect(a.sources.count == 1 && glass.arguments == arguments && glass.straight == straight, "\(driver): \(glass.arguments)")
        }
    }

    @Test func aFeederWithoutGlassIsRefused() {
        #expect(throws: ScanError.nothingUsable) {
            try ask("epsonds") { _ in "    --mode Lineart|Gray|Color [Lineart]\n    --source ADF Front|ADF Duplex [ADF Front]\n    --resolution 75|300dpi [75]\n" + area }
        }
    }

    @Test func epsonFlatbedShowsTheDepthOnlyInColour() throws {
        let a = try ask("epson2") { set in """
            --mode Lineart|Gray|Color [Lineart]
            --depth 8|16 [8]\(set.contains("--mode=Color") ? "" : " [inactive]")
            --gamma-correction User defined (Gamma=1.0)|User defined (Gamma=1.8) [User defined (Gamma=1.8)] [advanced]
            --color-correction None|Built in CCT profile|User defined CCT profile [None] [advanced]
            --source Flatbed|Transparency Unit|TPU8x10 [Flatbed]
            --film-type Positive Film|Negative Film|Positive Slide|Negative Slide [Positive Film]\(set.contains("--source=Flatbed") ? " [inactive]" : "")
            --focus-position 0..254 [64] [advanced]
            --resolution 300|600|1200|2400|3200|4800|6400dpi [300]
        \(area)
        """ }
        let film = try #require(a.source(.film))
        #expect(film.arguments == ["--source=Transparency Unit", "--mode=Color", "--depth=16", "--gamma-correction=User defined (Gamma=1.0)",
                                   "--color-correction=None", "--film-type=Positive Film"])
        #expect(film.bits == 16 && film.straight)
        #expect(a.source(.infrared) == nil)
        #expect(a.source(.glass)?.arguments.contains("--film-type=Positive Film") == false)
    }

    /// The V700 to V850 as our patched driver describes them.
    @Test func largeEpsonHasInfraredAndASecondFilmArea() throws {
        let a = try ask("epson2") { set in
            let wide = set.contains("--source=TPU8x10")
            return """
                --mode Lineart|Gray|Color|Infrared [Lineart]
                --depth 8|16 [8]\(set.contains { $0.hasPrefix("--mode") } ? "" : " [inactive]")
                --source Flatbed|Transparency Unit|TPU8x10 [Flatbed]
                --resolution 300|600|1200|2400|4800|6400dpi [300]
                -l 0..\(wide ? 203 : 150)mm [0]
                -t 0..\(wide ? 254 : 247)mm [0]
                -x 0..\(wide ? 203 : 150)mm [\(wide ? 203 : 150)]
                -y 0..\(wide ? 254 : 247)mm [\(wide ? 254 : 247)]
            """
        }
        #expect(a.source(.infrared)?.arguments == ["--source=Transparency Unit", "--mode=Infrared", "--depth=16"])  // the driver refuses it with the large area
        #expect(a.source(.wideFilm)?.arguments == ["--source=TPU8x10", "--mode=Color", "--depth=16"])
        #expect(a.source(.film)?.width == 150 && a.source(.wideFilm)?.width == 203)
    }

    @Test func makersDriver() throws {
        let film = try #require(MakerScanner.source(.film, offered: IndexSet(50...12800), finest: 6400, deep: true, width: 68.6, height: 241.3))
        #expect(film.resolutions == [400, 800, 1600, 3200, 6400] && film.bits == 16 && !film.straight)
        #expect(MakerScanner.source(.film, offered: [300, 600], finest: 6400, deep: true, width: 68, height: 241) == nil)
        #expect(MakerScanner.source(.film, offered: [], finest: 0, deep: true, width: 68, height: 241) == nil)
    }

    @Test func plenkasWords() {
        #expect(Plenka.fraction("  50.0%  1.0 / 2.0 MiB", passes: 1) == 0.5)
        #expect(Plenka.fraction("\r  90.0%  1 / 2\r 100.0%  2 / 2 MiB\n  pass 1 done\r  50.0%  1 / 2", passes: 2) == 0.75)
        #expect(Plenka.fraction("Using V600", passes: 2) == nil)
        #expect(Plenka.error("Error: no matching scanner found (try `plenka list`)") == .notFound)
        #expect(Plenka.error("Error: cannot open the scanner (another program is using it: quit ...)") == .busy)
        #expect(Plenka.error("Error: the V600's carriages are not at rest (a scan was interrupted): switch the scanner off and on") == .connection)
    }

    @Test func nikonsWords() throws {
        let a = try #require(Nikon.abilities("resolutions 100,400,2000,4000\nwidth 25.06\nheight 1708.60\n"))
        #expect(a.together && a.sources.map(\.light) == [.film, .infrared] && a.source(.film)?.resolutions == [100, 400, 2000, 4000] && a.source(.film)?.height == 1708.6)
        #expect(Nikon.abilities("width 25.06") == nil)
        #expect(Nikon.fraction("0.0%\n12.5%\n") == 0.125 && Nikon.fraction("") == nil)
        #expect(Nikon.error("0.0%\nno-film: No film or holder is loaded\n") == .noFilm)
        #expect(Nikon.error("film-moved: the film was moved since the preview") == .filmMoved)
        #expect(Nikon.error("busy: x") == .busy && Nikon.error("connection: x") == .connection && Nikon.error("not-found: x") == .notReady)
        #expect(Nikon.error("other: a: b") == .other("a: b") && Nikon.error("thread main panicked") == .other("thread main panicked") && Nikon.error("") == .other(""))
        let film = try #require(a.source(.film))
        #expect(try Nikon.arguments(ScanRequest(source: film, dpi: 400, film: .slide)) == ["--film", "positive", "--dpi", "400"])
        #expect(throws: ScanError.self) { try Nikon.arguments(ScanRequest(source: film, dpi: 300)) }
    }

    @Test func minoltasWords() throws {
        #expect(Minolta.fraction("0.0%\n12.5%\n") == 0.125 && Minolta.fraction("no-film: x") == nil)
        #expect(Minolta.error("40.0%\nno-film: no film holder inserted\n") == .noFilm)
        #expect(Minolta.error("busy: Access denied") == .busy && Minolta.error("not-found: no such scanner") == .notReady)
        #expect(Minolta.error("other: status 0x02: sense") == .other("status 0x02: sense"))
        let a = try #require(Minolta.abilities("resolutions 675,1350,2700,5400\nwidth 25.06\nheight 248.52\n"))
        #expect(a.together && a.source(.film)?.resolutions == [675, 1350, 2700, 5400] && a.source(.infrared)?.height == 248.52)
        #expect(Minolta.abilities("resolutions \nwidth 25") == nil)
    }

    /// Asks macOS, and finds nothing: such a number does not exist.
    @Test func aMissingMakersDriverIsNamed() async throws {
        let known = KnownScanner(vendor: 0xffff, product: 0xffff, names: ["No scanner"], driver: MakerScanner.driver, level: .limited, reason: .none, film: true)
        await #expect(throws: ScanError.needsMakerDriver("No scanner")) {
            try await Task.detached { _ = try MakerScanner(known, seconds: 1) }.value
        }
    }

    @Test func nikonFilmScannerFocuses() throws {
        let a = try ask("coolscan3") { _ in """
            --negative[=(yes|no)] [no]
            --infrared[=(yes|no)] [no] [inactive]
            --depth 8|14 [8]
            --resolution 4000|2000|1333|1000dpi [4000]
            -l 0..3945pel (in steps of 1) [0]
            -t 0..5958pel (in steps of 1) [0]
            -x 0..3945pel (in steps of 1) [3945]
            -y 0..5958pel (in steps of 1) [5958]
            --focus-on-centre[=(yes|no)] [yes]
            --autofocus[=(yes|no)] [no]
        """ }
        let film = try #require(a.source(.film))
        #expect(film.arguments == ["--depth=14", "--focus-on-centre=yes", "--autofocus=yes", "--negative=no"])
        #expect(film.bits == 16 && abs(film.height - 37.83) < 0.01)
    }

    /// Written from the source code of avision, not from a real scanner.
    @Test func minoltaDualIV() throws {
        for sources in ["Normal", "Normal|Transparency"] {
            let a = try ask("avision") { _ in """
                --source \(sources) [Normal]
                --mode 12bit Gray|12bit Color [12bit Gray]
                --resolution 400|800|1200|1600|3200dpi [800]
                -l 0..24.1mm [0]
                -t 0..36.1mm [0]
                -x 0..24.1mm [24.1]
                -y 0..36.1mm [36.1]
                --focus -200..200 (in steps of 2) [0]
                --autofocus[=(yes|no)] [no]
                --ae[=(yes|no)] [no]
                --ae-wb[=(yes|no)] [no]
                --frame 1..6 [1]
            """ }
            #expect(a.sources.count == 1)
            let film = try #require(a.source(.film))
            #expect(film.arguments == ["--source=\(sources.components(separatedBy: "|").last!)", "--mode=12bit Color", "--autofocus=yes"])  // no automatic exposure: it would take out the orange mask
            #expect(film.bits == 16 && film.resolutions == [400, 800, 1200, 1600, 3200])
        }
    }

    /// The same driver shows a flatbed's missing film settings as inactive.
    @Test func avisionsFlatbedsKeepTheirGlass() throws {
        let a = try ask("avision") { _ in """
            --source Normal [Normal]
            --mode Gray|Color [Color]
            --resolution 75..1200dpi [150]
            -l 0..215.9mm [0]
            -t 0..297.1mm [0]
            -x 0..215.9mm [215.9]
            -y 0..297.1mm [297.1]
            --autofocus[=(yes|no)] [no] [inactive]
            --frame 0..0 [0] [inactive]
        """ }
        #expect(a.sources.map(\.light) == [.glass])
    }

    /// Written from the source code of genesys: only 16 bits, and no infrared yet.
    @Test func plustekWithoutInfrared() throws {
        let a = try ask("genesys") { _ in """
            --mode Color|Gray [Gray]
            --source Transparency Adapter [Transparency Adapter]
            --depth 16bit [16]
            --resolution 7200|3600|2400|1800|1440|1200|900|720|600|300|150dpi [300]
            -l 0..36.58mm [0]
            -t 0..25mm [0]
            -x 0..36.58mm [36.58]
            -y 0..25mm [25]
        """ }
        #expect(a.sources.map(\.light) == [.film])
        #expect(a.source(.film)?.arguments == ["--source=Transparency Adapter", "--mode=Color", "--depth=16"] && a.source(.film)?.straight == true)
    }

    @Test func reflectaReachesItsFinestResolution() throws {
        for (finest, wanted) in [(3600, [75, 150, 225, 300, 450, 600, 900, 1200, 1800, 3600]), (5000, [625, 1250, 2500, 5000])] {
            let a = try ask("pieusb") { _ in """
                --mode Lineart|Halftone|Gray|Color|RGBI [Color]
                --depth 1|8|16 [8]
                --resolution 25..\(finest)dpi (in steps of 1) [300]
                --clean-image[=(yes|no)] [no]
            \(area)
            """ }
            let film = try #require(a.source(.film))
            #expect(film.resolutions == wanted)
            #expect(film.arguments == ["--mode=Color", "--depth=16", "--clean-image=no"])
        }
    }
}

@Suite struct Requests {
    let source = Source(light: .film, arguments: ["--source=T"], resolutions: [300, 600], left: 0, top: 0, width: 200, height: 250, perMillimetre: 1, bits: 16, straight: true)

    @Test func refusesWhatTheScannerCannotDo() {
        #expect(throws: ScanError.self) { try ScanRequest(source: source, dpi: 400).arguments() }
        #expect(throws: ScanError.self) { try ScanRequest(source: source, dpi: 300, area: Area(x: 190, y: 0, width: 20, height: 20)).arguments() }
        #expect(source.resolution(atLeast: 400) == 600 && source.resolution(atLeast: 9600) == 600)
    }

    @Test func refusesMoreThanATIFFCanHold() throws {
        func ask(_ dpi: Int, _ width: Double, _ height: Double, _ light: Source.Light = .film) throws {
            let s = Source(light: light, arguments: [], resolutions: [2400, 4800, 6400], left: 0, top: 0, width: 203, height: 254, perMillimetre: 1, bits: 16, straight: true)
            _ = try ScanRequest(source: s, dpi: dpi, area: Area(x: 0, y: 0, width: width, height: height)).arguments()
        }
        #expect(throws: ScanError.tooLarge) { try ask(4800, 203, 254) }
        #expect(throws: ScanError.tooLarge) { try ask(6400, 96, 121) }
        try ask(4800, 96, 121)
        try ask(2400, 203, 254)
        try ask(4800, 203, 254, .infrared)  // one channel
    }

    @Test func explainsWhatDriversSay() {
        #expect(ScanError.from("scanimage: open of device pixma failed: Invalid argument") == .notFound)
        #expect(ScanError.from("scanimage: open of device x failed: Device busy") == .busy)
        #expect(ScanError.from("scanimage: sane_start: Error during device I/O") == .connection)
        #expect(ScanError.from("[gt68xx] Couldn't open firmware file") == .needsFirmware)
    }

    @Test func neverReplacesAFile() throws {
        let f = try folder()
        defer { try? FileManager.default.removeItem(at: f) }
        let a = f.appendingPathComponent("a"), b = f.appendingPathComponent("b.tif")
        try "new".write(to: a, atomically: true, encoding: .utf8)
        try "old".write(to: b, atomically: true, encoding: .utf8)
        #expect(throws: ScanError.exists("b.tif")) { try place(a, b) }
        #expect(try String(contentsOf: b, encoding: .utf8) == "old")
    }
}

/// The whole way through the real scanimage, with SANE's pretend scanner.
@Suite(.serialized, .enabled(if: hasSane)) struct PretendScanner {
    /// A small script in place of plenka: it notes its arguments, copies two pictures and says what plenka says.
    private func pretendPlenka(_ folder: URL, _ script: String) throws -> FilmScanner {
        let program = folder.appendingPathComponent("plenka"), firmware = folder.appendingPathComponent("epson.bin")
        try ("#!/bin/bash\necho \"$@\" >> '\(folder.path)/said'\nif [ \"$1\" = dev ]; then exit 0; fi\n" + script).write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        try (Data(repeating: 1, count: 256) + Data(repeating: 7, count: 65536) + Data([1])).write(to: firmware)
        let known = KnownScanner(vendor: 0x04b8, product: 0x013a, names: ["V600"], driver: Plenka.driver, level: .limited, reason: .none, film: true)
        let plenka = try #require(try Plenka(known, program: program, firmware: firmware))
        #expect(try Data(contentsOf: plenka.home.appendingPathComponent("firmware.bin")) == Data(repeating: 7, count: 65536))
        try plenka.start()
        return FilmScanner(known: known, sane: nil, maker: nil, plenka: plenka, abilities: plenka.abilities)
    }

    @Test func plenkaBringsColourAndInfraredTogether() throws {
        let f = try folder(), picture = f.appendingPathComponent("sample.tif")
        defer { try? FileManager.default.removeItem(at: f) }
        let sane = try FilmScanner.pretend()
        defer { sane.cleanUp() }
        _ = try sane.job().run(ScanRequest(source: try #require(sane.abilities.sources.first), dpi: 75), to: picture)
        let s = try pretendPlenka(f, """
            for last; do :; done
            printf '\\r   50.0%%  1.0 / 2.0 MiB' >&2; cp '\(picture.path)' "$last"; cp '\(picture.path)' "${last%.tiff}-ir.tiff"
            """)
        defer { s.cleanUp() }
        let film = try #require(s.abilities.source(.film)), file = f.appendingPathComponent("a.tif"), dark = f.appendingPathComponent("a-infrared.tif")
        let r = try s.job().run(ScanRequest(source: film, dpi: 3200, area: Area(x: 10, y: 1, width: 24, height: 36), infrared: dark), to: file)
        #expect(r.driver == "plenka" && r.light == .film && r.area.y == Plenka.first && r.area.x == 10)
        for (name, light) in [("a", Source.Light.film), ("a-infrared", .infrared)] {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            #expect(try decoder.decode(ScanRecord.self, from: Data(contentsOf: f.appendingPathComponent(name + ".json"))).light == light)
        }
        let said = try String(contentsOf: f.appendingPathComponent("said"), encoding: .utf8)
        #expect(said.contains("--resolution 3200 --area 10.000,4.600,24.000,32.400 --ice --ir-depth 16 --output"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.path).filter { $0.hasPrefix(".") || $0.hasSuffix(".part") }.isEmpty)
        #expect(throws: ScanError.exists("a-infrared.tif")) { try s.job().run(ScanRequest(source: film, dpi: 400, infrared: dark), to: f.appendingPathComponent("b.tif")) }
        #expect(throws: ScanError.self) { try s.job().run(ScanRequest(source: film, dpi: 1600), to: f.appendingPathComponent("c.tif")) }  // the whole area only as a preview
        #expect(throws: ScanError.notAvailable("infrared without the colours")) {
            try s.job().run(ScanRequest(source: try #require(s.abilities.source(.infrared)), dpi: 1600, area: Area(x: 10, y: 10, width: 9, height: 9)), to: f.appendingPathComponent("d.tif"))
        }
    }

    @Test func plenkaIsAskedToStop() throws {
        let f = try folder()
        defer { try? FileManager.default.removeItem(at: f) }
        let s = try pretendPlenka(f, "trap 'touch \"\(f.path)/stopped\"; echo cancelled >&2; exit 1' INT\nwhile :; do sleep 0.05; done")
        defer { s.cleanUp() }
        let job = s.job()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { job.cancel() }
        #expect(throws: ScanError.cancelled) { try job.run(ScanRequest(source: s.abilities.sources[0], dpi: 400), to: f.appendingPathComponent("a.tif")) }
        #expect(FileManager.default.fileExists(atPath: f.appendingPathComponent("stopped").path))
    }

    /// A small script in place of our Nikon program.
    private func pretendNikon(_ folder: URL, _ script: String) throws -> FilmScanner {
        let program = folder.appendingPathComponent("stillworks-nikon")
        try ("#!/bin/bash\necho \"$@\" >> '\(folder.path)/said'\nif [ \"$1\" = info ]; then printf 'resolutions 400,1000,4000\\nwidth 25.06\\nheight 1708.60\\n'; exit 0; fi\n" + script)
            .write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        let known = KnownScanner(vendor: 0x04b0, product: 0x4001, names: ["LS-50"], driver: Nikon.driver, level: .limited, reason: .none, film: true)
        let nikon = try #require(Nikon(known, program: program, folder: folder))
        return FilmScanner(known: known, nikon: nikon, abilities: try nikon.abilities())
    }

    @Test func nikonBringsColourAndInfraredTogether() throws {
        let f = try folder(), picture = f.appendingPathComponent("sample.tif")
        defer { try? FileManager.default.removeItem(at: f) }
        let sane = try FilmScanner.pretend()
        defer { sane.cleanUp() }
        _ = try sane.job().run(ScanRequest(source: try #require(sane.abilities.sources.first), dpi: 75), to: picture)
        let s = try pretendNikon(f, """
            while [ $# -gt 0 ]; do case "$1" in --output|--infrared) cp -n '\(picture.path)' "$2";; esac; shift; done
            echo 50.0% >&2
            """)
        let film = try #require(s.abilities.source(.film)), file = f.appendingPathComponent("a.tif"), dark = f.appendingPathComponent("a-infrared.tif")
        let r = try s.job().run(ScanRequest(source: film, dpi: 4000, area: Area(x: 0, y: 42.84, width: 25, height: 37), infrared: dark, film: .slide), to: file)
        #expect(r.driver == "nkscan" && r.light == .film && r.area.y == 42.84 && r.straight && !r.arguments.contains { $0.hasPrefix("/") })
        #expect(FileManager.default.fileExists(atPath: dark.path) && FileManager.default.fileExists(atPath: f.appendingPathComponent("a-infrared.json").path))
        let said = try String(contentsOf: f.appendingPathComponent("said"), encoding: .utf8)
        #expect(said.contains("info --usb 4001 --state \(f.path)/stillworks-nikon-16385"))
        #expect(said.contains("--film positive --dpi 4000 --area 0.000,42.840,25.000,37.000 --output"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.path).filter { $0.hasSuffix(".part") }.isEmpty)
        #expect(throws: ScanError.notAvailable("infrared without the colours")) {
            try s.job().run(ScanRequest(source: try #require(s.abilities.source(.infrared)), dpi: 1000), to: f.appendingPathComponent("d.tif"))
        }
        let moved = try pretendNikon(f, "echo 'film-moved: the film was moved since the preview' >&2; exit 1")
        #expect(throws: ScanError.filmMoved) { try moved.job().run(ScanRequest(source: film, dpi: 400), to: f.appendingPathComponent("e.tif")) }
    }

    @Test func nikonIsAskedToStop() throws {
        let f = try folder()
        defer { try? FileManager.default.removeItem(at: f) }
        let s = try pretendNikon(f, "trap 'touch \"\(f.path)/stopped\"; echo cancelled: x >&2; exit 1' INT\nwhile :; do sleep 0.05; done")
        let job = s.job()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { job.cancel() }
        #expect(throws: ScanError.cancelled) { try job.run(ScanRequest(source: s.abilities.sources[0], dpi: 400), to: f.appendingPathComponent("a.tif")) }
        #expect(FileManager.default.fileExists(atPath: f.appendingPathComponent("stopped").path))
    }

    /// A small script in place of Python: it notes its arguments, then does what the test wants.
    private func pretendMinolta(_ folder: URL, _ script: String) throws -> FilmScanner {
        let python = folder.appendingPathComponent("stillworks-python"), program = folder.appendingPathComponent("program.py")
        try ("#!/bin/bash\necho \"$@\" >> '\(folder.path)/said'\n"
            + "if [ \"$4\" = info ]; then printf 'resolutions 675,2700\\nwidth 25.06\\nheight 248.52\\n'; exit 0; fi\n" + script).write(to: python, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: python.path)
        try Data().write(to: program)
        let known = KnownScanner(vendor: 0x132b, product: 0x0012, names: ["5400 II"], driver: Minolta.driver, level: .limited, reason: .none, film: true)
        let minolta = try #require(try Minolta(known, python: python, program: program, home: folder.appendingPathComponent("home")))
        return FilmScanner(known: known, minolta: minolta, abilities: try minolta.abilities())
    }

    @Test func minoltaBringsColourAndInfraredTogether() throws {
        let f = try folder(), picture = f.appendingPathComponent("sample.tif")
        defer { try? FileManager.default.removeItem(at: f) }
        let sane = try FilmScanner.pretend()
        defer { sane.cleanUp() }
        _ = try sane.job().run(ScanRequest(source: try #require(sane.abilities.sources.first), dpi: 75), to: picture)
        let s = try pretendMinolta(f, """
            echo 50.0% >&2
            while [ $# -gt 0 ]; do case "$1" in --output|--infrared) cp '\(picture.path)' "$2";; esac; shift; done
            """)
        let film = try #require(s.abilities.source(.film)), file = f.appendingPathComponent("a.tif"), dark = f.appendingPathComponent("a-infrared.tif")
        let r = try s.job().run(ScanRequest(source: film, dpi: 2700, area: Area(x: 0.5, y: 43, width: 24, height: 36), infrared: dark, film: .blackWhite), to: file)
        #expect(r.driver == "dimage5400" && r.light == .film && FileManager.default.fileExists(atPath: dark.path))
        let said = try String(contentsOf: f.appendingPathComponent("said"), encoding: .utf8)
        #expect(said.contains("program.py scan --usb 0012 --film mono --dpi 2700 --area 0.500,43.000,24.000,36.000 --output"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.path).filter { $0.hasSuffix(".part") }.isEmpty)
        #expect(throws: ScanError.notAvailable("infrared without the colours")) {
            try s.job().run(ScanRequest(source: try #require(s.abilities.source(.infrared)), dpi: 675), to: f.appendingPathComponent("b.tif"))
        }
    }

    @Test func minoltaIsAskedToStop() throws {
        let f = try folder()
        defer { try? FileManager.default.removeItem(at: f) }
        let s = try pretendMinolta(f, "trap 'touch \"\(f.path)/stopped\"; echo \"cancelled: stopped\" >&2; exit 1' INT\nwhile :; do sleep 0.05; done"), job = s.job()
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { job.cancel() }
        #expect(throws: ScanError.cancelled) { try job.run(ScanRequest(source: s.abilities.sources[0], dpi: 675), to: f.appendingPathComponent("a.tif")) }
        #expect(FileManager.default.fileExists(atPath: f.appendingPathComponent("stopped").path))
    }

    @Test(arguments: ["xerox_mfp", "hp3900", "niash", "hp", "mustek_usb", "umax1220u", "rts8891", "sm3840", "sm3600", "epsonds"]) func aMissingScannerIsNotFound(_ driver: String) throws {
        let sane = try Sane(driver: driver, usb: USBNumber(vendor: 0x04b8, product: 0xffff))
        defer { sane.cleanUp() }
        #expect(throws: ScanError.notFound) { try sane.options() }
    }

    @Test func scansAndNeverOverwrites() throws {
        let f = try folder(), s = try FilmScanner.pretend()
        defer { try? FileManager.default.removeItem(at: f); s.cleanUp() }
        let glass = try #require(s.abilities.source(.glass))
        let request = ScanRequest(source: glass, dpi: 150, area: Area(x: 10, y: 10, width: 50, height: 40)), file = f.appendingPathComponent("one.tif")
        let record = try s.job().run(request, to: file)
        #expect(record.bits == 16 && abs(record.pixels[0] - 295) <= 1 && abs(record.pixels[1] - 236) <= 1)
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.path).sorted() == ["one.json", "one.tif"])
        #expect(throws: ScanError.exists("one.tif")) { try s.job().run(request, to: file) }
    }

    /// The driver waits before each part, so the scan is certainly still running.
    private func slow(_ s: FilmScanner) throws -> Source {
        let g = try #require(s.abilities.source(.glass))
        return Source(light: .glass, arguments: g.arguments + ["--read-delay=yes", "--read-delay-duration=200000", "--read-limit=yes", "--read-limit-size=1000"],
                      resolutions: g.resolutions, left: 0, top: 0, width: g.width, height: g.height, perMillimetre: 1, bits: 16, straight: false)
    }

    @Test func cancelLeavesNothingBehind() throws {
        let f = try folder(), s = try FilmScanner.pretend(), job = s.job()
        defer { try? FileManager.default.removeItem(at: f); s.cleanUp() }
        DispatchQueue.global().asyncAfter(deadline: .now() + 1) { job.cancel() }
        let request = ScanRequest(source: try slow(s), dpi: 300)
        #expect(throws: ScanError.cancelled) { try job.run(request, to: f.appendingPathComponent("x.tif")) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.path).isEmpty)
    }

    @Test func refusesASecondScanAndReportsErrors() throws {
        let f = try folder(), s = try FilmScanner.pretend(), job = s.job()
        defer { try? FileManager.default.removeItem(at: f); s.cleanUp() }
        let request = ScanRequest(source: try slow(s), dpi: 300), done = DispatchSemaphore(value: 0)
        DispatchQueue.global().async { _ = try? job.run(request, to: f.appendingPathComponent("x.tif")); done.signal() }
        Thread.sleep(forTimeInterval: 0.5)
        #expect(throws: ScanError.otherScanRunning) { try s.job().run(request, to: f.appendingPathComponent("y.tif")) }
        job.cancel()
        done.wait()
        let g = try #require(s.abilities.source(.glass))
        let broken = Source(light: .glass, arguments: g.arguments + ["--read-return-value=SANE_STATUS_IO_ERROR"], resolutions: g.resolutions, left: 0, top: 0,
                            width: 20, height: 20, perMillimetre: 1, bits: 16, straight: false)
        #expect(throws: ScanError.connection) { try s.job().run(ScanRequest(source: broken, dpi: 75), to: f.appendingPathComponent("z.tif")) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: f.path).isEmpty)
    }

    @Test func endsAScanThatACrashLeftBehind() throws {
        let f = try folder(), s = try FilmScanner.pretend()
        defer { try? FileManager.default.removeItem(at: f); s.cleanUp() }
        let left = s.sane!.process(try ScanRequest(source: try slow(s), dpi: 600).arguments() + ["--format=tiff", "--output-file=\(f.path)/x.part"])
        left.standardError = FileHandle.nullDevice
        try left.run()
        let lock = f.appendingPathComponent("lock").path
        try String(left.processIdentifier).write(toFile: lock, atomically: true, encoding: .utf8)
        Thread.sleep(forTimeInterval: 0.5)
        #expect(left.isRunning)
        let one = try OneAtATime(path: lock)
        one.done()
        Thread.sleep(forTimeInterval: 0.3)
        #expect(!left.isRunning)
    }
}
