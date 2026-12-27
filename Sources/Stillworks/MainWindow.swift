import FilmKit
import RollKit
import ScanKit
import SwiftUI

struct MainWindow: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench
    @Environment(\.undoManager) private var undo
    @Environment(\.openWindow) private var openWindow
    @AppStorage("settingsShown") private var settings = true

    var body: some View {
        @Bindable var desk = desk
        @Bindable var bench = bench
        Group { if desk.mode == .film { FilmView() } else { PicturesView() } }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.surround)
            .safeAreaInset(edge: .bottom, spacing: 0) { if let a = bench.activity { ActivityBar(activity: a) } }
            .inspector(isPresented: $settings) {
                Group { if desk.mode == .film { FilmPanel() } else { PicturePanel() } }
                    .inspectorColumnWidth(min: 260, ideal: 270, max: 340)
            }
            .navigationTitle("Stillworks")
            .toolbar {
                ToolbarItem(placement: .navigation) {
                    Button("Next Scans") { desk.newRoll() }
                        .help("Delete the current scans and begin with other film. For more pictures from the same roll, put them in and choose Preview.")
                        .disabled(bench.activity != nil || bench.roll?.strips.isEmpty == true)
                }
                ToolbarItem(placement: .principal) {
                    Picker("View", selection: Binding { desk.mode } set: { desk.show($0) }) {
                        Text("Preview").tag(Desk.Mode.film)
                        Text("Scans").tag(Desk.Mode.pictures)
                    }.pickerStyle(.segmented).frame(width: 180)
                }
                ToolbarItemGroup(placement: .primaryAction) { MainButtons() }
            }
        .onAppear { desk.openWindow = { openWindow(id: "main") } }
        .onChange(of: undo, initial: true) { bench.undo = undo }
        .onChange(of: bench.folder) { undo?.removeAllActions() }
        .sheet(isPresented: $desk.exporting) { ExportSheet() }
        .alert(bench.problem.map { explanation($0).title } ?? "", isPresented: Binding { bench.problem != nil } set: { if !$0 { bench.problem = nil } }, presenting: bench.problem.map(explanation)) { _ in
            Button("OK") {}
        } message: { Text($0.advice) }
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
                .help(bench.roll?.kind == .document ? "Scan the glass quickly and find the page" : "Scan all the film quickly and find the pictures")
                .disabled(bench.activity != nil || bench.device == nil)
            Button(count == 0 ? "Scan Pictures" : count == 1 ? "Scan 1 Picture" : "Scan \(count) Pictures") { Task { await desk.scan() } }
                .buttonStyle(.borderedProminent).tint(.button)
                .help("Scan the ticked pictures at the chosen resolution")
                .disabled(bench.activity != nil || bench.device == nil || count == 0)
        } else {
            Button("Export…") { desk.exporting = true }
                .buttonStyle(.borderedProminent).tint(.button)
                .disabled(bench.activity != nil || desk.shown.isEmpty)
        }
    }
}

struct ScannerStatus: View {
    @Environment(Workbench.self) private var bench

    var body: some View {
        switch bench.scanner {
        case .missing:
            status("No scanner", "Plug it in and switch it on.", "scanner")
        case .connecting(let name):
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Connecting to \(name)…") }
        case .ready(let device):
            status("\(device.name)", device.level == .limited ? "Works with limits" : nil, device.level == .limited ? "exclamationmark.triangle" : "checkmark.circle")
        case .failed(let error):
            VStack(alignment: .leading, spacing: 6) {
                Label(explanation(error).title, systemImage: "exclamationmark.triangle").fontWeight(.medium).fixedSize(horizontal: false, vertical: true)
                Text(explanation(error).advice).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Button("Try Again") { Task { await bench.connect() } }
            }
        }
    }

