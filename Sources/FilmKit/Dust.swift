import Foundation

/// Takes dust and scratches out of a colour scan with an infrared scan of the same area.
/// Film dyes let infrared light through and dust does not. The silver of black and white film stops it too, so that cannot be cleaned.
public struct Dust: Sendable {
    /// Where the infrared scan lies on the colour scan, in infrared pixels: place = start + stretch * colour place.
    /// Infrared light is bent differently by the lens, so its picture is a little larger, and each pass starts at a slightly different place.
    struct Fit: Sendable {
        var x = (start: Float(0), stretch: Float(1)), y = (start: Float(0), stretch: Float(1))
        var quality: Float = 0
        func infrared(_ px: Float, _ py: Float) -> (Float, Float) { (x.start + x.stretch * px, y.start + y.stretch * py) }
        func colour(_ px: Float, _ py: Float) -> (Float, Float) { ((px - x.start) / x.stretch, (py - y.start) / y.stretch) }
    }

    public let scan: RawScan  // without dust; all other pixels are untouched
    public let share: Double  // of the area that was repaired
    public let quality: Double  // of the fit of both scans, 0 to 1

    /// dpi: of both scans. The colour scan must be a whole number of times finer, or the other way round.
    public init(cleaning raw: RawScan, infrared: RawScan, dpi: Int, infraredDpi: Int) throws {
        guard dpi > 0, infraredDpi > 0, max(dpi, infraredDpi) % min(dpi, infraredDpi) == 0, min(dpi, infraredDpi) >= 600 else { throw FilmError.resolution }
        let f = max(dpi / infraredDpi, 1), k = min(dpi, infraredDpi) / 600
        let light = Plane(infrared, smaller: max(infraredDpi / dpi, 1)), colour = Plane(raw, smaller: f)
        guard min(light.width, light.height, colour.width, colour.height) > 60 * k else { throw FilmError.noMatch }
        var marks = Self.defects(light, k)
        let holder = Self.holder(light, reach: 12 * k), edge = 10 * k
        marks = Plane(width: marks.width, height: marks.height) { holder.x[$0] || holder.y[$1] ? 0 : marks[$0, $1] }
        let typical = median(marks.sample(inset: edge)), noise = 1.48 * median(marks.sample(inset: edge).map { abs($0 - typical) })
        guard !Self.isSilver(light, colour, holder, k) else { throw FilmError.silver }
        let fit = try Self.fit(marks, on: Self.defects(colour, k), k, noise)

        let w = colour.width, h = colour.height
        let found = Plane(width: w, height: h) { let p = fit.infrared(Float($0), Float($1)); return marks.at(p.0, p.1) }
        var bad = Self.spread(found, from: max(5 * noise, 0.022), over: max(2.5 * noise, 0.011))
        for _ in 0..<k { bad = Self.grown(bad, w, h) }
        for y in 0..<h { for x in 0..<w where bad[y * w + x] {
            let p = fit.infrared(Float(x), Float(y)), i = min(max(Int(p.0), 0), light.width - 1), j = min(max(Int(p.1), 0), light.height - 1)
            if x < edge || y < edge || x >= w - edge || y >= h - edge || holder.x[i] || holder.y[j] { bad[y * w + x] = false }
        } }
        scan = Self.repaired(raw, bad, w, f, dpi: dpi)
        share = Double(bad.count { $0 }) / Double((w - 2 * edge) * (h - 2 * edge))
        quality = Double(fit.quality)
    }

    /// How much darker each pixel is than its surroundings, as density.
    private static func defects(_ a: Plane, _ k: Int) -> Plane {
        let a = a.map { log10(max($0, 50)) }, around = a.smaller(2 * k).middles(), scale = 1 / Float(2 * k)
        return Plane(width: a.width, height: a.height) { around.at((Float($0) + 0.5) * scale - 0.5, (Float($1) + 0.5) * scale - 0.5) - a[$0, $1] }.blurred(0.6)
    }

    /// Columns and rows that are mostly dark in infrared are the film holder, not dust.
    private static func holder(_ light: Plane, reach: Int) -> (x: [Bool], y: [Bool]) {
        let dark = 0.6 * median(light.sample())
        func wide(_ a: [Bool]) -> [Bool] { a.indices.map { a[max($0 - reach, 0)...min($0 + reach, a.count - 1)].contains(true) } }
        let x = (0..<light.width).map { x in median(stride(from: 0, to: light.height, by: 4).map { light[x, $0] }) < dark }
        let y = (0..<light.height).map { y in median(stride(from: 0, to: light.width, by: 4).map { light[$0, y] }) < dark }
        return (wide(x), wide(y))
    }

