import FilmKit
import Foundation
import ScanKit
import Testing
@testable import RollKit

/// A whole roll with the scanner on the desk and the film that lies in it. Never cancels, so it cannot leave the scanner stuck.
/// STILLWORKS_SCANNER=<new folder for the roll> [STILLWORKS_KIND=colour] [STILLWORKS_DPI=1200] [STILLWORKS_PICTURES=1]
@MainActor @Suite(.enabled(if: ProcessInfo.processInfo.environment["STILLWORKS_SCANNER"] != nil)) struct RealScannerTests {
    @Test func aWholeRoll() async throws {
        let given = ProcessInfo.processInfo.environment, folder = URL(fileURLWithPath: given["STILLWORKS_SCANNER"]!)
        let clock = ContinuousClock(), w = Workbench()
        func step(_ name: String, _ work: () async throws -> Void) async throws {
            let start = clock.now
            try await work()
            print("REAL \(name): \((clock.now - start).formatted(.units(allowed: [.seconds], fractionalPart: .show(length: 1))))")
            #expect(w.problem == nil, "\(name)")
        }
        try await step("connect") { await w.connect() }
        _ = try #require(w.device)
        try w.create(folder, kind: given["STILLWORKS_KIND"].flatMap(FilmKind.init) ?? .colour)
        w.set(\.dpi, given["STILLWORKS_DPI"].flatMap(Int.init) ?? 1200)
        try await step("preview") { await w.preview() }
        print("REAL found \(w.toScan.count) pictures, format \(String(describing: w.currentStrip?.format)), clear film \(String(describing: w.currentStrip?.base))")
        try #require(!w.toScan.isEmpty)
        if let most = given["STILLWORKS_PICTURES"].flatMap(Int.init) { w.change(w.toScan.dropFirst(most).map { var p = $0; p.wanted = false; return p }, "Leave out") }
        let count = w.toScan.count, watch = MemoryWatch()
        var shares: [Double] = []
        let live = Task { while !Task.isCancelled { if let l = w.live, l.covers < 1, l.share != shares.last { shares.append(l.share) }; try? await Task.sleep(for: .milliseconds(50)) } }
        try await step("scan \(count) pictures") { await w.scanPictures() }
        live.cancel()
        print("REAL live picture: \(shares.count) steps, " + shares.prefix(40).map { String(format: "%.2f", $0) }.joined(separator: " "))
        #expect(w.toScan.isEmpty && w.roll?.pictures.count { $0.scan != nil } == count)
        for p in w.roll?.pictures ?? [] { print("REAL \(p.scan?.file ?? "-"): clean \(p.scan?.clean ?? "no, \(String(describing: p.scan?.dustLeft))")") }
        let target = folder.appendingPathComponent("Finished")
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        try await step("export") { #expect(await w.export(w.roll?.pictures.map(\.id) ?? [], as: Export(), to: target).count == count) }
        print(String(format: "REAL most memory: %.0f MB", watch.stop()))
        w.close()
    }
}
