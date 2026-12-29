import Foundation

public enum FilmError: Error, Equatable { case noClearFilm, notClearFilm, partOfPicture, unreadable, exists, tooLittleDust, noMatch, silver, resolution }

/// A picture on the glass, in mm.
public struct Frame: Codable, Sendable, Equatable {
    public var x, y, width, height: Double
    public init(x: Double, y: Double, width: Double, height: Double) { (self.x, self.y, self.width, self.height) = (x, y, width, height) }

    /// The part of this frame that lies in another one.
    public func cut(to f: Frame) -> Frame {
        let left = max(x, f.x), top = max(y, f.y)
        return Frame(x: left, y: top, width: max(min(x + width, f.x + f.width) - left, 0), height: max(min(y + height, f.y + f.height) - top, 0))
    }
    func joined(_ f: Frame) -> Frame {
        let left = min(x, f.x), top = min(y, f.y)
        return Frame(x: left, y: top, width: max(x + width, f.x + f.width) - left, height: max(y + height, f.y + f.height) - top)
    }
}

/// Picture sizes along the film. Cameras differ by a few mm.
public enum FilmFormat: String, Codable, Sendable, CaseIterable {
    case small = "24x36", half = "24x18", panorama = "24x65"
    case f645 = "6x4.5", f66 = "6x6", f67 = "6x7", f68 = "6x8", f69 = "6x9", f612 = "6x12", f617 = "6x17"
    case sheet45 = "4x5in", sheet810 = "8x10in"

    /// One picture per sheet. Only looked for on request.
    var isSheet: Bool { self == .sheet45 || self == .sheet810 }

    /// Shortest, usual and longest picture in mm.
    var length: (least: Double, usual: Double, most: Double) {
        switch self {
        case .small: (34.8, 36.2, 37)
        case .half: (16.8, 17.8, 18.6)
        case .panorama: (63.5, 65, 66)
        case .f645: (40.5, 41.5, 43.5)
        case .f66: (51, 56, 57)
        case .f67: (66, 69, 72)
        case .f68: (74, 76, 78)
        case .f69: (81, 84, 87)
        case .f612: (107, 112, 121)
        case .f617: (164, 168, 173)
        case .sheet45: (94, 120, 128)
        case .sheet810: (194, 245, 254)
        }
    }
    /// Steps from picture to picture that sprocket holes allow: 8, 4 or 14 holes of 4.75 mm. Film without holes has none.
    var pitches: [Double] {
        func around(_ v: Double) -> [Double] { (-5...5).map { v + Double($0) / 10 } }
        return switch self {
        case .small: around(38)
        case .half: around(19)
        case .panorama: around(71.2)
        default: []
        }
    }
}

/// A place where film shows, in mm. bottom is the end of the opening, film the end of the film in it.
public struct Opening: Codable, Sendable, Equatable {
    public var x, width, top, bottom, film: Double
    var medium: Bool { width > 45 }
}

/// A scan of the whole film area at low resolution, from which openings, clear film and frames are found.
public struct FilmPreview: Sendable {
    static let dark: Float = 0.008  // of the empty light: a holder lets nothing through, the densest negative three times this
    static let open: Float = 0.03  // of the empty light: more than the glow of a holder beside bright film
    static let film: Float = 0.8  // of the empty light: all film swallows more than this lets through
    static let spare = 0.5  // mm left around ends that can be seen: preview and scan differ by up to 0.3 mm

    public let raw: RawScan
    public let empty: [Float]
    public let openings: [Opening]
    public let mm: Double  // pixels in one mm
    let mean: [Float]
    public let kind: FilmKind

    /// empty: the light without film if it was measured. Otherwise it is taken from the preview.
    public init(_ raw: RawScan, dpi: Double, kind: FilmKind, empty: [Float]? = nil) {
        precondition(raw.channels == 3)
        (self.raw, self.kind) = (raw, kind)
        mm = dpi / 25.4
        self.empty = empty ?? Self.emptyLight(raw)
        mean = raw.values.withUnsafeBufferPointer { v in
            filled(rows: raw.height, by: raw.width) { rows, out in
                for i in rows.lowerBound * raw.width..<rows.upperBound * raw.width {
                    out[i] = (Float(v[3 * i]) + Float(v[3 * i + 1]) + Float(v[3 * i + 2])) / 3
                }
            }
        }
        openings = kind == .print ? [] : Self.findOpenings(mean, raw.width, raw.height, mm, self.empty.reduce(0, +) / 3, kind)
    }

