import FilmKit
import Foundation
import RollKit
import ScanKit
import SwiftUI

typealias Picture = RollKit.Picture  // macOS has an old type of the same name

extension FilmKind {
    var name: LocalizedStringKey {
        switch self {
        case .colour: "Colour negative"
        case .blackWhite: "Black and white negative"
        case .slide: "Slide"
        }
    }
}

extension FilmFormat {
    var name: String {
        switch self {
        case .small: "24 × 36"
        case .half: "24 × 18"
        case .panorama: "24 × 65"
        default: rawValue.replacingOccurrences(of: "x", with: " × ")
        }
    }
}

extension Level {
    var text: LocalizedStringKey {
        switch self {
        case .tested: "Tested by us"
        case .confirmed: "Confirmed by users"
        case .expected: "Should work, not tested yet"
        case .limited: "Works with limits"
        case .unsupported: "Not supported"
        }
    }
}

extension Workbench.Activity {
    var text: LocalizedStringKey {
        if stopping { return "Stopping…" }
        return switch step {
        case .preview: "Looking at the film…"
        case .picture: "Scanning picture \(number) of \(count)…"
        case .infrared: "Looking for dust on picture \(number) of \(count)…"
        case .dust: "Taking out dust…"
        case .export: "Exporting picture \(number) of \(count)…"
        }
    }
}

extension Scan.DustLeft {
    var text: LocalizedStringKey {
        switch self {
        case .tooLittle: "Almost no dust found. The scan was left as it is."
        case .noMatch: "The dust could not be matched with the picture. The scan was left as it is."
        }
    }
}

/// What went wrong and what to do about it.
func explanation(_ error: any Error) -> String {
    switch error {
    case let e as FilmError:
        switch e {
        case .noClearFilm: String(localized: "No clear film was found, so the colours cannot be worked out. Point at a gap between two pictures.")
        case .notClearFilm: String(localized: "This place is not clear film. Point at a gap between two pictures.")
        case .partOfPicture: String(localized: "This place is part of a picture. Point at a gap between two pictures.")
        case .unreadable: String(localized: "A scan of this roll cannot be read. Its file may be missing or damaged.")
        case .exists: String(localized: "A file with this name already exists. Nothing was replaced.")
        case .tooLittleDust, .noMatch, .resolution: String(localized: "Dust cannot be taken out of this scan.")
        }
    case let e as ScanError: scanExplanation(e)
    case CocoaError.fileWriteFileExists: String(localized: "This folder already holds something. Choose a new name for the roll.")
    case CocoaError.fileReadNoSuchFile: String(localized: "This folder is not a roll of Stillworks, or it was moved.")
    case CocoaError.fileWriteOutOfSpace: String(localized: "The disk is full. Make room, then try again.")
    default: error.localizedDescription
    }
}

private func scanExplanation(_ e: ScanError) -> String {
    switch e {
    case .driverMissing: String(localized: "A part of Stillworks is missing. Install the app again.")
    case .notFound: String(localized: "No scanner found. Check that it is switched on and plugged in.")
    case .unsupported(let name, .damage): String(localized: "\(name) cannot be used: SANE’s developers report damage from overheating.")
    case .unsupported(let name, .untested): String(localized: "\(name) cannot be used yet: its driver has never been tested.")
    case .unsupported(let name, _): String(localized: "\(name) cannot be used: there is no free driver that works with it.")
    case .notReady: String(localized: "The scanner is connected but does not answer yet. If you have just switched it on, wait a few seconds, then try again.")
    case .busy: String(localized: "Another program is using the scanner. Quit Image Capture, Preview and the maker’s software, then try again.")
    case .connection: String(localized: "The connection to the scanner failed. Switch the scanner off and on, check the cable, then try again.")
    case .needsFirmware: String(localized: "This scanner needs a firmware file from its maker.")
    case .nothingUsable: String(localized: "The scanner answers, but its driver offers no way of scanning that Stillworks understands.")
    case .notAvailable("film"): String(localized: "This scanner has no light for film.")
    case .notAvailable: String(localized: "The scanner cannot scan with these settings. Choose another resolution.")
    case .exists: String(localized: "A file with this name already exists. Nothing was replaced.")
    case .otherScanRunning: String(localized: "A scan is still running. Wait until it is done or stop it.")
    case .incomplete: String(localized: "The scan is incomplete. Try again.")
    case .stalled: String(localized: "The scanner sent nothing for three minutes, so the scan was stopped. Switch the scanner off and on, then try again.")
    case .cancelled: String(localized: "Scan stopped.")
    case .cancelFailed: String(localized: "The scanner did not react to stopping. Switch it off and on before the next scan.")
    case .other(""): String(localized: "The scan failed and the scanner gave no reason. Switch it off and on, then try again.")
    case .other(let said): String(localized: "The scan failed. The driver said: \(said)")
    }
}
