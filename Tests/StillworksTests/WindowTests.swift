import AppKit
import FilmKit
import RollKit
import ScanKit
import SwiftUI
import Testing
@testable import Stillworks

/// Opens the real window with a recorded or drawn film and goes through its states.
/// STILLWORKS_SHOTS=<folder> saves a picture of each, STILLWORKS_RECORDING=<scan.tif> uses a real scan of the film area, with <scan>-infrared.tif if it is there,
/// STILLWORKS_SMALL=1 makes the window as small as it can be. Scripts/look.sh does all this, in any language.
@MainActor @Suite(.serialized) final class WindowTests {
    nonisolated static let shots = ProcessInfo.processInfo.environment["STILLWORKS_SHOTS"].map { URL(fileURLWithPath: $0) }
    nonisolated static let recorded = ProcessInfo.processInfo.environment["STILLWORKS_RECORDING"] != nil  // places to click on fit only the drawn film
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks-\(UUID().uuidString)")
    let desk: Desk, window: NSWindow

    /// Takes clicks as if it were in front, without taking the screen from whoever works on this Mac.
    private final class Front: NSWindow {
        override var isKeyWindow: Bool { true }
        override var isMainWindow: Bool { true }
    }

    init() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let given = ProcessInfo.processInfo.environment
        let size = given["STILLWORKS_SMALL"] == nil ? NSSize(width: 1280, height: 800) : Desk.smallest
        let bench: Workbench
        if let path = ProcessInfo.processInfo.environment["STILLWORKS_RECORDING"] {
            let film = try RawScan.read(URL(fileURLWithPath: path))
            let dark = URL(fileURLWithPath: path.replacingOccurrences(of: ".tif", with: "-infrared.tif"))
            let infrared = FileManager.default.fileExists(atPath: dark.path) ? try RawScan.read(dark).scan : nil
            bench = Workbench(device: RecordedScanner(film: film.scan, infrared: infrared, dpi: film.dpi, seconds: 0.5))
        } else { bench = Workbench(device: RecordedScanner(film: Self.drawn(), dpi: 150)) }
        desk = Desk(bench: bench, place: home)
        desk.ask = { _, _ in .cancel }
        window = Front(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: MainWindow().environmentObject(desk).environmentObject(bench).tint(.accent))
        window.setContentSize(size)
        window.orderBack(nil)
    }
    deinit { try? FileManager.default.removeItem(at: home) }

    /// Two strips of three pictures.
    static func drawn() -> RawScan {
        let mm = 150 / 25.4, w = Int(110 * mm), h = Int(150 * mm), clear: [Double] = [27000, 12000, 7000]
        var film = RawScan(width: w, height: h, channels: 3, values: [UInt16](repeating: 280, count: w * h * 3))
        for y in 0..<h { for x in 0..<w {
            let px = (Double(x) / mm - 15).truncatingRemainder(dividingBy: 45), py = Double(y) / mm - 22
            guard px >= 0, px < 24.6, py >= 0, py < 116 else { continue }
            let along = (py - 1).truncatingRemainder(dividingBy: 38), picture = py > 1 && along < 36
            for c in 0..<3 {
                let light = 0.5 + 0.3 * sin(px / 4 + Double(c)) * cos(along / 5) + 0.1 * sin(px * 1.7) * sin(along * 1.3)
                film[x, y, c] = UInt16(clear[c] * (picture ? pow(10, -1.2 * light - 0.15) : 1))
            }
        } }
        return film
    }

    func until(_ done: () -> Bool) async throws {
        for _ in 0..<1500 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(done())
    }

    /// Lets the window draw, then checks that it shows something and saves it if wanted.
    func look(_ name: String) async throws {
        try await Task.sleep(nanoseconds: 350_000_000)
        window.displayIfNeeded()
        let view = try #require((window.attachedSheet ?? window).contentView?.superview), picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))  // with its title bar, or the dialog in front
        view.cacheDisplay(in: view.bounds, to: picture)
        #expect(picture.size.width >= 260)  // points, the same on every screen; an error message is the smallest
        guard let folder = Self.shots else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try picture.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
    }

    @Test func aReportSaysWhatHelpsAndNothingElse() throws {
        let known = try #require(KnownScanner.find(USBNumber(vendor: 0x04a9, product: 0x1901)))
        let items = try #require(URLComponents(url: Web.report(known), resolvingAgainstBaseURL: false)?.queryItems)
        #expect(items.map(\.name) == ["template", "system", "title", "scanner"] && items[3].value == "Canon CanoScan 8800F")
        #expect(items[1].value?.hasSuffix("USB 04a9:1901, driver pixma, tested") == true && items[1].value?.contains(NSUserName()) == false)
        #expect(Web.report(nil).query?.contains("scanner=") == false)
    }

    @Test func fromAnEmptyWindowToFinishedPictures() async throws {
        defer { window.close() }
        desk.begin()
        try await look("1-start")
        desk.bench.set(\.dpi, 600)
        await desk.bench.preview()
        #expect(desk.bench.problem == nil)
        let pictures = desk.shown
        #expect(pictures.count >= 3)
        try await until { desk.bench.images.count == pictures.count }
        desk.selected = pictures[1].id
        try await look("3-film")
        desk.asNegative = true
        try await look("4-negative")
        desk.asNegative = false
        desk.pointing = .clearFilm
        try await look("5-clear-film")
        desk.pointing = nil
        window.appearance = NSAppearance(named: .darkAqua)
        let running = Task { await desk.scan() }
        try await until { desk.bench.activity?.number == 2 }
        try await look("6-scanning-dark")
        await running.value
        #expect(desk.bench.problem == nil && desk.bench.toScan.isEmpty)
        #expect(desk.mode == .pictures && desk.selected == pictures[1].id)
        try await look("7-pictures-dark")
        window.appearance = NSAppearance(named: .aqua)
        desk.change("Exposure") { $0.look.exposure = 0.3; $0.look.temperature = 0.2 }
        desk.turn(1)
        try await look("8-changed")
        desk.cropping = true
        try await look("9-crop")
        func crop() throws -> Crop { try #require(desk.bench.roll?[pictures[1].id].flatMap { $0.crop ?? $0.scan?.crop }) }
        let start = try crop()
        for key in [MoveCommandDirection.left, .right, .up, .down] { desk.pushCrop(key, out: false) }
        let smaller = try crop()
        #expect(smaller.left > start.left && smaller.top > start.top && smaller.right < start.right && smaller.bottom < start.bottom)
        for key in [MoveCommandDirection.left, .right, .up, .down] { desk.pushCrop(key, out: true) }
        let back = try crop()
        #expect(abs(back.left - start.left) < 1e-9 && abs(back.bottom - start.bottom) < 1e-9)
        for _ in 0..<400 { desk.pushCrop(.left, out: false); desk.pushCrop(.down, out: false) }
        #expect(try crop().right > crop().left && crop().bottom > crop().top)
        desk.cropping = false
        desk.zoomed = true
        try await look("10-actual-size")
        desk.zoomed = false
        desk.mirror()
        desk.useForAll()
        #expect(desk.shown.allSatisfy { $0.look.exposure == 0.3 } && desk.shown.count { $0.look.mirrored } == 1)
        desk.startOver()
        #expect(desk.bench.roll?[pictures[1].id]?.look == pictures[1].look)
        #expect(desk.name.isEmpty)
        desk.exporting = true
        try await look("11-export")
        desk.exporting = false
        try await until { window.attachedSheet == nil }

        // nothing is deleted without a word
        let folder = try #require(desk.bench.folder)
        desk.newRoll()
        #expect(!desk.leave() && desk.bench.folder == folder && desk.bench.unsaved.count == pictures.count)
        desk.ask = { _, _ in .export }
        desk.newRoll()
        #expect(desk.exporting && desk.bench.folder == folder)
        desk.exporting = false
        try await until { window.attachedSheet == nil }
        desk.ask = { _, _ in .delete }
        desk.newRoll()
        #expect(desk.mode == .film && desk.selected == nil && desk.bench.roll?.strips.isEmpty == true && desk.bench.problem == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        #expect(desk.leave())
    }

    /// STILLWORKS_GLASS=<scan.tif> uses a real scan of the glass.
    @Test func aPrint() async throws {
        defer { window.close() }
        var glass = RawScan(width: 1276, height: 1754, channels: 3, values: [UInt16](repeating: 25000, count: 1276 * 1754 * 3))
        for y in 0..<1240 { for x in 0..<874 { for c in 0..<3 { glass[x, y, c] = y > 150 && y < 1000 && y % 40 < 12 && x > 100 && x < 700 - y / 3 ? 4000 : 57000 } } }
        if let path = ProcessInfo.processInfo.environment["STILLWORKS_GLASS"] { glass = try RawScan.read(URL(fileURLWithPath: path)).scan }
        let bench = Workbench(device: RecordedScanner(film: Self.drawn(), glass: glass, dpi: 150, seconds: 3)), desk = Desk(bench: bench, place: home)
        window.contentViewController = NSHostingController(rootView: MainWindow().environmentObject(desk).environmentObject(bench).tint(.accent))
        window.setContentSize(NSSize(width: 1280, height: 800))
        desk.begin()
        await bench.setKind(.print)
        try await look("40-print-start")
        let preview = Task { await bench.preview() }
        try await until { bench.live.map { $0.share > 0.4 } == true }
        try await look("41-print-live")
        await preview.value
        let page = try #require(desk.shown.first)
        #expect(bench.problem == nil && desk.shown.count == 1)
        try await until { bench.images.count == 1 }
        try await look("45-print-not-chosen")
        desk.selected = page.id
        try await look("42-print-page")
        desk.moveFrame(.left, resize: true)
        desk.moveFrame(.up, resize: true)
        let smaller = try #require(bench.roll?[page.id]).frame  // the right and lower side came inwards
        #expect(abs(page.frame.width - smaller.width - 0.25) < 1e-9 && abs(page.frame.height - smaller.height - 0.25) < 1e-9 && smaller.x == page.frame.x)
        await desk.scan()
        #expect(desk.mode == .pictures && bench.problem == nil && !bench.unsaved.isEmpty)
        try await look("43-print-scan")
        desk.cropping = true
        try await look("46-print-crop")
        desk.cropping = false
        desk.startOver()
        #expect(bench.roll?[page.id]?.look.turns == 0)
        desk.exporting = true
        try await look("44-print-export")
        desk.exporting = false
        try await until { window.attachedSheet == nil }
    }

    /// The pictures of the user guide: `Scripts/look.sh <folder> en "" <strips.tif>` with a recorded infrared scan beside it.
    @Test(.enabled(if: shots != nil && recorded)) func forTheGuide() async throws {
        defer { window.close() }
        var scanner = try #require(desk.bench.device as? RecordedScanner)
        scanner.name = "Canon CanoScan 8800F"  // it made the recording
        let bench = Workbench(device: scanner), desk = Desk(bench: bench, place: home)
        window.contentViewController = NSHostingController(rootView: MainWindow().environmentObject(desk).environmentObject(bench).tint(.accent))
        window.setContentSize(NSSize(width: 1280, height: 800))
        window.appearance = NSAppearance(named: .aqua)
        try await becomeApp()
        window.becomeMain()
        window.becomeKey()  // or its toolbar is grey
        desk.begin()
        desk.bench.set(\.dpi, 1200)
        await desk.bench.preview()
        let pictures = desk.shown
        try await until { desk.bench.images.count == pictures.count }
        desk.selected = pictures[1].id
        try await look("preview")
        await desk.scan()
        #expect(desk.bench.problem == nil && desk.mode == .pictures)
        for picture in pictures.dropFirst(4) { desk.selected = picture.id; desk.turn(1); desk.turn(1) }  // the second strip lay the other way round
        desk.selected = pictures[1].id
        try await until { desk.bench.images.count == pictures.count }
        try await Task.sleep(nanoseconds: UInt64(2 * 1e9))
        try await look("picture")
        desk.exporting = true
        try await look("export")
        desk.exporting = false
        try await until { window.attachedSheet == nil }
        if let shots = Self.shots, let folder = desk.bench.folder { try FileManager.default.copyItem(at: folder.url, to: shots.appendingPathComponent("roll")) }
    }

    @Test func arrowsAndErrors() async throws {
        defer { window.close() }
        desk.step(1)
        #expect(desk.selected == nil)
        desk.begin()
        desk.bench.problem = CocoaError(.fileWriteOutOfSpace)
        try await look("12-error")
        desk.bench.problem = nil
        await desk.bench.preview()
        let all = desk.shown.map(\.id)
        desk.step(1)
        #expect(desk.selected == all.first)
        desk.step(-1)
        #expect(desk.selected == all.first)
        for _ in 0..<20 { desk.step(1) }
        #expect(desk.selected == all.last)
        desk.addFrame()
        let new = try #require(desk.selected), frame = try #require(desk.bench.roll?[new]?.frame)
        #expect(!all.contains(new) && frame.width > 20 && frame.y >= 0)
        desk.moveFrame(.right, resize: false)
        desk.moveFrame(.right, resize: true)
        desk.moveFrame(.down, resize: true)
        let moved = try #require(desk.bench.roll?[new]?.frame)
        guard !Self.recorded else { return }  // there the new frame may already lie at the end of the film
        #expect(abs(moved.y - frame.y - 0.25) < 1e-9 && abs(moved.height - frame.height - 0.25) < 1e-9)
        #expect(abs(moved.width - frame.width - 0.25) < 1e-9 && abs(moved.x + moved.width - frame.x - frame.width) < 1e-9)  // the upper side stays
        desk.removeFrame()
        #expect(desk.shown.map(\.id) == all && desk.selected == all.last)
        desk.show(.pictures)
        #expect(desk.selected == nil)  // nothing scanned yet
        try await look("13-no-scans")
    }

    // MARK: Hands on the window

    /// Clicks need the event loop of a real app that is active. This one says that it is, but never comes to the front.
    /// It runs inside the loop of the tests until they are over, because its end would silently end them too.
    private func becomeApp() async throws {
        let app = NSApplication.shared
        guard !app.isRunning else { return }
        let active = try #require(class_getInstanceMethod(NSApplication.self, #selector(getter: NSApplication.isActive)))
        method_setImplementation(active, imp_implementationWithBlock({ _ in true } as @convention(block) (AnyObject) -> Bool))
        RunLoop.main.perform { MainActor.assumeIsolated { app.run() } }
        try await until { app.isRunning }
    }
    private func mouse(_ kind: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) throws {  // p from the top left of the window's content
        let height = try #require(window.contentView).bounds.height
        let event = try #require(NSEvent.mouseEvent(with: kind, location: NSPoint(x: p.x, y: height - p.y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                         windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: kind == .leftMouseUp ? 0 : 1))
        NSApplication.shared.postEvent(event, atStart: false)
    }
    private func press(_ key: String, _ code: UInt16, _ with: NSEvent.ModifierFlags = []) async throws {
        let event = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: with, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                                                       context: nil, characters: key, charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
        NSApplication.shared.postEvent(event, atStart: false)
        try await Task.sleep(nanoseconds: 100_000_000)
    }
    private func pull(_ a: CGPoint, _ b: CGPoint) async throws {
        try mouse(.leftMouseDown, a)
        for i in 1...8 {
            try mouse(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * Double(i) / 8, y: a.y + (b.y - a.y) * Double(i) / 8))
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try mouse(.leftMouseUp, b)
        try await Task.sleep(nanoseconds: 150_000_000)
    }

    /// The scan is uncovered as it arrives, and a pulled frame stays on the film.
    @Test func liveScan() async throws {
        defer { window.close() }
        let film = Self.drawn(), bench = Workbench(device: RecordedScanner(film: film, dpi: 150, seconds: 2)), desk = Desk(bench: bench, place: home)
        window.contentViewController = NSHostingController(rootView: MainWindow().environmentObject(desk).environmentObject(bench).tint(.accent))
        window.setContentSize(NSSize(width: 1280, height: 800))
        window.appearance = NSAppearance(named: .darkAqua)
        desk.begin()
        desk.bench.set(\.dpi, 600)
        let first = Task { await bench.preview() }
        try await until { bench.live.map { $0.share > 0.4 } == true }
        #expect(bench.live.map { $0.share < 1 && $0.covers == $0.share } == true)
        try await look("20-live-preview")
        await first.value
        #expect(bench.live == nil && bench.problem == nil)
        for p in desk.shown.dropFirst() { bench.change(p.id, "") { $0.wanted = false } }
        let scan = Task { await desk.scan() }
        try await until { bench.live != nil }
        #expect(bench.live?.covers == 1 && bench.live?.share == 0)  // covered at first
        var shares: [Double] = []
        try await until {
            if let share = bench.live?.share, share != shares.last { shares.append(share) }
            return bench.live.map { $0.share > 0.4 } == true
        }
        try await look("21-live-picture")
        await scan.value
        #expect(shares == shares.sorted() && bench.live == nil && bench.problem == nil && desk.mode == .pictures)
    }

    @Test func pulledFramesStayOnTheFilm() async throws {
        defer { window.close() }
        desk.begin()
        await desk.bench.preview()
        let film = try #require(desk.bench.previewScan), all = desk.shown.count
        try await until { desk.bench.images.count == all }
        let p = desk.shown[1], f = p.frame, room = film.room(x: f.x + f.width / 2, y: f.y + f.height / 2)
        #expect(room.width < 40)  // the opening and not the whole glass
        func inside(_ a: Frame) -> Bool { a.x >= min(room.x, f.x) - 1e-9 && a.x + a.width <= max(room.x + room.width, f.x + f.width) + 1e-9 }
        var far = f
        far.width += 500
        #expect(inside(film.held(far, from: f)) && film.held(far, from: f).width > f.width - 1e-9)
        far = f; far.x -= 500
        #expect(inside(film.held(far, from: f)) && film.held(far, from: f).width == f.width)
        desk.selected = p.id
        for _ in 0..<200 { desk.moveFrame(.up, resize: false) }
        #expect(try inside(#require(desk.bench.roll?[p.id]).frame))
        // the small picture belongs to its own piece of film, also while the frame is another size
        var half = f
        half.height /= 2
        desk.bench.follow(p.id, half)
        try await until { desk.bench.place(of: p) == half }
        #expect(desk.bench.roll?[p.id]?.frame != half)
    }

    @Test func zoomAndCropByHand() async throws {
        defer { window.close() }
        desk.begin()
        desk.bench.set(\.dpi, 2400)
        await desk.bench.preview()
        for p in desk.shown.dropFirst(2) { desk.bench.change(p.id, "") { $0.wanted = false } }
        await desk.scan()
        #expect(desk.mode == .pictures && desk.bench.problem == nil)
        let id = try #require(desk.selected)
        try await until { desk.bench.images.count >= 2 }
        try await look("30-fits")
        let middle = CGPoint(x: 480, y: 380), beside = CGPoint(x: 12, y: 380)
        func click(_ p: CGPoint, _ clicks: Int = 1) async throws {
            for n in 1...clicks { try mouse(.leftMouseDown, p, clicks: n); try mouse(.leftMouseUp, p, clicks: n) }
            try await Task.sleep(nanoseconds: 500_000_000)
        }
        try await becomeApp()
        try await click(beside)  // the first click only wakes the window up
        try await click(middle, 2)
        #expect(desk.zoom == 1)
        try await look("31-double-click")
        try await click(middle, 2)
        #expect(desk.zoom == nil)
        desk.zoom(by: 2)
        #expect(desk.zoom == 2 * desk.fit)
        desk.zoom(by: 0.4)
        #expect(desk.zoom == nil)

        desk.cropping = true
        try await look("32-crop")
        desk.zoom(by: 2)
        desk.bench.change(id, "") { $0.crop = Crop(left: 0.2, top: 0.2, right: 0.8, bottom: 0.8) }
        try await look("33-crop-zoomed")
        let crop = desk.bench.roll?[id]?.crop
        try await pull(middle, CGPoint(x: middle.x + 40, y: middle.y))
        let moved = desk.bench.roll?[id]?.crop
        #expect(desk.cropping && desk.zoomed && moved != crop)
        try await click(middle)
        #expect(desk.cropping)  // a click inside changes nothing
        desk.zoomed = false
        try await click(beside)  // beside the picture
        #expect(!desk.cropping && desk.bench.roll?[id]?.crop == moved)

        desk.cropping = true
        try await look("34-crop-again")
        try await click(CGPoint(x: 110, y: 380))  // on the dark part of the picture
        #expect(!desk.cropping && desk.bench.roll?[id]?.crop == moved)

        desk.pointing = .neutral
        desk.spot = CGPoint(x: 0.4, y: 0.5)
        try await look("36-pick-grey")
        desk.zoom(by: 3)
        desk.spot = CGPoint(x: 0.5, y: 0.5)
        try await look("37-pick-grey-zoomed")
        try await click(middle)
        #expect(desk.pointing == nil && desk.spot == nil)
        try await until { desk.bench.roll?[id].map { $0.look.temperature != 0 || $0.look.tint != 0 } == true }

        desk.show(.film)
        try await look("35-film")
        guard !Self.recorded else { return }
        desk.selected = nil
        // the film lies elsewhere on a small screen, so several places are tried
        let content = try #require(window.contentView).bounds.size
        var place = CGPoint.zero
        search: for y in [0.32, 0.25, 0.4, 0.72] { for x in [0.6, 0.45, 0.3, 0.15] {
            place = CGPoint(x: content.width * x, y: content.height * y)
            try await click(place)
            if desk.selected != nil { break search }
        } }
        #expect(desk.selected != nil, "window \(content), mode \(desk.mode), live \(desk.bench.live != nil), frames \(desk.shown.count)")

        func check(_ right: Bool, line: Int = #line) { #expect(right, "line \(line)") }  // or a failure would print whole pictures, which takes minutes
        // a frame is removed with a key, drawn again by pulling, and a click beside it lets it go
        let count = desk.shown.count
        try await press("\u{7f}", 51)
        check(desk.shown.count == count - 1)
        desk.selected = nil
        try await pull(place, CGPoint(x: place.x + 60, y: place.y + 60))
        check(desk.shown.count == count && desk.selected != nil)
        try await click(CGPoint(x: content.width * 0.4, y: content.height * 0.53))
        check(desk.selected == nil)

        // the keys of the film
        let right = String(UnicodeScalar(NSRightArrowFunctionKey)!), up = String(UnicodeScalar(NSUpArrowFunctionKey)!)
        try await press(right, 124)
        check(desk.selected == desk.shown.first?.id)
        try await press(right, 124)
        check(desk.selected == desk.shown[1].id)
        let wanted = desk.shown[1].wanted
        try await press(" ", 49)
        check(desk.shown[1].wanted != wanted)
        if wanted { try await press(" ", 49) }
        let frame = desk.shown[1].frame
        try await press(up, 126, .option)
        check(desk.shown[1].frame != frame)
        desk.pointing = .clearFilm
        try await press("\u{1b}", 53)
        check(desk.pointing == nil)

        // and those of the pictures
        desk.show(.pictures)
        try await look("38-keys")
        (desk.zoomed, desk.selected) = (false, desk.shown.first?.id)
        try await press(right, 124)
        check(desk.selected == desk.shown[1].id)
        try await press(" ", 49)
        check(desk.zoomed)
        desk.cropping = true
        let before = desk.shown[1].crop
        try await press(right, 124)
        check(desk.shown[1].crop != before)
        try await press("\r", 36)
        check(!desk.cropping)
    }

    @Test func zoomingKeepsThePlaceUnderTheMouse() {
        var v = Viewport(size: CGSize(width: 1000, height: 700), picture: CGSize(width: 2600, height: 1800))
        #expect(v.rect.midX == 500 && v.rect.midY == 350 && v.rect.height <= 652.001)
        let p = CGPoint(x: 420, y: 400)
        func share() -> CGPoint { CGPoint(x: (p.x - v.rect.minX) / v.rect.width, y: (p.y - v.rect.minY) / v.rect.height) }
        v.zoom(to: 1, at: p)
        let before = share()
        v.zoom(to: 2, at: p)
        #expect(abs(share().x - before.x) < 1e-9 && abs(share().y - before.y) < 1e-9 && v.rect.width == 5200)
        v.move(30, -20)
        #expect(abs(share().x - (before.x - 30 / 5200)) < 1e-9)
        v.move(1e6, 1e6)
        #expect(abs(v.rect.minX - 24) < 1e-6 && abs(v.rect.minY - 24) < 1e-6)  // its corner can be reached, no further
        v.zoom(to: 0, at: p)
        #expect(v.zoom == nil && v.rect.midX == 500)
    }

    @Test func theLoupeTellsTheColour() throws {
        var v = [UInt8](repeating: 0, count: 20 * 10 * 3)
        for i in 0..<200 { (v[3 * i], v[3 * i + 1], v[3 * i + 2]) = i % 20 < 10 ? (200, 100, 50) : (10, 20, 30) }
        let image = try Raster<UInt8>(width: 20, height: 10, channels: 3, values: v).image()
        #expect(Loupe.colour(image, CGRect(x: 1, y: 1, width: 5, height: 5)) == (200, 100, 50))
        #expect(Loupe.colour(image, CGRect(x: 15, y: 5, width: 50, height: 50)) == (10, 20, 30))  // over the edge
        #expect(Loupe.colour(image, CGRect(x: 30, y: 0, width: 5, height: 5)) == (0, 0, 0))
    }
}