    /// The brightest light in the preview, if it is bright in all colours. Clear film never is.
    static func emptyLight(_ raw: RawScan) -> [Float] {
        let green = stride(from: 1, to: raw.values.count, by: 3 * 7).map { Float(raw.values[$0]) }
        let top = percentiles(green, [0.998])[0], usual = [Float](repeating: 57000, count: 3)
        guard top > 0.75 * 65535 else { return usual }
        var v = [[Float]](repeating: [], count: 3)
        for i in stride(from: 0, to: raw.values.count, by: 3 * 7) where Float(raw.values[i + 1]) > 0.97 * top {
            for c in 0..<3 { v[c].append(Float(raw.values[i + c])) }
        }
        let found = v.map(median)
        return found.min()! > 0.75 * 65535 ? found : usual
    }

    /// Stretches where the test holds, joined over holes shorter than this.
    private static func runs(_ count: Int, joining hole: Int, _ test: (Int) -> Bool) -> [Range<Int>] {
        var out: [Range<Int>] = []
        for i in 0..<count where test(i) {
            if let last = out.last, i - last.upperBound <= hole { out[out.count - 1] = last.lowerBound..<i + 1 } else { out.append(i..<i + 1) }
        }
        return out
    }

    private static func findOpenings(_ mean: [Float], _ w: Int, _ h: Int, _ mm: Double, _ empty: Float, _ kind: FilmKind) -> [Opening] {
        let dark = Self.dark * empty, clear = Self.film * empty
        // A holder glows a little beside bright film, and a night slide is as dark as a holder. But every opening has some bright rows.
        let some = Int(15 * mm), bright: [Float] = filled(rows: w, by: 1) { xs, out in
            for x in xs { out[x] = percentiles((0..<h).map { mean[$0 * w + x] }, [1 - Double(some) / Double(h)])[0] }
        }
        let widest = 130 * mm  // film is never this wide, so here it lies on the glass without a holder and only its own columns count
        let columns = Self.runs(w, joining: Int(0.5 * mm)) { bright[$0] > Self.open * empty }.flatMap { run in
            Double(run.count) < widest ? [run] : Self.runs(run.count, joining: Int(0.5 * mm)) { x in
                (0..<h).count { let a = mean[$0 * w + run.lowerBound + x]; return a > dark && a < clear } > some
            }.map { $0.lowerBound + run.lowerBound..<$0.upperBound + run.lowerBound }
        }
        var found: [Opening] = []
        for run in columns where Double(run.count) > 15 * mm && Double(run.count) < widest {
            let inset = run.count / 10, middle = run.lowerBound + inset..<run.upperBound - inset
            // 0: the holder or something black, 1: film, 2: nothing
            let rows: [Int] = (0..<h).map { y in
                let p = percentiles(middle.map { mean[y * w + $0] }, [0.5, 0.95])
                return p[1] < dark ? 0 : p[0] < clear ? 1 : 2
            }
            var parts = runs(h, joining: Int(4 * mm)) { rows[$0] == 1 }
                .filter { Double($0.count) > 3 * mm }
            // The gaps between slides on a strip are as black as a holder. Only pieces of the size of one slide each are mounted slides.
            let mounted = parts.allSatisfy { p in let l = Double(p.count) / mm; return l > 21 && l < 26 || l > 33 && l < 38 }
            if kind == .slide, !mounted, let a = parts.first, let b = parts.last { parts = [a.lowerBound..<b.upperBound] }
            for p in parts where Double(p.count) > 20 * mm {
                var end = p.upperBound
                while end < h, rows[end] == 2 { end += 1 }
                found.append(Opening(x: Double(run.lowerBound) / mm, width: Double(run.count) / mm, top: Double(p.lowerBound) / mm,
                                     bottom: Double(end) / mm, film: Double(p.upperBound) / mm))
            }
        }
        return found
    }

