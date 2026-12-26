import Foundation

/// An uncompressed TIFF with three channels of 16 bits, as scanners and Stillworks write it, read straight from the disk.
/// Several times faster than ImageIO and without its copies in memory. For any other file init returns nil and ImageIO does the work.
struct RawFile {
    let width, height: Int, dpi: Double
    let rows: Int  // that are there, fewer than height only while the scanner still writes
    private let data: Data, start: Int, bigEndian: Bool

    /// arriving: also take a file whose last rows are still missing.
    init?(_ url: URL, arriving: Bool = false) {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped), data.count > 8 else { return nil }
        let big = data[0] == 0x4D
        func number(_ at: Int, _ bytes: Int) -> Int? {
            guard at >= 0, at <= data.count - bytes else { return nil }
            return (0..<bytes).reduce(0) { $0 << 8 | Int(data[at + (big ? $1 : bytes - 1 - $1)]) }
        }
        guard data[0] == data[1], big || data[0] == 0x49, number(2, 2) == 42, let directory = number(4, 4), let count = number(directory, 2) else { return nil }
        /// The place and number of the values of each tag, for whole numbers of two or four bytes and for fractions.
        var tags: [Int: (at: Int, count: Int, size: Int)] = [:]
        for i in 0..<count {
            let entry = directory + 2 + 12 * i
            guard let tag = number(entry, 2), let type = number(entry + 2, 2), let n = number(entry + 4, 4) else { return nil }
            guard let size = [3: 2, 4: 4, 5: 8][type] else { continue }
            guard let at = size * n <= 4 ? entry + 8 : number(entry + 8, 4) else { return nil }
            tags[tag] = (at, n, size)
        }
        func values(_ tag: Int) -> [Int]? {
            guard let t = tags[tag], t.size < 8, t.at <= data.count, t.count <= (data.count - t.at) / t.size else { return nil }
            return (0..<t.count).compactMap { number(t.at + $0 * t.size, t.size) }
        }
        guard let w = values(256)?.first, let h = values(257)?.first, w > 0, h > 0, w < 1 << 18, h < 1 << 18,
              values(258) == [16, 16, 16], values(259) ?? [1] == [1], values(277) == [3], values(284) ?? [1] == [1], values(274) ?? [1] == [1],
              let strips = values(273), let sizes = values(279), let first = strips.first, strips.count == sizes.count,
              zip(strips, sizes).map(+).dropLast().elementsEqual(strips.dropFirst()),  // one strip right after the other
              strips.last! + sizes.last! - first >= w * h * 6, first <= data.count - (arriving ? 0 : w * h * 6) else { return nil }
        rows = min((data.count - first) / (w * 6), h)
        (width, height, start, bigEndian, self.data) = (w, h, first, big, data)
        let inches = values(296) ?? [2] == [2], x = tags[282].flatMap { number($0.at, 4) }, under = tags[282].flatMap { number($0.at + 4, 4) }
        dpi = inches && (under ?? 0) > 0 ? Double(x ?? 0) / Double(under!) : 0
    }

    /// The scan with every k by k pixels averaged to one. quick: only one row in k is read, for a picture that is drawn again and again.
    func scan(every k: Int = 1, quick: Bool = false) -> RawScan {
        let w = width / k, h = rows / k, from = width, big = bigEndian, deep = quick ? 1 : k, scale = 1 / Float(k * deep)
        let values: [UInt16] = data.withUnsafeBytes { bytes in
            let pixels = bytes.baseAddress! + start
            return filled(rows: h, by: w * 3) { rows, out in
                var sums = [UInt32](repeating: 0, count: w * 3)
                for y in rows {
                    for i in sums.indices { sums[i] = 0 }
                    for j in y * k..<y * k + deep {
                        var at = pixels + j * from * 6
                        for x in 0..<w { for _ in 0..<k { for c in 0..<3 {
                            let v = at.loadUnaligned(as: UInt16.self)
                            sums[3 * x + c] += UInt32(big ? UInt16(bigEndian: v) : UInt16(littleEndian: v))
                            at += 2
                        } } }
                    }
                    for i in sums.indices { out[y * w * 3 + i] = UInt16(Float(sums[i]) * scale + 0.5) }
                }
            }
        }
        return RawScan(width: w, height: h, channels: 3, values: values)
    }
}
