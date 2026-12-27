import FilmKit
import RollKit
import SwiftUI

/// Turns places on the glass in mm into places on the screen. The film lies on its side, as on a light table: the top of the glass is on the left.
/// A document stands upright.
private struct Table {
    let upright: Bool
    let area: CGRect  // mm on the glass
    let scale: Double, offset: CGPoint

    init(_ strip: Strip, _ preview: FilmPreview, upright: Bool, in size: CGSize) {
        self.upright = upright
        var all = preview.openings.map { CGRect(x: $0.x, y: $0.top, width: $0.width, height: $0.film - $0.top) }
        all += strip.pictures.map { CGRect($0.frame) }
        area = upright || all.isEmpty ? CGRect(origin: .zero, size: preview.size) : all.dropFirst().reduce(all[0]) { $0.union($1) }.insetBy(dx: -6, dy: -6)
        let shown = upright ? area.size : CGSize(width: area.height, height: area.width)
        scale = min(size.width / shown.width, size.height / shown.height)
        offset = CGPoint(x: (size.width - shown.width * scale) / 2, y: (size.height - shown.height * scale) / 2)
    }

    func screen(_ f: Frame) -> CGRect {
        if upright { return CGRect(x: offset.x + f.x * scale, y: offset.y + f.y * scale, width: f.width * scale, height: f.height * scale) }
        return CGRect(x: offset.x + (f.y - area.minY) * scale, y: offset.y + (area.maxX - f.x - f.width) * scale, width: f.height * scale, height: f.width * scale)
    }
    var visible: CGRect { screen(Frame(x: area.minX, y: area.minY, width: area.width, height: area.height)) }
    func glass(_ p: CGPoint) -> CGPoint { upright ? CGPoint(x: (p.x - offset.x) / scale, y: (p.y - offset.y) / scale) : CGPoint(x: area.maxX - (p.y - offset.y) / scale, y: area.minY + (p.x - offset.x) / scale) }
}

private extension CGRect { init(_ f: Frame) { self.init(x: f.x, y: f.y, width: f.width, height: f.height) } }
private extension FilmPreview { var size: CGSize { CGSize(width: Double(raw.width) / mm, height: Double(raw.height) / mm) } }

