import AppKit
import FilmKit
import RollKit
import SwiftUI
import Testing
@testable import Stillworks

/// Opens the real window with a recorded or drawn film and goes through its states.
/// STILLWORKS_SHOTS=<folder> saves a picture of each, STILLWORKS_RECORDING=<scan.tif> uses a real scan of the film area,
/// STILLWORKS_SMALL=1 makes the window as small as it can be. Scripts/look.sh does all this, in any language.
@MainActor @Suite(.serialized) final class WindowTests {
    static let shots = ProcessInfo.processInfo.environment["STILLWORKS_SHOTS"].map { URL(fileURLWithPath: $0) }
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks-\(UUID().uuidString)")
    let desk: Desk, window: NSWindow

    init() throws {
        NSApplication.shared.setActivationPolicy(.accessory)
        let given = ProcessInfo.processInfo.environment
        let size = given["STILLWORKS_SMALL"] == nil ? NSSize(width: 1280, height: 800) : Desk.smallest
        let bench: Workbench
        if let path = ProcessInfo.processInfo.environment["STILLWORKS_RECORDING"] {
            let film = try RawScan.read(URL(fileURLWithPath: path))
            bench = Workbench(device: RecordedScanner(film: film.scan, dpi: film.dpi, seconds: 0.5))
        } else { bench = Workbench(device: RecordedScanner(film: Self.drawn(), dpi: 150)) }
        desk = Desk(bench: bench, place: home)
        desk.ask = { _ in .cancel }
        window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled, .resizable, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: MainWindow().environment(desk).environment(bench).tint(.accent))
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
        for _ in 0..<1500 where !done() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(done())
    }

    /// Lets the window draw, then checks that it shows something and saves it if wanted.
    func look(_ name: String) async throws {
        try await Task.sleep(for: .milliseconds(350))
        window.displayIfNeeded()
        let view = try #require((window.attachedSheet ?? window).contentView?.superview), picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))  // with its title bar, or the dialog in front
        view.cacheDisplay(in: view.bounds, to: picture)
        #expect(picture.size.width >= 260)  // points, the same on every screen; an error message is the smallest
        guard let folder = Self.shots else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try picture.representation(using: .png, properties: [:])?.write(to: folder.appendingPathComponent(name + ".png"))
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
        for key in [KeyEquivalent.leftArrow, .rightArrow, .upArrow, .downArrow] { desk.pushCrop(key, out: false) }
        let smaller = try crop()
        #expect(smaller.left > start.left && smaller.top > start.top && smaller.right < start.right && smaller.bottom < start.bottom)
        for key in [KeyEquivalent.leftArrow, .rightArrow, .upArrow, .downArrow] { desk.pushCrop(key, out: true) }
        let back = try crop()
        #expect(abs(back.left - start.left) < 1e-9 && abs(back.bottom - start.bottom) < 1e-9)
        for _ in 0..<400 { desk.pushCrop(.leftArrow, out: false); desk.pushCrop(.downArrow, out: false) }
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
        desk.exporting = true
        try await look("11-export")
        desk.exporting = false
        try await until { window.attachedSheet == nil }

        // nothing is deleted without a word
        let folder = try #require(desk.bench.folder)
        desk.newRoll()
        #expect(!desk.leave() && desk.bench.folder == folder && desk.bench.unsaved.count == pictures.count)
        desk.ask = { _ in .export }
        desk.newRoll()
        #expect(desk.exporting && desk.bench.folder == folder)
        desk.exporting = false
        try await until { window.attachedSheet == nil }
        desk.ask = { _ in .delete }
        desk.newRoll()
        #expect(desk.mode == .film && desk.selected == nil && desk.bench.roll?.strips.isEmpty == true && desk.bench.problem == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.url.path))
        #expect(desk.leave())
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
        desk.moveFrame(.rightArrow, resize: false)
        desk.moveFrame(.rightArrow, resize: true)
        desk.moveFrame(.downArrow, resize: true)
        let moved = try #require(desk.bench.roll?[new]?.frame)
        #expect(abs(moved.y - frame.y - 0.25) < 1e-9 && abs(moved.height - frame.height - 0.25) < 1e-9)
        #expect(abs(moved.width - frame.width - 0.25) < 1e-9 && abs(moved.x + moved.width - frame.x - frame.width) < 1e-9)  // the upper side stays
        desk.removeFrame()
        #expect(desk.shown.map(\.id) == all && desk.selected == all.last)
        desk.show(.pictures)
        #expect(desk.selected == nil)  // nothing scanned yet
        try await look("13-no-scans")
    }
}
