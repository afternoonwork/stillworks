import FilmKit
import RollKit
import ScanKit
import SwiftUI

struct MainWindow: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench
    @Environment(\.undoManager) private var undo
    @AppStorage("settingsShown") private var settings = true

    var body: some View {
        @Bindable var desk = desk
        @Bindable var bench = bench
        NavigationSplitView {
            Sidebar().navigationSplitViewColumnWidth(min: 190, ideal: 220, max: 320)
        } detail: {
            Group {
                if bench.roll == nil { Welcome() } else if desk.mode == .film { FilmView() } else { PicturesView() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.surround)
            .safeAreaInset(edge: .bottom, spacing: 0) { if let a = bench.activity { ActivityBar(activity: a) } }
            .inspector(isPresented: Binding { settings && bench.roll != nil } set: { settings = $0 }) {
                Group { if desk.mode == .film { FilmPanel() } else { PicturePanel() } }
                    .inspectorColumnWidth(min: 260, ideal: 270, max: 340)
            }
        }
        .navigationTitle(bench.folder?.name ?? "Stillworks")
        .toolbar {
            if bench.roll != nil {
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: Binding { desk.mode } set: { desk.show($0) }) {
                        Text("Film").tag(Desk.Mode.film)
                        Text("Pictures").tag(Desk.Mode.pictures)
                    }.pickerStyle(.segmented).frame(width: 180)
                }
                ToolbarItemGroup(placement: .primaryAction) { MainButtons() }
            }
        }
        .onChange(of: undo, initial: true) { bench.undo = undo }
        .onChange(of: bench.folder) { undo?.removeAllActions() }
        .sheet(isPresented: $desk.newRoll) { NewRoll() }
        .sheet(isPresented: $desk.exporting) { ExportSheet() }
        .alert("That did not work", isPresented: Binding { bench.problem != nil } set: { if !$0 { bench.problem = nil } }, presenting: bench.problem.map(explanation)) { _ in
            Button("OK") {}
        } message: { Text($0) }
    }
}

/// The next step, always at the same place.
private struct MainButtons: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench

    var body: some View {
        if desk.mode == .film {
            let count = bench.toScan.count
            Button("Preview") { Task { await bench.preview() } }
                .help("Scan the whole film area quickly and find the pictures")
                .disabled(bench.activity != nil || bench.device == nil)
            Button(count == 0 ? "Scan Pictures" : count == 1 ? "Scan 1 picture" : "Scan \(count) pictures") { Task { await desk.scan() } }
                .buttonStyle(.borderedProminent).tint(.button)
                .help("Scan the ticked pictures in full resolution")
                .disabled(bench.activity != nil || bench.device == nil || count == 0)
        } else {
            Button("Export…") { desk.exporting = true }
                .buttonStyle(.borderedProminent).tint(.button)
                .disabled(bench.activity != nil || desk.shown.isEmpty)
        }
    }
}

private struct Sidebar: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench

    var body: some View {
        List(selection: Binding { bench.folder } set: { if let f = $0, f != bench.folder { desk.open(f) } }) {
            Section("Rolls") {
                ForEach(desk.recent, id: \.self) { folder in
                    Label(folder.name, systemImage: "film").tag(folder)
                        .contextMenu {
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([folder.url]) }
                            Button("Take Off the List") { desk.forget(folder) }
                        }
                }
            }
        }
        .overlay { if desk.recent.isEmpty { Text("No rolls yet").foregroundStyle(.secondary) } }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Button { desk.newRoll = true } label: { Label("New Roll…", systemImage: "plus") }.buttonStyle(.borderless)
                Divider()
                ScannerStatus()
            }.padding(12)
        }
    }
}

struct ScannerStatus: View {
    @Environment(Workbench.self) private var bench

    var body: some View {
        switch bench.scanner {
        case .missing:
            status("No scanner", "Switch it on and plug it in.", "scanner")
        case .connecting(let name):
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Connecting to \(name)…") }
        case .ready(let device):
            status("\(device.name)", device.level.text, device.level == .limited ? "exclamationmark.triangle" : "checkmark.circle")
        case .failed(let error):
            VStack(alignment: .leading, spacing: 6) {
                Label("Scanner not ready", systemImage: "exclamationmark.triangle").fontWeight(.medium)
                Text(explanation(error)).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { Task { await bench.connect() } }
            }
        }
    }