/// The film as it lies in the holder. Frames show their picture in its place and can be moved.
struct FilmView: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench
    @State private var moving: (id: Picture.ID, frame: Frame)?  // while the mouse pulls
    @State private var drawn: Frame?
    @FocusState private var focused: Bool
    private var upright: Bool { bench.roll?.kind == .document }

    var body: some View {
        if let live = bench.live, let activity = bench.activity {
            LiveView(live: live, activity: activity, upright: upright).id(live.id)
        } else if let strip = bench.currentStrip, let preview = bench.previewScan, let image = bench.previewImage {
            GeometryReader { space in
                let table = Table(strip, preview, upright: upright, in: space.size), whole = table.screen(Frame(x: 0, y: 0, width: preview.size.width, height: preview.size.height))
                ZStack(alignment: .topLeading) {
                    Image(decorative: image, scale: 1).resizable()
                        .frame(width: upright ? whole.width : whole.height, height: upright ? whole.height : whole.width).rotationEffect(.degrees(upright ? 0 : -90))
                        .position(x: whole.midX, y: whole.midY)
                        .contentShape(.rect)
                        .gesture(drawing(table, preview))
                        .onTapGesture { click($0, table) }
                    if desk.pointing != .clearFilm {
                        ForEach(Array(strip.pictures.enumerated()), id: \.element.id) { n, picture in
                            frame(picture, n + 1, table, preview)
                        }
                    }
                    if let drawn {
                        let r = table.screen(drawn)
                        Rectangle().strokeBorder(upright ? Color.onPaper : .chosen, lineWidth: 2).frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                    }
                }
                .clipShape(Path(table.visible)).contentShape(Path(table.visible))
            }
            .padding(20)
            .safeAreaInset(edge: .top, spacing: 0) {
                if desk.pointing == .clearFilm { Hint("Click a clear gap between two pictures. Press Esc to cancel.") }
            }
            .focusable().focusEffectDisabled().focused($focused).onAppear { focused = true }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                press.modifiers.contains(.option) ? desk.moveFrame(press.key, resize: press.modifiers.contains(.shift)) : desk.step(press.key == .leftArrow || press.key == .upArrow ? -1 : 1)
                return .handled
            }
            .onKeyPress(.space) { desk.change("Choose Pictures") { $0.wanted.toggle() }; return .handled }
            .onKeyPress(.escape) { desk.pointing = nil; return .handled }
            .onDeleteCommand { desk.removeFrame() }
        } else if bench.currentStrip != nil {
            ProgressView().controlSize(.large)
        } else {
            VStack(spacing: 10) {
                Text(empty.title).font(.title2.weight(.semibold))
                Text(empty.advice)
            }.foregroundStyle(.white).multilineTextAlignment(.center).frame(maxWidth: 480)
        }
    }

    private func frame(_ picture: Picture, _ number: Int, _ table: Table, _ preview: FilmPreview) -> some View {
        let now = moving?.id == picture.id ? moving!.frame : picture.frame
        return FrameView(picture: picture, number: number, rect: table.screen(now), scale: table.scale, upright: upright, seen: table.screen(bench.place(of: picture))) { frame, done in
            let frame = preview.held(frame, from: picture.frame)
            if done {
                moving = nil
                bench.change(picture.id, String(localized: "Move Frame")) { $0.frame = frame }
            } else {
                moving = (picture.id, frame)
                bench.follow(picture.id, frame)
            }
        }
    }

    /// What to do while there is no film to show.
    private var empty: Explanation {
        switch bench.scanner {
        case .missing: Explanation("No scanner found", "Plug your scanner in and switch it on. Stillworks finds it by itself.")
        case .connecting(let name): Explanation("No preview yet", "Connecting to \(name)…")
        case .ready where upright: Explanation("No preview yet", "Put the page face down on the glass, close the lid and choose Preview.")
        case .ready: Explanation("No preview yet", "Put the film into the holder and choose Preview.")
        case .failed(let error): explanation(error)
        }
    }

    private func click(_ place: CGPoint, _ table: Table) {
        focused = true
        guard desk.pointing == .clearFilm else { desk.selected = nil; return }
        let p = table.glass(place)
        desk.pointing = nil
        bench.pickClearFilm(x: p.x, y: p.y)
    }

    /// Pulling over free film draws a new frame.
    private func drawing(_ table: Table, _ preview: FilmPreview) -> some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged {
                let a = table.glass($0.startLocation), b = table.glass($0.location)
                drawn = Frame(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).cut(to: preview.room(x: a.x, y: a.y))
            }
            .onEnded { _ in
                if let drawn, drawn.width > 5, drawn.height > 5 {
                    let new = Picture(frame: drawn, kind: preview.kind)
                    bench.add(new, String(localized: "Add Frame"))
                    desk.selected = new.id
                }
                drawn = nil
            }
    }
}

/// The scan as it arrives, from left to right as the film lies, or from the top of a document. How far it is also shows in the bar at the bottom of the window.
private struct LiveView: View {
    let live: Workbench.Live, activity: Workbench.Activity, upright: Bool

