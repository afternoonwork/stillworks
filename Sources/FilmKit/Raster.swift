import Foundation

/// Pixels in rows, channels beside each other.
public struct Raster<T: Sendable>: Sendable {
    public let width, height, channels: Int
    public var values: [T]

    public init(width: Int, height: Int, channels: Int, values: [T]) {
        precondition(values.count == width * height * channels)
        (self.width, self.height, self.channels, self.values) = (width, height, channels, values)
    }

    public subscript(x: Int, y: Int, c: Int = 0) -> T {
        get { values[(y * width + x) * channels + c] }
        set { values[(y * width + x) * channels + c] = newValue }
    }
}

public typealias RawScan = Raster<UInt16>

/// Works on ranges of rows on all cores. The ranges never overlap.
func inParallel(_ count: Int, _ work: (Range<Int>) -> Void) {
    let parts = min(count, 4 * ProcessInfo.processInfo.activeProcessorCount)
    guard parts > 0 else { return }
    nonisolated(unsafe) let work = work  // the caller waits, and no two parts touch the same rows
    DispatchQueue.concurrentPerform(iterations: parts) { i in work(count * i / parts..<count * (i + 1) / parts) }
}

/// A new array that is filled in parallel, row by row.
func filled<T>(rows: Int, by width: Int, _ work: (Range<Int>, UnsafeMutablePointer<T>) -> Void) -> [T] {
    [T](unsafeUninitializedCapacity: rows * width) { buffer, count in
        if let start = buffer.baseAddress { inParallel(rows) { work($0, start) } }
        count = rows * width
    }
}

/// Values at these shares (0 to 1) of the sorted list, with straight lines between neighbours.
func percentiles(_ values: [Float], _ shares: [Double]) -> [Float] {
    let v = values.sorted()
    guard let last = v.indices.last else { return shares.map { _ in 0 } }
    return shares.map {
        let at = min(max($0, 0), 1) * Double(last), i = Int(at)
        return v[i] + Float(at - Double(i)) * (v[min(i + 1, last)] - v[i])
    }
}

func median(_ values: [Float]) -> Float { percentiles(values, [0.5])[0] }

extension RawScan {
    /// Every k by k pixels averaged to one.
    func smaller(_ k: Int) -> Raster<Float> {
        let w = width / k, h = height / k, n = channels, from = width, scale = 1 / Float(k * k)
        let out: [Float] = values.withUnsafeBufferPointer { v in
            filled(rows: h, by: w * n) { rows, out in
                for y in rows { for x in 0..<w { for c in 0..<n {
                    var sum = 0
                    for j in y * k..<(y + 1) * k {
                        var at = (j * from + x * k) * n + c
                        for _ in 0..<k { sum += Int(v[at]); at += n }
                    }
                    out[(y * w + x) * n + c] = Float(sum) * scale
                } } }
            }
        }
        return Raster<Float>(width: w, height: h, channels: n, values: out)
    }

    /// A copy for the screen, with at most this many pixels on its longer side.
    public func reduced(longest: Int) -> RawScan {
        let k = Self.step(width, height, longest)
        guard k > 1 else { return self }
        let a = smaller(k)
        return RawScan(width: a.width, height: a.height, channels: channels, values: a.values.map { UInt16($0 + 0.5) })
    }

    /// A part of the scan, in pixels.
    public func part(x: Range<Int>, y: Range<Int>) -> RawScan {
        let x = x.clamped(to: 0..<width), y = y.clamped(to: 0..<height)
        return RawScan(width: x.count, height: y.count, channels: channels,
                       values: y.flatMap { values[($0 * width + x.lowerBound) * channels..<($0 * width + x.upperBound) * channels] })
    }

    /// The raw scan as it looks on a light table. curved: it is already brightened for the screen.
    public func onLightTable(curved: Bool = false) -> Raster<UInt8> {
        let table = (0...255).map { (i: Int) -> UInt8 in
            let t = Double(i) / 255, light = t <= 0.0031308 ? 12.92 * t : 1.055 * pow(t, 1 / 2.4) - 0.055
            return curved ? UInt8(i) : UInt8(255 * light + 0.5)
        }
        return Raster<UInt8>(width: width, height: height, channels: channels, values: values.map { table[Int($0 >> 8)] })
    }

    /// The small copy that the balance and the controls work on.
    public func small(longest: Int = 1200) -> Raster<Float> { smaller(Self.step(width, height, longest)) }

    /// How many pixels become one, so that at most this many are left on the longer side.
    static func step(_ width: Int, _ height: Int, _ longest: Int) -> Int { Swift.max(1, (Swift.max(width, height) + longest - 1) / longest) }
}

/// How evenly the film light shines, measured without film. 1 is average.
public struct LightMap: Codable, Sendable {
    public let step: Double  // mm between two values
    public let width, height: Int
    public let values: [Float]

    public init(step: Double, width: Int, height: Int, values: [Float]) {
        (self.step, self.width, self.height, self.values) = (step, width, height, values)
    }

    /// The scan as it would be under even light. x and y: its corner on the glass in mm.
    public func evened(_ raw: RawScan, x: Double, y: Double, dpi: Double) -> RawScan {
        func place(_ i: Int, _ corner: Double, _ count: Int) -> (Int, Int, Float) {
            let mm: Double = corner + (Double(i) + 0.5) * 25.4 / dpi
            let at: Double = Swift.min(Swift.max(mm / step - 0.5, 0), Double(count - 1)), i = Int(at)
            return (i, Swift.min(i + 1, count - 1), Float(at - Double(i)))
        }
        let across = (0..<raw.width).map { place($0, x, width) }, n = raw.channels
        let out: [UInt16] = raw.values.withUnsafeBufferPointer { v in
            filled(rows: raw.height, by: raw.width * n) { rows, out in
                for j in rows {
                    let (a, b, t) = place(j, y, height)
                    let row: [Float] = (0..<width).map { i in
                        let above: Float = values[a * width + i], below: Float = values[b * width + i]
                        return above + (below - above) * t
                    }
                    for i in 0..<raw.width {
                        let (l, r, s) = across[i], light: Float = row[l] + (row[r] - row[l]) * s, from = (j * raw.width + i) * n
                        for at in from..<from + n {
                            out[at] = UInt16(Swift.min(Float(v[at]) / light + 0.5, 65535))
                        }
                    }
                }
            }
        }
        return RawScan(width: raw.width, height: raw.height, channels: n, values: out)
    }
}
