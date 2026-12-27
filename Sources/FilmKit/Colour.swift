import Foundation

/// What is scanned. A document is paper on the glass, everything else is film.
public enum FilmKind: String, Codable, Sendable, CaseIterable {
    case colour, blackWhite, slide, document
    public var isNegative: Bool { self == .colour || self == .blackWhite }
}

/// The controls. All are 0 for the automatic result and useful from about -1 to 1.
public struct Look: Codable, Sendable, Equatable {
    public var exposure = 0.0, contrast = 0.0
    public var temperature = 0.0  // above 0 is warmer
    public var tint = 0.0  // above 0 is more magenta
    public var shadows = 0.0, highlights = 0.0  // above 0 is brighter
    public var turns = 0  // quarter turns clockwise
    public var mirrored = false  // for film scanned from the wrong side
    public init() {}
}

/// What the frames of one roll share.
public struct Roll: Codable, Sendable, Equatable {
    public let kind: FilmKind
    public let empty: [Float]  // raw light without film
    public let base: [Float]  // raw light through clear film
    public var low: [Float] = [0, 0, 0], high: [Float] = [1, 1, 1]  // density range per channel, which balances the colours
    public var curved: Bool?  // only for documents: true if the scanner's driver has already brightened the scan for the screen

    public init(kind: FilmKind, empty: [Float], base: [Float]) {
        (self.kind, self.empty, self.base) = (kind, empty, kind == .slide ? empty : base)
    }

    static let slideWhite: Float = 0.65  // clear slide film passes about 65%
    static let slideBlack: Float = 0.005  // stray light in the blackest film

    func density(_ raw: Float, _ c: Int) -> Float { -log10(max(raw, 1) / base[c]) }

    /// Picture value of one channel before the controls: 0 is black, 1 is white. Black and white film uses the mean density instead.
    func balanced(_ raw: Float, _ c: Int) -> Float {
        func seen(_ t: Float) -> Float { t <= 0.0031308 ? 12.92 * t : 1.055 * pow(t, 1 / 2.4) - 0.055 }
        switch kind {
        case .slide: return seen(min(max((raw / base[c] - Self.slideBlack) / (Self.slideWhite - Self.slideBlack), 0), 1))
        case .document: return curved == true ? raw / 65535 : seen(raw / 65535)  // the scanner has measured its own white
        case .colour: return (density(raw, c) - low[c]) / (high[c] - low[c])
        case .blackWhite: return density(raw, c)
        }
    }

    /// Every third pixel in both directions, without the border and holder.
    private func inside(_ a: Raster<Float>, every k: Int, _ value: (Float, Int) -> Float) -> [[Float]] {
        var out = [[Float]](repeating: [], count: 3)
        for y in stride(from: Int(0.08 * Double(a.height)), to: Int(0.92 * Double(a.height)), by: k) {
            for x in stride(from: Int(0.1 * Double(a.width)), to: Int(0.9 * Double(a.width)), by: k) {
                for c in 0..<3 { out[c].append(value(a[x, y, c], c)) }
            }
        }
        return out
    }

    /// Colour balance from all frames together, so that one sunset does not get its own colours.
    public func measured(_ frames: [Raster<Float>]) -> Roll {
        guard kind == .colour, !frames.isEmpty else { return self }
        var all = [[Float]](repeating: [], count: 3), roll = self
        for f in frames { for (c, v) in inside(f, every: 7, density).enumerated() { all[c] += v } }
        for c in 0..<3 {
            let p = percentiles(all[c], [0.01, 0.99])
            (roll.low[c], roll.high[c]) = (p[0], max(p[1], p[0] + 0.05))
        }
        return roll
    }

    /// Leans the shared balance partly towards this frame, which removes haze and odd light without losing the roll's look.
    public func leaned(to frame: Raster<Float>, by own: Float = 0.4) -> Roll {
        guard kind == .colour else { return self }
        let ends = inside(frame, every: 3, density).map { percentiles($0, [0.01, 0.99]) }
        func lean(_ shared: [Float], _ i: Int) -> [Float] {
            let away = (0..<3).map { ends[$0][i] - shared[$0] }, mean = away.reduce(0, +) / 3
            return (0..<3).map { shared[$0] + own * (away[$0] - mean) }
        }
        var roll = self
        roll.low = lean(low, 0)
        roll.high = zip(lean(high, 1), roll.low).map { max($0, $1 + 0.05) }
        return roll
    }