    /// Whether the picture itself shows in infrared. Silver stops infrared light about as much as visible light (ratio near 1), dyes hardly at all (near 0).
    /// Wide medians leave out dust and forgive that both scans are not lined up yet.
    private static func isSilver(_ light: Plane, _ colour: Plane, _ holder: (x: [Bool], y: [Bool]), _ k: Int) -> Bool {
        let n = 8 * k, a = light.smaller(n).middles(), b = colour.smaller(n).middles()
        var places: [(seen: Float, infrared: Float)] = []
        for y in 0..<min(a.height, b.height) where !holder.y[y * n + n / 2] { for x in 0..<min(a.width, b.width) where !holder.x[x * n + n / 2] {
            places.append((log10(max(b[x, y], 50)), log10(max(a[x, y], 50))))
        } }
        guard places.count > 1 else { return false }
        places.sort { $0.seen < $1.seen }
        let dark = places.prefix(places.count / 2), bright = places.suffix(places.count / 2)
        let seen = median(bright.map(\.seen)) - median(dark.map(\.seen)), infrared = median(bright.map(\.infrared)) - median(dark.map(\.infrared))
        return infrared > 0.03 && infrared > 0.5 * seen
    }

    private struct Mark { let x, y, weight: Float }

    /// Lines both scans up on the dust itself: a rough search first, then the shift of each part of the picture.
    private static func fit(_ marks: Plane, on colour: Plane, _ k: Int, _ noise: Float) throws -> Fit {
        let least = max(6 * noise, 0.03), inset = 18 * k
        var spots: [Mark] = []
        for y in inset..<marks.height - inset { for x in inset..<marks.width - inset where marks[x, y] > least {
            spots.append(Mark(x: Float(x), y: Float(y), weight: min(marks[x, y], 0.3)))
        } }
        guard spots.count >= 50 else { throw FilmError.tooLittleDust }
        let seen = colour.map { min(max($0 - 0.02, 0), 0.3) }

        /// How well the marks lie on dark spots of the picture, for each shift up to this many pixels.
        func scores(_ spots: [Mark], _ seen: Plane, _ fit: Fit, reach: Int) -> Plane {
            let own = sqrt(spots.reduce(0) { $0 + $1.weight * $1.weight })
            let places = spots.map { s in let p = fit.colour(s.x, s.y); return (Int(p.0.rounded()), Int(p.1.rounded()), s.weight) }
            return Plane(width: 2 * reach + 1, height: 2 * reach + 1) { i, j in
                var both: Float = 0, square: Float = 1e-9
                for (x, y, weight) in places {
                    let px = x + i - reach, py = y + j - reach
                    guard px >= 0, py >= 0, px < seen.width, py < seen.height else { continue }
                    let v = seen[px, py]
                    both += weight * v
                    square += v * v
                }
                return both / sqrt(square) / own
            }
        }
        func top(_ s: Plane) -> (x: Float, y: Float, score: Float, inside: Bool) {
            let at = s.values.indices.max { s.values[$0] < s.values[$1] }!, i = at % s.width, j = at / s.width, reach = Float(s.width / 2)
            guard i > 0, j > 0, i < s.width - 1, j < s.height - 1 else { return (Float(i) - reach, Float(j) - reach, s.values[at], false) }
            func fine(_ a: Float, _ b: Float, _ c: Float) -> Float { let bend = a - 2 * b + c; return bend < 0 ? (a - c) / (2 * bend) : 0 }  // the top lies between pixels
            return (Float(i) - reach + fine(s[i - 1, j], s[i, j], s[i + 1, j]), Float(j) - reach + fine(s[i, j - 1], s[i, j], s[i, j + 1]), s.values[at], true)
        }
        /// The same number of marks from everywhere, so that a long search stays quick.
        func some(_ spots: [Mark], _ most: Int) -> [Mark] { stride(from: 0, to: spots.count, by: max(1, spots.count / most)).map { spots[$0] } }

        // rough: at 300 dpi, up to 1.2 mm away and 1% larger or smaller
        let c = 2 * k, small = seen.smaller(c).blurred(1), middle = (Float(colour.width) / 2, Float(colour.height) / 2)
        let rough = some(spots, 3000).map { Mark(x: ($0.x + 0.5) / Float(c) - 0.5, y: ($0.y + 0.5) / Float(c) - 0.5, weight: $0.weight) }
        var best = Fit(), second = Float(0)
        for step in -5...5 {
            var fit = Fit()
            fit.x.stretch = 1 + 0.002 * Float(step)
            fit.x.start = -0.002 * Float(step) * middle.0 / Float(c)
            let s = scores(rough, small, fit, reach: 14), t = top(s)
            second = max(second, median(s.values))
            if t.score > best.quality {
                fit.quality = t.score
                fit.x.start = (fit.x.start - t.x * fit.x.stretch) * Float(c)
                fit.y.start = -t.y * Float(c)
                best = fit
            }
        }
        guard best.quality > 1.3 * second else { throw FilmError.noMatch }

        // fine: every part of the picture tells its own shift, and a straight line through them gives start and stretch
        for reach in [6 * k, 3 * k, 2 * k] {
            let columns = 6, rows = 6
            var parts = [[Mark]](repeating: [], count: columns * rows)
            for s in spots { parts[Int(s.y) * rows / marks.height * columns + Int(s.x) * columns / marks.width].append(s) }
            var points: [(x: Float, y: Float, dx: Float, dy: Float, weight: Float)] = []
            for part in parts where part.count >= 40 {
                let t = top(scores(some(part, 2000), seen, best, reach: reach))
                guard t.inside, t.score > 0.35 else { continue }
                let all = part.reduce(0) { $0 + $1.weight }
                let p = best.colour(part.reduce(0) { $0 + $1.x * $1.weight } / all, part.reduce(0) { $0 + $1.y * $1.weight } / all)
                points.append((p.0 + t.x, p.1 + t.y, t.x, t.y, t.score * min(sqrt(all), 3)))
            }
            guard !points.isEmpty else { throw FilmError.noMatch }
            best.x = line(best.x, points.map { ($0.x, $0.dx, $0.weight) }, over: Float(colour.width))
            best.y = line(best.y, points.map { ($0.y, $0.dy, $0.weight) }, over: Float(colour.height))
        }
        let last = scores(some(spots, 20000), seen, best, reach: 3 * k)
        best.quality = top(last).score
        // a clear match needs no comparison with the places beside it: large specks still cover themselves there
        guard best.quality > 0.7 || best.quality > 0.5 && best.quality > 1.5 * median(last.values) else { throw FilmError.noMatch }
        return best
    }

