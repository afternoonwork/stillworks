import Foundation

extension FilmPreview {
    /// The sheet on the glass, or the whole glass if it cannot be told from the lid. Lids are white, grey or black and unevenly lit,
    /// so what counts is the edge around the sheet and not its brightness.
    /// shortcut: an upright rectangle around everything that lies there, a crooked sheet is not straightened; find its corners if that is wanted.
    func sheet(_ roll: Roll) -> Frame {
        let whole = Frame(x: 0, y: 0, width: Double(raw.width) / mm, height: Double(raw.height) / mm)
        let k = max(Int(mm.rounded()), 1), small = raw.smaller(k), w = small.width, h = small.height, px = mm / Double(k)  // px: about 1 for each mm
        let least = Int(15 * px)  // no sheet is narrower, but the dark ends of a lid are
        guard min(w, h) > 3 * least else { return whole }
        let v = small.values.indices.map { roll.balanced(small.values[$0], $0 % 3) }

        func around(_ x: Int, _ y: Int, _ test: (Int, Int) -> Bool) -> Bool {
            for j in max(y - 1, 0)...min(y + 1, h - 1) { for i in max(x - 1, 0)...min(x + 1, w - 1) where !test(i, j) { return false } }
            return true
        }
        let smooth = (0..<w * h).map { i in
            (0..<3).allSatisfy { c in
                var low = Float.infinity, high = -Float.infinity
                _ = around(i % w, i / w) { let a = v[($1 * w + $0) * 3 + c]; low = min(low, a); high = max(high, a); return true }
                return high - low < 0.04
            }
        }
        // narrower, so that the lid does not leak into the sheet through a faint piece of its edge
        let free = (0..<w * h).map { i in around(i % w, i / w) { smooth[$1 * w + $0] } }

        // the lid is the smooth area that goes furthest around the glass, a little inside its dark ends
        var area = [Int](repeating: 0, count: w * h), lid = 0, most = 0, number = 0
        for start in 0..<w * h where free[start] && area[start] == 0 {
            number += 1
            area[start] = number
            var open = [start], touches = 0
            while let i = open.popLast() {
                let x = i % w, y = i / w
                if (x == least || x == w - 1 - least) && least..<h - least ~= y || (y == least || y == h - 1 - least) && least..<w - least ~= x { touches += 1 }
                for (next, there) in [(i - 1, x > 0), (i + 1, x < w - 1), (i - w, y > 0), (i + w, y < h - 1)] where there && free[next] && area[next] == 0 {
                    area[next] = number
                    open.append(next)
                }
            }
            if touches > most { (lid, most) = (number, touches) }
        }
        guard most > 0 else { return whole }

        // everything else that holds a square of the least size, so no dust and no dark ends
        var sum = [Int](repeating: 0, count: (w + 1) * (h + 1))
        for y in 0..<h { for x in 0..<w {
            let there = around(x, y) { area[$1 * w + $0] != lid } ? 1 : 0
            sum[(y + 1) * (w + 1) + x + 1] = there + sum[y * (w + 1) + x + 1] + sum[(y + 1) * (w + 1) + x] - sum[y * (w + 1) + x]
        } }
        var left = w, top = h, right = 0, bottom = 0
        for y in 0...h - least { for x in 0...w - least {
            let a = y * (w + 1) + x, b = a + least * (w + 1)
            guard sum[b + least] - sum[b] - sum[a + least] + sum[a] == least * least else { continue }
            (left, top, right, bottom) = (min(left, x), min(top, y), max(right, x + least), max(bottom, y + least))
        } }
        guard right > left else { return whole }
        // A sheet that covers nearly all the glass passes for the lid, and this is only the text on it. Text has gaps and lies away from the
        // sides of the glass. Better too much lid in the picture than half a letter.
        func held(_ x: Int, _ y: Int) -> Int { sum[y * (w + 1) + x] }
        let size = (right - left) * (bottom - top), filled = held(right, bottom) - held(left, bottom) - held(right, top) + held(left, top)
        let loose = left > 0 && top > 0 && right < w && bottom < h
        if loose && (Double(filled) < 0.9 * Double(size) || 2 * size > w * h) { return whole }
        // an edge shows one pixel early on both sides, which leaves a narrow margin
        func place(_ at: Int, _ count: Int, _ end: Double) -> Double { at == count ? end : Double(at) / px }
        let x = place(left, w, whole.width), y = place(top, h, whole.height)
        return Frame(x: x, y: y, width: place(right, w, whole.width) - x, height: place(bottom, h, whole.height) - y)
    }
}
