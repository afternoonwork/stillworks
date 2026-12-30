import FilmKit
import RollKit
import SwiftUI

/// Settings for the film and the next scans.
struct FilmPanel: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench

    var body: some View {
        @Bindable var desk = desk
        Form {
            Section("Scanner") { ScannerStatus() }
            if let roll = bench.roll {
                let paper = roll.kind == .print
                Section("Original") {
                    Picker("Type", selection: Binding { roll.kind } set: { kind in Task { await bench.setKind(kind) } }) {
                        ForEach(bench.kinds.contains(roll.kind) ? bench.kinds : [roll.kind], id: \.self) { Text($0.name).tag($0) }
                    }.disabled(!bench.canChangeKind).help("Can be changed until the first picture is scanned")
                    if !paper {
                        Picker("Format", selection: Binding { roll.format } set: { bench.findFrames($0) }) {
                            if let found = bench.currentStrip?.format, roll.format == nil { Text("Auto: \(found.name)").tag(FilmFormat?.none) } else { Text("Auto").tag(FilmFormat?.none) }
                            Divider()
                            ForEach(Array(Set(bench.formats + [roll.format].compactMap(\.self))).sorted { FilmFormat.allCases.firstIndex(of: $0)! < FilmFormat.allCases.firstIndex(of: $1)! }, id: \.self) { Text($0.name).tag(FilmFormat?.some($0)) }
                        }
                    }
                    if roll.strips.count > 1 {
                        Picker(paper ? "Print" : "Strip", selection: Binding { bench.strip } set: { id in if let id { desk.selected = nil; Task { await bench.choose(id) } } }) {
                            ForEach(Array(roll.strips.enumerated()), id: \.element.id) { Text("\($0 + 1)").tag(Strip.ID?.some($1.id)) }
                        }
                    }
                    if !paper { Toggle("Show as negative", isOn: $desk.asNegative) }
                }
                Section("Scan") {
                    Picker("Resolution", selection: Binding { roll.dpi } set: { bench.set(\.dpi, $0) }) {
                        ForEach(Array(Set(bench.resolutions + [roll.dpi])).sorted(), id: \.self) { Text("\($0.formatted(.number.grouping(.never))) dpi").tag($0) }
                    }
                    if !paper {
                        Toggle("Remove dust", isOn: Binding { roll.dust && bench.canRemoveDust } set: { bench.set(\.dust, $0) }).disabled(!bench.canRemoveDust)
                        if roll.kind == .blackWhite { note("Not possible with black and white film, because its silver blocks the infrared light that finds dust. For black and white film developed in colour chemistry (C-41), choose Colour negative.") }
                        else if bench.device != nil && !bench.findsDust { note("Not possible with this scanner. Its driver offers no infrared light to find dust.") }
                        else if roll.format == .sheet810 { note("Not possible with 8 × 10″ film. The scanner has no infrared light for this area.") }
                        else if !bench.canRemoveDust, let dpi = bench.dustResolution { note("Not possible at this resolution. Choose \(dpi.formatted(.number.grouping(.never))) dpi to remove dust.") }
                    }
                }
                if let strip = bench.currentStrip, !paper {
                    Section("Clear film") {
                        if bench.previewScan?.single == true && roll.kind != .slide {
                            note("This scanner sees one picture at a time. For the best colours, preview a blank piece of the film first.")
                        }
                        if strip.base == nil { note("No clear film was found. Stillworks needs it to work out the colours. Pick a gap between two pictures.") }
                        Button("Pick Clear Film") { desk.pointing = .clearFilm }.help("The colours of negatives are worked out from the clear film between the pictures. Pick it yourself if they look wrong.").disabled(roll.kind == .slide || bench.activity != nil)
                    }
                    if strip.hidden { Section { Label("The holder seems to cover part of a picture. Move the film a little, then choose Make Preview again.", systemImage: "exclamationmark.triangle") } }
                }
            }
        }.formStyle(.grouped)
    }

    private func note(_ text: LocalizedStringKey) -> some View { Text(text).font(.callout).foregroundStyle(.secondary) }
}

