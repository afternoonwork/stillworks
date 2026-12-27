import Foundation
import Testing
@testable import FilmKit

@Suite struct RawFileTests {
    let home = FileManager.default.temporaryDirectory.appendingPathComponent("stillworks-raw-\(UUID().uuidString)")
    let scan: RawScan
    init() throws {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var dice = Dice(state: 3)
        scan = RawScan(width: 61, height: 47, channels: 3, values: (0..<61 * 47 * 3).map { _ in .random(in: 0...65535, using: &dice) })
    }

    /// A TIFF as scanimage writes it: one strip per row.
    private func tiff(big: Bool, bits: Int = 16, compression: Int = 1) -> Data {
        var out = Data((big ? "MM" : "II").utf8)
        func put(_ v: Int, _ bytes: Int) { for i in 0..<bytes { out.append(UInt8(truncatingIfNeeded: v >> (8 * (big ? bytes - 1 - i : i)))) } }
        func short(_ tag: Int, _ v: Int) { put(tag, 2); put(3, 2); put(1, 4); put(v, 2); put(0, 2) }
        let rows = scan.height, row = scan.width * 6, extra = 8 + 2 + 12 * 12 + 4, pixels = extra + 6 + 8 + 8 * rows
        put(42, 2); put(8, 4); put(12, 2)
        short(256, scan.width); short(257, rows)
        put(258, 2); put(3, 2); put(3, 4); put(extra, 4)
        short(259, compression); short(262, 2)
        put(273, 2); put(4, 2); put(rows, 4); put(extra + 14, 4)
        short(277, 3); short(278, 1)
        put(279, 2); put(4, 2); put(rows, 4); put(extra + 14 + 4 * rows, 4)
        put(282, 2); put(5, 2); put(1, 4); put(extra + 6, 4)
        short(284, 1); short(296, 2)
        put(0, 4)
        for _ in 0..<3 { put(bits, 2) }
        put(2400, 4); put(1, 4)
        for i in 0..<rows { put(pixels + i * row, 4) }
        for _ in 0..<rows { put(row, 4) }
        for v in scan.values { put(Int(v), 2) }
        return out
    }
    private func file(_ data: Data, _ name: String = "a.tif") throws -> URL {
        let url = home.appendingPathComponent(name)
        try data.write(to: url)
        return url
    }

    @Test(arguments: [true, false]) func readsBothByteOrders(big: Bool) throws {
        let url = try file(tiff(big: big)), own = try #require(RawFile(url)), theirs = try RawScan.readWithImageIO(url)
        #expect(own.scan().values == scan.values && theirs.scan.values == scan.values && own.dpi == 2400 && theirs.dpi == 2400)
        #expect(own.scan(every: 4).values == scan.reduced(longest: 16).values)
        try? FileManager.default.removeItem(at: home)
    }

    @Test func readsWhatStillworksWrites() throws {
        let url = home.appendingPathComponent("b.tif")
        try scan.write(url, dpi: 1200, raw: true)
        let own = try #require(RawFile(url))
        #expect(own.scan().values == scan.values && own.dpi == 1200)
        try? FileManager.default.removeItem(at: home)
    }

    @Test func leavesOtherFilesToImageIO() throws {
        for other in [tiff(big: true, bits: 8), tiff(big: true, compression: 5), Data("no picture".utf8), Data()] { #expect(try RawFile(file(other)) == nil) }
        try? FileManager.default.removeItem(at: home)
    }

    /// While the scanner writes, the rows that are there can be shown, and nothing else counts as a scan.
    @Test func readsWhatHasArrived() throws {
        let all = tiff(big: false), row = scan.width * 6
        #expect(try RawScan.arriving(file(all.prefix(100))) == nil && RawScan.arriving(file(all.dropLast(47 * row))) == nil)
        let url = try file(all.dropLast(20 * row + 7)), found = try #require(RawScan.arriving(url))
        #expect(found.scan.height == 26 && found.scan.values == Array(scan.values.prefix(26 * 61 * 3)))
        #expect(found.share == 26 / 47.0 && found.length == 47 / 61.0 && RawFile(url) == nil)
        let small = try #require(RawScan.arriving(url, longest: 16))
        #expect(small.scan.width == 15 && small.scan.height == 6 && small.share == 6 / 11.0)  // whole small rows, so that each keeps its place
        #expect(try RawScan.arriving(file(all))?.share == 1)
        try? FileManager.default.removeItem(at: home)
    }

    /// A damaged file gives an error or a picture, never a crash.
    @Test func damagedFilesDoNoHarm() throws {
        let good = tiff(big: false)
        var dice = Dice(state: 9)
        for i in 0..<1500 {
            var bad = good
            if i % 3 == 0 { bad = bad.prefix(.random(in: 0..<good.count, using: &dice)) } else {
                for _ in 0..<(1 + i % 4) { bad[Int.random(in: 0..<600, using: &dice)] = [0, 1, 127, 128, 255, .random(in: 0...255, using: &dice)].randomElement(using: &dice)! }
            }
            _ = try RawScan.arriving(file(Data(bad)))
            if let own = try RawFile(file(Data(bad))) { #expect(own.scan().values.count == own.width * own.height * 3) }
        }
        try? FileManager.default.removeItem(at: home)
    }
}
