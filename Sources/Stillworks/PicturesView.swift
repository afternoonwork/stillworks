import FilmKit
import RollKit
import SwiftUI

/// One picture large, and the row of scanned pictures below.
struct PicturesView: View {
    @EnvironmentObject private var desk: Desk
    @EnvironmentObject private var bench: Workbench

    var body: some View {
        if desk.shown.isEmpty {
            VStack(spacing: 10) {
                Text("No scans yet").font(.title2.weight(.semibold))
                Text("Switch to Preview and scan the pictures you want.")
            }.foregroundStyle(.white)
        } else {
            VStack(spacing: 0) {
                if let id = desk.selected, let picture = bench.roll?[id], picture.scan != nil { LargePicture(picture: picture).id(id) } else { Color.clear }
                row
            }
            .background(Keys(desk: desk) { key, with in
                switch key {
                case .arrow(let way): if desk.cropping { desk.pushCrop(way, out: with.contains(.shift)) } else { desk.step(way == .left || way == .up ? -1 : 1) }
                case .space: desk.zoomed.toggle()
                case .enter: desk.cropping = false
                case .escape: (desk.pointing, desk.cropping, desk.zoomed) = (nil, false, false)
                }
                return true
            })
        }
    }

    private var row: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(desk.shown.enumerated()), id: \.element.id) { n, picture in
                        Button { (desk.cropping, desk.selected) = (false, picture.id); desk.takeKeys() } label: {
                            Group {
                                if let image = bench.images[picture.id] { Image(decorative: image, scale: 1).resizable().scaledToFit() } else { ProgressView().frame(width: 100) }
                            }
                            .frame(height: 76).padding(4)
                            .overlay { Rectangle().strokeBorder(desk.selected == picture.id ? Color.chosen : .clear, lineWidth: 3) }
                        }
                        .buttonStyle(.plain).id(picture.id)
                        .accessibilityLabel("Picture \(n + 1)").accessibilityAddTraits(desk.selected == picture.id ? .isSelected : [])
                    }
                }.padding(.horizontal, 12)
            }
            .frame(height: 100).background(.black.opacity(0.25))
            .onAppear { reader.scrollTo(desk.selected) }.onChange(of: desk.selected) { reader.scrollTo($0) }
        }
    }
}

/// How a picture lies in the window. Everything in points.
struct Viewport {
    static let margin = 24.0
    var size: CGSize, picture: CGSize  // the picture with one pixel of the scan on one of the screen
    var zoom: Double?, centre = CGPoint(x: 0.5, y: 0.5)  // the place in the picture that is in the middle, in shares

    var fit: Double { max(min((size.width - 2 * Self.margin) / picture.width, (size.height - 2 * Self.margin) / picture.height), 0.001) }
    var rect: CGRect {
        let w = picture.width * (zoom ?? fit), h = picture.height * (zoom ?? fit)
        /// The picture can be moved until its side with a margin meets the side of the window.
        func held(_ c: Double, _ length: Double, _ room: Double) -> Double {
            let most = (room / 2 - Self.margin) / length
            return most >= 0.5 ? 0.5 : min(max(c, most), 1 - most)
        }
        return CGRect(x: size.width / 2 - held(centre.x, w, size.width) * w, y: size.height / 2 - held(centre.y, h, size.height) * h, width: w, height: h)
    }

    /// Zooms so that the place under the mouse stays there.
    mutating func zoom(to new: Double, at p: CGPoint) {
        let r = rect, x = (p.x - r.minX) / r.width, y = (p.y - r.minY) / r.height
        zoom = new <= fit ? nil : min(new, max(4, 2 * fit))
        let w = picture.width * (zoom ?? fit), h = picture.height * (zoom ?? fit)
        centre = CGPoint(x: x + (size.width / 2 - p.x) / w, y: y + (size.height / 2 - p.y) / h)
    }

    mutating func move(_ x: Double, _ y: Double) {
        let r = rect
        centre = CGPoint(x: (size.width / 2 - r.minX - x) / r.width, y: (size.height / 2 - r.minY - y) / r.height)
    }
}

private struct LargePicture: View {
    @EnvironmentObject private var desk: Desk
    @EnvironmentObject private var bench: Workbench
    @Environment(\.displayScale) private var pixels
    let picture: Picture
    @State private var special: (image: CGImage, whole: Bool)?  // in full size, or with the film border for cropping
    @State private var centre = CGPoint(x: 0.5, y: 0.5)
    @State private var pulled = CGSize.zero

    private struct Wish: Equatable { var picture: Picture, full: Bool, cropping: Bool }

