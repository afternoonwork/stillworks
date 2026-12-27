import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

extension RawScan {
    /// Reads a raw TIFF without any colour conversion. 8 bit scans are stretched to 16.
    public static func read(_ url: URL) throws -> (scan: RawScan, dpi: Double) {
        if let file = RawFile(url) { return (file.scan(), file.dpi) }
        return try readWithImageIO(url)
    }

    /// A copy for the screen, with at most this many pixels on its longer side.
    public static func read(_ url: URL, longest: Int) throws -> RawScan {
        if let file = RawFile(url) { return file.scan(every: step(file.width, file.height, longest)) }
        return try readWithImageIO(url).scan.reduced(longest: longest)
    }

    /// What has arrived of a scan that is still being written, small, or nil if there is nothing to show yet.
    /// share: how much of the whole that is. length: the whole scan's length for a width of 1.
    public static func arriving(_ url: URL, longest: Int = 1200) -> (scan: RawScan, share: Double, length: Double)? {
        guard let file = RawFile(url, arriving: true) else { return nil }
        let k = step(file.width, file.height, longest)
        guard file.rows >= k, file.width >= k else { return nil }
        // counted in the rows of the small picture: only then does each row keep its place while more arrive
        return (file.scan(every: k, quick: true), Double(file.rows / k) / Double(file.height / k), Double(file.height) / Double(file.width))
    }

    static func readWithImageIO(_ url: URL) throws -> (scan: RawScan, dpi: Double) {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil), let data = image.dataProvider?.data,
              image.bitsPerComponent == 16 || image.bitsPerComponent == 8, let bytes = CFDataGetBytePtr(data) else { throw FilmError.unreadable }
        let wide = image.bitsPerComponent == 16, from = image.bitsPerPixel / image.bitsPerComponent, row = image.bytesPerRow
        let w = image.width, h = image.height, big = image.byteOrderInfo != .order16Little
        guard from == 1 || from >= 3, CFDataGetLength(data) >= row * (h - 1) + w * from * (wide ? 2 : 1) else { throw FilmError.unreadable }
        let values: [UInt16] = filled(rows: h, by: w * 3) { rows, out in
            for y in rows { for x in 0..<w { for c in 0..<3 {
                let at = x * from + (from == 1 ? 0 : c), p = bytes + y * row, to = (y * w + x) * 3 + c
                if wide {
                    let a = UInt16(p[2 * at]), b = UInt16(p[2 * at + 1])
                    out[to] = big ? a << 8 | b : b << 8 | a
                } else { out[to] = UInt16(p[at]) * 257 }
            } } }
        }
        let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        return (RawScan(width: w, height: h, channels: 3, values: values), info?[kCGImagePropertyDPIWidth] as? Double ?? 0)
    }
}

extension Raster where T: Shade {
    /// The picture for the screen or a file. Finished ones are sRGB or grey with a gamma of 2.2. Raw scans are linear.
    public func image(raw: Bool = false) throws -> CGImage {
        let space = CGColorSpace(name: raw ? CGColorSpace.linearSRGB : channels == 1 ? CGColorSpace.genericGrayGamma2_2 : CGColorSpace.sRGB)
        let bits = T.bitWidth, order: CGBitmapInfo = bits == 16 ? .byteOrder16Little : []
        guard let space, let provider = CGDataProvider(data: values.withUnsafeBytes { Data($0) } as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: bits, bitsPerPixel: bits * channels, bytesPerRow: width * channels * bits / 8,
                                  space: space, bitmapInfo: order, provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
        else { throw FilmError.unreadable }
        return image
    }

    /// ImageIO leaves the profile out of sRGB JPEGs. Print shops and some programs want to see it.
    private static func addProfile(_ url: URL) throws {
        guard let profile = CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData() as Data? else { return }
        var file = try Data(contentsOf: url), at = 2  // after the start mark
        while at + 4 < file.count, file[at] == 0xFF, file[at + 1] == 0xE0 || file[at + 1] == 0xE1 { at += 2 + Int(file[at + 2]) << 8 + Int(file[at + 3]) }  // JFIF and Exif come first
        let content = Data("ICC_PROFILE\0".utf8) + [1, 1] + profile, length = content.count + 2
        file.insert(contentsOf: [0xFF, 0xE2, UInt8(length >> 8), UInt8(length & 255)] + content, at: at)
        try file.write(to: url)
    }

    /// Writes a JPEG or TIFF, by the ending of its name. Never replaces a file.
    public func write(_ url: URL, dpi: Double, raw: Bool = false) throws {
        guard !FileManager.default.fileExists(atPath: url.path) else { throw FilmError.exists }
        let part = url.appendingPathExtension("part"), jpeg = url.pathExtension.lowercased().hasPrefix("jp")
        try? FileManager.default.removeItem(at: part)
        defer { try? FileManager.default.removeItem(at: part) }
        guard let out = CGImageDestinationCreateWithURL(part as CFURL, (jpeg ? UTType.jpeg : .tiff).identifier as CFString, 1, nil) else { throw FilmError.unreadable }
        CGImageDestinationAddImage(out, try image(raw: raw), [
            kCGImagePropertyDPIWidth: dpi, kCGImagePropertyDPIHeight: dpi, kCGImageDestinationLossyCompressionQuality: 0.95,
        ] as CFDictionary)
        guard CGImageDestinationFinalize(out) else { throw CocoaError(.fileWriteUnknown) }
        if jpeg, channels == 3 { try Self.addProfile(part) }
        do { try FileManager.default.moveItem(at: part, to: url) } catch CocoaError.fileWriteFileExists { throw FilmError.exists }
    }
}
