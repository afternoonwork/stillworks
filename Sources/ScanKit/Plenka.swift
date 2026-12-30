import Foundation

/// The film side of the Epson V600, through the open program plenka. Unlike Epson's own driver it runs on Apple silicon and sees infrared.
/// It scans colour and infrared in one go. Prints on the glass still need Epson's driver.
struct Plenka: Sendable {
    static let driver = "plenka"  // its name in scanners.json
    /// The scanner forgets this program when it is switched off. It belongs to Epson and comes with their driver, which the user installs.
    static let epsons = URL(fileURLWithPath: "/Library/Image Capture/Devices/EPSON Scanner.app/Contents/PlugIns/Interpreter A1.bundle/Contents/Resources/EsfwA1.bin")

    let known: KnownScanner
    let program: URL
    let home: URL

    /// nil if plenka or Epson's file is missing.
    init?(_ known: KnownScanner, program: URL = Files.plenka, firmware: URL = Plenka.epsons) throws {
        guard FileManager.default.isExecutableFile(atPath: program.path), let file = try? Data(contentsOf: firmware), file.count > 65792 else { return nil }
        (self.known, self.program) = (known, program)
        home = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks-plenka-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try file[256..<65792].write(to: home.appendingPathComponent("firmware.bin"))  // without Epson's frame around it; plenka refuses any other content
    }

    func cleanUp() { try? FileManager.default.removeItem(at: home) }

    func process(_ arguments: [String]) -> Process {
        let p = Process()
        p.executableURL = program
        p.arguments = arguments
        p.environment = ["HOME": home.path, "TMPDIR": NSTemporaryDirectory()]  // it keeps the firmware and its settings there
        p.currentDirectoryURL = home
        p.standardInput = FileHandle.nullDevice
        return p
    }

    /// Hands over the firmware if the scanner has none. The scanner then starts anew and moves.
    func start() throws {
        let p = process(["dev", "v600", "--firmware", home.appendingPathComponent("firmware.bin").path]), log = home.appendingPathComponent("start.txt")
        FileManager.default.createFile(atPath: log.path, contents: nil)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = try FileHandle(forWritingTo: log)
        try p.run()
        let end = Date().addingTimeInterval(120)
        while p.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning { p.terminate(); throw ScanError.notReady }
        guard p.terminationStatus == 0 else { throw Self.error((try? String(contentsOf: log, encoding: .utf8)) ?? "") }
    }

    /// Epson's glass, and the film area as plenka's preview shows it.
    var abilities: Abilities {
        func source(_ light: Source.Light, _ width: Double, _ height: Double, straight: Bool) -> Source {
            Source(light: light, arguments: [], resolutions: Source.fractions(of: 6400), left: 0, top: 0, width: width, height: height, perMillimetre: 1, bits: 16, straight: straight)
        }
        return Abilities(sources: [source(.film, 68.3, 242, straight: true), source(.infrared, 68.3, 242, straight: true), source(.glass, 215.9, 297, straight: false)], together: true)
    }

    /// plenka moves the carriages only as far as Epson's own programs were seen to. They cannot start in the first millimetres, so that part of a frame is left out.
    static func reachable(_ request: ScanRequest) -> ScanRequest {
        guard var a = request.area else { return request }
        let end = a.y + a.height
        a.y = max(a.y, Self.first)
        a.height = end - a.y
        return ScanRequest(source: request.source, dpi: request.dpi, area: a, infrared: request.infrared, film: request.film)
    }
    static let first = 4.6  // mm; plenka itself says 4.51

    static func arguments(_ request: ScanRequest, to file: URL) throws -> [String] {
        _ = try request.arguments()  // the usual checks
        if request.area == nil && request.dpi > 400 { throw ScanError.notAvailable("the whole film area above 400 dpi") }
        let area = request.area.map { ["--area", [$0.x, $0.y, $0.width, $0.height].map { String(format: "%.3f", $0) }.joined(separator: ",")] } ?? []
        return ["scan", "--device", "04b8:013a", "--source", "holder", "--depth", "16", "--compression", "none", "--resolution", "\(request.dpi)"] + area
            + (request.infrared == nil ? [] : ["--ice", "--ir-depth", "16"]) + ["--output", file.path]
    }

    static func error(_ text: String) -> ScanError {
        let low = text.lowercased()
        if low.contains("no matching scanner") { return .notFound }
        if low.contains("another program") { return .busy }
        if low.contains("off and on") || low.contains("usb") || low.contains("in time") { return .connection }
        if low.contains("film area") || low.contains("move the carriages") || low.contains("close to the top") { return .notAvailable("this area") }
        return .other(text.split(whereSeparator: \.isNewline).last.map { $0.trimmingCharacters(in: .whitespaces) } ?? "")
    }

    /// Each pass counts from 0 to 100 again.
    static func fraction(_ text: String, passes: Int) -> Double? {
        let numbers = text.components(separatedBy: "% ").dropLast().compactMap { part in Double(String(part.reversed().prefix { "0123456789.".contains($0) }.reversed())) }
        guard let now = numbers.last else { return nil }
        let done = zip(numbers, numbers.dropFirst()).count { $0 > $1 }
        return (Double(min(done, passes - 1)) + now / 100) / Double(passes)
    }
}