    /// The longer side of the scan in pixels, all of it or what the crop leaves.
    private func longest(whole: Bool) -> Double {
        guard let scan = picture.scan else { return 1 }
        let c = whole ? Crop() : picture.crop ?? scan.crop, dots = Double(scan.dpi) / 25.4
        return max(scan.frame.width * (c.right - c.left), scan.frame.height * (c.bottom - c.top), 0.1) * dots
    }

    var body: some View {
        let fine = special.flatMap { $0.whole == desk.cropping ? $0.image : nil }, whole = fine != nil && desk.cropping
        let full = longest(whole: true) * (desk.zoom ?? 0) > 1.1 * Double(Darkroom.longest)
        GeometryReader { space in
            if let image = fine ?? bench.images[picture.id] {
                let one = longest(whole: whole) / Double(max(image.width, image.height)) / pixels
                let view = Viewport(size: space.size, picture: CGSize(width: Double(image.width) * one, height: Double(image.height) * one), zoom: desk.zoom, centre: centre), r = view.rect
                ZStack {
                    Color.clear.contentShape(.rect).onTapGesture { desk.cropping = false }
                    shown(image, view).overlay { if whole { CropFrame(picture: picture) } }.frame(width: r.width, height: r.height).position(x: r.midX, y: r.midY)
                    if desk.pointing == .neutral, let spot = desk.spot {
                        // the same piece of the scan that the click measures: nine pixels of the small copy
                        let step = fine != nil && full ? max(1, (longest(whole: true) / Double(Darkroom.longest)).rounded(.up)) : 1
                        Loupe(image: image, spot: spot, patch: 9 * step)
                            .position(x: r.minX + spot.x * r.width, y: r.minY + spot.y * r.height)
                    }
                }
                .background(ZoomEvents { act($0, at: $1, view) })
                .onAppear { desk.fit = view.fit }.onChange(of: view.fit) { desk.fit = $0 }
            }
        }
        .clipped()
        .safeAreaInset(edge: .top, spacing: 0) {
            if desk.pointing == .neutral { Hint("Click something that was grey or white. Press Esc to cancel.") }
            if desk.cropping { Hint("Drag the sides or use the arrow keys, with Shift to move outwards. Click outside or press Return when you are done.") }
        }
        .onChange(of: desk.cropping) { _ in centre = CGPoint(x: 0.5, y: 0.5) }
        .task(id: Wish(picture: picture, full: full, cropping: desk.cropping)) {
            guard full || desk.cropping else { special = nil; return }
            if special != nil { try? await Task.sleep(seconds: 0.15) }  // while a slider is pulled
            if Task.isCancelled { return }
            let whole = desk.cropping, image = await bench.image(picture, full: full, cropped: !whole)
            if !Task.isCancelled { special = image.map { ($0, whole) } }
        }
    }

    private func show(_ view: Viewport) { (desk.zoom, centre) = (view.zoom, view.centre) }

    private func act(_ event: ZoomEvents.Kind, at p: CGPoint, _ view: Viewport) -> Bool {
        var view = view
        switch event {
        case .zoom(let by): view.zoom(to: (view.zoom ?? view.fit) * by, at: p)
        case .toggle: view.zoom(to: view.zoom == nil ? 1 : 0, at: p)
        case .doubleClick:
            if !desk.cropping, view.rect.contains(p) { _ = act(.toggle, at: p, view) }
            return false
        case .hover(let inside):
            guard desk.pointing == .neutral else { return false }
            desk.spot = inside && view.rect.contains(p) ? CGPoint(x: (p.x - view.rect.minX) / view.rect.width, y: (p.y - view.rect.minY) / view.rect.height) : nil
            if desk.spot != nil { NSCursor.crosshair.set() }
            return false
        case .move(let x, let y):
            guard view.zoom != nil else { return false }
            view.move(x, y)
        }
        show(view)
        return true
    }

    private func shown(_ image: CGImage, _ view: Viewport) -> some View {
        Image(image, scale: 1, label: Text("Picture")).resizable()
            .simultaneousGesture(DragGesture(minimumDistance: 0).onEnded { tap in  // a click, whose place SwiftUI tells only since macOS 13
                guard desk.pointing == .neutral, hypot(tap.translation.width, tap.translation.height) < 3 else { return }
                desk.pointing = nil
                Task { await bench.pickNeutral(picture.id, x: tap.location.x / view.rect.width, y: tap.location.y / view.rect.height, String(localized: "Pick Grey")) }
            })
            .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .global).onChanged { d in
                guard desk.zoomed, !desk.cropping else { return }
                _ = act(.move(d.translation.width - pulled.width, d.translation.height - pulled.height), at: .zero, view)
                pulled = d.translation
            }.onEnded { _ in pulled = .zero })
    }
}

