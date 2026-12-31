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
        case .print: "Print"
        }
    }
}

extension FilmFormat {
    var name: String {
        switch self {
        case .small: "24 × 36"
        case .half: "24 × 18"
        case .panorama: "24 × 65"
        case .sheet45: "4 × 5″"
        case .sheet810: "8 × 10″"
        default: rawValue.replacingOccurrences(of: "x", with: " × ")
        }
    }
}

extension Workbench.Activity {
    /// The longest text while pictures are scanned.
    var longest: LocalizedStringKey { "Infrared scan for dust, picture \(count) of \(count)…" }
    var text: LocalizedStringKey {
        if stopping { return "Stopping…" }
        return switch step {
        case .preview: "Making the preview…"
        case .picture: "Scanning picture \(number) of \(count)…"
        case .infrared: "Infrared scan for dust, picture \(number) of \(count)…"
        case .dust: "Removing dust…"
        case .export: "Exporting picture \(number) of \(count)…"
        }
    }
}

extension Scan.DustLeft {
    var text: LocalizedStringKey {
        switch self {
        case .tooLittle: "Almost no dust found. The scan was left as it is."
        case .noMatch: "The dust could not be matched with the picture. The scan was left as it is."
        case .silver: "This looks like black and white film. Its silver blocks the infrared light that finds dust, so the scan was left as it is."
        }
    }
}

/// What is wrong, and what to do about it.
struct Explanation {
    let title, advice: String
    init(_ title: String.LocalizationValue, _ advice: String.LocalizationValue) { (self.title, self.advice) = (String(localized: title), String(localized: advice)) }
}

func explanation(_ error: any Error) -> Explanation {
    switch error {
    case let e as FilmError:
        switch e {
        case .noClearFilm: Explanation("No clear film was found", "Stillworks needs it to work out the colours. Choose Pick Clear Film, then click a gap between two pictures.")
        case .notClearFilm: Explanation("This place is not clear film", "Choose Pick Clear Film again, then click a gap between two pictures.")
        case .partOfPicture: Explanation("This place is part of a picture", "Choose Pick Clear Film again, then click a gap between two pictures.")
        case .unreadable: Explanation("A scan cannot be read", "Its file may be missing or damaged. Scan the picture again.")
        case .exists: Explanation("A file with this name already exists", "Nothing was replaced. Choose another name or folder.")
        case .tooLittleDust, .noMatch, .silver, .resolution: Explanation("Dust cannot be removed from this scan", "The scan stays as it is.")
        }
    case let e as ScanError: scanExplanation(e)
    case CocoaError.fileReadCorruptFile: Explanation("The last scans could not be opened", "They are in the Trash.")
    case CocoaError.fileWriteOutOfSpace: Explanation("The disk is full", "Free up some space, then try again.")
    default: Explanation("That did not work", "\(error.localizedDescription)")
    }
}

private func scanExplanation(_ e: ScanError) -> Explanation {
    switch e {
    case .driverMissing: Explanation("A part of Stillworks is missing", "Install the app again.")
    case .notFound: Explanation("No scanner found", "Check that it is plugged in and switched on.")
    case .unsupported(let name, .damage): Explanation("\(name) is not supported", "With its driver it can overheat and be damaged, SANE’s developers report.")
    case .unsupported(let name, .untested): Explanation("\(name) is not supported yet", "Its driver has never been tested.")
    case .unsupported(let name, _): Explanation("\(name) is not supported", "There is no free driver that works with it.")
    case .notReady: Explanation("The scanner does not answer yet", "If you have just switched it on, wait a few seconds, then try again.")
    case .busy: Explanation("Another app is using the scanner", "Quit Image Capture, Preview and the maker’s software, then try again.")
    case .connection: Explanation("The connection to the scanner failed", "Check the cable, switch the scanner off and on, then try again.")
    case .needsFirmware: Explanation("This scanner cannot be used yet", "It needs a firmware file from its maker, and Stillworks cannot load one.")
    case .needsMakerDriver(let name): Explanation("The driver for \(name) is missing", "Install the ICA scanner driver from the maker’s website, then plug the scanner in again.")
    case .noFilm: Explanation("There is no film in the scanner", "Put it in, then try again.")
    case .noLight: Explanation("The scanner sees no light for film", "Take the cover off the light in the lid, close the lid, then try again. If this keeps happening, the lamp may be broken.")
    case .filmMoved: Explanation("The film was moved since the preview", "Make a new preview.")
    case .tooLarge: Explanation("This scan would be larger than 4 GB", "Choose a lower resolution or a smaller frame.")
    case .nothingUsable: Explanation("This scanner cannot be used", "It answers, but its driver offers no way of scanning that Stillworks understands.")
    case .notAvailable("film"): Explanation("This scanner cannot scan film", "It has no light for film.")
    case .notAvailable("prints"): Explanation("This scanner cannot scan prints", "It only takes film.")
    case .notAvailable("8x10"): Explanation("This scanner cannot scan 8 × 10″ film", "Choose another format.")
    case .notAvailable: Explanation("The scanner cannot use these settings", "Choose another resolution, then try again.")
    case .exists: Explanation("A file with this name already exists", "Nothing was replaced. Choose another name or folder.")
    case .otherScanRunning: Explanation("A scan is still running", "Wait until it is done or stop it.")
    case .incomplete: Explanation("The scan is incomplete", "Try again.")
    case .stalled: Explanation("The scanner has stopped answering", "It sent nothing for several minutes, so the scan was stopped. Switch the scanner off and on, then try again.")
    case .cancelled: Explanation("Scan stopped", "You can scan again at any time.")
    case .cancelFailed: Explanation("The scanner did not stop", "Switch it off and on before the next scan.")
    case .other(""): Explanation("The scanner reported an unknown problem", "Switch it off and on, then try again.")
    case .other(let said): Explanation("The scanner reported a problem", "Switch it off and on, then try again. Message from the driver: \(said)")
    }
}
