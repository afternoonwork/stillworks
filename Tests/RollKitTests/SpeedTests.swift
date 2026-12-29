import FilmKit
import Foundation
import Testing
@testable import RollKit

/// How long a user waits and how much memory it takes, against the targets in docs/dev/quality.md.
/// Only runs with STILLWORKS_SPEED=1 and in release mode, because other work on the computer changes the times.
@MainActor @Suite(.serialized, .enabled(if: ProcessInfo.processInfo.environment["STILLWORKS_SPEED"] != nil)) final class SpeedTests {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks-speed-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: home) }

    /// The best of some tries in milliseconds, and the most memory above the start in MB.
    private func measure(_ name: String, under limit: Double, memory: Double = .infinity, tries: Int = 3, _ work: () async throws -> Void) async rethrows {
        var best = Double.infinity, most = 0.0
        for _ in 0..<tries {
            let watch = MemoryWatch(), start = ContinuousClock.now
            try await work()
            let passed = (ContinuousClock.now - start) / .milliseconds(1)
            (best, most) = (min(best, passed), max(most, watch.stop()))
        }
        print(String(format: "SPEED %@: %.0f ms (target %.0f), %.0f MB (target %.0f)", name, best, limit, most, memory))
        #expect(best < limit && most < memory, "\(name)")
    }

    /// A colour negative with film border, w by h mm.
    private static func negative(_ w: Double, _ h: Double, dpi: Double) -> RawScan {
        let mm = dpi / 25.4, width = Int(w * mm), height = Int(h * mm), clear: [Float] = [27000, 12000, 7000]
        let across = (0..<width).map { sin(Float($0) / Float(mm) / 4) }, noise = (0..<4096).map { _ in Float.random(in: 0.985...1.015) }
        let light = (0..<4096).map { clear[0] * pow(10, -1.2 * Float($0) / 4096 - 0.15) }
        var values = [UInt16](repeating: 0, count: width * height * 3)
        for y in 0..<height {
            let down = cos(Float(y) / Float(mm) / 5), edge = y < Int(mm) || y > height - Int(mm)
            for x in 0..<width { for c in 0..<3 {
                let border = edge || x < Int(mm) || x > width - Int(mm), n = noise[(x &* 31 &+ y &* 977 &+ c &* 13) & 4095]
                values[(y * width + x) * 3 + c] = UInt16((border ? clear[c] : light[Int(4095 * (0.5 + 0.4 * across[x] * down))] * clear[c] / clear[0]) * n)
            } }
        }
        return RawScan(width: width, height: height, channels: 3, values: values)
    }

    /// A roll with this many scanned pictures, each in a file of its own.
    private func roll(_ name: String, _ count: Int, _ w: Double, _ h: Double, dpi: Double) throws -> RollFolder {
        var document = RollDocument(kind: .colour, dpi: Int(dpi))
        let folder = try RollFolder.create(home.appendingPathComponent(name), document), raw = Self.negative(w, h, dpi: dpi)
        let plain = Roll(kind: .colour, empty: [57000, 56000, 56500], base: [27000, 12000, 7000]), small = raw.small(), colours = plain.measured([small])
        var strip = Strip(preview: "preview-01.tif", dpi: 300, empty: plain.empty, base: plain.base)
        try raw.write(folder.file("01.tif"), dpi: dpi, raw: true)
        for i in 1...count {
            let file = String(format: "%02d.tif", i), frame = Frame(x: 0, y: 0, width: w, height: h)
            if i > 1 { try FileManager.default.copyItem(at: folder.file("01.tif"), to: folder.file(file)) }
            var picture = Picture(frame: frame, kind: .colour)
            picture.scan = Scan(file: file, dpi: Int(dpi), frame: frame, roll: colours, points: colours.points(small), crop: Crop())
            strip.pictures.append(picture)
        }
        document.strips = [strip]
        try folder.save(document)
        return folder
    }

    @Test func preview() async throws {
        let device = Sample.scanner()
        try await measure("preview, frames and small pictures of a strip", under: 400, memory: 100) {
            let w = Workbench(device: device)
            try w.create(home.appendingPathComponent(UUID().uuidString), kind: .colour)
            await w.preview()
            while w.images.count < 4 { try await Task.sleep(for: .milliseconds(1)) }
        }
    }

    @Test func aRollOf36() async throws {
        let folder = try roll("36", 36, 26, 38, dpi: 2400)
        try await measure("open a roll of 36, first picture", under: 150, memory: 100, tries: 2) {
            let w = Workbench()
            try w.open(folder)
            while w.images.isEmpty { try await Task.sleep(for: .milliseconds(1)) }
            w.close()
        }
        try await measure("open a roll of 36, all pictures", under: 4000, memory: 450, tries: 2) {
            let w = Workbench()
            try w.open(folder)
            while w.images.count < 36 { try await Task.sleep(for: .milliseconds(1)) }
            w.close()
        }
        let document = try folder.load(), picture = document.pictures[0], room = Darkroom()
        _ = try await room.image(picture, in: folder)
        try await measure("one step of a slider", under: 16, memory: 50, tries: 10) {
            var changed = picture
            changed.look.exposure = .random(in: 0...0.5)
            _ = try await room.image(changed, in: folder)
        }
    }

    /// The longest time in ms that the main thread did not answer, which is how long the window stands still.
    private func longestPause(_ work: () async throws -> Void) async rethrows -> Double {
        let clock = ContinuousClock()
        var longest = Duration.zero, last = clock.now
        let beat = Task { @MainActor in
            while !Task.isCancelled {
                longest = max(longest, clock.now - last)
                last = clock.now
                try? await Task.sleep(for: .milliseconds(1))
            }
        }
        try await work()
        longest = max(longest, clock.now - last)
        beat.cancel()
        return longest / .milliseconds(1)
    }

    @Test func theWindowNeverStandsStill() async throws {
        let folder = try roll("Long", 36, 26, 38, dpi: 1200), w = Workbench()
        func until(_ count: Int) async throws { while w.images.count < count { try await Task.sleep(for: .milliseconds(1)) } }
        func check(_ name: String, _ work: () async throws -> Void) async rethrows {
            let pause = try await longestPause(work)
            print(String(format: "SPEED pause while %@: %.0f ms (target 50)", name, pause))
            #expect(pause < 50, "\(name)")
        }
        try await check("opening a roll of 36") { try w.open(folder); try await until(36) }
        let all = try #require(w.roll?.pictures)
        try await check("changing all 36 pictures") {
            for i in 0..<20 { w.change(all.map { var p = $0; p.look.exposure = Double(i) / 40; return p }, "Light"); try await Task.sleep(for: .milliseconds(16)) }
        }
        await check("exporting") { _ = await w.export(all.prefix(6).map(\.id), as: Export(), to: self.home) }
        w.close()
        let one = Workbench(device: Sample.scanner())
        try one.create(home.appendingPathComponent("New"), kind: .colour)
        one.set(\.dpi, 600)
        await check("looking at the film") { await one.preview() }
        await check("scanning with dust") { await one.scanPictures() }
        #expect(one.problem == nil)
        one.close()
    }

    @Test func aLongSessionNeedsNoMoreMemory() async throws {
        let folder = try roll("Session", 12, 26, 38, dpi: 1200), w = Workbench()
        func work() async throws {
            try w.open(folder)
            while w.images.count < 12 { try await Task.sleep(for: .milliseconds(1)) }
            for (i, p) in w.roll!.pictures.enumerated() {
                w.change(p.id, "Light") { $0.look.exposure = Double(i) / 20 }
                _ = await w.image(w.roll![p.id]!, full: true)
            }
            w.close()
        }
        for _ in 0..<3 { try await work() }
        let watch = MemoryWatch()
        for _ in 0..<15 { try await work() }
        try await Task.sleep(for: .seconds(0.5))
        let more = watch.now
        _ = watch.stop()
        print(String(format: "SPEED a long session, 180 pictures: %.0f MB more (target 30)", more))
        #expect(more < 30)
    }

    @Test func aLargePicture() async throws {
        let folder = try roll("6x6", 1, 58, 58, dpi: 2400), document = try folder.load(), picture = document.pictures[0], room = Darkroom()
        try await measure("6x6 at 2400 dpi, actual size", under: 400, memory: 350) { _ = try await room.image(picture, in: folder, full: true) }
        var export = Export()
        try await measure("6x6 at 2400 dpi, JPEG", under: 700, memory: 350) { _ = try export.write(picture, named: "a", from: folder, to: self.home) }
        export.tiff = true
        export.jpeg = false
        try await measure("6x6 at 2400 dpi, TIFF", under: 1100, memory: 500) { _ = try export.write(picture, named: "b", from: folder, to: self.home) }
    }
}

/// Follows the memory of this program until it is stopped.
final class MemoryWatch: @unchecked Sendable {
    private let lock = NSLock(), start = MemoryWatch.now
    private var most = 0.0, done = false

    init() {
        Thread.detachNewThread { [self] in
            while !lock.withLock({ done }) {
                let now = Self.now
                lock.withLock { most = max(most, now - start) }
                usleep(2000)
            }
        }
    }
    var now: Double { Self.now - start }
    func stop() -> Double { lock.withLock { done = true; return max(most, Self.now - start) } }

    private static var now: Double {
        var info = task_vm_info_data_t(), count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        _ = withUnsafeMutablePointer(to: &info) { $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) } }
        return Double(info.phys_footprint) / 1_048_576
    }
}