    var body: some View {
        let done = activity.step == .preview || activity.step == .picture ? live.share : 1
        GeometryReader { space in
            let long = max(upright ? min(space.size.height, space.size.width * live.length) : min(space.size.width, space.size.height * live.length), 1), short = long / live.length
            ZStack(alignment: upright ? .top : .leading) {
                Rectangle().fill(.black.opacity(0.18))
                // drawn, because a frame that grows is rounded to whole pixels and the picture would tremble
                Canvas { at, size in
                    if !upright {
                        at.translateBy(x: 0, y: size.height)
                        at.rotate(by: .degrees(-90))
                    }
                    at.draw(Image(decorative: live.image, scale: 1), in: CGRect(x: 0, y: 0, width: short, height: long * live.covers))
                }
                .mask(alignment: upright ? .top : .leading) { Rectangle().frame(width: upright ? nil : long * done, height: upright ? long * done : nil).animation(done == 0 ? nil : .linear(duration: Workbench.glance), value: done) }
            }
            .frame(width: upright ? short : long, height: upright ? long : short)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(24)
        .accessibilityElement(children: .ignore).accessibilityLabel(Text(activity.text))
    }
}

/// One frame: its picture, a tick if it is to be scanned, and handles while it is chosen.
private struct FrameView: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench
    let picture: Picture, number: Int, rect: CGRect, scale: Double, upright: Bool
    let seen: CGRect  // where the film lies that the small picture shows
    let moved: (Frame, Bool) -> Void
    @State private var start: Frame?

    private var chosen: Bool { desk.selected == picture.id }

