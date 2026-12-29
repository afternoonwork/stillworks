import Foundation

/// Minolta's DiMAGE Scan Elite 5400 and 5400 II through the open driver dimage5400, see Scripts/minolta. It is written in Python, so a small Python comes along.
/// It scans colour and infrared in one go and lays the slots of the film holder one below the other on one long film area.
struct Minolta: Sendable {
    static let driver = "dimage5400"  // its name in scanners.json

    let known: KnownScanner
    let python: URL, program: URL
    /// The scanner measures its light only while no holder is in it, so what it measured has to stay when the app ends.
    let home: URL
    let log: URL

    /// nil if a part is missing.
    init?(_ known: KnownScanner, python: URL = Files.python, program: URL = Files.minolta, home: URL = Files.support.appendingPathComponent("minolta")) throws {
        guard FileManager.default.isExecutableFile(atPath: python.path), FileManager.default.fileExists(atPath: program.path) else { return nil }
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        (self.known, self.python, self.program, self.home) = (known, python, program, home)
        log = home.appendingPathComponent("log.txt")
    }

    /// SANE's driver, for when dimage5400 does not get along with the older scanner: no infrared.
    static func fallback(_ known: KnownScanner) -> String? { known.driver == driver && known.product == 0x400e ? "avision" : nil }

    func process(_ command: String, _ arguments: [String]) -> Process {
        let p = Process()
        p.executableURL = python
        p.arguments = ["-I", "-B", program.path, command, "--usb", String(format: "%04x", known.product)] + arguments  // -B: nothing may be written into the app
        p.environment = ["HOME": home.path, "TMPDIR": NSTemporaryDirectory()]
        p.standardInput = FileHandle.nullDevice
        return p
    }

    /// Asks the scanner for its resolutions and film area. Without a holder it measures its light first, which takes a while.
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
        case "cancelled": return .cancelled
        case "other" where parts.count == 2: return .other(parts[1])
        default: return .other(String(line))
        }
    }

    static func fraction(_ text: String) -> Double? { text.split(separator: "\n").last { $0.hasSuffix("%") }.flatMap { Double($0.dropLast()) }.map { $0 / 100 } }
}