    /// Where a frame around this place may lie: in the film opening there, or anywhere if none was found.
    public func room(x: Double, y: Double) -> Frame {
        let whole = Frame(x: 0, y: 0, width: Double(raw.width) / mm, height: Double(raw.height) / mm)
        guard let o = openings.first(where: { $0.x...($0.x + $0.width) ~= x && $0.top...$0.film ~= y }) else { return whole }
        // a little more, because some want the border too; the ends of slides can be as dark as the holder, so along the film there is no limit for them
        let film = kind == .slide ? Frame(x: o.x - 1, y: 0, width: o.width + 2, height: whole.height) : Frame(x: o.x - 1, y: o.top - 1, width: o.width + 2, height: o.film - o.top + 2)
        return film.cut(to: whole)
    }

    /// A frame that was moved or resized, held where there is film.
    public func held(_ new: Frame, from old: Frame) -> Frame {
        let room = room(x: old.x + old.width / 2, y: old.y + old.height / 2).joined(old)
        guard new.width == old.width, new.height == old.height else { return new.cut(to: room) }
        return Frame(x: min(max(new.x, room.x), room.x + room.width - new.width), y: min(max(new.y, room.y), room.y + room.height - new.height), width: new.width, height: new.height)
    }

    /// The part of an opening that shows pictures: bare 35mm film also shows its sprocket holes.
    private func across(_ o: Opening) -> (x: Double, width: Double) {
        let bare = o.width > 32 && o.width < 37 && o.film - o.top > 38.5
        return bare ? (o.x + o.width / 2 - 12.3, 24.6) : (o.x, o.width)
    }

    /// Light through clear film, from the gaps between the pictures.
    public func clearFilm() throws -> [Float] {
        let n = max(3, Int((0.76 * mm).rounded())), step = max(1, n / 4), w = raw.width
        var spots: [[Float]] = []
        for o in openings {
            let (x, width) = across(o)
            let left = Int((x + 0.5) * mm), right = Int((x + width - 0.5) * mm), top = Int((o.top + 0.5) * mm), bottom = Int((o.film - 0.5) * mm)
            guard right - left > 2 * n, bottom - top > 2 * n else { continue }
            var flat = [[Float]](), good = [Bool](), wide = 0
            for y in stride(from: top, to: bottom - n, by: step) {
                wide = 0
                for x in stride(from: left, to: right - n, by: step) {
                    var sum = [Float](repeating: 0, count: 3), square: Float = 0
                    for j in y..<y + n { for i in x..<x + n {
                        let at = 3 * (j * w + i), r = Float(raw.values[at])
                        sum[0] += r; sum[1] += Float(raw.values[at + 1]); sum[2] += Float(raw.values[at + 2]); square += r * r
                    } }
                    let m = sum.map { $0 / Float(n * n) }, spread = sqrt(max(square / Float(n * n) - m[0] * m[0], 0)) / max(m[0], 1)
                    flat.append(m)
                    good.append(spread < 0.035 && m[0] < 0.8 * empty[0] && m[0] > 0.15 * empty[0])
                    wide += 1
                }
            }
            for i in good.indices where good[i] && i >= wide && i + wide < good.count && i % wide > 0 && i % wide < wide - 1 {
                if good[i - 1] && good[i + 1] && good[i - wide] && good[i + wide] { spots.append(flat[i]) }
            }
        }
        guard spots.count >= 50 else { throw FilmError.noClearFilm }
        let least = percentiles(spots.map { $0[0] }, [0.995])[0] * 0.97  // clear film is the brightest film there is
        let bright = spots.filter { $0[0] >= least }
        return (0..<3).map { c in median(bright.map { $0[c] }) }
    }

    /// Film scanners look at one picture at a time, without a holder around it.
    public var single: Bool { Double(max(raw.width, raw.height)) < 50 * mm }

    /// The same, with the pictures of a strip one below the other and dark bars between them.
    public var inPieces: Bool { openings.count > 1 && openings.allSatisfy { $0.film - $0.top < 50 } }

    /// Light through the thinnest film in view: clear film if some shows, otherwise the darkest part of the picture, which comes close.
    public func thinnestFilm() throws -> [Float] {
        let light = empty.reduce(0, +) / 3, film = stride(from: 0, to: mean.count, by: 3).filter { mean[$0] > Self.dark * light && mean[$0] < Self.film * light }
        guard film.count > 100 else { throw FilmError.noClearFilm }
        return (0..<3).map { c in percentiles(film.map { Float(raw.values[3 * $0 + c]) }, [0.995])[0] }
    }

