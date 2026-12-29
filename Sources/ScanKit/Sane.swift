import Foundation

/// Runs `scanimage` with exactly one driver. It is a program of its own, so a crash in a driver cannot take the app down.
public struct Sane: Sendable {
    public let driver: String
    let program: URL
    let configuration: URL

    /// Writes the settings for this driver into a folder of their own.
    public init(driver: String, usb: USBNumber? = nil, folder: URL? = nil) throws {
        let parts = folder ?? Files.sane
        self.driver = driver
        program = parts.appendingPathComponent("scanimage")
        guard FileManager.default.isExecutableFile(atPath: program.path) else { throw ScanError.driverMissing }
        configuration = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks-sane-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: configuration, withIntermediateDirectories: true)
        try "\(driver)\n".write(to: configuration.appendingPathComponent("dll.conf"), atomically: true, encoding: .utf8)
        let own = configuration.appendingPathComponent("\(driver).conf")
        switch driver {
        case "epson", "epson2", "epsonds", "hp":  // by default they also search the network or SCSI
            try (usb.map { String(format: "usb 0x%04x 0x%04x\n", $0.vendor, $0.product) } ?? "usb\n").write(to: own, atomically: true, encoding: .utf8)
        case "pixma":
            try "networking=no\n".write(to: own, atomically: true, encoding: .utf8)
        default:
            let theirs = parts.appendingPathComponent("conf/\(driver).conf")
            if FileManager.default.fileExists(atPath: theirs.path) { try FileManager.default.copyItem(at: theirs, to: own) }
        }
    }

    public func cleanUp() { try? FileManager.default.removeItem(at: configuration) }

    func process(_ arguments: [String]) -> Process {
        let p = Process()
        p.executableURL = program
        p.arguments = ["-d", driver] + arguments  // a driver's name alone opens its first scanner and starts no other driver
        var environment = ProcessInfo.processInfo.environment
        environment["SANE_CONFIG_DIR"] = configuration.path
        environment["SANE_DEBUG_PIXMA"] = "3"  // tells how many lines really arrived
        environment["LC_ALL"] = "C"
        p.environment = environment
        p.currentDirectoryURL = configuration  // drivers also look for settings in the current folder
        p.standardInput = FileHandle.nullDevice
        return p
    }

    /// The driver's settings after these arguments were applied: many change with the source and the mode.
    public func options(_ arguments: [String] = [], seconds: Double = 60) throws -> [Option] {
        let p = process(arguments + ["-A"]), out = Pipe(), errors = Pipe()
        p.standardOutput = out
        p.standardError = errors
        try p.run()
        let limit = DispatchWorkItem { p.terminate() }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds, execute: limit)
        defer { limit.cancel() }
        let said = Collected()
        let reading = DispatchGroup()
        reading.enter()
        DispatchQueue.global().async { said.add(errors.fileHandleForReading.readDataToEndOfFile()); reading.leave() }
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        reading.wait()
        p.waitUntilExit()
        let list = Option.parse(text)
        guard p.terminationReason == .exit, p.terminationStatus == 0, !list.isEmpty else { throw error(p, said.text) }
        return list
    }

    /// What an ended scanimage meant. Some drivers crash when their scanner is not there, instead of saying so.
    func error(_ p: Process, _ text: String) -> ScanError {
        let crashed = p.terminationReason == .uncaughtSignal && p.terminationStatus == SIGSEGV
        return crashed && ["hp3900", "niash", "sm3840"].contains(driver) && !text.contains("Progress") ? .notFound : .from(text)
    }

    /// Asks the driver, step by step, what the scanner can do.
    public func abilities() throws -> Abilities { try Self.abilities(driver) { try options($0) } }

    static func abilities(_ driver: String, asking options: ([String]) throws -> [Option]) throws -> Abilities {
        let start = try options([])
        let named = start["source"]?.words ?? []
        var found: [Source] = []
        func add(_ light: Source.Light, _ source: String?, infraredMode: Bool = false) throws {
            let pick = source.map { ["--source=\($0)"] } ?? []
            let at = pick.isEmpty ? start : try options(pick)
            let modes = at["mode"]?.words ?? []
            var arguments = pick
            if infraredMode {
                guard modes.contains("Infrared") else { return }
                arguments.append("--mode=Infrared")
            } else if let mode = Words.colour.first(where: modes.contains) {
                arguments.append("--mode=\(mode)")
            }
            var now = arguments == pick ? at : try options(arguments)
            var bits = arguments.contains { $0.contains("48") || $0.contains("bit Color") } ? 16 : 8
            if let depth = now["depth"], case .numbers(let all) = depth.values, let most = all.filter({ $0 <= 16 }).max(), most > 1 {
                arguments.append("--depth=\(Int(most))")
                bits = most > 8 ? 16 : 8
                now = try options(arguments)
            } else if driver == "pixma", light != .glass {
                bits = 16  // film is always 16 bits there, measured on the 8800F
            }
            let plain = Words.untouched(now)
            arguments += plain.arguments
            if driver == "niash" { arguments.append(Words.niashCurve) }
            guard let source = Source(light: light, arguments: arguments, options: now, bits: bits,
                                      straight: plain.straight || Words.alwaysStraight.contains(driver) || (Words.straightAt16.contains(driver) && bits == 16)) else { return }
            found.append(source)
        }
        if Words.filmOnly.contains(driver) {
            try add(.film, nil)
        } else if driver == "avision", start["frame"] != nil || start["autofocus"] != nil {  // Minolta's film scanners; some call their film "Normal"
            try add(.film, Words.film.first(where: named.contains) ?? named.first)
        } else {
            if let glass = Words.glass.first(where: named.contains) { try add(.glass, glass) } else if named.isEmpty { try add(.glass, nil) }
            if let film = Words.film.first(where: named.contains) {
                try add(.film, film)
                if let wide = Words.wideFilm.first(where: named.contains) { try add(.wideFilm, wide) }
                if let infrared = Words.infraredSource.first(where: named.contains) { try add(.infrared, infrared) } else { try add(.infrared, film, infraredMode: true) }
            }
        }
        guard !found.isEmpty else { throw ScanError.nothingUsable }
        return Abilities(sources: found)
    }
}

