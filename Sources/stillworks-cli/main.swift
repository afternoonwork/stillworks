import FilmKit
import Foundation
import ScanKit

let help = """
stillworks-cli list                          what is plugged in, without touching it
stillworks-cli abilities [--pretend]         what the scanner can do, as JSON
stillworks-cli scan <glass|film|infrared> <dpi> <file.tif> [x y width height in mm] [--pretend]
stillworks-cli frames <preview.tif> <colour|blackWhite|slide|document> [6x6]      clear film and frames, as JSON
stillworks-cli develop <preview.tif> <colour|blackWhite|slide|document> <scan.tif> <x> <y> <new file.jpg or .tif> [--haze 0.5]
                                             one scan of the frame at x, y mm
stillworks-cli clean <scan.tif> <infrared.tif> <new file.tif>            the same raw scan without dust
frames and develop take --light <map.json> for uneven light.
"""

func fail(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(1) }

var words = Array(CommandLine.arguments.dropFirst())
let pretend = words.contains("--pretend")
words.removeAll { $0 == "--pretend" }
@MainActor func option(_ name: String) -> String? {
    guard let i = words.firstIndex(of: name), i + 1 < words.count else { return nil }
    defer { words.removeSubrange(i...i + 1) }
    return words[i + 1]
}
let light = try option("--light").map { try JSONDecoder().decode(LightMap.self, from: Data(contentsOf: URL(fileURLWithPath: $0))) }
let haze = option("--haze").flatMap(Float.init) ?? 0.5
func scan(_ path: String, x: Double = 0, y: Double = 0) throws -> (RawScan, Double) {
    let (raw, dpi) = try RawScan.read(URL(fileURLWithPath: path))
    return (light?.evened(raw, x: x, y: y, dpi: dpi) ?? raw, dpi)
}
func json(_ value: some Encodable) throws {
    let e = JSONEncoder()
    e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
    print(String(decoding: try e.encode(value), as: UTF8.self))
}
func connect() throws -> FilmScanner { pretend ? try .pretend() : try .connect() }

do {
    switch words.first {
    case "list":
        let found = USB.scanners()
        if found.isEmpty { fail("\(ScanError.notFound)") }
        for s in found { print("\(s.names.joined(separator: " / "))  \(s.level.rawValue)\(s.reason == .none ? "" : ", \(s.reason.rawValue)")\(s.film ? "  film" : "")") }
    case "abilities":
        let s = try connect()
        defer { s.sane.cleanUp() }
        print(s.name)
        try json(s.abilities)
    case "scan" where words.count == 4 || words.count == 8:
        guard let light = Source.Light(rawValue: words[1]), let dpi = Int(words[2]) else { fail(help) }
        let numbers = words[4...].compactMap(Double.init)
        guard numbers.count == words.count - 4 else { fail(help) }
        let s = try connect()
        defer { s.sane.cleanUp() }
        guard let source = s.abilities.source(light) else { throw ScanError.notAvailable(light.rawValue) }
        let job = s.job()
        signal(SIGINT, SIG_IGN)
        let stop = DispatchSource.makeSignalSource(signal: SIGINT, queue: .global())
        stop.setEventHandler { @Sendable in job.cancel() }  // not on the main thread, which waits for the scan
        stop.resume()
        let area = numbers.count == 4 ? Area(x: numbers[0], y: numbers[1], width: numbers[2], height: numbers[3]) : nil
        let r = try job.run(ScanRequest(source: source, dpi: dpi, area: area), to: URL(fileURLWithPath: words[3])) {
            FileHandle.standardError.write(Data(String(format: "\r%3.0f%%", $0 * 100).utf8))
        }
        print("\n\(r.file): \(r.pixels[0]) x \(r.pixels[1]), \(r.bits) bits, \(r.seconds) s")
    case "frames" where words.count == 3 || words.count == 4:
        guard let kind = FilmKind(rawValue: words[2]) else { fail(help) }
        let (raw, dpi) = try scan(words[1]), preview = FilmPreview(raw, dpi: dpi, kind: kind)
        struct Answer: Encodable { let empty: [Float], openings: [Opening], base: [Float], found: FilmPreview.Found }
        let base = kind.isNegative ? try preview.clearFilm() : preview.empty
        let found = preview.frames(Roll(kind: kind, empty: preview.empty, base: base), wanted: words.count == 4 ? FilmFormat(rawValue: words[3]) : nil)
        try json(Answer(empty: preview.empty, openings: preview.openings, base: base, found: found))
    case "develop" where words.count == 7:
        guard let kind = FilmKind(rawValue: words[2]), let x = Double(words[4]), let y = Double(words[5]) else { fail(help) }
        let (raw, dpi) = try scan(words[1]), preview = FilmPreview(raw, dpi: dpi, kind: kind)
        var roll = Roll(kind: kind, empty: preview.empty, base: kind.isNegative ? try preview.clearFilm() : preview.empty)
        roll = roll.measured(preview.frames(roll).frames.map(preview.part))
        let (full, fine) = try scan(words[3], x: x, y: y), small = full.small()
        roll = roll.leaned(to: small)
        let points = roll.points(small, haze: haze)
        let frame = Frame(x: x, y: y, width: Double(full.width) * 25.4 / fine, height: Double(full.height) * 25.4 / fine)
        let crop = preview.picture(in: full, frame: frame, dpi: fine, roll: roll), out = URL(fileURLWithPath: words[6])
        if out.pathExtension.hasPrefix("tif") {
            try roll.developed(full, points, crop: crop, as: UInt16.self).write(out, dpi: fine)
        } else { try roll.developed(full, points, crop: crop, as: UInt8.self).write(out, dpi: fine) }
        struct Answer: Encodable { let roll: Roll, points: Points, crop: Crop }
        try json(Answer(roll: roll, points: points, crop: crop))
    case "clean" where words.count == 4:
        let (raw, dpi) = try scan(words[1]), (infrared, infraredDpi) = try scan(words[2])
        let dust = try Dust(cleaning: raw, infrared: infrared, dpi: Int(dpi.rounded()), infraredDpi: Int(infraredDpi.rounded()))
        try dust.scan.write(URL(fileURLWithPath: words[3]), dpi: dpi)
        print(String(format: "%.2f%% repaired, fit %.2f", dust.share * 100, dust.quality))
    default:
        fail(help)
    }
} catch { fail("\n\(error)") }