/// The colour under the mouse: its pixels enlarged, the measured piece in a square, and around it the colour that comes out.
struct Loupe: View {
    let image: CGImage, spot: CGPoint, patch: Double  // the measured piece in pixels of the image
    private static let size = 132.0, pieces = 5.0  // the glass shows five times the measured piece

    var body: some View {
        let x = spot.x * Double(image.width), y = spot.y * Double(image.height), side = patch * Self.pieces
        let area = CGRect(x: x - side / 2, y: y - side / 2, width: side, height: side).integral, scale = Self.size / side
        let seen = area.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let c = Self.colour(image, CGRect(x: x - patch / 2, y: y - patch / 2, width: patch, height: patch))
        let mean = Color(.sRGB, red: Double(c.0) / 255, green: Double(c.1) / 255, blue: Double(c.2) / 255)
        ZStack {
            Color.surround
            if let part = image.cropping(to: seen) {
                Image(decorative: part, scale: 1).resizable().interpolation(.none).frame(width: seen.width * scale, height: seen.height * scale)
                    .position(x: Self.size / 2 + (seen.midX - x) * scale, y: Self.size / 2 + (seen.midY - y) * scale)
            }
            Rectangle().strokeBorder(.black, lineWidth: 3).overlay { Rectangle().strokeBorder(.white, lineWidth: 1.5) }.frame(width: patch * scale, height: patch * scale)
        }
        .frame(width: Self.size, height: Self.size).clipShape(.circle)
        .padding(12).background(mean, in: .circle).overlay { Circle().strokeBorder(.white, lineWidth: 1.5) }.shadow(radius: 6)
        .overlay(alignment: .bottom) {
            Text(verbatim: "R \(c.0)  G \(c.1)  B \(c.2)").font(.callout.monospacedDigit()).foregroundStyle(.white)
                .padding(.horizontal, 8).padding(.vertical, 3).background(.black.opacity(0.75), in: .capsule).fixedSize().offset(y: 30)
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    /// The mean colour of a piece of the picture, 0 to 255.
    static func colour(_ image: CGImage, _ area: CGRect) -> (Int, Int, Int) {
        var sum = [0, 0, 0], count = 0
        let part = area.integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !part.isEmpty, let piece = image.cropping(to: part), let space = CGColorSpace(name: CGColorSpace.sRGB),
              let page = CGContext(data: nil, width: piece.width, height: piece.height, bitsPerComponent: 8, bytesPerRow: 4 * piece.width, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return (0, 0, 0) }
        page.draw(piece, in: CGRect(x: 0, y: 0, width: piece.width, height: piece.height))
        guard let bytes = page.data?.assumingMemoryBound(to: UInt8.self) else { return (0, 0, 0) }
        for i in 0..<piece.width * piece.height { for c in 0..<3 { sum[c] += Int(bytes[4 * i + c]) }; count += 1 }
        return (sum[0] / count, sum[1] / count, sum[2] / count)
    }
}

/// Two fingers on the trackpad or the wheel of the mouse, which SwiftUI does not pass on. With Command the wheel zooms.
/// Also where the mouse is and where it clicks twice, which SwiftUI tells only since macOS 13.
private struct ZoomEvents: NSViewRepresentable {
    enum Kind { case zoom(Double), toggle, move(Double, Double), doubleClick, hover(Bool) }
    let act: (Kind, CGPoint) -> Bool

    func makeNSView(context: Context) -> Listener { Listener() }
    func updateNSView(_ view: Listener, context: Context) { view.act = act }

    final class Listener: NSView {
        var act: ((Kind, CGPoint) -> Bool)?
        private var monitor: Any?
        override var isFlipped: Bool { true }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = window == nil ? nil : NSEvent.addLocalMonitorForEvents(matching: [.magnify, .smartMagnify, .scrollWheel, .leftMouseDown]) { [weak self] event in
                nonisolated(unsafe) let event = event  // these arrive on the main thread
                return MainActor.assumeIsolated { self?.took(event) == true } ? nil : event
            }
        }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        }
        override func mouseMoved(with event: NSEvent) { _ = act?(.hover(true), convert(event.locationInWindow, from: nil)) }
        override func mouseExited(with event: NSEvent) { _ = act?(.hover(false), .zero) }

        func took(_ event: NSEvent) -> Bool {
            let p = convert(event.locationInWindow, from: nil)
            guard event.window === window, bounds.contains(p), let act else { return false }
            switch event.type {
            case .magnify: return act(.zoom(1 + event.magnification), p)
            case .smartMagnify: return act(.toggle, p)
            case .leftMouseDown: return event.clickCount == 2 && act(.doubleClick, p)
            default:
                let lines = event.hasPreciseScrollingDeltas ? 1.0 : 10.0
                if event.modifierFlags.contains(.command) { return act(.zoom(exp(event.scrollingDeltaY * lines / 200)), p) }
                return act(.move(event.scrollingDeltaX * lines, event.scrollingDeltaY * lines), p)
            }
        }
    }
}