extension Source {
    /// The finest resolution and its whole fractions from 75 dpi, the coarsest first.
    static func fractions(of finest: Int) -> [Int] {
        [48, 24, 16, 12, 8, 6, 4, 3, 2, 1].filter { finest % $0 == 0 }.map { finest / $0 }.filter { $0 >= 75 }
    }

    init?(light: Light, arguments: [String], options: [Option], bits: Int, straight: Bool) {
        guard let resolution = options["resolution"], let x = options["x"], let y = options["y"], let l = options["l"], let t = options["t"],
              case .range(let xs, _) = x.values, case .range(let ys, _) = y.values,
              case .range(let ls, _) = l.values, case .range(let ts, _) = t.values else { return nil }
        let list: [Int]
        switch resolution.values {
        case .numbers(let n): list = n.map { Int($0) }.sorted()
        case .range(let r, let step):  // the finest and its whole fractions, so that the scanner leaves out dots and invents none
            list = Self.fractions(of: Int(r.upperBound))
                .filter { Double($0) >= r.lowerBound && (step <= 0 || (Double($0) - r.lowerBound).remainder(dividingBy: step) == 0) }
        default: return nil
        }
        guard !list.isEmpty else { return nil }
        // Nikon's drivers count in dots of the finest resolution
        let unit = x.unit == "pel" ? Double(list.last!) / 25.4 : 1
        self.init(light: light, arguments: arguments, resolutions: list, left: ls.lowerBound / unit, top: ts.lowerBound / unit,
                  width: xs.upperBound / unit, height: ys.upperBound / unit, perMillimetre: unit, bits: bits, straight: straight)
    }
}

/// Text from another thread.
final class Collected: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    func add(_ more: Data) { lock.withLock { data.append(more) } }
    var text: String { lock.withLock { String(decoding: data, as: UTF8.self) } }
}
