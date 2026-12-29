import Foundation
import ImageIO

/// A rectangle on the scanner in mm, from the top left of the whole area.
public struct Area: Sendable, Equatable, Codable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { self.x = x; self.y = y; self.width = width; self.height = height }
}

public struct ScanRequest: Sendable {
    /// What lies in the scanner, for drivers that look for the pictures themselves.
    public enum Film: String, Sendable { case slide = "positive", negative, blackWhite = "mono" }

    public let source: Source
    public let dpi: Int
    public let area: Area?  // nil is everything
    public let infrared: URL?  // where to put the infrared picture of the same scan, only for scanners with `Abilities.together`
    public let film: Film
    public init(source: Source, dpi: Int, area: Area? = nil, infrared: URL? = nil, film: Film = .negative) {
        (self.source, self.dpi, self.area, self.infrared, self.film) = (source, dpi, area, infrared, film)
    }

    func arguments() throws -> [String] {
        guard source.resolutions.contains(dpi) else { throw ScanError.notAvailable("\(dpi) dpi") }
        let a = area ?? Area(x: 0, y: 0, width: source.width, height: source.height)
        guard a.x >= 0, a.y >= 0, a.width >= 1, a.height >= 1, a.x + a.width <= source.width + 0.01, a.y + a.height <= source.height + 0.01 else {
            throw ScanError.notAvailable("this area")
        }
        // scanimage writes TIFF files, whose sizes have 32 bits
        let mm = Double(dpi) / 25.4, bytes = a.width * mm * a.height * mm * Double((source.light == .infrared ? 1 : 3) * source.bits / 8)
        guard bytes < Double(UInt32.max) - 4096 else { throw ScanError.tooLarge }
        func units(_ mm: Double) -> String { source.perMillimetre == 1 ? String(format: "%.3f", mm) : String(Int((mm * source.perMillimetre).rounded(.down))) }
        // the driver may reset the resolution when the source changes, so the source's arguments come first
        return source.arguments + ["--resolution=\(dpi)", "-l", units(source.left + a.x), "-t", units(source.top + a.y), "-x", units(a.width), "-y", units(a.height)]
    }
}

/// What is known about a finished scan. Kept beside the file as JSON.
public struct ScanRecord: Codable, Sendable, Equatable {
    public let file: String
    public let scanned: Date
    public let scanner: String
    public let driver: String
    public let light: Source.Light
    public let arguments: [String]
    public let dpi: Int
    public let area: Area
    public let pixels: [Int]  // width, height
    public let bits: Int
    public let straight: Bool
    public let seconds: Double
    public var missingLines: Int = 0

    public init(file: String, scanned: Date, scanner: String, driver: String, light: Source.Light, arguments: [String], dpi: Int, area: Area,
                pixels: [Int], bits: Int, straight: Bool, seconds: Double, missingLines: Int = 0) {
        (self.file, self.scanned, self.scanner, self.driver, self.light, self.arguments, self.dpi, self.area) = (file, scanned, scanner, driver, light, arguments, dpi, area)
        (self.pixels, self.bits, self.straight, self.seconds, self.missingLines) = (pixels, bits, straight, seconds, missingLines)
    }
}

/// One scan. Make a new one for each.
public final class ScanJob: @unchecked Sendable {
    let sane: Sane?, maker: MakerScanner?, plenka: Plenka?, nikon: Nikon?, minolta: Minolta?, scanner: String  // one of the five drives it
    var stallSeconds = 180.0  // the lamp warms up and the scanner measures itself without sending anything
    var cancelSeconds = 60.0
    private let lock = NSLock()
    private var wantsCancel = false

    init(sane: Sane?, maker: MakerScanner? = nil, plenka: Plenka? = nil, nikon: Nikon? = nil, minolta: Minolta? = nil, scanner: String) {
        (self.sane, self.maker, self.plenka, self.nikon, self.minolta, self.scanner) = (sane, maker, plenka, nikon, minolta, scanner)
        if plenka != nil || nikon != nil { cancelSeconds = 240 }  // they only stop while the picture arrives, and measure or focus for a while before
        if nikon != nil { stallSeconds = 600 }  // it focuses first, and some send nothing before the whole picture is scanned
        if minolta != nil { (stallSeconds, cancelSeconds) = (600, 900) }  // it always reads a picture to its end, and measures itself without a word
    }