    /// Clear film at a spot in mm that the user picked.
    public func clearFilm(x: Double, y: Double) throws -> [Float] {
        let xs = (Int((x - 0.5) * mm)..<Int((x + 0.5) * mm)).clamped(to: 0..<raw.width), ys = (Int((y - 0.5) * mm)..<Int((y + 0.5) * mm)).clamped(to: 0..<raw.height)
        guard xs.count > 1, ys.count > 1 else { throw FilmError.notClearFilm }
        let v = (0..<3).map { c in ys.flatMap { y in xs.map { x in Float(raw[x, y, c]) } } }, base = v.map(median)
        guard base[0] > 0.02 * empty[0], !zip(base, empty).allSatisfy({ $0 > 0.9 * $1 }) else { throw FilmError.notClearFilm }
        var film: [Float] = []
        for o in openings { for y in stride(from: Int(o.top * mm), to: Int(o.film * mm), by: 4) { for x in stride(from: Int(o.x * mm), to: Int((o.x + o.width) * mm), by: 4) {
            let r = Float(raw[min(x, raw.width - 1), min(y, raw.height - 1), 0])
            if r < 0.8 * empty[0] { film.append(r) }
        } } }
        let low = v[0].min()!, high = v[0].max()!
        guard high - low < 0.3 * base[0], film.isEmpty || base[0] >= 0.75 * percentiles(film, [0.99])[0] else { throw FilmError.partOfPicture }
        return base
    }

    /// The part of the preview that shows this frame.
    public func scan(of f: Frame) -> RawScan {
        func pixels(_ from: Double, _ length: Double, _ most: Int) -> Range<Int> {
            let a = min(max(Int((from * mm).rounded()), 0), most - 1)
            return a..<min(a + max(Int((length * mm).rounded()), 1), most)
        }
        return raw.part(x: pixels(f.x, f.width, raw.width), y: pixels(f.y, f.height, raw.height))
    }

    /// The same as numbers that the balance of the roll is measured on.
    public func part(_ f: Frame) -> Raster<Float> { scan(of: f).smaller(1) }

    public struct Found: Codable, Sendable {
        public var frames: [Frame] = []
        public var format: FilmFormat?
        public var hidden = false  // the holder seems to hide part of a picture
    }

    /// The pictures on the film. wanted: their format, or nil to find it out. Half frames and panoramas are only looked for on request.
    public func frames(_ roll: Roll, wanted: FilmFormat? = nil) -> Found {
        if kind == .print { return Found(frames: [sheet(roll)]) }
        if single {
            return Found(frames: [Frame(x: 0, y: 0, width: Double(raw.width) / mm, height: Double(raw.height) / mm)], format: .small)
        }
        if wanted == .sheet810 {  // it fills the whole area
            return Found(frames: [Frame(x: 0, y: 0, width: Double(raw.width) / mm, height: Double(raw.height) / mm)], format: wanted)
        }
        if wanted == .sheet45 {
            // shortcut: two slides one behind the other count as one opening, see findOpenings. Split them there when somebody has such a holder.
            return Found(frames: openings.map { Frame(x: $0.x - 0.5, y: $0.top - 0.5, width: $0.width + 1, height: $0.film - $0.top + 1) }, format: wanted)
        }
        var out = Found()
        for o in openings {
            let one = o.medium ? loose(o, roll, wanted) : even(o, roll, wanted)
            out.frames += one.frames
            out.format = out.format ?? one.format
            out.hidden = out.hidden || one.hidden
        }
        return out
    }

    /// Rows of an opening between two columns, as light compared with clear film.
    private func strip(_ from: Int, _ to: Int, _ x: Double, _ width: Double, _ row: (Int, Range<Int>) -> Float) -> [Float] {
        let columns = max(Int((x * mm).rounded()), 0)..<min(Int(((x + width) * mm).rounded()), raw.width)
        return filled(rows: to - from, by: 1) { rows, out in for i in rows { out[i] = row(from + i, columns) } }
    }

