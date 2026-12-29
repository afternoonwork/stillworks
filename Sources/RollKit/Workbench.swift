import CoreGraphics
import FilmKit
import Foundation
import Observation
import ScanKit

/// Runs something long away from the main thread.
func offMain<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { next in
        DispatchQueue.global(qos: .userInitiated).async { next.resume(with: Result(catching: work)) }
    }
}

/// The open roll, the scanner, and everything that can be done with them. The window only shows it.
@MainActor @Observable public final class Workbench {
    public enum ScannerState {
        case missing
        case connecting(String)
        case ready(any ScanDevice)
        case failed(ScanError)
    }
    public struct Activity: Equatable {
        public enum Step: Equatable { case preview, picture, infrared, dust, export }
        public var step: Step, number = 1, count = 1, progress: Double? = nil, stopping = false
        public var ends: Date?  // about when all is done, known after the first picture
    }

    public private(set) var scanner = ScannerState.missing
    public private(set) var folder: RollFolder?
    public private(set) var roll: RollDocument?
    public private(set) var activity: Activity?
    public var problem: (any Error)?  // what went wrong last, until the user has read it

    public private(set) var strip: Strip.ID? { didSet { if strip != oldValue { (previewScan, previewImage, measured) = (nil, nil, nil) } } }
    public private(set) var previewScan: FilmPreview?
    public private(set) var previewImage: CGImage?
    /// Small pictures of the frames, from the preview until they are scanned.
    public private(set) var images: [Picture.ID: CGImage] = [:]
    /// The frame that a small picture shows, which is not the picture's own while that is being pulled.
    private var drawnFrom: [Picture.ID: Frame] = [:]

    /// The picture that is being scanned, as far as it has arrived.
    public struct Live {
        public let id = UUID()
        public var image: CGImage
        public var covers = 1.0  // how much of the whole the image shows, from the start of the scan
        public var share = 0.0  // how much has arrived
        public var length: Double  // of the whole, for a width of 1
    }
    public private(set) var live: Live?
    @ObservationIgnored private let darkroom = Darkroom()
    public weak var undo: UndoManager?

    @ObservationIgnored private var task: (any ScanTask)?
    @ObservationIgnored private var stopped = false
    @ObservationIgnored private var measured: (frames: [Frame], colours: Roll)?  // of the current strip, until a frame moves
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var drawing: [Picture.ID: Task<Void, Never>] = [:]
    @ObservationIgnored private var toDraw: [Picture.ID: Frame?] = [:]  // changed since its drawing began, with a frame that is being pulled

    public init(device: (any ScanDevice)? = nil) { if let device { scanner = .ready(device) } }

    // MARK: Scanner

    public var device: (any ScanDevice)? { if case .ready(let d) = scanner { d } else { nil } }
    private var isPrint: Bool { roll?.kind == .print }
    /// The light for what is scanned now.
    private var mainSource: Source? { device?.abilities.source(isPrint ? .glass : isWide ? .wideFilm : .film) }
    /// Whether the larger film area is used: by the strip in view, or else by the next preview.
    private var isWide: Bool { currentStrip.map { $0.wide == true } ?? (roll?.format == .sheet810) }
    /// The formats this scanner can take. Without a scanner everything can be chosen.
    public var formats: [FilmFormat] { FilmFormat.allCases.filter { $0 != .sheet810 || device.map { $0.abilities.source(.wideFilm) != nil } ?? true } }
    /// A whole page at more than 600 dpi would only fill the disk.
    public var resolutions: [Int] { (mainSource?.resolutions ?? [300, 600, 1200, 2400]).filter { $0 >= 300 && (!isPrint || $0 <= 600) } }
    /// What this scanner can scan. Without a scanner everything can be chosen.
    public var kinds: [FilmKind] {
        guard let abilities = device?.abilities else { return FilmKind.allCases }
        return FilmKind.allCases.filter { abilities.source($0 == .print ? .glass : .film) != nil }
    }
    public var findsDust: Bool { device?.abilities.source(.infrared) != nil }
    /// Whether dust can be taken out with this scanner, film and resolution.
    public var canRemoveDust: Bool { infrared != nil }
    /// The next finer resolution at which this scanner finds dust, or else the finest one.
    public var dustResolution: Int? {
        let fit = resolutions.filter { infrared(for: $0) != nil }
        return fit.first { $0 >= roll?.dpi ?? 0 } ?? fit.last
    }

