import FilmKit
import Foundation
import ScanKit
import Testing
@testable import RollKit

/// Things that go wrong on real computers. Nothing may crash, and no scan may be lost.
@MainActor @Suite(.serialized) final class TroubleTests {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks-trouble-\(UUID().uuidString)")
    init() throws { try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true) }
    deinit { try? FileManager.default.removeItem(at: home) }

    private func until(_ done: () -> Bool) async throws {
        for _ in 0..<1000 where !done() { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(done())
    }

    /// A closed roll with four scanned pictures.
    private func finishedRoll(in place: URL? = nil) async throws -> RollFolder {
        let w = Workbench(device: Sample.scanner(dust: false))
        try w.create((place ?? home).appendingPathComponent("Lake"), kind: .colour)
        w.set(\.dpi, 300)
        await w.preview()
        await w.scanPictures()
        #expect(w.problem == nil && w.roll?.pictures.count { $0.scan != nil } == 4)
        defer { w.close() }
        return try #require(w.folder)
    }

    @Test func aDamagedRollIsRefusedAndTheOpenOneStays() async throws {
        let folder = try await finishedRoll(), document = folder.url.appendingPathComponent("roll.json"), good = try Data(contentsOf: document)
        let w = Workbench()
        try w.create(home.appendingPathComponent("Open"), kind: .slide)
        for bad in [Data(), good.prefix(good.count / 2), Data("{}".utf8), Data("[1]".utf8)] {
            try bad.write(to: document)
            #expect(throws: (any Error).self) { try w.open(folder) }
            #expect(w.roll?.kind == .slide && w.folder?.name == "Open")
        }
        #expect(try Data(contentsOf: document) == Data("[1]".utf8))  // a file that cannot be read is not replaced
    }

    /// Numbers in roll.json that Stillworks never writes.
    @Test func nonsenseInARollDoesNotCrash() async throws {
        let folder = try await finishedRoll(), good = try folder.load()
        let changes: [(inout Picture) -> Void] = [
            { $0.crop = Crop(left: -1, top: 0, right: 2, bottom: 1) }, { $0.crop = Crop(left: 0.9, top: 0.9, right: 0.1, bottom: 0.1) },
            { $0.crop = Crop(left: 1, top: 1, right: 1, bottom: 1) }, { $0.look.turns = -7 }, { $0.look.exposure = 1e300 },
            { $0.look.contrast = -1e300 }, { $0.look.temperature = 1e30; $0.look.tint = -1e30 }, { $0.scan?.points.power = [] },
            { $0.scan?.points.white = 0; $0.scan?.points.black = 0 }, { $0.scan?.roll.low = [1] }, { $0.scan?.dpi = 0 },
            { $0.frame = Frame(x: -1e9, y: 1e9, width: 0, height: -5) }, { $0.scan?.file = "../../roll.json" },
        ]
        for change in changes {
            var roll = good
            change(&roll.strips[0].pictures[0])
            try folder.save(roll)
            let w = Workbench()
            do { try w.open(folder) } catch { continue }  // refusing is fine too
            try await until { w.images.count == 4 || w.problem != nil && w.images.count == 3 }
            _ = await w.image(w.roll!.pictures[0], full: true)
            _ = await w.export(w.roll!.pictures.map(\.id), as: Export(), to: home)
            w.close()
        }
    }

    @Test func oneMissingScanDoesNotHideTheOthers() async throws {
        let folder = try await finishedRoll(), first = try #require(try folder.load().pictures[0].scan)
        try FileManager.default.removeItem(at: folder.file(first.file))
        let w = Workbench()
        try w.open(folder)
        try await until { w.images.count == 3 && w.problem != nil }
        #expect(w.problem as? FilmError == .unreadable)
        w.problem = nil
        let target = home.appendingPathComponent("Finished")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let written = await w.export(w.roll!.pictures.map(\.id), as: Export(), to: target)
        #expect(written.count == 3 && w.problem as? FilmError == .unreadable)  // the others are written, and the user hears of the missing one
    }

    @Test func aWriteProtectedFolder() async throws {
        let folder = try await finishedRoll(), manager = FileManager.default, target = home.appendingPathComponent("Locked")
        try manager.createDirectory(at: target, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o500])
        let w = Workbench()
        try w.open(folder)
        #expect(await w.export(w.roll!.pictures.map(\.id), as: Export(), to: target).isEmpty)
        #expect(w.problem != nil && w.activity == nil)
        w.problem = nil
        try manager.setAttributes([.posixPermissions: 0o500], ofItemAtPath: folder.url.path)
        defer { try? manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.url.path) }
        w.change(w.roll!.pictures[0].id, "Light") { $0.look.exposure = 0.5 }
        w.saveNow()
        #expect(w.problem != nil)
    }

    /// A small disk of its own that fills up while scanning and exporting.
    @Test func aFullDisk() async throws {
        func hdiutil(_ arguments: String...) throws -> Int32 {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            p.arguments = arguments
            (p.standardOutput, p.standardError) = (FileHandle.nullDevice, FileHandle.nullDevice)
            try p.run()
            p.waitUntilExit()
            return p.terminationStatus
        }
        let image = home.appendingPathComponent("small.dmg").path, disk = home.appendingPathComponent("disk")
        try #require(try hdiutil("create", "-size", "14m", "-fs", "HFS+", "-volname", "small", image) == 0)
        try #require(try hdiutil("attach", image, "-nobrowse", "-mountpoint", disk.path) == 0)
        defer { _ = try? hdiutil("detach", disk.path, "-force") }
        let w = Workbench(device: Sample.scanner(dust: false))
        try w.create(disk.appendingPathComponent("Lake"), kind: .colour)
        w.set(\.dpi, 300)
        await w.preview()  // about 10 MB
        #expect(w.problem == nil && w.toScan.count == 4)
        w.set(\.dpi, 600)
        await w.scanPictures()
        #expect(w.problem != nil && w.activity == nil && !w.toScan.isEmpty)
        let done = w.roll!.pictures.compactMap(\.scan), folder = try #require(w.folder)
        w.close()
        let again = try folder.load()  // still whole, and it knows every scan that was finished
        #expect(again.pictures.compactMap(\.scan) == done)
        for scan in done { _ = try RawScan.read(folder.file(scan.file)) }
        let raw = try FileManager.default.contentsOfDirectory(atPath: folder.url.appendingPathComponent("Raw").path)
        #expect(!raw.contains { $0.hasSuffix(".part") })
    }
}
