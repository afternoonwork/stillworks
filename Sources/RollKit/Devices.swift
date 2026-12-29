import FilmKit
import Foundation
import ScanKit

/// Something that can scan: a real scanner, or a recording in place of one.
public protocol ScanDevice: Sendable {
    var name: String { get }
    var level: Level { get }
    var abilities: Abilities { get }
    func task() -> any ScanTask
}

/// One scan. Blocks while it runs.
public protocol ScanTask: Sendable {
    func run(_ request: ScanRequest, to file: URL, progress: @escaping @Sendable (Double) -> Void) throws -> ScanRecord
    func cancel()
}

extension FilmScanner: ScanDevice {
    public var level: Level { known.level }
    public func task() -> any ScanTask { job() }
}
extension ScanJob: ScanTask {}

/// Plays back a scan of the whole film area, or of the glass, as if it were a scanner, for tests and for work on the app without one.
public struct RecordedScanner: ScanDevice {
    public var name = "Recording"
    public let level = Level.limited, abilities: Abilities
    let film: RawScan?, infrared: RawScan?, glass: RawScan?, wideFilm: RawScan?, dpi: Double, seconds: Double

    public init(film: RawScan? = nil, infrared: RawScan? = nil, glass: RawScan? = nil, wideFilm: RawScan? = nil, dpi: Double, seconds: Double = 0, together: Bool = false) {
        (self.film, self.infrared, self.glass, self.wideFilm, self.dpi, self.seconds) = (film, infrared, glass, wideFilm, dpi, seconds)
        func source(_ light: Source.Light, _ scan: RawScan?) -> Source? {
            scan.map { Source(light: light, arguments: [], resolutions: [150, 300, 600, 1200, 2400], left: 0, top: 0, width: Double($0.width) * 25.4 / dpi,
                              height: Double($0.height) * 25.4 / dpi, perMillimetre: 1, bits: 16, straight: true) }
        }
        abilities = Abilities(sources: [source(.film, film), source(.infrared, infrared), source(.glass, glass), source(.wideFilm, wideFilm)].compactMap(\.self), together: together)
    }

    public func task() -> any ScanTask { Playback(scanner: self) }

    private final class Playback: ScanTask, @unchecked Sendable {
        let scanner: RecordedScanner
        private let lock = NSLock()
        private var stopped = false
        init(scanner: RecordedScanner) { self.scanner = scanner }

        func cancel() { lock.withLock { stopped = true } }

        func run(_ request: ScanRequest, to file: URL, progress: @escaping @Sendable (Double) -> Void) throws -> ScanRecord {
            if let infrared = request.infrared { _ = try run(ScanRequest(source: scanner.abilities.source(.infrared)!, dpi: request.dpi, area: request.area), to: infrared) { _ in } }
            let from = switch request.source.light { case .film: scanner.film!; case .infrared: scanner.infrared!; case .glass: scanner.glass!; case .wideFilm: scanner.wideFilm! }
            let area = request.area ?? Area(x: 0, y: 0, width: request.source.width, height: request.source.height)
            let scale = scanner.dpi / Double(request.dpi), pixels = Double(request.dpi) / 25.4
            let w = Int(area.width * pixels), h = Int(area.height * pixels)
            let xs = (0..<w).map { min(Int((area.x * pixels + Double($0) + 0.5) * scale), from.width - 1) }
            var values: [UInt16] = []
            values.reserveCapacity(w * h * 3)
            for j in 0..<h {
                let y = min(Int((area.y * pixels + Double(j) + 0.5) * scale), from.height - 1)
                for x in xs { for c in 0..<3 { values.append(from[x, y, c]) } }
            }
            guard !FileManager.default.fileExists(atPath: file.path) else { throw ScanError.exists(file.lastPathComponent) }
            let part = file.appendingPathExtension("part")
            try Self.start(w, h).write(to: part)
            defer { try? FileManager.default.removeItem(at: part) }
            let arriving = try FileHandle(forWritingTo: part)
            defer { try? arriving.close() }
            try arriving.seekToEnd()
            for i in 0..<20 {
                if lock.withLock({ stopped }) { throw ScanError.cancelled }
                progress(Double(i) / 20)
                Thread.sleep(forTimeInterval: scanner.seconds / 20)
                if scanner.seconds > 0 { try arriving.write(contentsOf: values[h * i / 20 * w * 3..<h * (i + 1) / 20 * w * 3].withUnsafeBytes { Data($0) }) }
            }
            try RawScan(width: w, height: h, channels: 3, values: values).write(file, dpi: Double(request.dpi), raw: true)
            return ScanRecord(file: file.lastPathComponent, scanned: Date(), scanner: scanner.name, driver: "", light: request.source.light, arguments: [],
                              dpi: request.dpi, area: area, pixels: [w, h], bits: 16, straight: true, seconds: scanner.seconds)
        }

        /// The start of a TIFF as scanimage writes it, before the rows.
        private static func start(_ w: Int, _ h: Int) -> Data {
            var out = Data("II".utf8)
            func put(_ v: Int, _ bytes: Int) { for i in 0..<bytes { out.append(UInt8(truncatingIfNeeded: v >> (8 * i))) } }
            let tags = [(256, 1, w), (257, 1, h), (258, 3, 110), (259, 1, 1), (262, 1, 2), (273, 1, 116), (277, 1, 3), (279, 1, w * h * 6)]
            put(42, 2); put(8, 4); put(tags.count, 2)
            for (tag, count, value) in tags { put(tag, 2); put(tag == 258 ? 3 : 4, 2); put(count, 4); put(value, 4) }
            put(0, 4)
            for _ in 0..<3 { put(16, 2) }
            return out
        }
    }
}
