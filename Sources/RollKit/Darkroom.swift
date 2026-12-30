import CoreGraphics
import FilmKit
import Foundation
import ScanKit

/// Develops pictures away from the main thread and remembers the small copies, so that a control answers at once.
public actor Darkroom {
    private var copies: [URL: RawScan] = [:], order: [URL] = []
    public static let longest = 1800
    private static let remembered = 6  // pixels, and copies of about 13 MB each; reading one again takes 30 ms

    /// The picture for the screen, or in full size if `full`. crop: false shows the film border too.
    func image(_ picture: Picture, in folder: RollFolder, full: Bool = false, cropped: Bool = true) throws -> CGImage? {
        try Task.checkCancellation()  // a roll that was closed meanwhile would keep the next one waiting
        guard let scan = picture.scan, let file = picture.file else { return nil }
        let url = folder.file(file), raw = full ? try RawScan.read(url).scan : try copy(url)
        return try scan.roll.developed(raw, scan.points, look: picture.look, crop: cropped ? picture.crop ?? scan.crop : Crop(), as: UInt8.self).image()
    }

    /// Temperature and tint that make this place grey. x and y: shares of the shown picture.
    func neutral(_ picture: Picture, in folder: RollFolder, x: Double, y: Double) throws -> (temperature: Double, tint: Double)? {
        guard let scan = picture.scan, scan.roll.kind != .blackWhite, let file = picture.file else { return nil }
        let raw = try copy(folder.file(file)), at = (picture.crop ?? scan.crop).inScan(x, y, picture.look)
        let px = Int(at.x * Double(raw.width)), py = Int(at.y * Double(raw.height)), patch = raw.part(x: px - 4..<px + 5, y: py - 4..<py + 5)
        return patch.values.isEmpty ? nil : scan.roll.neutral(patch.small(), scan.points)
    }

    private func copy(_ url: URL) throws -> RawScan {
        if let known = copies[url] { return known }
        let small = try RawScan.read(url, longest: Self.longest)
        copies[url] = small
        order.append(url)
        if order.count > Self.remembered { copies[order.removeFirst()] = nil }
        return small
    }
}

/// What to write for each picture.
public struct Export: Codable, Sendable, Equatable {
    public var jpeg = true, tiff = false
    public var raw = false, infrared = false  // as they came from the scanner, for other apps
    public init() {}
    public var isEmpty: Bool { !keepsPictures && !infrared }
    var keepsPictures: Bool { jpeg || tiff || raw }  // an infrared scan alone is no picture

    /// The highest number among the exported files whose names begin like this, 0 if there are none.
    /// Only two or three digits count, so that a year or a camera's number is not taken for one.
    static func highestNumber(after start: String, in target: URL) -> Int {
        let start = start.lowercased(), files = (try? FileManager.default.contentsOfDirectory(atPath: target.path)) ?? []
        return files.map { $0.lowercased() }.filter { $0.hasPrefix(start) }.compactMap {
            match(#"^(\d{2,3})( raw| infrared)?( \(\d+\))?\.(jpg|tif)$"#, String($0.dropFirst(start.count)))?[1].flatMap { Int($0) }
        }.max() ?? 0
    }

    /// Writes one picture and returns the new files. A name that is taken gets a number, nothing is replaced.
    func write(_ picture: Picture, named name: String, from folder: RollFolder, to target: URL) throws -> [URL] {
        guard let scan = picture.scan, let file = picture.file else { return [] }
        func free(_ addition: String, _ type: String) -> URL {
            (1...).lazy.map { target.appendingPathComponent(name + addition + ($0 == 1 ? "" : " (\($0))") + "." + type) }
                .first { !FileManager.default.fileExists(atPath: $0.path) }!
        }
        var written: [URL] = []
        for (addition, original) in [(" raw", raw ? scan.file : nil), (" infrared", infrared ? scan.infrared : nil)] {
            guard let original else { continue }
            let url = free(addition, "tif")
            try FileManager.default.copyItem(at: folder.file(original), to: url)
            written.append(url)
        }
        guard jpeg || tiff else { return written }
        let whole = try RawScan.read(folder.file(file)).scan, crop = picture.crop ?? scan.crop, dpi = Double(scan.dpi)
        if jpeg {
            let url = free("", "jpg")
            try scan.roll.developed(whole, scan.points, look: picture.look, crop: crop, as: UInt8.self).write(url, dpi: dpi)
            written.append(url)
        }
        if tiff {
            let url = free("", "tif")
            try scan.roll.developed(whole, scan.points, look: picture.look, crop: crop, as: UInt16.self).write(url, dpi: dpi)
            written.append(url)
        }
        return written
    }
}