    /// The driver ends the scan properly and sends the carriage home. That can take some seconds.
    public func cancel() { lock.withLock { wantsCancel = true } }
    private var cancelled: Bool { lock.withLock { wantsCancel } }

    /// Scans into `file`, a .tif that must not exist yet. Blocks, so call it away from the main thread.
    @discardableResult
    public func run(_ request: ScanRequest, to file: URL, progress: @escaping @Sendable (Double) -> Void = { _ in }) throws -> ScanRecord {
        let manager = FileManager.default
        func side(_ f: URL) -> URL { f.deletingPathExtension().appendingPathExtension("json") }
        let request = plenka != nil && request.source.light != .glass ? Plenka.reachable(request) : request
        let part = file.appendingPathExtension("part"), dark = request.infrared?.appendingPathExtension("part")
        for f in [file, request.infrared].compactMap(\.self).flatMap({ [$0, side($0)] }) where manager.fileExists(atPath: f.path) { throw ScanError.exists(f.lastPathComponent) }
        let together = plenka != nil || nikon != nil || minolta != nil
        if request.infrared != nil, !together || request.source.light != .film { throw ScanError.notAvailable("infrared together with this picture") }
        if together, request.source.light == .infrared { throw ScanError.notAvailable("infrared without the colours") }
        var arguments = try request.arguments(), driver = sane?.driver ?? MakerScanner.driver
        try manager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        let one = try OneAtATime()
        defer { one.done() }
        defer { for f in [part, dark].compactMap(\.self) { try? manager.removeItem(at: f) } }

        let started = Date()
        var missing = 0
        if let plenka, request.source.light == .glass {
            if cancelled { throw ScanError.cancelled }
            let epson = try MakerScanner(plenka.known)
            defer { epson.close() }
            guard let glass = try epson.abilities().source(.glass), glass.resolutions.contains(request.dpi) else { throw ScanError.notAvailable("\(request.dpi) dpi") }
            try epson.scan(request, to: part, stall: stallSeconds, cancelled: { self.cancelled }, progress: progress)
        } else if let plenka {
            // plenka wants names that end in .tiff and gives the infrared picture a name of its own
            let folder = file.deletingLastPathComponent().appendingPathComponent(".plenka-\(UUID().uuidString)")
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
            defer { try? manager.removeItem(at: folder) }
            arguments = try Plenka.arguments(request, to: folder.appendingPathComponent("scan.tiff"))
            driver = Plenka.driver
            _ = try scan(plenka.process(arguments), log: plenka.home.appendingPathComponent("log.txt"), one, progress,
                         fraction: { Plenka.fraction($0, passes: dark == nil ? 1 : 2) }, error: { _, text in Plenka.error(text) })
            arguments.removeLast(2)  // the folder is gone after the scan
            try manager.moveItem(at: folder.appendingPathComponent("scan.tiff"), to: part)
            if let dark { try manager.moveItem(at: folder.appendingPathComponent("scan-ir.tiff"), to: dark) }
        } else if let nikon {
            arguments = try Nikon.arguments(request)
            driver = Nikon.driver
            for f in [part, dark].compactMap(\.self) { try? manager.removeItem(at: f) }  // it does not write over a file
            _ = try scan(nikon.process("scan", arguments + ["--output", part.path] + (dark.map { ["--infrared", $0.path] } ?? [])), log: nikon.log, one, progress,
                         fraction: Nikon.fraction, error: { _, text in Nikon.error(text) })
        } else if let minolta {
            arguments = try Minolta.arguments(request)
            driver = Minolta.driver
            for f in [part, dark].compactMap(\.self) { try? manager.removeItem(at: f) }  // it does not write over a file
            _ = try scan(minolta.process("scan", arguments + ["--output", part.path] + (dark.map { ["--infrared", $0.path] } ?? [])), log: minolta.log, one, progress,
                         fraction: Minolta.fraction, error: { _, text in Minolta.error(text) })
        } else if let maker {
            if cancelled { throw ScanError.cancelled }
            try maker.scan(request, to: part, stall: stallSeconds, cancelled: { self.cancelled }, progress: progress)
        } else if let sane {
            missing = try lines(scan(sane.process(arguments + ["--format=tiff", "--progress", "--output-file=\(part.path)"]), log: sane.configuration.appendingPathComponent("log.txt"), one, progress,
                                     fraction: Self.fraction, error: { p, text in
                let error = sane.error(p, text)
                return error == .notFound && USB.scanners().contains(where: { $0.driver == sane.driver || FilmScanner.fallback($0) == sane.driver }) ? .notReady : error
            }))
        }
        let seconds = (Date().timeIntervalSince(started) * 10).rounded() / 10
        /// Writes what is known beside the file, then gives the file its name.
        func finish(_ part: URL, _ file: URL, _ light: Source.Light) throws -> ScanRecord {
            let (width, height, bits) = try size(of: part)
            // what really arrived: drivers round, and the 8800F promises 297 mm of film but lights only 250
            let a = Area(x: request.area?.x ?? 0, y: request.area?.y ?? 0, width: Double(width) / Double(request.dpi) * 25.4, height: Double(height) / Double(request.dpi) * 25.4)
            let record = ScanRecord(file: file.lastPathComponent, scanned: started, scanner: scanner, driver: driver, light: light, arguments: arguments,
                                    dpi: request.dpi, area: a, pixels: [width, height], bits: bits, straight: request.source.straight,
                                    seconds: seconds, missingLines: missing)
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            encoder.dateEncodingStrategy = .iso8601
            try encoder.encode(record).write(to: side(file), options: .withoutOverwriting)
            do { try place(part, file) } catch { try? manager.removeItem(at: side(file)); throw error }
            return record
        }
        // the infrared picture first: a colour picture that is there is complete
        if let dark, let infrared = request.infrared { _ = try finish(dark, infrared, .infrared) }
        do {
            let record = try finish(part, file, request.source.light)
            progress(1)
            return record
        } catch {
            if let infrared = request.infrared { for f in [infrared, side(infrared)] { try? manager.removeItem(at: f) } }
            throw error
        }
    }

