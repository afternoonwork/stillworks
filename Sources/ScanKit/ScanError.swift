import Foundation

/// Everything that can go wrong, as cases, so that the app can explain it in the user's language. `description` is the English text.
public enum ScanError: Error, Equatable, CustomStringConvertible {
    case driverMissing
    case notFound
    case unsupported(String, Reason)
    case notReady
    case busy
    case connection
    case needsFirmware
    case needsMakerDriver(String)
    case noFilm
    case noLight
    case filmMoved
    case tooLarge
    case nothingUsable
    case notAvailable(String)
    case exists(String)
    case otherScanRunning
    case incomplete(got: Int, wanted: Int)
    case stalled
    case cancelled
    case cancelFailed
    case other(String)

    /// Makes sense of what scanimage and the drivers print.
    static func from(_ text: String) -> ScanError {
        let low = text.lowercased()
        if low.contains("[pixma] no light for film") { return .noLight }  // our patch; the driver itself only says "canceled"
        if low.contains("firmware") && (low.contains("no such file") || low.contains("couldn't") || low.contains("not found")) { return .needsFirmware }
        if low.contains("no sane devices") || low.contains("open of device") && low.contains("invalid argument") { return .notFound }
        if low.contains("device busy") || low.contains("access to resource") { return .busy }
        if low.contains("device i/o") { return .connection }
        let lines = text.split(separator: "\n").filter { $0.contains("scanimage") }
        return .other(lines.last.map(String.init) ?? "")
    }

    public var description: String {
        switch self {
        case .driverMissing: "A part of Stillworks is missing. Install the app again."
        case .notFound: "No scanner found. Check that it is switched on and plugged in."
        case .unsupported(let name, let reason):
            switch reason {
            case .damage: "\(name) cannot be used: SANE's developers report damage from overheating."
            case .untested: "\(name) cannot be used yet: its driver has never been tested."
            default: "\(name) cannot be used: there is no free driver that works with it."
            }
        case .notReady: "The scanner is connected but does not answer yet. If you have just switched it on, wait a few seconds, then try again."
        case .busy: "Another program is using the scanner. Quit Image Capture, Preview and the maker's software, then try again."
        case .connection: "The connection to the scanner failed. Switch the scanner off and on, check the cable, then try again."
        case .needsFirmware: "This scanner needs a firmware file from its maker."
        case .needsMakerDriver(let name): "\(name) needs its maker's driver. Install the ICA scanner driver from the maker's website, then plug the scanner in again."
        case .noFilm: "There is no film in the scanner. Put it in, then try again."
        case .noLight: "The scanner sees no light for film. Take the cover off the light in the lid, close the lid, then try again. If this keeps happening, the lamp may be broken."
        case .filmMoved: "The film was moved since the preview. Make a new preview."
        case .tooLarge: "This scan would be larger than 4 GB. Choose a lower resolution or a smaller area."
        case .nothingUsable: "The scanner answers, but its driver offers no way of scanning that Stillworks understands."
        case .notAvailable(let what): "This scanner does not offer \(what)."
        case .exists(let name): "\(name) already exists. Nothing was overwritten."
        case .otherScanRunning: "Another scan is already running."
        case .incomplete(let got, let wanted): "The scan is incomplete: \(got) of \(wanted) lines arrived. Try again."
        case .stalled: "The scanner sent nothing for several minutes, so the scan was stopped. Switch the scanner off and on, then try again."
        case .cancelled: "Scan cancelled."
        case .cancelFailed: "The scanner did not react to cancelling. Switch it off and on before the next scan."
        case .other(let said): said.isEmpty ? "The scan failed and the scanner gave no reason. Switch it off and on, then try again." : "The scan failed. The driver said: \(said)"
        }
    }
}