    private func isBorder(_ x: Int, _ y: Int, _ roll: Roll, holder: Bool) -> Bool {
        let all = empty.reduce(0, +) / 3, m = mean[y * raw.width + x]
        if roll.kind == .slide { return m < 0.012 * all }
        if holder && m < Self.dark * all { return true }
        return (0..<3).allSatisfy { abs(Float(raw[x, y, $0]) / roll.base[$0] - 1) < 0.15 }
    }

    /// Film with sprocket holes, which set one step from picture to picture.
    private func even(_ o: Opening, _ roll: Roll, _ wanted: FilmFormat?) -> Found {
        let format = wanted.flatMap { $0.pitches.isEmpty ? nil : $0 } ?? .small
        let length = format.length, (x, width) = across(o), slide = roll.kind == .slide
        let from = Int((o.top * mm).rounded()), to = min(Int((o.film * mm).rounded()), raw.height), n = to - from, end = Double(n) / mm
        if end < length.usual + 3 {  // one mounted slide
            return Found(frames: [Frame(x: x, y: o.top - 0.3, width: width, height: end + 0.6)], format: format)
        }
        // how much each row looks like the gap between two pictures, 0 to 1
        let gap = strip(from, to, x + 2.5, width - 5) { y, xs in
            if slide {
                let p = percentiles(xs.map { x in (0..<3).map { Float(raw[x, y, $0]) }.max()! }, [0.97])[0] / (0.02 * empty[0])
                return exp(-p * p)
            }
            var sum = [Float](repeating: 0, count: 3), square: Float = 0
            for x in xs { for c in 0..<3 { sum[c] += Float(raw[x, y, c]) }; square += Float(raw[x, y, 1]) * Float(raw[x, y, 1]) }
            let m = sum.map { $0 / Float(xs.count) }, uneven = sqrt(max(square / Float(xs.count) - m[1] * m[1], 0)) / max(m[1], 1)
            let off = (0..<3).map { abs(m[$0] / roll.base[$0] - 1) }.max()! / 0.12
            return exp(-off * off - (uneven / 0.08) * (uneven / 0.08))
        }
        func smooth(_ k: Int) -> [Float] {
            let s = sums(gap)
            return gap.indices.map { (s[min($0 + (k + 1) / 2, n)] - s[max($0 - k / 2, 0)]) / Float(k) }
        }
        let edge = zip(smooth(max(Int((0.76 * mm).rounded()), 1)), smooth(Int(16 * mm))).map { $0 - $1 }  // a gap is a narrow line, blank film is not
        var best = (score: -Float.infinity, first: 0.0, pitch: length.usual)
        for pitch in format.pitches { for first in stride(from: -pitch, to: 1, by: 0.2) {
            var score: Float = 0, seen = false
            for at in stride(from: first, to: end, by: pitch) where at > 1.5 && at < end - 1.5 { score += edge[min(Int(at * mm), n - 1)]; seen = true }
            if seen, score > best.score { best = (score, first, pitch) }
        } }

        let border = strip(from, to, x + 2.5 + (width - 5) / 8, (width - 5) * 0.75) { y, xs in
            Float(xs.count { isBorder($0, y, roll, holder: true) }) / Float(xs.count)
        }
        var out = Found(format: format)
        for start in stride(from: best.first, to: end, by: best.pitch) {
            let a = max(start + 1, 0), b = min(start + best.pitch - 1, end)
            if b - a < 0.6 * best.pitch { continue }  // less than about half a picture
            let part = Int(a * mm)..<min(Int(b * mm), n), g = percentiles(Array(gap[part]), [0.1, 0.5])
            if !slide && g[1] > 0.6 && g[0] > 0.4 { continue }  // blank film
            if slide && isBlack(from + part.lowerBound..<from + part.upperBound, x + 2.5, width - 5) { continue }  // unexposed
            let middle = start + best.pitch / 2
            let (t, u) = ends(border, middle - length.usual / 2, middle + length.usual / 2, length)
            var y0 = middle - length.usual / 2 - 1.2, y1 = middle + length.usual / 2 + 1.2
            if t != nil || u != nil {  // one end that shows is enough, the other lies a picture further; then leave more room there
                y0 = (t ?? u! - length.usual - 0.3 - Self.spare) - Self.spare
                y1 = (u ?? t! + length.usual + 0.3 + Self.spare) + Self.spare
            }
            let height = y1 - y0
            // a slide strip may begin black, which looks like the holder
            let y = min(max(o.top + y0, o.top - (slide ? 3 : 1)), o.bottom + 1 - height)
            out.frames.append(Frame(x: x, y: y, width: width, height: height))
        }
        return out
    }

