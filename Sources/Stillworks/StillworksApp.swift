import FilmKit
import RollKit
import SwiftUI

@main struct StillworksApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var desk = Desk()

    var body: some Scene {
        Window("Stillworks", id: "main") {
            MainWindow()
                .environment(desk)
                .environment(desk.bench)
                .tint(.accent)
                .frame(minWidth: Desk.smallest.width, minHeight: Desk.smallest.height)
                .task { delegate.desk = desk; await desk.start() }
        }
        .defaultSize(width: 1280, height: 800)
        .commands { Menus(desk: desk) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var desk: Desk?

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// A running scan is stopped properly first, because a scanner that is cut off may have to be switched off and on.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let bench = desk?.bench else { return .terminateNow }
        bench.saveNow()
        guard bench.activity != nil else { return .terminateNow }
        bench.stop()
        Task {
            while bench.activity != nil { try? await Task.sleep(for: .seconds(0.1)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

/// What the window shows, apart from the roll itself.
@MainActor @Observable final class Desk {
    enum Mode: String, CaseIterable { case film, pictures }
    enum Pointing { case clearFilm, neutral }
    static let smallest = CGSize(width: 1100, height: 600)  // below this the toolbar hides the button for scanning

    let bench: Workbench
    var mode = Mode.film
    var selected: Picture.ID?
    var pointing: Pointing?  // the next click picks a place
    var cropping = false { didSet { if cropping { zoomed = false } } }
    var zoomed = false
    var asNegative = false
    var newRoll = false
    var exporting = false
    private(set) var recent: [RollFolder] = []

    private let remembers: Bool

    init(bench: Workbench, remembers: Bool = true) {
        (self.bench, self.remembers) = (bench, remembers)
        if remembers { recent = (UserDefaults.standard.stringArray(forKey: "recent") ?? []).map { RollFolder(URL(fileURLWithPath: $0)) } }
    }

    convenience init() {
        // For work on the app without a scanner: a scan of the whole film area, played back as if it were one.
        let film = ProcessInfo.processInfo.environment["STILLWORKS_RECORDING"].flatMap { try? RawScan.read(URL(fileURLWithPath: $0)) }
        self.init(bench: Workbench(device: film.map { RecordedScanner(film: $0.scan, dpi: $0.dpi, seconds: 2) }))
    }

    func start() async {
        recent.removeAll { !FileManager.default.fileExists(atPath: $0.url.path) }
        if let last = recent.first, bench.roll == nil { open(last) }
        if bench.device == nil { await bench.watchScanners() }
    }

    func open(_ folder: RollFolder) {
        do { try bench.open(folder) } catch { bench.problem = error; return }
        opened()
    }

    func create(_ url: URL, _ kind: FilmKind) {
        do { try bench.create(url, kind: kind) } catch { bench.problem = error; return }
        opened()
    }

    private func opened() {
        guard let folder = bench.folder else { return }
        recent = [folder] + recent.filter { $0 != folder }.prefix(19)
        remember()
        (selected, pointing, cropping, zoomed) = (nil, nil, false, false)
        mode = .film
    }

    /// Takes a roll off the list. Its folder stays where it is.
    func forget(_ folder: RollFolder) {
        guard bench.activity == nil else { return }
        if bench.folder == folder { bench.close() }
        recent.removeAll { $0 == folder }
        remember()
    }

    private func remember() { if remembers { UserDefaults.standard.set(recent.map(\.url.path), forKey: "recent") } }

    func openWithPanel() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles) = (true, false)
        panel.message = String(localized: "Choose the folder of a roll.")
        if panel.runModal() == .OK, let url = panel.url { open(RollFolder(url)) }
    }

    /// The pictures that the arrow keys go through.
    var shown: [Picture] { mode == .film ? bench.currentStrip?.pictures ?? [] : bench.roll?.pictures.filter { $0.scan != nil } ?? [] }

    func step(_ by: Int) {
        guard !shown.isEmpty else { return }
        let now = shown.firstIndex { $0.id == selected } ?? (by > 0 ? -1 : shown.count)
        selected = shown[min(max(now + by, 0), shown.count - 1)].id
    }

    func show(_ mode: Mode) {
        (self.mode, pointing, cropping) = (mode, nil, false)
        if mode == .pictures, !shown.contains(where: { $0.id == selected }) { selected = shown.first?.id }
    }

    /// Scans the ticked pictures and then shows them.
    func scan() async {
        await bench.scanPictures()
        NSApp.requestUserAttention(.informationalRequest)  // does nothing while Stillworks is in front
        if bench.problem == nil, bench.toScan.isEmpty, mode == .film { show(.pictures) }
    }

    func change(_ name: LocalizedStringResource, _ edit: (inout Picture) -> Void) {
        if let selected { bench.change(selected, String(localized: name)) { edit(&$0) } }
    }
}

extension Color {
    static let accent = Color(light: 0x0B6E80, dark: 0x3FB4C8)  // text and controls
    static let button = Color(light: 0x0B6E80, dark: 0x1C7F92)  // behind white text
    static let chosen = Color(light: 0x7FD6E5, dark: 0x7FD6E5)  // frames on the surround
    static let surround = Color(light: 0x6E6E6E, dark: 0x262626)  // without any colour, so that it does not mislead the eye

    private init(light: Int, dark: Int) {
        self.init(nsColor: NSColor(name: nil) { look in
            let v = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
}