    var body: some View {
        ZStack {
            if !desk.asNegative, let image = bench.images[picture.id] {
                let across = (picture.look.turns % 2 != 0) != upright  // the picture's width runs across the screen
                Image(decorative: image, scale: 1).resizable()
                    .frame(width: across ? seen.width : seen.height, height: across ? seen.height : seen.width)
                    .rotationEffect(.degrees((upright ? 0 : -90) - 90 * Double(picture.look.turns)))
                    .position(x: seen.midX - rect.minX, y: seen.midY - rect.minY)
                    .frame(width: rect.width, height: rect.height).clipped()
                    .opacity(picture.wanted || picture.scan != nil ? 1 : 0.35)
            }
            Rectangle().strokeBorder(upright ? Color.onPaper : chosen ? .chosen : .white.opacity(0.7), lineWidth: chosen ? 3 : upright ? 2 : 1)
        }
        .overlay(alignment: .topLeading) { badge.padding(6) }
        .contentShape(.rect)
        .gesture(TapGesture(count: 2).onEnded { if picture.scan != nil { desk.selected = picture.id; desk.show(.pictures) } })
        .simultaneousGesture(TapGesture().onEnded { desk.selected = picture.id })
        .gesture(pull { f, x, y in f.x += x; f.y += y })
        .overlay { if chosen && picture.wanted { handles } }
        .frame(width: rect.width, height: rect.height)
        .position(x: rect.midX, y: rect.midY)
        .contextMenu {
            Button(picture.wanted ? "Leave Out of Next Scan" : "Include in Next Scan") { toggle() }
            Button("Remove Frame", role: .destructive) { bench.remove(picture.id, String(localized: "Remove Frame")) }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Picture \(number)")
        .accessibilityValue(picture.wanted ? "will be scanned" : picture.scan != nil ? "scanned" : "left out")
        .accessibilityAddTraits(chosen ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { desk.selected = picture.id }
        .accessibilityAction(named: "Include or leave out") { toggle() }
    }

    private var badge: some View {
        Button(action: toggle) {
            Label { Text("\(number)").monospacedDigit() } icon: {
                Image(systemName: picture.wanted ? "checkmark.circle.fill" : picture.scan != nil ? "photo.fill" : "circle")
            }
            .font(.callout.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 3)
            .foregroundStyle(.white).background(.black.opacity(0.6), in: .capsule)
        }
        .buttonStyle(.plain)
        .help(picture.wanted ? "Will be scanned. Click to leave it out." : picture.scan != nil ? "Scanned. Click to include it in the next scan." : "Left out. Click to include it in the next scan.")
    }

    private func toggle() { bench.change(picture.id, String(localized: "Choose Pictures")) { $0.wanted.toggle() } }

    /// Changes the frame by the way of the mouse, in mm on the glass.
    private func pull(_ edit: @escaping (inout Frame, Double, Double) -> Void) -> some Gesture {
        func frame(_ way: CGSize) -> Frame {
            var f = start ?? picture.frame
            upright ? edit(&f, way.width / scale, way.height / scale) : edit(&f, -way.height / scale, way.width / scale)
            return f
        }
        return DragGesture(minimumDistance: 3, coordinateSpace: .global)
            .onChanged {
                guard picture.wanted else { return }
                if start == nil { start = picture.frame; desk.selected = picture.id }
                moved(frame($0.translation), false)
            }
            .onEnded { if start != nil { moved(frame($0.translation), true) }; start = nil }
    }

    /// The middle of each side can be pulled. For film, left and right on the screen are the start and end along it.
    private var handles: some View {
        ZStack {
            handle(upright ? .top : .leading) { f, _, y in let y = min(y, f.height - 5); f.y += y; f.height -= y }
            handle(upright ? .bottom : .trailing) { f, _, y in f.height = max(f.height + y, 5) }
            handle(upright ? .trailing : .top) { f, x, _ in f.width = max(f.width + x, 5) }
            handle(upright ? .leading : .bottom) { f, x, _ in let x = min(x, f.width - 5); f.x += x; f.width -= x }
        }
    }

    private func handle(_ side: Alignment, _ edit: @escaping (inout Frame, Double, Double) -> Void) -> some View {
        let tall = side == .leading || side == .trailing
        return Capsule().fill(upright ? Color.onPaper : .chosen).stroke(.white, lineWidth: 1).frame(width: tall ? 7 : 26, height: tall ? 26 : 7)
            .contentShape(.rect.inset(by: -8)).gesture(pull(edit))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side)
    }
}

/// One line over the picture that says what to do now.
struct Hint: View {
    let text: LocalizedStringKey
    init(_ text: LocalizedStringKey) { self.text = text }
    var body: some View { Text(text).padding(.horizontal, 14).padding(.vertical, 8).background(.regularMaterial, in: .capsule).padding(.top, 12) }
}

extension Desk {
    /// Moves the chosen frame by a quarter of a millimetre the way the arrow points on the screen, or moves only its right or lower side.
    func moveFrame(_ key: KeyEquivalent, resize: Bool) {
        let step = 0.25, upright = bench.roll?.kind == .document
        let way: (x: Double, y: Double) = upright ? [.leftArrow: (-step, 0), .rightArrow: (step, 0), .upArrow: (0, -step), .downArrow: (0, step)][key] ?? (0, 0) : [.leftArrow: (0, -step), .rightArrow: (0, step), .upArrow: (step, 0), .downArrow: (-step, 0)][key] ?? (0, 0)
        guard let selected, bench.roll?[selected]?.wanted == true else { return }
        guard let film = bench.previewScan else { return }
        change("Move Frame") {
            let old = $0.frame
            if resize && upright {
                $0.frame.width = max($0.frame.width + way.x, 5)
                $0.frame.height = max($0.frame.height + way.y, 5)
            } else if resize {  // the lower side on the screen is the left one on the glass
                $0.frame.x += way.x
                $0.frame.width = max($0.frame.width - way.x, 5)
                $0.frame.height = max($0.frame.height + way.y, 5)
            } else { $0.frame.x += way.x; $0.frame.y += way.y }
            $0.frame = film.held($0.frame, from: old)
        }
    }

    /// A new frame of the usual size after the chosen or last one, or in the middle if there is none.
    func addFrame() {
        guard let film = bench.previewScan else { return }
        let width = Double(film.raw.width) / film.mm, height = Double(film.raw.height) / film.mm
        var frame = film.kind == .document ? Frame(x: 0, y: 0, width: width, height: height) : Frame(x: width / 2 - 12, y: height / 2 - 18, width: 24, height: 36)
        if let near = shown.first(where: { $0.id == selected }) ?? shown.last {
            frame = near.frame
            frame.y += frame.height + 2
            if frame.y + frame.height > height { frame.y = max(near.frame.y - frame.height - 2, 0) }
        }
        let new = Picture(frame: frame, kind: film.kind)
        bench.add(new, String(localized: "Add Frame"))
        selected = new.id
    }

    func removeFrame() {
        guard let id = selected else { return }
        step(1)
        bench.remove(id, String(localized: "Remove Frame"))
        if selected == id { selected = shown.last?.id }
    }
}