/// The crop on top of the whole scan. Its sides can be pulled.
private struct CropFrame: View {
    @EnvironmentObject private var desk: Desk
    @EnvironmentObject private var bench: Workbench
    let picture: Picture
    @State private var live: CGRect?
    private var colour: Color { picture.scan?.roll.kind == .print ? .onPaper : .white }

    var body: some View {
        GeometryReader { space in
            let r = live ?? picture.cropShown, w = space.size.width, h = space.size.height
            let outside = Path { $0.addRect(CGRect(origin: .zero, size: space.size)); $0.addRect(CGRect(x: r.minX * w, y: r.minY * h, width: r.width * w, height: r.height * h)) }
            outside.fill(.black.opacity(0.55), style: FillStyle(eoFill: true)).contentShape(outside, eoFill: true).onTapGesture { desk.cropping = false }
            Rectangle().strokeBorder(colour, lineWidth: 1.5).contentShape(.rect)
                .gesture(pull(space.size) { r, x, y in r.origin.x = min(max(r.minX + x, 0), 1 - r.width); r.origin.y = min(max(r.minY + y, 0), 1 - r.height) })
                .overlay {
                    side(.leading, space.size) { r, x, _ in let x = min(max(x, -r.minX), r.width - 0.05); r.origin.x += x; r.size.width -= x }
                    side(.trailing, space.size) { r, x, _ in r.size.width = min(max(r.width + x, 0.05), 1 - r.minX) }
                    side(.top, space.size) { r, _, y in let y = min(max(y, -r.minY), r.height - 0.05); r.origin.y += y; r.size.height -= y }
                    side(.bottom, space.size) { r, _, y in r.size.height = min(max(r.height + y, 0.05), 1 - r.minY) }
                }
                .frame(width: r.width * w, height: r.height * h).position(x: r.midX * w, y: r.midY * h)
        }
    }

    private func side(_ side: Alignment, _ size: CGSize, _ edit: @escaping (inout CGRect, Double, Double) -> Void) -> some View {
        let upright = side == .leading || side == .trailing
        return Capsule().fill(colour).frame(width: upright ? 6 : 34, height: upright ? 34 : 6).contentShape(.rect.inset(by: -10))
            .gesture(pull(size, edit)).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: side)
    }

    private func pull(_ size: CGSize, _ edit: @escaping (inout CGRect, Double, Double) -> Void) -> some Gesture {
        func changed(_ way: CGSize) -> CGRect {
            var r = picture.cropShown
            edit(&r, way.width / size.width, way.height / size.height)
            return r
        }
        return DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { live = changed($0.translation) }.onEnded {
            let r = changed($0.translation)
            bench.change(picture.id, String(localized: "Crop")) { $0.cropShown = r }
            live = nil
        }
    }
}

private extension Picture {
    /// The crop as a rectangle in the whole scan as it is shown, in shares of its size.
    var cropShown: CGRect {
        get {
            let c = crop ?? scan?.crop ?? Crop(), a = Crop().shown(c.left, c.top, look), b = Crop().shown(c.right, c.bottom, look)
            return CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
        }
        set {
            let a = Crop().inScan(newValue.minX, newValue.minY, look), b = Crop().inScan(newValue.maxX, newValue.maxY, look)
            crop = Crop(left: min(a.x, b.x), top: min(a.y, b.y), right: max(a.x, b.x), bottom: max(a.y, b.y))
        }
    }
}

extension Desk {
    func zoom(by: Double) {
        let new = (zoom ?? fit) * by
        zoom = new <= fit ? nil : min(new, max(4, 2 * fit))
    }

    /// Moves one side of the crop the way the arrow points: inwards the side behind it, outwards the side ahead.
    func pushCrop(_ arrow: MoveCommandDirection, out: Bool) {
        change("Crop") {
            let r = $0.cropShown, step = 0.005
            var (left, right, top, bottom) = (r.minX, r.maxX, r.minY, r.maxY)
            switch arrow {
            case .left: if out { left = max(left - step, 0) } else { right = max(right - step, left + 0.05) }
            case .right: if out { right = min(right + step, 1) } else { left = min(left + step, right - 0.05) }
            case .up: if out { top = max(top - step, 0) } else { bottom = max(bottom - step, top + 0.05) }
            default: if out { bottom = min(bottom + step, 1) } else { top = min(top + step, bottom - 0.05) }
            }
            $0.cropShown = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
    }
}
