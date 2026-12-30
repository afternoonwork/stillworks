import RollKit
import ScanKit
import SwiftUI

struct Menus: Commands {
    @ObservedObject var desk: Desk
    @ObservedObject var bench: Workbench
    @AppStorage("settingsShown") private var settings = true
    private var idle: Bool { bench.roll != nil && bench.activity == nil }
    private var hasPicture: Bool { desk.mode == .pictures && desk.selected != nil }

    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            Button("Next Scans") { desk.newRoll() }.keyboardShortcut("n").disabled(bench.activity != nil)
        }
        CommandGroup(replacing: .importExport) {
            Button("Export…") { desk.exporting = true }.keyboardShortcut("e").disabled(!idle || desk.mode != .pictures || desk.shown.isEmpty)
        }
        CommandGroup(before: .sidebar) {
            Button("Preview") { desk.show(.film) }.keyboardShortcut("1").disabled(bench.roll == nil)
            Button("Scans") { desk.show(.pictures) }.keyboardShortcut("2").disabled(bench.roll == nil)
            Button(desk.zoomed ? "Fit to Window" : "Actual Size") { desk.zoomed.toggle() }.keyboardShortcut("0").disabled(!hasPicture)
            Button("Zoom In") { desk.zoom(by: 1.5) }.keyboardShortcut("+").disabled(!hasPicture)
            Button("Zoom Out") { desk.zoom(by: 1 / 1.5) }.keyboardShortcut("-").disabled(!hasPicture)
            Divider()
            Button(settings ? "Hide Settings" : "Show Settings") { settings.toggle() }.keyboardShortcut("i", modifiers: [.command, .control])
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("User Guide") { NSWorkspace.shared.open(Web.guide) }
            Button("Report a Scanner…") { NSWorkspace.shared.open(Web.report(USB.scanners().first)) }
            Divider()
            Button("Licences") { if let folder = Bundle.main.resourceURL { NSWorkspace.shared.open(folder.appendingPathComponent("Licences")) } }
        }
        CommandMenu("Scan") {
            Button("Make Preview") { Task { await bench.preview() } }.keyboardShortcut("r").disabled(!idle || bench.device == nil)
            Button("Scan Pictures") { Task { await desk.scan() } }.keyboardShortcut(.return).disabled(!idle || bench.device == nil || bench.toScan.isEmpty)
            Button("Stop") { bench.stop() }.keyboardShortcut(".").disabled(bench.activity == nil)
            Divider()
            Button("Add Frame") { desk.addFrame() }.keyboardShortcut("f", modifiers: [.command, .option]).disabled(!idle || desk.mode != .film || bench.previewScan == nil)
            Button("Remove Frame") { desk.removeFrame() }.disabled(!idle || desk.mode != .film || desk.selected == nil)
            Divider()
            Button("Connect Scanner") { Task { await bench.connect() } }.disabled(bench.activity != nil || bench.device != nil)
        }
        CommandMenu("Picture") {
            Group {
                Button("Turn Left") { desk.turn(-1) }.keyboardShortcut("l")
                Button("Turn Right") { desk.turn(1) }.keyboardShortcut("r", modifiers: [.command, .shift])
                Button("Mirror") { desk.mirror() }
                Button("Crop") { desk.cropping.toggle() }.keyboardShortcut("k")
                Button("Pick Grey") { desk.pointing = .neutral }.keyboardShortcut("g")
                Divider()
                Button("Apply to All Pictures") { desk.useForAll() }
                Button("Reset Picture") { desk.startOver() }
            }.disabled(!hasPicture)
        }
    }
}
