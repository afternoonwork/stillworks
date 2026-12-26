import FilmKit
import RollKit
import SwiftUI

/// One picture large, and the row of scanned pictures below.
struct PicturesView: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench
    @FocusState private var focused: Bool

    var body: some View {
        if desk.shown.isEmpty {
            VStack(spacing: 10) {
                Text("No scans yet").font(.title2.weight(.semibold))
                Text("Switch to Film and scan the pictures you want.")
            }.foregroundStyle(.white)
        } else {
            VStack(spacing: 0) {
                if let id = desk.selected, let picture = bench.roll?[id], picture.scan != nil { LargePicture(picture: picture).id(id) } else { Color.clear }
                row
            }
            .focusable().focusEffectDisabled().focused($focused).onAppear { focused = true }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                if desk.cropping { desk.pushCrop(press.key, out: press.modifiers.contains(.shift)) } else { desk.step(press.key == .leftArrow || press.key == .upArrow ? -1 : 1) }
                return .handled
            }
            .onKeyPress(.space) { desk.zoomed.toggle(); return .handled }
            .onKeyPress(.return) { desk.cropping = false; return .handled }
            .onKeyPress(.escape) { (desk.pointing, desk.cropping, desk.zoomed) = (nil, false, false); return .handled }
        }
    }

    private var row: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(desk.shown.enumerated()), id: \.element.id) { n, picture in
                        Button { desk.selected = picture.id; focused = true } label: {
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
            .onChange(of: desk.selected, initial: true) { reader.scrollTo(desk.selected) }
        }
    }
}

private struct LargePicture: View {
    @Environment(Desk.self) private var desk
    @Environment(Workbench.self) private var bench
    @Environment(\.displayScale) private var pixels
    let picture: Picture
    @State private var special: CGImage?  // in full size, or with the film border for cropping

    private struct Wish: Equatable { var picture: Picture, full: Bool, cropping: Bool }

    var body: some View {
        Group {
            if desk.zoomed, let special {
                ScrollView([.horizontal, .vertical]) { shown(special).frame(width: Double(special.width) / pixels, height: Double(special.height) / pixels) }
                    .defaultScrollAnchor(.center)
            } else if desk.cropping, let special {
                shown(special).overlay { CropFrame(picture: picture) }.aspectRatio(Double(special.width) / Double(special.height), contentMode: .fit).padding(24)
            } else if let image = bench.images[picture.id] {
                shown(image).aspectRatio(Double(image.width) / Double(image.height), contentMode: .fit).padding(24)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .overlay { if desk.zoomed && special == nil { ProgressView().controlSize(.large) } }
        .safeAreaInset(edge: .top, spacing: 0) {
            if desk.pointing == .neutral { Hint("Click something that was grey or white. Press Esc to cancel.") }
            if desk.cropping { Hint("Drag the sides or use the arrow keys, with Shift to move outwards. Press Return when you are done.") }
        }
        .onChange(of: [desk.zoomed, desk.cropping]) { special = nil }
        .task(id: Wish(picture: picture, full: desk.zoomed, cropping: desk.cropping)) {
            guard desk.zoomed || desk.cropping else { return }
            if special != nil { try? await Task.sleep(for: .seconds(0.15)) }  // while a slider is pulled
            if Task.isCancelled { return }
            let image = await bench.image(picture, full: desk.zoomed, cropped: !desk.cropping)
            if !Task.isCancelled { special = image }
        }
    }

    private func shown(_ image: CGImage) -> some View {
        GeometryReader { space in
            Image(image, scale: 1, label: Text("Picture")).resizable()
                .onTapGesture(count: 2) { if !desk.cropping { desk.zoomed.toggle() } }
                .simultaneousGesture(SpatialTapGesture().onEnded { tap in
                    guard desk.pointing == .neutral else { return }
                    desk.pointing = nil
                    Task { await bench.pickNeutral(picture.id, x: tap.location.x / space.size.width, y: tap.location.y / space.size.height, String(localized: "Pick Grey")) }
                })
        }
    }
}

/// The crop on top of the whole scan. Its sides can be pulled.
private struct CropFrame: View {
    @Environment(Workbench.self) private var bench
    let picture: Picture
    @State private var live: CGRect?

    var body: some View {
        GeometryReader { space in
            let r = live ?? picture.cropShown, w = space.size.width, h = space.size.height
            Path { $0.addRect(CGRect(origin: .zero, size: space.size)); $0.addRect(CGRect(x: r.minX * w, y: r.minY * h, width: r.width * w, height: r.height * h)) }
                .fill(.black.opacity(0.55), style: FillStyle(eoFill: true)).allowsHitTesting(false)
            Rectangle().strokeBorder(.white, lineWidth: 1.5).contentShape(.rect)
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
        return Capsule().fill(.white).frame(width: upright ? 6 : 34, height: upright ? 34 : 6).contentShape(.rect.inset(by: -10))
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
    /// Moves one side of the crop the way the arrow points: inwards the side behind it, outwards the side ahead.
    func pushCrop(_ key: KeyEquivalent, out: Bool) {
        change("Crop") {
            let r = $0.cropShown, step = 0.005
            var (left, right, top, bottom) = (r.minX, r.maxX, r.minY, r.maxY)
            switch key {
            case .leftArrow: if out { left = max(left - step, 0) } else { right = max(right - step, left + 0.05) }
            case .rightArrow: if out { right = min(right + step, 1) } else { left = min(left + step, right - 0.05) }
            case .upArrow: if out { top = max(top - step, 0) } else { bottom = max(bottom - step, top + 0.05) }
            default: if out { bottom = min(bottom + step, 1) } else { top = min(top + step, bottom - 0.05) }
            }
            $0.cropShown = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        }
    }
}