    private func isBlack(_ rows: Range<Int>, _ x: Double, _ width: Double) -> Bool {
        let xs = Int(x * mm)..<min(Int((x + width) * mm), raw.width)
        var v: [Float] = []
        for y in rows { for x in xs { for c in 0..<3 { v.append(Float(raw[x, y, c])) } } }
        return percentiles(v, [0.999])[0] < 0.01 * empty[0]
    }

    /// First and last mm of the picture near the guessed ones, or nil for an end that does not show.
    private func ends(_ border: [Float], _ first: Double, _ last: Double, _ length: (least: Double, usual: Double, most: Double)) -> (Double?, Double?) {
        let n = Int((0.6 * mm).rounded()), reach = Int((3 * mm).rounded()), pad = [Float](repeating: 1, count: reach + n)
        let s = sums(pad + border + pad), count = s.count - 1  // the holder is beyond both ends of the film
        func step(_ at: Int) -> Float { at < n || at > count - n ? 0 : (2 * s[at] - s[at - n] - s[at + n]) / Float(n) }  // 1 where border turns into picture, -1 where it ends
        let a = min(max(Int((first * mm).rounded()), 0), border.count) + reach + n, b = min(max(Int((last * mm).rounded()), 0), border.count) + reach + n
        let tops = (a - reach...a + reach).map { ($0, step($0)) }, bottoms = (b - reach...b + reach).map { ($0, step($0)) }
        var best = (score: -Float.infinity, t: tops[0], b: bottoms[0])
        for t in tops { for b in bottoms {
            let size = Double(b.0 - t.0) / mm
            guard size > length.least, size < length.most else { continue }
            let score = t.1 - b.1 - 0.15 * Float(abs(size - length.usual))
            if score > best.score { best = (score, t, b) }
        } }
        func place(_ at: Int) -> Double { Double(at - reach - n) / mm }
        return (best.t.1 > 0.5 ? place(best.t.0) : nil, best.b.1 < -0.5 ? place(best.b.0) : nil)
    }

    /// Film without sprocket holes: gaps may have any width.
    private func loose(_ o: Opening, _ roll: Roll, _ wanted: FilmFormat?) -> Found {
        let step = 0.25, slide = roll.kind == .slide, inside = o.film < o.bottom - 0.5
        let from = Int((o.top * mm).rounded()), to = min(Int(((o.film - (inside ? 1 : 0)) * mm).rounded()), raw.height)  // the cut edge of the film is not the edge of a picture
        let end = Double(to - from) / mm, n = Int(end / step)
        guard n > 20 else { return Found() }
        let clear = strip(from, to, o.x + 0.5 + o.width / 12, o.width * 10 / 12 - 1) { y, xs in
            Float(xs.count { isBorder($0, y, roll, holder: false) }) / Float(xs.count)
        }
        let rows = (0...n).map { Double($0 * (to - from)) / Double(n) }, s = sums(clear)
        func sum(_ row: Double) -> Float { let i = min(Int(row), clear.count - 1); return s[i] + Float(row - Double(i)) * clear[i] }  // a step may be shorter than a pixel
        let share = (0..<n).map { (sum(rows[$0 + 1]) - sum(rows[$0])) / Float(rows[$0 + 1] - rows[$0]) }
        let formats = wanted.map { [$0] } ?? FilmFormat.allCases.filter { $0.pitches.isEmpty && !$0.isSheet }
        let tried = formats.map { ($0, Layout(share, $0.length, step)) }
        guard let (format, best) = tried.max(by: { $0.1.score < $1.1.score }) else { return Found() }
        var out = Found(format: format)
        for (i, p) in best.found.enumerated() {
            if slide && isBlack(from + Int(rows[p.start])..<from + Int(rows[p.end]), o.x + 0.5, o.width - 1) { continue }
            var t = Double(p.start) * step, u = Double(p.end) * step
            // room up to the usual length where an end does not show, but not into the next picture
            let before = i > 0 ? Double(best.found[i - 1].end) * step : -1, after = i + 1 < best.found.count ? Double(best.found[i + 1].start) * step : end + 1
            let lack = p.whole ? max(format.length.usual - (u - t), 0) : 0
            t = max(t - Self.spare - (best.edge[p.start] < 0.5 ? lack : 0), before)
            u = min(u + Self.spare + (best.edge[p.end] > -0.5 ? lack : 0), after)
            if Double(p.end - p.start) * step < format.length.usual - 1 && (p.start == 0 || p.end == n && !inside) { out.hidden = true }
            out.frames.append(Frame(x: o.x - 0.5, y: o.top + t, width: o.width + 1, height: u - t))
        }
        return out
    }