    /// Automatic points of one frame. haze: how strongly a frame that is too blue overall is corrected, 0 to 1.
    public func points(_ frame: Raster<Float>, haze: Float = 0.5) -> Points {
        guard kind.isNegative else { return Points() }
        let v = inside(frame, every: 3, balanced)
        let mean = v[0].indices.map { (v[0][$0] + v[1][$0] + v[2][$0]) / 3 }
        let p = percentiles(mean, [0.005, 0.5, 0.997])
        var b = p[0], w = p[2]
        let least: Float = kind == .colour ? 0.6 : 0.3  // a flat scene stays somewhat flat instead of turning harsh
        if w - b < least { let more = (least - (w - b)) / 2; b -= more; w += more }
        let middle = min(max((p[1] - b) / (w - b), 0.05), 0.95)
        let power = min(max(1 + 0.6 * (log(0.42) / log(middle) - 1), 0.5), 1.4)  // moves the midtones part of the way to normal
        var out = Points(black: b, white: w, power: [power, power, power])
        if kind == .colour, haze > 0 { out.power = lessBlue(v, out, haze) }
        return out
    }

    /// Frames without a blue excess keep the one shared power, so greens and warm light are not touched.
    private func lessBlue(_ v: [[Float]], _ p: Points, _ haze: Float) -> [Float] {
        let t: [[Float]] = v[0].indices.compactMap { i in
            let t = v.map { ($0[i] - p.black) / (p.white - p.black) }, level = (t[0] + t[1] + t[2]) / 3
            return level > 0.1 && level < 0.9 ? t.map { min(max($0, 0.001), 1) } : nil
        }
        guard t.count >= 100 else { return p.power }
        let colourful = t.map { $0.max()! - $0.min()! }, half = median(colourful)
        let grey = zip(t, colourful).filter { $1 <= half }.map(\.0)  // the greyer half says more about the light than about the subject
        let much = haze * min(max((median(grey.map { $0[2] - $0[0] }) - 0.02) / 0.04, 0), 1)
        guard much > 0 else { return p.power }
        let m = (0..<3).map { c in min(max(median(grey.map { $0[c] }), 0.05), 0.95) }
        // more on blue than on red: equal amounts turned water mauve
        return zip([0.5, 0, 1.5] as [Float], 0..<3).map { s, c in p.power[c] * min(max(1 + much * s * (log(m[1]) / log(m[c]) - 1), 0.6), 1.8) }
    }

    /// Temperature and tint that make this patch grey.
    public func neutral(_ patch: Raster<Float>, _ p: Points) -> (temperature: Double, tint: Double) {
        let t = (0..<3).map { c -> Float in
            let v = stride(from: c, to: patch.values.count, by: 3).map { balanced(patch.values[$0], c) }
            return p.lifted((median(v) - p.black) / (p.white - p.black), c)
        }
        return (Double((t[2] - t[0]) / 2 / 0.25), Double(2 / 3 * (t[1] - (t[0] + t[2]) / 2) / 0.25))
    }
}

/// Black point, white point and midtone power of one frame.
public struct Points: Codable, Sendable, Equatable {
    public var black: Float = 0, white: Float = 1, power: [Float] = [1, 1, 1]

    func lifted(_ t: Float, _ c: Int) -> Float { power[c] == 1 ? t : (t < 0 ? -1 : 1) * pow(abs(t), power[c]) }
}

/// Which part of a scan to show, as shares of its width and height.
public struct Crop: Codable, Sendable, Equatable {
    public var left = 0.0, top = 0.0, right = 1.0, bottom = 1.0
    public init(left: Double = 0, top: Double = 0, right: Double = 1, bottom: Double = 1) {
        (self.left, self.top, self.right, self.bottom) = (left, top, right, bottom)
    }
}

extension Crop {
    /// The columns and rows of a scan of this size, at least one of each and never outside.
    func pixels(_ width: Int, _ height: Int) -> (columns: Range<Int>, rows: Range<Int>) {
        func range(_ from: Double, _ to: Double, _ count: Int) -> Range<Int> {
            func place(_ share: Double) -> Int { Int((min(max(share, 0), 1) * Double(count)).rounded()) }
            let start = min(place(from), count - 1)
            return start..<max(place(to), start + 1)
        }
        return (range(left, right, width), range(top, bottom, height))
    }

    /// A place in the shown picture, as shares of its width and height, as a place in the scan. The same shares after turning and mirroring back.
    public func inScan(_ x: Double, _ y: Double, _ look: Look) -> (x: Double, y: Double) {
        var (u, v) = [(x, y), (y, 1 - x), (1 - x, 1 - y), (1 - y, x)][((look.turns % 4) + 4) % 4]
        if look.mirrored { u = 1 - u }
        return (left + u * (right - left), top + v * (bottom - top))
    }

    /// The other way round: where a place in the scan is shown.
    public func shown(_ x: Double, _ y: Double, _ look: Look) -> (x: Double, y: Double) {
        var u = (x - left) / (right - left), v = (y - top) / (bottom - top)
        if look.mirrored { u = 1 - u }
        (u, v) = [(u, v), (1 - v, u), (1 - u, 1 - v), (v, 1 - u)][((look.turns % 4) + 4) % 4]
        return (u, v)
    }
}

public protocol Shade: FixedWidthInteger & UnsignedInteger & Sendable {}
extension UInt8: Shade {}
extension UInt16: Shade {}

