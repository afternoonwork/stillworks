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

/// Plays back a scan of the whole film area as if it were a scanner, for tests and for work on the app without one.
public struct RecordedScanner: ScanDevice {
    public let name = "Recording", level = Level.limited, abilities: Abilities
    let film: RawScan, infrared: RawScan?, dpi: Double, seconds: Double

    public init(film: RawScan, infrared: RawScan? = nil, dpi: Double, seconds: Double = 0) {
        (self.film, self.infrared, self.dpi, self.seconds) = (film, infrared, dpi, seconds)
        let resolutions = [150, 300, 600, 1200, 2400], width = Double(film.width) * 25.4 / dpi, height = Double(film.height) * 25.4 / dpi
        func source(_ light: Source.Light) -> Source {
            Source(light: light, arguments: [], resolutions: resolutions, left: 0, top: 0, width: width, height: height, perMillimetre: 1, bits: 16, straight: true)
        }
        abilities = Abilities(sources: [source(.film)] + (infrared == nil ? [] : [source(.infrared)]))
    }

    public func task() -> any ScanTask { Playback(scanner: self) }

    private final class Playback: ScanTask, @unchecked Sendable {
        let scanner: RecordedScanner
        private let lock = NSLock()
        private var stopped = false
        init(scanner: RecordedScanner) { self.scanner = scanner }

        func cancel() { lock.withLock { stopped = true } }

        func run(_ request: ScanRequest, to file: URL, progress: @escaping @Sendable (Double) -> Void) throws -> ScanRecord {
            let from = request.source.light == .infrared ? scanner.infrared! : scanner.film
            let area = request.area ?? Area(x: 0, y: 0, width: request.source.width, height: request.source.height)
            for i in 0..<20 {
                if lock.withLock({ stopped }) { throw ScanError.cancelled }
                progress(Double(i) / 20)
                Thread.sleep(forTimeInterval: scanner.seconds / 20)
            }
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
            try RawScan(width: w, height: h, channels: 3, values: values).write(file, dpi: Double(request.dpi), raw: true)
            return ScanRecord(file: file.lastPathComponent, scanned: Date(), scanner: scanner.name, driver: "", light: request.source.light, arguments: [],
                              dpi: request.dpi, area: area, pixels: [w, h], bits: 16, straight: true, seconds: scanner.seconds)
        }
    }
}