    /// The picture inside the scan of one frame, without film border and holder. frame: what was scanned.
    public func picture(in scan: RawScan, frame f: Frame, dpi: Double, roll: Roll, margin: Double = 0.25) -> Crop {
        if kind == .print { return Crop() }
        let k = max(1, Int(dpi / 300)), w = (scan.width + k - 1) / k, h = (scan.height + k - 1) / k, px = dpi / Double(k) / 25.4
        let all = empty.reduce(0, +) / 3
        let o = openings.min { abs($0.x + $0.width / 2 - f.x - f.width / 2) + ($0.top...$0.bottom ~= f.y + f.height / 2 ? 0 : 1000)
            < abs($1.x + $1.width / 2 - f.x - f.width / 2) + ($1.top...$1.bottom ~= f.y + f.height / 2 ? 0 : 1000) }
        let medium = f.width > 45, sheet = f.width > 80
        if sheet && o == nil { return Crop() }  // no holder in view
        func holder(_ x: Int, _ y: Int, _ m: Float) -> Bool {
            guard medium, let o else { return m < Self.dark * all }  // dense film can be nearly as dark as a holder, so go by where the opening is
            let at = (f.x + (Double(x) + 0.5) / px, f.y + (Double(y) + 0.5) / px)
            return at.0 < o.x + 0.2 || at.0 > o.x + o.width - 0.2 || at.1 < o.top + 0.2 || at.1 > o.bottom - 0.2
        }
        var border = [Bool](repeating: false, count: w * h), edge = border
        for y in 0..<h { for x in 0..<w {
            let v = (0..<3).map { Float(scan[x * k, y * k, $0]) }, m = (v[0] + v[1] + v[2]) / 3, i = y * w + x
            edge[i] = holder(x, y, m)
            border[i] = edge[i] || (roll.kind == .slide ? m < 0.012 * all : (0..<3).allSatisfy { abs(v[$0] / roll.base[$0] - 1) < 0.15 })
        } }
        func usual(_ height: Double) -> (Double, Double) {
            let fits = FilmFormat.allCases.filter { !$0.isSheet && $0.pitches.isEmpty == medium && $0.length.usual <= height + 0.5 && height < $0.length.most + 6 }
            return fits.max { $0.length.usual < $1.length.usual }.map { ($0.length.least, $0.length.usual) } ?? (height - 0.8, height)
        }
        func ends(across: Bool) -> (Double, Double) {
            let length = across ? w : h, other = across ? h : w, zone = min(Int((3 * px).rounded()), length / 2)
            let size: (Double, Double) = across ? (medium ? (54, 56) : f.width < 30 ? (23.2, 24) : usual(f.width)) : usual(f.height)
            func cuts(_ mask: [Bool]) -> (Int, Int) {  // how far the border reaches in from both ends
                func full(_ i: Int) -> Bool {
                    let range = other / 6..<other - other / 6
                    return range.count { mask[across ? $0 * w + i : i * w + $0] } * 2 > range.count
                }
                return (((0..<zone).last(where: full) ?? -1) + 1, ((0..<zone).last { full(length - 1 - $0) } ?? -1) + 1)
            }
            var (a, b) = cuts(sheet ? edge : border)  // the border of a sheet stays, only the holder goes
            if sheet { return ((Double(a) + margin * px) / Double(length), 1 - (Double(b) + margin * px) / Double(length)) }
            if Double(length - a - b) < size.0 * px {  // a dark picture looks like border, so trust only the holder and the usual size
                let spare = max(Double(length) - size.1 * px, 0) / 2, (c, d) = roll.kind == .slide && !medium ? (0, 0) : cuts(edge)  // a night slide is as black as the holder
                (a, b) = (max(min(a, Int(spare)), c), max(min(b, Int(spare)), d))
            }
            return ((Double(a) + margin * px) / Double(length), 1 - (Double(b) + margin * px) / Double(length))
        }
        let x = ends(across: true), y = ends(across: false)
        return Crop(left: x.0, top: y.0, right: x.1, bottom: y.1)
    }
}

