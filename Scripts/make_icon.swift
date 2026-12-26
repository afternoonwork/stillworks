// Draws the app icon: a strip of film lit from behind, with one glowing frame. swift Scripts/make_icon.swift <folder.iconset>
import AppKit

func colour(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat(hex >> 16) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}
func gradient(_ colours: [CGColor]) -> CGGradient { CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colours as CFArray, locations: nil)! }

func draw(_ size: Int) -> Data {
    let c = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.scaleBy(x: CGFloat(size) / 1024, y: CGFloat(size) / 1024)
    // the usual shape of Mac icons, 824 of 1024 wide
    c.addPath(CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil))
    c.clip()
    c.drawLinearGradient(gradient([colour(0x12343B), colour(0x0A1D22)]), start: CGPoint(x: 0, y: 924), end: CGPoint(x: 0, y: 100), options: [])

    c.translateBy(x: 512, y: 512)
    c.rotate(by: .pi / 15)
    let film = CGRect(x: -210, y: -700, width: 420, height: 1400)
    c.setFillColor(colour(0xB4562A))
    c.fill(film)
    // the light behind the middle frame shines on the film around it
    c.saveGState()
    c.clip(to: film)
    c.drawRadialGradient(gradient([colour(0xFFC27A, 0.9), colour(0xFFC27A, 0)]), startCenter: .zero, startRadius: 120, endCenter: .zero, endRadius: 430, options: [])
    c.restoreGState()

    for y in stride(from: -680, through: 680, by: 85) { for x in [-187, 143] {  // sprocket holes
        c.addPath(CGPath(roundedRect: CGRect(x: x, y: y, width: 44, height: 50), cornerWidth: 12, cornerHeight: 12, transform: nil))
    } }
    c.setFillColor(colour(0x0A1D22))
    c.fillPath()

    func frame(_ y: CGFloat, _ colours: [CGColor]) {
        c.saveGState()
        c.addPath(CGPath(roundedRect: CGRect(x: -122, y: y - 160, width: 244, height: 320), cornerWidth: 14, cornerHeight: 14, transform: nil))
        c.clip()
        c.drawLinearGradient(gradient(colours), start: CGPoint(x: 0, y: y + 160), end: CGPoint(x: 0, y: y - 160), options: [])
        c.restoreGState()
    }
    frame(355, [colour(0x5A2712), colour(0x7E3A1C)])
    frame(-355, [colour(0x7E3A1C), colour(0x5A2712)])
    c.setShadow(offset: .zero, blur: 90 * CGFloat(size) / 1024, color: colour(0xFFE3B0))
    c.setFillColor(colour(0xFFF3DC))
    c.addPath(CGPath(roundedRect: CGRect(x: -122, y: -160, width: 244, height: 320), cornerWidth: 14, cornerHeight: 14, transform: nil))
    c.fillPath()
    return NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
}

let folder = URL(fileURLWithPath: CommandLine.arguments[1])
try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
for size in [16, 32, 128, 256, 512] { for scale in [1, 2] {
    try draw(size * scale).write(to: folder.appendingPathComponent("icon_\(size)x\(size)\(scale == 2 ? "@2x" : "").png"))
} }
