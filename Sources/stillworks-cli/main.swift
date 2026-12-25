import Foundation
import ScanKit

let help = """
stillworks-cli list                          what is plugged in, without touching it
stillworks-cli abilities [--pretend]         what the scanner can do, as JSON
stillworks-cli scan <glass|film|infrared> <dpi> <file.tif> [x y width height in mm] [--pretend]
"""

func fail(_ text: String) -> Never { FileHandle.standardError.write(Data((text + "\n").utf8)); exit(1) }

var words = Array(CommandLine.arguments.dropFirst())
let pretend = words.contains("--pretend")
words.removeAll { $0 == "--pretend" }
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
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        print(s.name)
        print(String(decoding: try e.encode(s.abilities), as: UTF8.self))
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
    default:
        fail(help)
    }
} catch { fail("\n\(error)") }
