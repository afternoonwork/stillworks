import Foundation

/// A scanner that is plugged in and may be used.
public struct FilmScanner: Sendable {
    public let known: KnownScanner
    let sane: Sane?, maker: MakerScanner?, plenka: Plenka?, nikon: Nikon?, minolta: Minolta?  // one of them drives it
    public let abilities: Abilities

    init(known: KnownScanner, sane: Sane? = nil, maker: MakerScanner? = nil, plenka: Plenka? = nil, nikon: Nikon? = nil, minolta: Minolta? = nil, abilities: Abilities) {
        (self.known, self.sane, self.maker, self.plenka, self.nikon, self.minolta, self.abilities) = (known, sane, maker, plenka, nikon, minolta, abilities)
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
        if known.driver == Nikon.driver {
            do {
                guard let nikon = Nikon(known) else { throw ScanError.driverMissing }
                return FilmScanner(known: known, nikon: nikon, abilities: try nikon.abilities())
            } catch {
                if error as? ScanError == .notReady || Nikon.fallback(known) == nil { throw error }
            }
        }
        if known.driver == Minolta.driver {
            do {
                guard let minolta = try Minolta(known) else { throw ScanError.driverMissing }
                return FilmScanner(known: known, minolta: minolta, abilities: try minolta.abilities())
            } catch {
                if let e = error as? ScanError, [.notReady, .busy, .connection].contains(e) { throw e }
                if Minolta.fallback(known) == nil { throw error }
            }
        }
        let sane = try Sane(driver: fallback(known) ?? known.driver, usb: USBNumber(vendor: known.vendor, product: known.product))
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

    /// SANE's driver as the second choice, for scanners that another program drives.
    static func fallback(_ known: KnownScanner) -> String? { Nikon.fallback(known) ?? Minolta.fallback(known) }

    public func job() -> ScanJob { ScanJob(sane: sane, maker: maker, plenka: plenka, nikon: nikon, minolta: minolta, scanner: name) }

    public func cleanUp() { sane?.cleanUp(); maker?.close(); plenka?.cleanUp() }
}
