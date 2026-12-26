import Foundation

/// One channel of numbers, for finding dust.
struct Plane: Sendable {
    let width, height: Int
    var values: [Float]

    subscript(x: Int, y: Int) -> Float { values[y * width + x] }

    init(width: Int, height: Int, values: [Float]) { (self.width, self.height, self.values) = (width, height, values) }

    init(width: Int, height: Int, _ value: (Int, Int) -> Float) {
        self.init(width: width, height: height, values: filled(rows: height, by: width) { rows, out in
            for y in rows { for x in 0..<width { out[y * width + x] = value(x, y) } }
        })
    }

    /// The mean of the three channels, every k by k pixels averaged to one.
    init(_ scan: RawScan, smaller k: Int) {
        let a = scan.smaller(k), n = a.channels
        self.init(width: a.width, height: a.height) { x, y in
            let at = (y * a.width + x) * n
            var sum: Float = 0
            for c in 0..<n { sum += a.values[at + c] }
            return sum / Float(n)
        }
    }

    func map(_ change: (Float) -> Float) -> Plane {
        Plane(width: width, height: height) { change(self[$0, $1]) }
    }

    func smaller(_ k: Int) -> Plane {
        Plane(width: width / k, height: height / k) { x, y in
            var sum: Float = 0
            for j in y * k..<(y + 1) * k { for i in x * k..<(x + 1) * k { sum += self[i, j] } }
            return sum / Float(k * k)
        }
    }

    func blurred(_ sigma: Float) -> Plane {
        let r = Int((4 * sigma).rounded(.up)), bell = (-r...r).map { exp(-Float($0 * $0) / (2 * sigma * sigma)) }, all = bell.reduce(0, +)
        let weights = bell.map { $0 / all }
        let across = Plane(width: width, height: height) { x, y in
            var sum: Float = 0
            for i in -r...r { sum += weights[i + r] * self[min(max(x + i, 0), width - 1), y] }
            return sum
        }
        return Plane(width: width, height: height) { x, y in
            var sum: Float = 0
            for i in -r...r { sum += weights[i + r] * across[x, min(max(y + i, 0), height - 1)] }
            return sum
        }
    }

    /// The middle value of 9 by 9 pixels around each one.
    func middles() -> Plane {
        Plane(width: width, height: height, values: filled(rows: height, by: width) { rows, out in
            var near = [Float](repeating: 0, count: 81)
            for y in rows { for x in 0..<width {
                for j in 0..<9 { for i in 0..<9 { near[9 * j + i] = self[min(max(x + i - 4, 0), width - 1), min(max(y + j - 4, 0), height - 1)] } }
                near.sort()
                out[y * width + x] = near[40]
            } }
        })
    }

    /// The value between pixels.
    func at(_ x: Float, _ y: Float) -> Float {
        let x = min(max(x, 0), Float(width - 1)), y = min(max(y, 0), Float(height - 1)), i = min(Int(x), max(width - 2, 0)), j = min(Int(y), max(height - 2, 0))
        let r = min(i + 1, width - 1), b = min(j + 1, height - 1), s = x - Float(i), t = y - Float(j)
        let above = self[i, j] + (self[r, j] - self[i, j]) * s, below = self[i, b] + (self[r, b] - self[i, b]) * s
        return above + (below - above) * t
    }

    /// About a hundred thousand values spread over the plane, which is enough for a median.
    func sample(inset: Int = 0) -> [Float] {
        let k = max(1, Int(sqrt(Double(width * height) / 100_000)))
        return stride(from: inset, to: height - inset, by: k).flatMap { y in stride(from: inset, to: width - inset, by: k).map { self[$0, y] } }
    }
}