    /// The infrared scan that goes with the settings, or nil if there can be none.
    private var infrared: (source: Source, dpi: Int)? { roll.flatMap { $0.kind == .blackWhite || $0.kind == .print || isWide ? nil : infrared(for: $0.dpi) } }
    private func infrared(for dpi: Int) -> (source: Source, dpi: Int)? {
        guard let abilities = device?.abilities, let source = abilities.source(.infrared), let film = mainSource else { return nil }
        let colour = film.resolution(atLeast: dpi)
        if abilities.together { return colour >= 600 && source.resolutions.contains(colour) ? (source, colour) : nil }
        return source.fitting(colour).map { (source, $0) }
    }

    /// Connects whenever a scanner is plugged in, as long as this runs.
    public func watchScanners() async {
        for await _ in USB.changes() {
            while activity != nil {  // a scan that loses its scanner ends first
                guard (try? await Task.sleep(for: .seconds(0.5))) != nil else { return }
            }
            let found = USB.scanners().first
            if let now = device as? FilmScanner {
                if now.known == found { continue }
                now.cleanUp()
            }
            guard found != nil else { scanner = .missing; continue }
            await connect()
        }
    }

    public func connect() async {
        if case .connecting = scanner { return }
        guard activity == nil else { return }
        let before: ScanError? = if case .failed(let e) = scanner { e } else { nil }
        guard let known = USB.scanners().first else { scanner = .missing; return }
        scanner = .connecting(known.names[0])
        do {
            scanner = .ready(try await answer(of: known))
            fitKind()
        } catch {
            let error = error as? ScanError ?? .other("\(error)")
            scanner = .failed(error)
            if case .unsupported = error, error != before { problem = error }  // said once, not each time something else is plugged in
        }
    }

    /// A scanner that was just switched on needs some seconds before it answers.
    private func answer(of known: KnownScanner) async throws -> FilmScanner {
        for _ in 0..<3 {
            do { return try await offMain { try FilmScanner.connect(known) } } catch ScanError.notReady { try await Task.sleep(for: .seconds(4)) }
        }
        return try await offMain { try FilmScanner.connect(known) }
    }

    // MARK: Rolls

    public func create(_ url: URL, kind: FilmKind) throws {
        let dpi = resolutions.last { $0 <= 2400 } ?? resolutions.last ?? 2400
        try open(RollFolder.create(url, RollDocument(kind: kind, dpi: dpi)))
    }

    /// Opens the scans that a crash left in the working folder, or an empty roll. Everything in this folder belongs to Stillworks.
    /// discard: what to do with a roll that cannot be read, because it may still hold somebody's scans.
    public func begin(in place: URL, discard: (URL) throws -> Void = { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }) throws {
        let there = RollFolder.all(in: place).map { (folder: $0, roll: try? $0.load()) }
        if let left = there.first(where: { $0.roll?.pictures.contains { $0.scan != nil } == true }) { return try open(left.folder) }
        let unreadable = there.filter { $0.roll == nil }
        try unreadable.forEach { try discard($0.folder.url) }
        try newRoll(in: place, like: there.lazy.compactMap(\.roll).first)
        if !unreadable.isEmpty { problem = CocoaError(.fileReadCorruptFile) }
    }

    /// Deletes all scans in the working folder and opens an empty roll with the same settings.
    public func newRoll(in place: URL, like last: RollDocument? = nil) throws {
        guard activity == nil else { throw ScanError.otherScanRunning }
        let old = RollFolder.all(in: place), last = last ?? roll
        // a new folder each time, because small copies of the scans are remembered by the place of their files
        let new = try RollFolder.create(place.appendingPathComponent(UUID().uuidString),
                                        RollDocument(kind: last?.kind ?? .colour, dpi: last?.dpi ?? 2400, dust: last?.dust ?? true))
        var place = place, noBackup = URLResourceValues()
        noBackup.isExcludedFromBackup = true
        try? place.setResourceValues(noBackup)
        try open(new)
        try old.forEach { try FileManager.default.removeItem(at: $0.url) }
    }

    /// Scanned pictures that would be lost with the roll.
    public var unsaved: [Picture] { roll?.pictures.filter(\.isUnsaved) ?? [] }

