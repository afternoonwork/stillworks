import FilmKit
import RollKit
import SwiftUI

@main struct StillworksApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    @StateObject private var desk = Desk()

    var body: some Scene {
        WindowGroup {
            MainWindow()
                .environmentObject(desk)
                .environmentObject(desk.bench)
                .tint(.accent)
                .frame(minWidth: Desk.smallest.width, idealWidth: 1280, maxWidth: .infinity, minHeight: Desk.smallest.height, idealHeight: 800, maxHeight: .infinity)
                .task { delegate.desk = desk; await desk.start() }
        }
        .commands { Menus(desk: desk, bench: desk.bench) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    weak var desk: Desk?

    func applicationWillFinishLaunching(_ notification: Notification) { NSWindow.allowsAutomaticWindowTabbing = false }  // there is only one window

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    /// A running scan is stopped properly first, because a scanner that is cut off may have to be switched off and on.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let desk else { return .terminateNow }
        guard desk.bench.activity != nil else { return desk.leave() ? .terminateNow : .terminateCancel }
        desk.bench.stop()
        Task {
            while desk.bench.activity != nil { try? await Task.sleep(seconds: 0.1) }
            sender.reply(toApplicationShouldTerminate: desk.leave())
        }
        return .terminateLater
    }
}

/// What the window shows, apart from the roll itself.
@MainActor final class Desk: ObservableObject {
    enum Mode: String, CaseIterable { case film, pictures }
    enum Pointing { case clearFilm, neutral }
    static let smallest = CGSize(width: 1100, height: 600)  // below this the toolbar hides the button for scanning

    let bench: Workbench
    @Published var mode = Mode.film
    @Published var selected: Picture.ID?
    @Published var pointing: Pointing? { didSet { spot = nil } }  // the next click picks a place
    @Published var spot: CGPoint?  // under the mouse while grey is picked, in shares of the picture
    @Published var cropping = false { didSet { if cropping != oldValue { zoom = nil } } }
    @Published var zoom: Double?  // pixels on the screen for one of the scan, nil fits the picture into the window
    var zoomed: Bool { get { zoom != nil } set { zoom = newValue ? 1 : nil } }
    var fit = 1.0  // the zoom that fits
    @Published var asNegative = false
    @Published var exporting = false
    @Published var name = ""  // of the exported files, before their number
    weak var keys: NSView?  // takes the arrow keys

    /// Scans are kept here only until the next roll begins or Stillworks is closed.
    /// shortcut: two copies of Stillworks at once would delete each other's scans, macOS opens only one; lock the folder if that ever changes.
    private let place: URL

    init(bench: Workbench, place: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Stillworks/Roll")) { (self.bench, self.place) = (bench, place) }

    convenience init() {
        // For work on the app without a scanner: a scan of the whole film area, played back as if it were one.
        let film = ProcessInfo.processInfo.environment["STILLWORKS_RECORDING"].flatMap { try? RawScan.read(URL(fileURLWithPath: $0)) }
        self.init(bench: Workbench(device: film.map { RecordedScanner(film: $0.scan, dpi: $0.dpi, seconds: 2) }))
    }

    func start() async {
        begin()
        if !(bench.device is RecordedScanner) { await bench.watchScanners() }
    }

    /// Lets the film or the picture take the keys again.
    func takeKeys() { keys?.window?.makeFirstResponder(keys) }

    /// Opens the working folder, once.
    func begin() {
        guard bench.roll == nil else { return }
        do { try bench.begin(in: place) } catch { bench.problem = error }
        if bench.roll?.pictures.contains(where: { $0.scan != nil }) == true { show(.pictures) }  // left by a crash
    }

    func newRoll() {
        guard bench.activity == nil, mayDelete(quitting: false) else { return }
        do { try bench.newRoll(in: place) } catch { bench.problem = error }
        (mode, selected, pointing, cropping, zoomed, name) = (.film, nil, nil, false, false, "")
    }

    /// Empties the working folder before the app closes. False if the user wants to stay.
    func leave() -> Bool {
        guard mayDelete(quitting: true) else {
            // Closing the window is what may have ended the app. This is the same as a click in the Dock: it brings the window back.
            if !NSApp.windows.contains(where: { $0.isVisible && $0.canBecomeMain }) { NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: .init()) }
            return false
        }
        try? bench.newRoll(in: place)
        return true
    }

    // MARK: Pictures that nobody has exported

    enum Answer { case export, cancel, delete }
    var ask: @MainActor (_ count: Int, _ quitting: Bool) -> Answer = Desk.askInFront

    private func mayDelete(quitting: Bool) -> Bool {
        let left = bench.unsaved
        guard !left.isEmpty else { return true }
        switch ask(left.count, quitting) {
        case .delete: return true
        case .cancel: return false
        case .export:
            show(.pictures)
            exporting = true
            return false
        }
    }

    private static func askInFront(_ count: Int, quitting: Bool) -> Answer {
        let alert = NSAlert()
        alert.messageText = count == 1 ? String(localized: "1 picture is not exported yet") : String(localized: "\(count) pictures are not exported yet")
        alert.addButton(withTitle: String(localized: "Export…"))
        alert.addButton(withTitle: String(localized: "Cancel")).keyEquivalent = "\u{1b}"
        alert.addButton(withTitle: quitting ? String(localized: "Delete and Quit") : String(localized: "Delete Scans")).hasDestructiveAction = true
        return switch alert.runModal() { case .alertFirstButtonReturn: .export; case .alertThirdButtonReturn: .delete; default: .cancel }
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

    func change(_ name: String.LocalizationValue, _ edit: (inout Picture) -> Void) {
        if let selected { bench.change(selected, String(localized: name)) { edit(&$0) } }
    }
}

extension Color {
    static let accent = Color(light: 0x0B6E80, dark: 0x3FB4C8)  // text and controls
    static let button = Color(light: 0x0B6E80, dark: 0x1C7F92)  // behind white text
    static let chosen = Color(light: 0x7FD6E5, dark: 0x7FD6E5)  // frames on the surround
    static let onPaper = Color(light: 0x1C7F92, dark: 0x1C7F92)  // frames on a print, whose paper and lid can be white or black
    static let surround = Color(light: 0x6E6E6E, dark: 0x262626)  // without any colour, so that it does not mislead the eye

    private init(light: Int, dark: Int) {
        self.init(nsColor: NSColor(name: nil) { look in
            let v = look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        })
    }
}