/// Running sums, one longer than the list.
func sums(_ v: [Float]) -> [Float] {
    var out: [Float] = [0], sum = 0.0
    out.reserveCapacity(v.count + 1)
    for x in v { sum += Double(x); out.append(Float(sum)) }
    return out
}

/// The best row of pictures of one format on a strip, in steps. share: how much of each step is clear film.
/// Every step counts for or against being a picture.
struct Layout {
    struct Place { var start, end: Int, whole: Bool }
    private(set) var score: Float, found: [Place] = []
    let edge: [Float]  // 1 where a picture begins, -1 where it ends

    init(_ share: [Float], _ length: (least: Double, usual: Double, most: Double), _ step: Double) {
        let n = share.count, k = 3, strong = Float(3 / step), gap = Int((1 / step).rounded())
        let least = Int((length.least / step).rounded()), usual = Int((length.usual / step).rounded()), most = Int((length.most / step).rounded())
        let ones = [Float](repeating: 1, count: k), total = sums(ones + share + ones)
        let edge = (0...n).map { (i: Int) -> Float in
            let here: Float = 2 * total[i + k], beside: Float = total[i] + total[i + 2 * k]
            return (here - beside) / Float(k)
        }
        self.edge = edge
        let worth = sums(share.map { 0.75 - $0 })  // a picture covers rows with something on them
        // A clear line right across the film is a gap, also if light has leaked in and it is not quite clear. Inside a picture it counts against it.
        let raw = sums(share), side = Int(4 / step)
        func mean(_ a: Int, _ b: Int) -> Float { a < 0 || b > n ? 1 : (raw[b] - raw[a]) / Float(b - a) }
        let line = sums((0..<n).map { (i: Int) -> Float in
            let around: Float = max(mean(i - side, i - 5), mean(i + 6, i + 1 + side))
            return max(share[i] - around - 0.2, 0)
        })
        func covered(_ a: Int, _ b: Int) -> Float {
            let c = min(a + 6, b), d = max(b - 6, c)  // its own ends may lie on a gap
            return worth[b] - worth[a] - 3 * strong * (line[d] - line[c])
        }

        var best = [Float](repeating: 0, count: n + 1), back = [Place?](repeating: nil, count: n + 1)  // best[i]: the film up to i, where no picture reaches past i
        func free(_ s: Int) -> Float { let at = max(s - gap, 0); return (s >= gap ? best[at] : 0) - (worth[s] - worth[at]) }
        for i in stride(from: 1, through: n, by: 1) {
            best[i] = best[i - 1] - (worth[i] - worth[i - 1])
            for l in least...most where l <= i {
                let s = i - l, odd = Float(0.15 * step) * Float(abs(l - usual))
                let value = free(s) + covered(s, i) + strong * (edge[s] - edge[i]) - odd - strong / 2
                if value > best[i] { best[i] = value; back[i] = Place(start: s, end: i, whole: true) }
            }
            if Double(i) > 0.3 * Double(least), i < least {  // its beginning is hidden or cut off
                let value = covered(0, i) - strong * edge[i] - strong
                if value > best[i] { best[i] = value; back[i] = Place(start: 0, end: i, whole: false) }
            }
        }
        var top = best[n], i = n, last: Place?
        for s in max(n - least + 1, 0)..<max(n - Int(0.3 * Double(least)), max(n - least + 1, 0)) {  // the last picture may be cut off too
            let value = free(s) + covered(s, n) + strong * edge[s] - strong
            if value > top { top = value; i = max(s - gap, 0); last = Place(start: s, end: n, whole: false) }
        }
        score = top
        if let last { found.append(last) }
        while i > 0 {
            if let p = back[i] { found.append(p); i = max(p.start - gap, 0) } else { i -= 1 }
        }
        found.reverse()
    }
}