    public func open(_ new: RollFolder) throws {
        guard activity == nil else { throw ScanError.otherScanRunning }
        let document = try new.load()
        close()
        (folder, roll) = (new, document)
        strip = document.strips.last?.id
        fitFormat()
        fitKind()
        for p in document.pictures { draw(p.id) }
        Task { await showStrip() }
    }

    /// Writes what is still unsaved and closes the roll.
    public func close() {
        saveNow()
        drawing.values.forEach { $0.cancel() }
        (folder, roll, strip, images, drawing, toDraw, drawnFrom) = (nil, nil, nil, [:], [:], [:], [:])
        undo?.removeAllActions(withTarget: self)
    }

    private func saveSoon() {
        saving?.cancel()
        saving = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(0.5))) != nil else { return }
            self?.saveNow()
        }
    }

    public func saveNow() {
        saving?.cancel()
        guard let folder, let roll else { return }
        do { try folder.save(roll) } catch { problem = error }
    }

    /// Settings for the next scans.
    public func set<V>(_ key: WritableKeyPath<RollDocument, V>, _ value: V) {
        roll?[keyPath: key] = value
        saveSoon()
    }

    /// The kind of film decides how a scan is read, so it can change only while nothing is scanned.
    public var canChangeKind: Bool { activity == nil && roll?.pictures.allSatisfy { $0.scan == nil } == true }

    public func setKind(_ kind: FilmKind) async {
        guard canChangeKind, let old = roll?.kind, old != kind else { return }
        set(\.kind, kind)
        if old == .print || kind == .print {  // another light, so the preview is of no use
            roll?.strips = []
            strip = nil
            undo?.removeAllActions(withTarget: self)
            return set(\.dpi, resolutions.last { $0 <= (isPrint ? 300 : 2400) } ?? resolutions.last ?? 300)
        }
        guard let s = currentStrip else { return }
        await busy(.preview) { try await showNewStrip(s.preview, dpi: s.dpi, known: nil, wide: s.wide == true) }
    }

    /// Goes to prints with a scanner that has no light for film, and to film with one that scans nothing else.
    private func fitKind() {
        guard device != nil, mainSource == nil, let kind = kinds.first else { return }
        Task { await setKind(kind) }
    }

    // MARK: Film view

    public var currentStrip: Strip? { roll?.strips.first { $0.id == strip } }
    private var stripIndex: Int? { roll?.strips.firstIndex { $0.id == strip } }

    public func choose(_ id: Strip.ID) async {
        strip = id
        fitFormat()
        await showStrip()
    }

    /// Reads the preview of the chosen strip again, for its picture and for the frames that are not scanned yet.
    private func showStrip() async {
        guard let folder, let roll, let s = currentStrip, previewScan == nil else { return }
        let url = folder.file(s.preview), kind = roll.kind
        do {
            let (scan, image) = try await offMain {
                let raw = try RawScan.read(url).scan
                return (FilmPreview(raw, dpi: s.dpi, kind: kind, empty: s.empty), try raw.onLightTable(curved: s.curved == true).image())
            }
            guard strip == s.id else { return }
            (previewScan, previewImage) = (scan, image)
            redrawStrip()
        } catch { problem = error }
    }

    /// An older strip may lie on the other film area than the format that was chosen last.
    private func fitFormat() {
        if let s = currentStrip, (s.wide == true) != (roll?.format == .sheet810) { set(\.format, s.format) }
    }

    private func redrawStrip() { for p in currentStrip?.pictures ?? [] { draw(p.id) } }

    /// The colours of the strip, measured on all its pictures.
    private func colours() -> Roll? {
        guard let s = currentStrip, let kind = roll?.kind, let previewScan, !kind.isNegative || s.base != nil else { return nil }
        let frames = s.pictures.map(\.frame), plain = plain(s, kind)
        if let measured, measured.frames == frames, measured.colours.base == plain.base { return measured.colours }
        let found = plain.measured(frames.map(previewScan.part))
        measured = (frames, found)
        return found
    }

    private func plain(_ s: Strip, _ kind: FilmKind) -> Roll {
        var plain = Roll(kind: kind, empty: s.empty, base: s.base ?? s.empty)
        plain.curved = s.curved
        return plain
    }

    /// Looks for the pictures again, in this format or in any. Scanned ones stay.
    public func findFrames(_ format: FilmFormat?) {
        set(\.format, format)
        if let s = currentStrip, (s.wide == true) != (format == .sheet810) {  // another area of the scanner, so this preview is of no use
            roll?.strips.removeAll { $0.pictures.allSatisfy { $0.scan == nil } }
            (strip, previewScan, previewImage) = (nil, nil, nil)
            undo?.removeAllActions(withTarget: self)
            return
        }
        guard let i = stripIndex, let previewScan, let kind = roll?.kind, let s = currentStrip else { return }
        if s.base == nil && kind.isNegative { return }
        let found = previewScan.frames(plain(s, kind), wanted: format)
        let kept = s.pictures.filter { $0.scan != nil }
        func isKept(_ f: Frame) -> Bool { kept.contains { abs($0.frame.x - f.x) < f.width / 2 && abs($0.frame.y - f.y) < f.height / 2 } }
        roll?.strips[i].pictures = (kept + found.frames.filter { !isKept($0) }.map { Picture(frame: $0, kind: kind) }).sorted { ($0.frame.x, $0.frame.y) < ($1.frame.x, $1.frame.y) }
        roll?.strips[i].format = found.format
        roll?.strips[i].hidden = found.hidden
        undo?.removeAllActions(withTarget: self)
        redrawStrip()
        saveSoon()
    }

    /// Clear film at a place in mm that the user points at.
    public func pickClearFilm(x: Double, y: Double) {
        guard let i = stripIndex, let previewScan else { return }
        do {
            roll?.strips[i].base = try previewScan.clearFilm(x: x, y: y)
            findFrames(roll?.format)
        } catch { problem = error }
    }

    // MARK: Scanning

    public func stop() {
        stopped = true
        activity?.stopping = true
        task?.cancel()
    }

    /// develop: makes the picture to show while the scan arrives.
    private func scan(_ source: Source, _ dpi: Int, _ area: Area?, to file: URL, infrared: URL? = nil, develop: (@Sendable (RawScan) throws -> CGImage)? = nil) async throws -> ScanRecord {
        guard let device else { throw ScanError.notFound }
        let job = device.task()
        task = job
        defer { task = nil }
        let watch = develop.map { develop in
            Task { [weak self] in
                while (try? await Task.sleep(for: .seconds(Self.glance))) != nil { await self?.look(at: file.appendingPathExtension("part"), develop) }
            }
        }
        defer { watch?.cancel() }
        let film: ScanRequest.Film = switch roll?.kind { case .slide: .slide; case .blackWhite: .blackWhite; default: .negative }
        let record = try await offMain {
            try job.run(ScanRequest(source: source, dpi: dpi, area: area, infrared: infrared, film: film), to: file) { part in
                Task { @MainActor [weak self] in self?.activity?.progress = part }
            }
        }
        watch?.cancel()
        if let develop { await look(at: file, develop) }
        return record
    }

    public nonisolated static let glance = 0.3  // seconds between two looks at a scan that is arriving

    private func look(at file: URL, _ develop: @escaping @Sendable (RawScan) throws -> CGImage) async {
        let found = try? await offMain { try RawScan.arriving(file).map { (image: try develop($0.scan), share: $0.share, length: $0.length) } }
        guard !Task.isCancelled, let activity else { return }
        guard let found = found ?? nil else {
            live?.share = activity.progress ?? 0  // nothing to read, so the preview's picture is uncovered instead
            return
        }
        var new = live ?? Live(image: found.image, length: found.length)
        (new.image, new.covers, new.share, new.length) = (found.image, found.share, found.share, found.length)
        live = new
    }

    /// Runs one long job at a time and turns its errors into a message. Stopping is not an error.
    private func busy(_ first: Activity.Step, _ work: () async throws -> Void) async {
        guard activity == nil else { return }
        (activity, stopped, problem) = (Activity(step: first), false, nil)
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Scanning")  // sleep would cut the scanner off
        defer { ProcessInfo.processInfo.endActivity(awake) }
        do { try await work() } catch ScanError.cancelled {} catch is CancellationError {} catch { problem = error }
        (activity, live) = (nil, nil)
        saveNow()
    }

    /// Scans the whole film area or glass quickly and finds the pictures.
    public func preview() async {
        await busy(.preview) {
            guard let folder else { return }
            let wide = !isPrint && roll?.format == .sheet810
            guard let source = wide ? device?.abilities.source(.wideFilm) : mainSource else { throw noLight }
            let name = folder.freeName("preview-") + ".tif", dpi = source.resolution(atLeast: isPrint ? 100 : 300)
            let curved = isPrint && !source.straight
            _ = try await scan(source, dpi, nil, to: folder.file(name)) { try $0.onLightTable(curved: curved).image() }
            activity?.progress = nil
            try await showNewStrip(name, dpi: Double(dpi), known: roll?.strips.last?.base, curved: curved, wide: wide)  // the same film, perhaps with more of it in view
        }
    }

    private var noLight: ScanError { device == nil ? .notFound : .notAvailable(isPrint ? "prints" : isWide ? "8x10" : "film") }

    /// Reads a preview as a new strip and finds its pictures.
    private func showNewStrip(_ name: String, dpi: Double, known: [Float]?, curved: Bool = false, wide: Bool = false) async throws {
        guard let folder, let kind = roll?.kind else { return }
        let (found, image, base) = try await offMain {
            let raw = try RawScan.read(folder.file(name)).scan, found = FilmPreview(raw, dpi: dpi, kind: kind)
            return (found, try raw.onLightTable(curved: curved).image(), Self.base(found, kind, known: known))
        }
        var new = Strip(preview: name, dpi: dpi, empty: found.empty, base: base)
        (new.curved, new.wide) = (curved ? true : nil, wide ? true : nil)
        // a strip that was only looked at gives way to the new one, its preview stays in the folder
        roll?.strips.removeAll { $0.pictures.allSatisfy { $0.scan == nil } }
        roll?.strips.append(new)
        strip = new.id
        (previewScan, previewImage) = (found, image)
        findFrames(roll?.format)
    }

    /// Light through clear film, or nil if none shows. With one picture in view it is the thinnest film seen so far.
    private nonisolated static func base(_ film: FilmPreview, _ kind: FilmKind, known: [Float]?) -> [Float]? {
        if !kind.isNegative { return film.empty }
        if !film.single, let clear = try? film.clearFilm() { return clear }
        guard film.single || film.inPieces else { return nil }
        return [known, try? film.thinnestFilm()].compactMap(\.self).max { $0[0] < $1[0] }
    }

    public var toScan: [Picture] { currentStrip?.pictures.filter(\.wanted) ?? [] }

    /// Scans all wanted pictures of the strip in full resolution, with infrared if dust is to be taken out.
    public func scanPictures() async {
        await busy(.picture) {
            guard let folder, let roll, let previewScan, let colours = colours() else { throw FilmError.noClearFilm }
            guard let source = mainSource else { throw noLight }
            let infrared = roll.dust ? infrared : nil, together = device?.abilities.together == true, wanted = toScan, start = Date.now
            for (n, picture) in wanted.enumerated() {
                if stopped { throw ScanError.cancelled }
                let ends = n == 0 ? nil : start + Date.now.timeIntervalSince(start) / Double(n) * Double(wanted.count)
                activity = Activity(step: .picture, number: n + 1, count: wanted.count, ends: ends)
                let area = source.area(around: picture.frame), dpi = source.resolution(atLeast: roll.dpi), name = folder.freeName()
                let seen = previewScan.scan(of: picture.frame), little = seen.small(), shades = colours.leaned(to: little), points = shades.points(little)
                var look = picture.look
                (look.turns, look.mirrored) = (0, false)  // as the film lies
                let develop: @Sendable (RawScan) throws -> CGImage = { [look] in try shades.developed($0, points, look: look, as: UInt8.self).image() }
                live = Live(image: try develop(seen), length: area.height / area.width)
                let record = try await scan(source, dpi, area, to: folder.file(name + ".tif"), infrared: infrared != nil && together ? folder.file(name + "-infrared.tif") : nil, develop: develop)
                let frame = Frame(x: record.area.x, y: record.area.y, width: record.area.width, height: record.area.height)
                activity?.progress = nil
                try await keep(offMain {
                    let raw = try RawScan.read(folder.file(name + ".tif")).scan, small = raw.small(), own = colours.leaned(to: small)
                    return Scan(file: name + ".tif", dpi: dpi, frame: frame, roll: own, points: own.points(small),
                                crop: previewScan.picture(in: raw, frame: frame, dpi: Double(dpi), roll: own))
                }, for: picture.id)

                guard let infrared else { continue }
                if stopped { throw ScanError.cancelled }
                if !together {
                    activity = Activity(step: .infrared, number: n + 1, count: wanted.count, ends: ends)
                    _ = try await scan(infrared.source, infrared.dpi, area, to: folder.file(name + "-infrared.tif"))
                }
                activity = Activity(step: .dust, number: n + 1, count: wanted.count, ends: ends)
                guard var done = self.roll?[picture.id]?.scan else { continue }
                done.infrared = name + "-infrared.tif"
                do {
                    try await offMain {
                        let raw = try RawScan.read(folder.file(name + ".tif")).scan, dark = try RawScan.read(folder.file(name + "-infrared.tif")).scan
                        try Dust(cleaning: raw, infrared: dark, dpi: dpi, infraredDpi: infrared.dpi).scan.write(folder.file(name + "-clean.tif"), dpi: Double(dpi), raw: true)
                    }
                    done.clean = name + "-clean.tif"
                } catch FilmError.tooLittleDust { done.dustLeft = .tooLittle } catch FilmError.noMatch { done.dustLeft = .noMatch } catch FilmError.silver { done.dustLeft = .silver }
                keep(done, for: picture.id)
            }
        }
    }

    private func keep(_ scan: Scan, for id: Picture.ID) {
        roll?[id]?.scan = scan
        roll?[id]?.wanted = false
        draw(id)
        saveNow()
    }

    // MARK: Changing pictures

    /// Puts these pictures in place of the ones with the same id. Can be undone. Scans and exports made since stay.
    /// before: how they were at the start of a longer change, such as pulling a slider.
    public func change(_ new: [Picture], _ name: String, from before: [Picture]? = nil) {
        guard let roll else { return }
        let old = before ?? new.compactMap { roll[$0.id] }
        guard old != new else { return }
        new.forEach(show)
        register(name) { $0.change(old, name) }
        saveSoon()
    }

    /// Shows a picture while it is being changed. `change` makes it final.
    public func show(_ picture: Picture) {
        guard let now = roll?[picture.id] else { return }
        var picture = picture
        (picture.scan, picture.exported) = (now.scan, now.exported)
        guard picture != now else { return }
        roll?[picture.id] = picture
        draw(picture.id)
    }

    public func change(_ id: Picture.ID, _ name: String, _ edit: (inout Picture) -> Void) {
        guard var p = roll?[id] else { return }
        edit(&p)
        change([p], name)
    }

    public func add(_ picture: Picture, at index: Int? = nil, to strip: Strip.ID? = nil, _ name: String) {
        guard let s = roll?.strips.firstIndex(where: { $0.id == strip ?? self.strip }), let count = roll?.strips[s].pictures.count else { return }
        roll?.strips[s].pictures.insert(picture, at: min(index ?? count, count))
        draw(picture.id)
        register(name) { $0.remove(picture.id, name) }
        saveSoon()
    }

    /// Takes a picture out of the roll. Its files stay in the folder.
    public func remove(_ id: Picture.ID, _ name: String) {
        guard let s = roll?.strips.first(where: { $0.pictures.contains { $0.id == id } }), let i = s.pictures.firstIndex(where: { $0.id == id }) else { return }
        let old = s.pictures[i]
        roll?[id] = nil
        images[id] = nil
        register(name) { $0.add(old, at: i, to: s.id, name) }
        saveSoon()
    }

    private func register(_ name: String, _ back: @escaping @MainActor (Workbench) -> Void) {
        undo?.registerUndo(withTarget: self) { me in MainActor.assumeIsolated { back(me) } }
        undo?.setActionName(name)
    }

    /// Makes the place at these shares of the shown picture grey.
    public func pickNeutral(_ id: Picture.ID, x: Double, y: Double, _ name: String) async {
        guard let folder, let p = roll?[id] else { return }
        do {
            guard let found = try await darkroom.neutral(p, in: folder, x: x, y: y) else { return }
            change(id, name) { $0.look.temperature = found.temperature; $0.look.tint = found.tint }
        } catch { problem = error }
    }

    /// Draws the small picture of a frame while the mouse pulls it. `change` makes the frame final.
    public func follow(_ id: Picture.ID, _ frame: Frame) {
        if roll?[id]?.scan == nil { draw(id, at: frame) }
    }

    /// The part of the film that the small picture shows.
    public func place(of p: Picture) -> Frame {
        guard let scan = p.scan else { return drawnFrom[p.id] ?? p.frame }
        let f = scan.frame, c = p.crop ?? scan.crop
        return Frame(x: f.x + c.left * f.width, y: f.y + c.top * f.height, width: (c.right - c.left) * f.width, height: (c.bottom - c.top) * f.height)
    }

    /// Draws the small picture again. While that runs, only the last of several changes is remembered and drawn next,
    /// so a pulled slider shows its way and not only its end. at: a frame that is still being pulled.
    private func draw(_ id: Picture.ID, at pulled: Frame? = nil) {
        toDraw.updateValue(pulled, forKey: id)
        guard drawing[id] == nil else { return }
        drawing[id] = Task { [weak self] in
            while !Task.isCancelled, let pulled = self?.toDraw.removeValue(forKey: id) { await self?.drawNow(id, at: pulled) }
            if !Task.isCancelled { self?.drawing[id] = nil }
        }
    }

    private func drawNow(_ id: Picture.ID, at pulled: Frame?) async {
        guard let folder, var p = roll?[id] else { return }
        if let pulled { p.frame = pulled }
        do {
            let image: CGImage?
            if p.scan != nil { image = try await darkroom.image(p, in: folder) } else {
                guard let previewScan, let colours = pulled == nil ? colours() : measured?.colours ?? colours() else { return }
                image = try await offMain { [p] in
                    let raw = previewScan.scan(of: p.frame), small = raw.small(), own = colours.leaned(to: small)
                    return try own.developed(raw, own.points(small), look: p.look, as: UInt8.self).image()
                }
            }
            if !Task.isCancelled, roll?[id] != nil { (images[id], drawnFrom[id]) = (image, p.frame) }
        } catch { if !Task.isCancelled { problem = error } }
    }

    /// The large picture for the screen: in full size, or with the film border.
    public func image(_ picture: Picture, full: Bool = false, cropped: Bool = true) async -> CGImage? {
        guard let folder else { return nil }
        do { return try await darkroom.image(picture, in: folder, full: full, cropped: cropped) } catch is CancellationError {} catch { problem = error }
        return nil
    }

    // MARK: Export

    /// Writes these pictures to a folder and returns the new files. They are called by this name and their number among the scans of the roll, or only by the number.
    /// The numbers go on after those of earlier rolls with this name in the same folder. A picture exported again keeps its number.
    @discardableResult
    public func export(_ ids: [Picture.ID], as kinds: Export, to target: URL, named name: String? = nil) async -> [URL] {
        var written: [URL] = []
        await busy(.export) {
            guard let folder, let all = roll?.pictures else { return }
            let numbered = all.filter { $0.scan != nil }.enumerated().filter { ids.contains($1.id) }
            let title = String((name ?? folder.name).replacing(/[\/:]/, with: "-").trimmingPrefix { $0 == "." }).trimmingCharacters(in: .whitespaces)
            let start = title.isEmpty ? "" : title + " ", key = target.standardizedFileURL.appendingPathComponent(start).path
            let before = roll?.exportedAfter?[key] ?? Export.highestNumber(after: start, in: target)
            var failed: (any Error)?
            for (n, (number, picture)) in numbered.enumerated() {
                if stopped { throw ScanError.cancelled }
                activity = Activity(step: .export, number: n + 1, count: numbered.count, progress: Double(n) / Double(numbered.count))
                let name = start + String(format: "%02d", before + number + 1)
                do {
                    written += try await offMain { try kinds.write(picture, named: name, from: folder, to: target) }
                    let known = roll?.exportedAfter ?? [:]
                    roll?.exportedAfter = known.merging([key: before]) { $1 }
                    if kinds.keepsPictures { roll?[picture.id]?.exported = picture.finish }
                } catch { failed = error }  // the others are still written
            }
            if let failed { throw failed }
        }
        return written
    }
}

extension Source {
    /// The part of the scanner's area that this frame covers.
    func area(around f: Frame) -> Area {
        let x = min(max(f.x, 0), width - 1), y = min(max(f.y, 0), height - 1)
        return Area(x: x, y: y, width: max(min(f.x + f.width, width) - x, 1), height: max(min(f.y + f.height, height) - y, 1))
    }

    /// The infrared resolution for a colour scan: 1200 dpi shows fine hairs, and one must be a multiple of the other.
    func fitting(_ dpi: Int) -> Int? {
        let fit = resolutions.filter { $0 >= 600 && dpi >= 600 && max($0, dpi) % min($0, dpi) == 0 }
        return fit.first { $0 >= 1200 } ?? fit.last
    }
}
