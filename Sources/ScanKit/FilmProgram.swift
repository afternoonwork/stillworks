import Foundation

/// Film scanners that our own small program drives, see Scripts/film: Nikon's LS-40, LS-50 and LS-5000 on the open library nkscan, and Minolta's Elite 5400 and
/// 5400 II after the open driver dimage5400. It scans colour and infrared in one go and lays the pictures of a strip one below the other on one long film area.
struct FilmProgram: Sendable {
    static let nikon = "nkscan", minolta = "dimage5400"  // their names in scanners.json

    let known: KnownScanner
    let program: URL
    /// What the program has to know the next time, also after the app ended: where the pictures of a Nikon strip lie, and the light that a Minolta measured
    /// while no holder was in it.
    let state: URL
    let log: URL

    /// nil if the program is missing.
    init?(_ known: KnownScanner, program: URL = Files.film, folder: URL = Files.support) throws {
        guard FileManager.default.isExecutableFile(atPath: program.path) else { return nil }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        (self.known, self.program) = (known, program)
        state = folder.appendingPathComponent(String(format: "scanner-%04x", known.product))
        log = state.appendingPathExtension("txt")
    }

    /// SANE's driver, for when ours does not get along with the scanner: one picture of the film, no infrared. It has never been tried with the LS-5000,
    /// and does not know the 5400 II.
    static func fallback(_ known: KnownScanner) -> String? {
        switch (known.driver, known.product) {
        case (nikon, 0x4000), (nikon, 0x4001): "coolscan3"
        case (minolta, 0x400e): "avision"
        default: nil
        }
    }

    func process(_ command: String, _ arguments: [String]) -> Process {
        let p = Process()
        p.executableURL = program
        p.arguments = [command, "--usb", String(format: "%04x", known.product), "--state", state.path] + arguments
        p.environment = ["TMPDIR": NSTemporaryDirectory()]
        p.standardInput = FileHandle.nullDevice
        return p
    }

    /// Asks the scanner for its resolutions and the size of its film area. Without a holder a Minolta measures its light first, which takes a while.
    func abilities() throws -> Abilities {
        let p = process("info", [])
        FileManager.default.createFile(atPath: log.path, contents: nil)
        let file = try FileHandle(forWritingTo: log)
        (p.standardOutput, p.standardError) = (file, file)
        try p.run()
        let end = Date().addingTimeInterval(300)
        while p.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); throw ScanError.notReady }
        let said = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        guard p.terminationStatus == 0 else { throw Self.error(said) }
        guard let found = Self.abilities(said) else { throw ScanError.nothingUsable }
        return found
    }

    static func abilities(_ text: String) -> Abilities? {
        func value(_ name: String) -> Substring? { text.split(separator: "\n").first { $0.hasPrefix(name + " ") }?.dropFirst(name.count + 1) }
        let resolutions = value("resolutions")?.split(separator: ",").compactMap { Int($0) } ?? []
        guard !resolutions.isEmpty, let width = value("width").flatMap({ Double($0) }), let height = value("height").flatMap({ Double($0) }), width > 1, height > 1 else { return nil }
        return Abilities(sources: [.film, .infrared].map {
            Source(light: $0, arguments: [], resolutions: resolutions, left: 0, top: 0, width: width, height: height, perMillimetre: 1, bits: 16, straight: true)
        }, together: true)
    }

    static func arguments(_ request: ScanRequest) throws -> [String] {
        _ = try request.arguments()  // the usual checks
        let area = request.area.map { ["--area", [$0.x, $0.y, $0.width, $0.height].map { String(format: "%.3f", $0) }.joined(separator: ",")] } ?? []
        return ["--film", request.film.rawValue, "--dpi", "\(request.dpi)"] + area
    }

    /// The program ends with one line: a word for us and a sentence.
    static func error(_ text: String) -> ScanError {
        let line = text.split(whereSeparator: \.isNewline).last { !$0.hasSuffix("%") } ?? ""
        let parts = line.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
        switch parts.first {
        case "not-found": return .notReady  // macOS sees it
        case "busy": return .busy
        case "connection": return .connection
        case "no-film": return .noFilm
        case "film-moved": return .filmMoved
        case "cancelled": return .cancelled
        case "other" where parts.count == 2: return .other(parts[1])
        default: return .other(String(line))
        }
    }

    static func fraction(_ text: String) -> Double? { text.split(separator: "\n").last { $0.hasSuffix("%") }.flatMap { Double($0.dropLast()) }.map { $0 / 100 } }
}