    private func status(_ title: LocalizedStringKey, _ text: LocalizedStringKey, _ symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                Text(text).font(.callout).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
        } icon: { Image(systemName: symbol) }
            .accessibilityElement(children: .combine)
    }
}

private struct ActivityBar: View {
    @Environment(Workbench.self) private var bench
    let activity: Workbench.Activity

    var body: some View {
        HStack(spacing: 12) {
            Text(activity.text).monospacedDigit()
            if let ends = activity.ends { Text("about \(max(1, Int((ends.timeIntervalSinceNow / 60).rounded()))) min left").monospacedDigit().foregroundStyle(.secondary) }
            ProgressView(value: activity.progress).progressViewStyle(.linear)
            Button("Stop") { bench.stop() }.disabled(activity.stopping)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }
}

private struct Welcome: View {
    @Environment(Desk.self) private var desk

    var body: some View {
        VStack(spacing: 14) {
            Text("Scan a roll of film").font(.largeTitle.weight(.semibold))
            Text("Put the film into the holder, then make a new roll.").font(.title3)
            HStack {
                Button("New Roll…") { desk.newRoll = true }.buttonStyle(.borderedProminent).tint(.button).keyboardShortcut(.defaultAction)
                Button("Open…") { desk.openWithPanel() }
            }.controlSize(.large).padding(.top, 6)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

private struct NewRoll: View {
    @Environment(Desk.self) private var desk
    @Environment(\.dismiss) private var dismiss
    @State private var kind = FilmKind.colour

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("New roll").font(.title2.weight(.semibold))
            Picker("Film", selection: $kind) {
                ForEach(FilmKind.allCases, id: \.self) { Text($0.name).tag($0) }
            }.pickerStyle(.radioGroup)
            Text("Black and white film developed in colour chemistry (C-41) can be scanned as a colour negative, then dust can be taken out too.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .opacity(kind == .blackWhite ? 1 : 0)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Choose Name and Place…", action: choose).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20).frame(width: 420)
    }

    private func choose() {
        let panel = NSSavePanel()
        panel.nameFieldLabel = String(localized: "Name of the roll:")
        panel.nameFieldStringValue = String(localized: "Roll \(Date.now.formatted(.iso8601.year().month().day()))")
        panel.message = String(localized: "Stillworks makes a folder with this name for the scans.")
        panel.prompt = String(localized: "Make Roll")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        dismiss()
        desk.create(url, kind)
    }
}

private struct ExportSheet: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportJPEG") private var jpeg = true
    @AppStorage("exportTIFF") private var tiff = false
    @AppStorage("exportRaw") private var raw = false
    @State private var all = true

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Export").font(.title2.weight(.semibold))
            Picker("Pictures", selection: $all) {
                Text("All \(desk.shown.count)").tag(true)
                Text("Only this one").tag(false)
            }.pickerStyle(.radioGroup)
            VStack(alignment: .leading, spacing: 8) {
                Toggle("JPEG, for sharing and printing", isOn: $jpeg)
                Toggle("TIFF with 16 bits, for editing", isOn: $tiff)
                Toggle("Raw scan as TIFF, for other film apps", isOn: $raw)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Choose Folder…", action: choose).keyboardShortcut(.defaultAction).disabled(!jpeg && !tiff && !raw)
            }
        }
        .padding(20).frame(width: 400)
    }

    private func choose() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories) = (true, false, true)
        panel.prompt = String(localized: "Export")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        var kinds = Export()
        (kinds.jpeg, kinds.tiff, kinds.raw) = (jpeg, tiff, raw)
        let ids = all ? desk.shown.map(\.id) : [desk.selected].compactMap { $0 }
        dismiss()
        Task {
            let files = await bench.export(ids, as: kinds, to: url)
            if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
        }
    }
}
