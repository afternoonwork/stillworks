import AppKit
import SwiftUI
import Testing
@testable import Stillworks

/// The colours against what lies behind them, by WCAG 2.1 AA: 4.5 for text, 3 for frames and symbols.
@MainActor struct ContrastTests {
    private func light(_ color: Color, _ look: NSAppearance.Name) throws -> Double {
        var found: NSColor?
        NSAppearance(named: look)?.performAsCurrentDrawingAppearance { found = NSColor(color).usingColorSpace(.sRGB) }
        let c = try #require(found)
        func linear(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * linear(c.redComponent) + 0.7152 * linear(c.greenComponent) + 0.0722 * linear(c.blueComponent)
    }

    @Test(arguments: [NSAppearance.Name.aqua, .darkAqua]) func everyPair(look: NSAppearance.Name) throws {
        let sidebar = Color(white: look == .aqua ? 0.92 : 0.08)  // as measured in the window
        for (name, a, b, least) in [
            ("text on the surround", Color.white, Color.surround, 4.5), ("text on a button", .white, .button, 4.5),
            ("accent in the sidebar", .accent, sidebar, 4.5), ("frame on the surround", .chosen, .surround, 3),
            ("frame on white paper", .onPaper, .white, 3), ("frame on a black lid", .onPaper, Color(white: 0.16), 3),
        ] {
            let both = [try light(a, look), try light(b, look)].sorted(), contrast = (both[1] + 0.05) / (both[0] + 0.05)
            #expect(contrast >= least, "\(name): \(contrast)")
        }
    }
}