    /// Start and stretch after moving each place of the colour scan by its shift. Single wild shifts are left out.
    private static func line(_ old: (start: Float, stretch: Float), _ points: [(at: Float, shift: Float, weight: Float)], over size: Float) -> (start: Float, stretch: Float) {
        let wanted = points.map { (at: $0.at, place: old.start + old.stretch * ($0.at - $0.shift), weight: $0.weight) }
        func fitted(_ p: [(at: Float, place: Float, weight: Float)], stretch: Bool) -> (start: Float, stretch: Float) {
            let all = p.reduce(0) { $0 + $1.weight }, x = p.reduce(0) { $0 + $1.at * $1.weight } / all, y = p.reduce(0) { $0 + $1.place * $1.weight } / all
            let xx = p.reduce(0) { $0 + $1.weight * ($1.at - x) * ($1.at - x) }, xy = p.reduce(0) { $0 + $1.weight * ($1.at - x) * ($1.place - y) }
            let k = stretch && xx > 0 ? min(max(xy / xx, 0.98), 1.02) : old.stretch
            return (y - k * x, k)
        }
        // a stretch can only be told from places far apart
        let far = points.map(\.at).max()! - points.map(\.at).min()! > 0.4 * size && points.count >= 4
        let first = fitted(wanted, stretch: far), off = wanted.map { abs(first.start + first.stretch * $0.at - $0.place) }, limit = max(2.5 * median(off), 0.5)
        return fitted(zip(wanted, off).filter { $1 <= limit }.map(\.0), stretch: far)
    }

    /// Everything above `over` that touches something above `from`.
    private static func spread(_ a: Plane, from: Float, over: Float) -> [Bool] {
        let w = a.width, h = a.height
        var out = a.values.map { $0 > from }, open = out.indices.filter { out[$0] }
        while let i = open.popLast() {
            let x = i % w, y = i / w
            for (nx, ny) in [(x - 1, y), (x + 1, y), (x, y - 1), (x, y + 1)] where nx >= 0 && ny >= 0 && nx < w && ny < h {
                let j = ny * w + nx
                if !out[j], a.values[j] > over { out[j] = true; open.append(j) }
            }
        }
        return out
    }

    private static func grown(_ a: [Bool], _ w: Int, _ h: Int) -> [Bool] {
        filled(rows: h, by: w) { rows, out in
            for y in rows { for x in 0..<w {
                let i = y * w + x
                out[i] = a[i] || x > 0 && a[i - 1] || x < w - 1 && a[i + 1] || y > 0 && a[i - w] || y < h - 1 && a[i + w]
            } }
        }
    }