extension Roll {
    /// The finished picture in sRGB, or in grey with a gamma of 2.2. Each value depends only on its own channel,
    /// so 65536 values per channel are worked out once and then only looked up.
    /// One entry for each number type: a generic function called from another module is five times slower.
    public func developed(_ raw: RawScan, _ p: Points, look: Look = Look(), crop: Crop = Crop(), as: UInt8.Type) -> Raster<UInt8> { develop(raw, p, look, crop) }
    public func developed(_ raw: RawScan, _ p: Points, look: Look = Look(), crop: Crop = Crop(), as: UInt16.Type) -> Raster<UInt16> { develop(raw, p, look, crop) }

    private func develop<T: Shade>(_ raw: RawScan, _ p: Points, _ look: Look, _ crop: Crop) -> Raster<T> {
        let shift: [Float] = kind == .blackWhite ? [0, 0, 0] :
            [Float(look.temperature + look.tint / 2), Float(-look.tint), Float(-look.temperature + look.tint / 2)]
        let lo = -0.25 * Float(look.shadows), hi = 1 - 0.25 * Float(look.highlights)
        let k = max((kind.isNegative ? 2.4 : 0) + 3 * Float(look.contrast), -3)
        func s(_ z: Float) -> Float { 1 / (1 + exp(-z)) }
        let low = s(-k / 2), high = s(k / 2)
        func finished(_ value: Float, _ c: Int) -> T {
            var t = p.lifted((value - p.black) / (p.white - p.black), c) + 0.25 * shift[c] + 0.25 * Float(look.exposure)
            t = (t - lo) / max(hi - lo, 0.05)
            if k > 0.01 {  // an S curve through black and white, steeper with more contrast
                t = (s(k * (min(max(t, -0.5), 1.5) - 0.5)) - low) / (high - low)
            } else if k < -0.01 {
                t = min(max(t, 0), 1)
                t += k / 3 * 0.5 * (t - 0.5)
            }
            t = t.isNaN ? 0 : min(max(t, 0), 1)
            if kind == .blackWhite {  // macOS has no grey with the tone curve of sRGB, so the same light is written with its own
                t = pow(t <= 0.04045 ? t / 12.92 : pow((t + 0.055) / 1.055, 2.4), 1 / 2.2)
            }
            return T(t * Float(T.max) + 0.5)
        }

        precondition(raw.channels == 3 && raw.width > 0 && raw.height > 0)
        let (columns, rows) = crop.pixels(raw.width, raw.height), x0 = columns.lowerBound, y0 = rows.lowerBound, w = columns.count, h = rows.count
        // where the pixel at the top left goes, and how far apart its neighbours to the right and below are
        let turns = ((look.turns % 4) + 4) % 4, wide = turns % 2 == 0 ? w : h, tall = turns % 2 == 0 ? h : w
        var (first, right, down) = [(0, 1, w), (h - 1, h, -1), (w * h - 1, -1, -w), ((w - 1) * h, -h, 1)][turns]
        if look.mirrored { first += (w - 1) * right; right = -right }

        let n = kind == .blackWhite ? 1 : 3
        let out: [T]
        if n == 3 {
            let table: [T] = filled(rows: 3 * 256, by: 256) { rows, out in
                for i in rows.lowerBound * 256..<rows.upperBound * 256 { out[i] = finished(balanced(Float(i % 65536), i / 65536), i / 65536) }
            }
            out = raw.values.withUnsafeBufferPointer { v in table.withUnsafeBufferPointer { table in
                filled(rows: h, by: w * 3) { rows, out in
                    for y in rows {
                        var from = ((y0 + y) * raw.width + x0) * 3, to = (first + y * down) * 3
                        for _ in 0..<w {
                            out[to] = table[Int(v[from])]
                            out[to + 1] = table[65536 + Int(v[from + 1])]
                            out[to + 2] = table[131072 + Int(v[from + 2])]
                            from += 3
                            to += 3 * right
                        }
                    }
                }
            } }
        } else {
            let thin: Float = -1, step: Float = 1 / 10000  // densities from -1 to 5.5
            let densities: [Float] = (0..<3 * 65536).map { density(Float($0 % 65536), $0 / 65536) / 3 }
            let table: [T] = (0..<65000).map { finished(thin + Float($0) * step, 0) }
            out = raw.values.withUnsafeBufferPointer { v in densities.withUnsafeBufferPointer { d in table.withUnsafeBufferPointer { table in
                filled(rows: h, by: w) { rows, out in
                    for y in rows {
                        var from = ((y0 + y) * raw.width + x0) * 3, to = first + y * down
                        for _ in 0..<w {
                            let sum = d[Int(v[from])] + d[65536 + Int(v[from + 1])] + d[131072 + Int(v[from + 2])]
                            out[to] = table[min(max(Int((sum - thin) / step + 0.5), 0), 64999)]
                            from += 3
                            to += right
                        }
                    }
                }
            } } }
        }
        return Raster<T>(width: wide, height: tall, channels: n, values: out)
    }
}