    private func status(_ title: LocalizedStringKey, _ text: LocalizedStringKey?, _ symbol: String) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).fontWeight(.medium)
                if let text { Text(text).font(.callout).foregroundStyle(.secondary) }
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
            // room for the longest text of a scan, so that the bar stays in its place from step to step
            ZStack(alignment: .leading) {
                if [.picture, .infrared, .dust].contains(activity.step) { Text(activity.longest).hidden() }
                Text(activity.text)
            }.monospacedDigit().lineLimit(1).fixedSize()
            if let done = activity.progress { SmoothBar(done: done) } else { ProgressView().progressViewStyle(.linear) }
            if let ends = activity.ends { Text("about \(max(1, Int((ends.timeIntervalSinceNow / 60).rounded()))) min left").monospacedDigit().foregroundStyle(.secondary) }
            Button("Stop") { bench.stop() }.disabled(activity.stopping)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .background(.bar)
    }
}

/// Glides from value to value, where the system's bar jumps ten times a second.
private struct SmoothBar: View {
    let done: Double

    var body: some View {
        GeometryReader { space in
            Capsule().fill(.quaternary)
            Capsule().fill(.tint).frame(width: space.size.width * min(max(done, 0), 1)).animation(.linear(duration: 0.3), value: done)
        }
        .frame(height: 6)
        .accessibilityRepresentation { ProgressView(value: done) }
    }
}

private struct ExportSheet: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench
    @Environment(\.dismiss) private var dismiss
    @AppStorage("exportJPEG") private var jpeg = true
    @AppStorage("exportTIFF") private var tiff = false
    @AppStorage("exportRaw") private var raw = false
    @AppStorage("exportInfrared") private var infrared = false
    @State private var all = true

    private var chosen: [Picture] { all ? desk.shown : desk.shown.filter { $0.id == desk.selected } }
    private var kinds: Export {
        var kinds = Export()
        (kinds.jpeg, kinds.tiff, kinds.raw, kinds.infrared) = (jpeg, tiff, raw && !paper, infrared && hasInfrared)
        return kinds
    }
    private var paper: Bool { bench.roll?.kind == .document }
    private var hasInfrared: Bool { chosen.contains { $0.scan?.infrared != nil } }

    var body: some View {
        @Bindable var desk = desk
        VStack(alignment: .leading, spacing: 16) {
            Text("Export").font(.title2.weight(.semibold))
            Picker("Pictures", selection: $all) {
                Text("All \(desk.shown.count)").tag(true)
                Text("Only the selected one").tag(false)
            }.pickerStyle(.radioGroup)
            VStack(alignment: .leading, spacing: 8) {
                Text("Finished pictures").font(.headline)
                Toggle("JPEG, for sharing and printing", isOn: $jpeg)
                Toggle("16-bit TIFF, for editing", isOn: $tiff)
            }
            if !paper { VStack(alignment: .leading, spacing: 8) {
                Text("For other film apps").font(.headline)
                Toggle("Raw scan, with dust and film border", isOn: $raw)
                Toggle("Infrared scan (experimental)", isOn: Binding { infrared && hasInfrared } set: { infrared = $0 }).disabled(!hasInfrared)
                Text(hasInfrared ? "The infrared scan shows only the dust. It is slightly larger than the raw scan, so the other app must align the two." : "There is no infrared scan here. It is only made if “Remove dust” is on while scanning.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } }
            LabeledContent("File name") { TextField("File name", text: $desk.name).labelsHidden() }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Choose Folder…", action: choose).keyboardShortcut(.defaultAction).disabled(kinds.isEmpty)
            }
        }
        .padding(20).frame(width: 400)
    }

    private func choose() {
        let panel = NSOpenPanel()
        (panel.canChooseDirectories, panel.canChooseFiles, panel.canCreateDirectories) = (true, false, true)
        panel.prompt = String(localized: "Export")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let ids = chosen.map(\.id), kinds = kinds
        dismiss()
        Task {
            let files = await bench.export(ids, as: kinds, to: url, named: desk.name)
            if !files.isEmpty { NSWorkspace.shared.activateFileViewerSelecting(files) }
        }
    }
}