    /// Fills the marked places from their clean surroundings and borrows film grain from beside. bad is f times smaller than the scan.
    private static func repaired(_ raw: RawScan, _ bad: [Bool], _ badWidth: Int, _ f: Int, dpi: Int) -> RawScan {
        let places = bad.indices.filter { bad[$0] }, badHeight = bad.count / badWidth
        guard !places.isEmpty else { return raw }
        let size = max(2, dpi / 1200), near = Bell(sigma: size), wider = [2, 4, 8, 16, 32, 64, 128].map(Bell.init)
        func isBad(_ x: Int, _ y: Int) -> Bool { x / f < badWidth && y / f < badHeight && bad[y / f * badWidth + x / f] }
        func pixel(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let at = 3 * (y * raw.width + x)
            return SIMD3(Float(raw.values[at]), Float(raw.values[at + 1]), Float(raw.values[at + 2]))
        }
        func grain(_ x: Int, _ y: Int) -> SIMD3<Float> {
            guard let smooth = near.mean(x, y, raw.width, raw.height, pixel, clean: { _, _ in true }) else { return .zero }
            return (pixel(x, y) - smooth) / smooth.clamped(lowerBound: .one, upperBound: .init(repeating: 65535))
        }
        // anything much stronger than usual is an edge in the picture, not grain
        let every = max(1, Int(sqrt(Double(raw.width * raw.height) / 20000)))
        let usual = stride(from: 0, to: raw.height, by: every).flatMap { y in stride(from: 0, to: raw.width, by: every).map { grain($0, y) } }
        let limit = SIMD3<Float>((0..<3).map { c in 4 * median(usual.map { abs($0[c]) }) })

        let values: [SIMD3<UInt16>] = filled(rows: places.count, by: f * f) { range, out in
            for n in range { for part in 0..<f * f {
                let x = places[n] % badWidth * f + part % f, y = places[n] / badWidth * f + part / f
                var v = pixel(x, y)
                for bell in wider {  // from the nearest clean surroundings if there are enough
                    if let mean = bell.mean(x, y, raw.width, raw.height, pixel, clean: { !isBad($0, $1) }) { v = mean; break }
                }
                let far = 12 * size, around = [(-far, 0), (far, 0), (0, -far), (0, far), (-3 * far, 0), (3 * far, 0)].lazy.map { (x: x + $0.0, y: y + $0.1) }
                if let beside = around.first(where: { $0.x >= 0 && $0.y >= 0 && $0.x < raw.width && $0.y < raw.height && !isBad($0.x, $0.y) }) {
                    var g = grain(beside.x, beside.y)
                    g.replace(with: 0, where: abs(g) .>= limit)
                    v *= 1 + g
                }
                out[n * f * f + part] = SIMD3<UInt16>(v.clamped(lowerBound: .zero, upperBound: .init(repeating: 65535)), rounding: .toNearestOrAwayFromZero)
            } }
        }
        var out = raw
        for (n, place) in places.enumerated() { for part in 0..<f * f {
            let at = 3 * ((place / badWidth * f + part / f) * raw.width + place % badWidth * f + part % f), v = values[n * f * f + part]
            (out.values[at], out.values[at + 1], out.values[at + 2]) = (v.x, v.y, v.z)
        } }
        return out
    }
}

/// Weights of the pixels around one, falling off like a bell. Wide bells skip pixels, so all take about the same time.
private struct Bell {
    let step, reach: Int
    let weights: [Float]

    init(sigma: Int) {
        let step = max(1, sigma / 4), reach = 3 * sigma / step, wide = Float(sigma) / Float(step)
        let slope = (-reach...reach).map { (i: Int) -> Float in exp(-Float(i * i) / (2 * wide * wide)) }
        weights = slope.flatMap { row in slope.map { $0 * row } }
        (self.step, self.reach) = (step, reach)
    }

    /// Mean of the clean pixels around, or nil if they make up less than 15%.
    func mean(_ x: Int, _ y: Int, _ width: Int, _ height: Int, _ pixel: (Int, Int) -> SIMD3<Float>, clean: (Int, Int) -> Bool) -> SIMD3<Float>? {
        var sum = SIMD3<Float>.zero, good: Float = 0, all: Float = 0, at = 0
        for j in -reach...reach { for i in -reach...reach {
            let weight = weights[at], px = x + i * step, py = y + j * step
            at += 1
            guard px >= 0, py >= 0, px < width, py < height else { continue }
            all += weight
            guard clean(px, py) else { continue }
            good += weight
            sum += weight * pixel(px, py)
        } }
        return good > 0.15 * all ? sum / good : nil
    }
}

private func abs(_ v: SIMD3<Float>) -> SIMD3<Float> { v.replacing(with: -v, where: v .< 0) }
