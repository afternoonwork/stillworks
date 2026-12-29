import Foundation

/// A scanner that is plugged in and may be used.
public struct FilmScanner: Sendable {
    public let known: KnownScanner
    let sane: Sane?, maker: MakerScanner?, plenka: Plenka?, film: FilmProgram?  // one of them drives it
    public let abilities: Abilities

    init(known: KnownScanner, sane: Sane? = nil, maker: MakerScanner? = nil, plenka: Plenka? = nil, film: FilmProgram? = nil, abilities: Abilities) {
        (self.known, self.sane, self.maker, self.plenka, self.film, self.abilities) = (known, sane, maker, plenka, film, abilities)
    }
    public var name: String { known.names[0] }

    /// Finds the best supported scanner that is plugged in and asks what it can do. Takes a few seconds.
    public static func connect() throws -> FilmScanner {
        guard let known = USB.scanners().first else { throw ScanError.notFound }
        return try connect(known)
    }

    public static func connect(_ known: KnownScanner) throws -> FilmScanner {
        guard known.level != .unsupported else { throw ScanError.unsupported(known.names[0], known.reason) }
        try OneAtATime().done()  // refuses while a scan runs, and ends one that a crash left behind
        if known.driver == Plenka.driver, let plenka = try Plenka(known) {
            do {
                try plenka.start()
                return FilmScanner(known: known, plenka: plenka, abilities: plenka.abilities)
            } catch {
                plenka.cleanUp()
                if error as? ScanError != .busy { throw error }  // macOS may hold the scanner for Epson's driver, which then has to do
            }
        }
        if [MakerScanner.driver, Plenka.driver].contains(known.driver) {
            let maker = try MakerScanner(known)
            do { return FilmScanner(known: known, maker: maker, abilities: try maker.abilities()) } catch { maker.close(); throw error }
        }
        if [FilmProgram.nikon, FilmProgram.minolta].contains(known.driver) {
            do {
                guard let film = try FilmProgram(known) else { throw ScanError.driverMissing }
                return FilmScanner(known: known, film: film, abilities: try film.abilities())
            } catch {
                if let e = error as? ScanError, e == .notReady || known.driver == FilmProgram.minolta && [.busy, .connection].contains(e) { throw e }
                if FilmProgram.fallback(known) == nil { throw error }
            }
        }
        let sane = try Sane(driver: FilmProgram.fallback(known) ?? known.driver, usb: USBNumber(vendor: known.vendor, product: known.product))
        do { return FilmScanner(known: known, sane: sane, abilities: try sane.abilities()) } catch {
            sane.cleanUp()
            throw error as? ScanError == .notFound ? ScanError.notReady : error  // macOS sees it, the driver does not yet
        }
    }

    /// SANE's pretend scanner, for tests and for trying the app without hardware.
    public static func pretend(folder: URL? = nil) throws -> FilmScanner {
        let known = KnownScanner(vendor: 0, product: 0, names: ["Pretend scanner"], driver: "test", level: .limited, reason: .none, film: false)
        let sane = try Sane(driver: "test", folder: folder)
        return FilmScanner(known: known, sane: sane, abilities: try sane.abilities())
    }

    public func job() -> ScanJob { ScanJob(sane: sane, maker: maker, plenka: plenka, film: film, scanner: name) }

    public func cleanUp() { sane?.cleanUp(); maker?.close(); plenka?.cleanUp() }
}
