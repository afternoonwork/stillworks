import FilmKit
import Foundation

/// A finished scan of one picture and what was worked out from it.
public struct Scan: Codable, Sendable, Equatable {
    public var file: String  // in the folder Raw, never changed
    public var infrared: String?
    public var clean: String?  // the same scan without dust
    public var dpi: Int
    public var frame: Frame  // what was scanned
    public var roll: Roll  // the colours of the strip, leaned to this picture
    public var points: Points
    public var crop: Crop  // the picture without film border
    public var dustLeft: DustLeft?
    public enum DustLeft: String, Codable, Sendable { case tooLittle, noMatch, silver }  // why dust was not taken out
}

/// One picture on the film.
public struct Picture: Codable, Sendable, Equatable, Identifiable {
    public var id = UUID()
    public var frame: Frame
    public var wanted = true  // to be scanned
    public var scan: Scan?
    public var look = Look()
    public var crop: Crop?  // set by hand
    public var dustOut = true
    var exported: Finish?  // as it was when it was last exported
    struct Finish: Codable, Sendable, Equatable { var file: String, look: Look, crop: Crop?, dustOut: Bool }
    /// 35mm film runs across the camera, so its pictures lie on their side on the glass and start turned. Prints lie upright.
    public init(frame: Frame, kind: FilmKind) {
        self.frame = frame
        look.turns = kind != .print && frame.height > 1.2 * frame.width ? 3 : 0
    }

    /// The file to develop from.
    public var file: String? { dustOut ? scan?.clean ?? scan?.file : scan?.file }

    var finish: Finish? { scan.map { Finish(file: $0.file, look: look, crop: crop, dustOut: dustOut) } }
    /// Scanned, and not exported as it looks now.
    public var isUnsaved: Bool { finish != exported && scan != nil }
}

/// The film that was in the holder at one time, or the print that was on the glass.
public struct Strip: Codable, Sendable, Equatable, Identifiable {
    public var id = UUID()
    public var preview: String
    public var dpi: Double
    public var empty: [Float]
    public var base: [Float]?  // nil while no clear film was found
    public var format: FilmFormat?
    public var hidden = false
    public var curved: Bool?  // see Roll
    var wide: Bool?  // scanned with the larger film area, whose places are not those of the usual one
    public var pictures: [Picture] = []
}

/// Everything about a roll except the scans themselves. Kept as roll.json in the roll's folder.
public struct RollDocument: Codable, Sendable, Equatable {
    public var version = 1
    public var kind: FilmKind
    public var format: FilmFormat?  // nil: find it out
    public var dpi: Int
    public var dust: Bool
    public var strips: [Strip] = []
    var exportedAfter: [String: Int]?  // the highest number that was there before this roll, by folder and name

    public init(kind: FilmKind, dpi: Int = 2400, dust: Bool = true) { (self.kind, self.dpi, self.dust) = (kind, dpi, dust) }

    public var pictures: [Picture] { strips.flatMap(\.pictures) }

    /// False if the file was changed by something else than Stillworks in a way that cannot be worked with.
    var isSound: Bool {
        func three(_ v: [Float]...) -> Bool { v.allSatisfy { $0.count == 3 } }
        func isName(_ file: String?) -> Bool { file.map { !$0.isEmpty && !$0.contains("/") } ?? true }
        func fits(_ f: Frame) -> Bool { [f.x, f.y, f.width, f.height].allSatisfy { abs($0) < 10_000 } && f.width > 0 && f.height > 0 }
        return strips.allSatisfy { s in
            three(s.empty, s.base ?? s.empty) && s.dpi > 0 && isName(s.preview) && s.pictures.allSatisfy { p in
                fits(p.frame) && p.scan.map { three($0.roll.empty, $0.roll.base, $0.roll.low, $0.roll.high, $0.points.power) && $0.dpi > 0 && fits($0.frame)
                    && isName($0.file) && isName($0.clean) && isName($0.infrared) } ?? true
            }
        }
    }

    public subscript(id: Picture.ID) -> Picture? {
        get { pictures.first { $0.id == id } }
        set {
            for s in strips.indices { if let p = strips[s].pictures.firstIndex(where: { $0.id == id }) {
                if let newValue { strips[s].pictures[p] = newValue } else { strips[s].pictures.remove(at: p) }
                return
            } }
        }
    }
}

/// The folder of a roll: roll.json, and the scans in Raw.
public struct RollFolder: Sendable, Equatable, Hashable {
    public let url: URL
    public init(_ url: URL) { self.url = url.standardizedFileURL }
    public var name: String { url.lastPathComponent }
    private var document: URL { url.appendingPathComponent("roll.json") }

    public func file(_ name: String) -> URL { url.appendingPathComponent("Raw").appendingPathComponent(name) }

    /// Makes a new roll. Refuses a folder that already holds something.
    public static func create(_ url: URL, _ roll: RollDocument) throws -> RollFolder {
        let manager = FileManager.default, there = (try? manager.contentsOfDirectory(atPath: url.path)) ?? []
        guard there.allSatisfy({ $0 == ".DS_Store" }) else { throw CocoaError(.fileWriteFileExists, userInfo: [NSFilePathErrorKey: url.path]) }
        let folder = RollFolder(url)
        try manager.createDirectory(at: folder.url.appendingPathComponent("Raw"), withIntermediateDirectories: true)
        try folder.save(roll)
        return folder
    }

    /// The rolls in the working folder. There is one, or two if Stillworks was cut off while it changed from one to the next.
    static func all(in place: URL) -> [RollFolder] {
        ((try? FileManager.default.contentsOfDirectory(at: place, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []).map(RollFolder.init)
    }

    public func load() throws -> RollDocument {
        let roll = try JSONDecoder().decode(RollDocument.self, from: Data(contentsOf: document))
        guard roll.version == 1, roll.isSound else { throw CocoaError(.fileReadUnknown, userInfo: [NSFilePathErrorKey: document.path]) }  // made by a newer Stillworks, or damaged
        return roll
    }

    public func save(_ roll: RollDocument) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(roll).write(to: document, options: .atomic)
    }

    /// A name such as "03" that no file in Raw uses yet, also not with an ending or addition.
    func freeName(_ prefix: String = "") -> String {
        let used = (try? FileManager.default.contentsOfDirectory(atPath: url.appendingPathComponent("Raw").path)) ?? []
        return (1...).lazy.map { prefix + String(format: "%02d", $0) }.first { name in !used.contains { $0.hasPrefix(name + ".") || $0.hasPrefix(name + "-") } }!
    }
}