    private func scan(_ p: Process, log: URL, _ one: OneAtATime, _ progress: @Sendable (Double) -> Void,
                      fraction: (String) -> Double?, error: (Process, String) -> ScanError) throws -> String {
        if cancelled { throw ScanError.cancelled }
        // A file and no pipe: if the app dies, a closed pipe counts as Ctrl+C for scanimage, and the next real one
        // then cuts the scan off so hard that the 8800F had to be switched off and on.
        FileManager.default.createFile(atPath: log.path, contents: nil)
        p.standardOutput = FileHandle.nullDevice
        p.standardError = try FileHandle(forWritingTo: log)
        func said() -> String { String(decoding: (try? Data(contentsOf: log)) ?? Data(), as: UTF8.self) }
        try p.run()
        one.remember(p.processIdentifier)
        var stalled = false, before = 0, news = Date()
        while p.isRunning {
            Thread.sleep(forTimeInterval: 0.1)
            let text = said()
            if text.utf8.count != before { before = text.utf8.count; news = Date() }
            if let fraction = fraction(text) { progress(min(fraction, 0.999)) }
            stalled = -news.timeIntervalSinceNow > stallSeconds
            if cancelled || stalled { break }
        }
        if p.isRunning { try stop(p) }
        if cancelled { throw ScanError.cancelled }
        if stalled { throw ScanError.stalled }
        guard p.terminationReason == .exit, p.terminationStatus == 0 else {
            throw error(p, said())
        }
        return said()
    }