/// The controls for one picture.
struct PicturePanel: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench

    var body: some View {
        @Bindable var desk = desk
        Form {
            if let id = desk.selected, let picture = bench.roll?[id], let scan = picture.scan {
                Section("Light") {
                    Control("Exposure", picture, \.exposure)
                    Control("Contrast", picture, \.contrast)
                    Control("Shadows", picture, \.shadows)
                    Control("Highlights", picture, \.highlights)
                }
                if scan.roll.kind != .blackWhite {
                    Section("Colour") {
                        Control("Temp", picture, \.temperature)
                        Control("Tint", picture, \.tint)
                        Button("Pick Grey") { desk.pointing = .neutral }.help("Correct the colours by clicking something that was grey or white")
                    }
                }
                Section("Picture") {
                    HStack {
                        Button("Turn Left", systemImage: "rotate.left") { desk.turn(-1) }
                        Button("Turn Right", systemImage: "rotate.right") { desk.turn(1) }
                        Button("Mirror", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right") { desk.mirror() }
                        Spacer()
                        Toggle("Crop", systemImage: "crop", isOn: $desk.cropping).toggleStyle(.button)
                    }.labelStyle(.iconOnly)
                    if scan.clean != nil {
                        Toggle("Remove dust", isOn: Binding { picture.dustOut } set: { on in desk.change("Remove Dust") { $0.dustOut = on } })
                    } else if let left = scan.dustLeft { Text(left.text).font(.callout).foregroundStyle(.secondary) }
                }
                Section {
                    Button("Apply to All Pictures") { desk.useForAll() }.help("Copies light and colour to all scanned pictures. Rotation and crop stay as they are.").disabled(desk.shown.count < 2)
                    Button("Reset Picture") { desk.startOver() }.disabled(picture.look == Picture(frame: scan.frame, kind: scan.roll.kind).look && picture.crop == nil)
                }
            }
        }.formStyle(.grouped)
    }
}

/// A slider that shows its change at once and can be undone as one step. A double click on its name sets it back.
private struct Control: View {
    @Environment(Workbench.self) private var bench
    let name: LocalizedStringResource, picture: Picture, key: WritableKeyPath<Look, Double>
    @State private var before: Picture?

    init(_ name: LocalizedStringResource, _ picture: Picture, _ key: WritableKeyPath<Look, Double>) { (self.name, self.picture, self.key) = (name, picture, key) }

    var body: some View {
        let value = picture.look[keyPath: key], shown = (value * 100).formatted(.number.precision(.fractionLength(0)).sign(strategy: .always(includingZero: false)))
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(name)
                Spacer()
                Text(shown).monospacedDigit().foregroundStyle(.secondary)
            }
            .contentShape(.rect).help("Double-click to reset")
            .onTapGesture(count: 2) { bench.change(picture.id, String(localized: name)) { $0.look[keyPath: key] = 0 } }
            Slider(value: Binding { value } set: { new in
                var p = picture
                p.look[keyPath: key] = abs(new) < 0.02 ? 0 : new
                if before == nil { bench.change([p], String(localized: name)) } else { bench.show(p) }
            }, in: -1...1) { pulling in
                if pulling { before = picture } else if let old = before, let now = bench.roll?[picture.id] { bench.change([now], String(localized: name), from: [old]); before = nil }
            }
            .labelsHidden().controlSize(.small)
            .accessibilityLabel(Text(name)).accessibilityValue(shown)
        }
    }
}

extension Desk {
    func turn(_ by: Int) { change("Turn") { $0.look.turns = (($0.look.turns + by) % 4 + 4) % 4 } }

    /// Mirrors left and right as shown, whichever way the picture is turned.
    func mirror() { change("Mirror") { $0.look.mirrored.toggle(); if $0.look.turns % 2 != 0 { $0.look.turns = (4 - $0.look.turns) % 4 } } }

    /// The light and colour of this picture for all others. Turning and cropping stay.
    func useForAll() {
        guard let selected, let look = bench.roll?[selected]?.look else { return }
        bench.change(shown.map { p in
            var p = p, new = look
            (new.turns, new.mirrored) = (p.look.turns, p.look.mirrored)
            p.look = new
            return p
        }, String(localized: "Apply to All Pictures"))
    }

    func startOver() { change("Reset Picture") { if let scan = $0.scan { $0.look = Picture(frame: scan.frame, kind: scan.roll.kind).look }; $0.crop = nil } }
}