    private func stop(_ p: Process) throws {
        p.interrupt()  // only once: a second signal would end scanimage in the middle of the scan
        let end = Date().addingTimeInterval(cancelSeconds)
        while p.isRunning, Date() < end { Thread.sleep(forTimeInterval: 0.05) }
        if p.isRunning {
            kill(p.processIdentifier, SIGKILL)
            throw ScanError.cancelFailed
        }
    }

    static func fraction(_ text: String) -> Double? {
        guard let at = text.range(of: "Progress: ", options: .backwards), let end = text[at.upperBound...].firstIndex(of: "%") else { return nil }
        return Double(text[at.upperBound..<end]).map { $0 / 100 }
    }

    /// Lines the pixma driver reports as missing. A few at the end are normal, more than 1% is a broken scan.
    private func lines(_ text: String) throws -> Int {
        guard let m = text.firstMatch(of: /expected \((\d+) lines\) but \d+ received \((\d+) lines\)/), let wanted = Int(m.1), let got = Int(m.2) else { return 0 }
        if wanted - got > wanted / 100 { throw ScanError.incomplete(got: got, wanted: wanted) }
        return wanted - got
    }

    /// Checks that the file holds a whole picture: scanimage writes the size first and the picture afterwards.
    private func size(of file: URL) throws -> (Int, Int, Int) {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
              let p = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = p[kCGImagePropertyPixelWidth] as? Int, let height = p[kCGImagePropertyPixelHeight] as? Int,
              let bits = p[kCGImagePropertyDepth] as? Int, width > 0, height > 0 else { throw ScanError.other("no picture arrived") }
        let channels = (p[kCGImagePropertyColorModel] as? String) == (kCGImagePropertyColorModelGray as String) ? 1 : 3
        let row = (width * channels * bits + 7) / 8
        let bytes = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        if bytes < row * height { throw ScanError.incomplete(got: bytes / row, wanted: height) }
        return (width, height, bits)
    }
}

/// Gives a finished file its name without ever replacing another one.
func place(_ part: URL, _ file: URL) throws {
    if renamex_np(part.path, file.path, UInt32(RENAME_EXCL)) == 0 { return }
    if errno == EEXIST { throw ScanError.exists(file.lastPathComponent) }
    // some disks, for example exFAT, cannot rename with this promise
    if FileManager.default.fileExists(atPath: file.path) { throw ScanError.exists(file.lastPathComponent) }
    try FileManager.default.moveItem(at: part, to: file)
}

/// Two scans at once would confuse the scanner, also from two copies of the app. The lock ends by itself if the app crashes.
/// scanimage would then go on alone and block the scanner, so the file also holds its number and the next scan ends it.
struct OneAtATime {
    private let file: Int32

    init(path: String = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks.lock").path) throws {
        file = open(path, O_CREAT | O_RDWR | O_CLOEXEC, 0o600)
        guard file >= 0 else { throw ScanError.other("no lock file") }
        if flock(file, LOCK_EX | LOCK_NB) != 0 { close(file); throw ScanError.otherScanRunning }
        var bytes = [UInt8](repeating: 0, count: 16)
        let count = pread(file, &bytes, bytes.count, 0)
        if count > 0, let left = pid_t(String(decoding: bytes[..<count], as: UTF8.self)), Self.isScan(left) {
            kill(left, SIGINT)
            for _ in 0..<600 where Self.isScan(left) { usleep(100_000) }
            if Self.isScan(left) { kill(left, SIGKILL) }
        }
        remember(nil)
    }

    func remember(_ process: pid_t?) {
        ftruncate(file, 0)
        if let process { _ = String(process).withCString { pwrite(file, $0, strlen($0), 0) } }
    }

    func done() { remember(nil); close(file) }

    /// The number may belong to another program by now.
    private static func isScan(_ process: pid_t) -> Bool {
        var path = [CChar](repeating: 0, count: 4096)
        guard proc_pidpath(process, &path, UInt32(path.count)) > 0 else { return false }
        let name = String(decoding: path.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return ["/scanimage", "/plenka", "/stillworks-nikon", "/stillworks-python"].contains(where: name.hasSuffix)
    }
}
