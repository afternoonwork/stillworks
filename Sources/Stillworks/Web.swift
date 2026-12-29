import Foundation
import ScanKit

/// Pages that open in the browser. The app itself sends nothing.
enum Web {
    static var guide: URL { URL(string: "https://afternoonwork.github.io/stillworks/" + (Bundle.main.preferredLocalizations.first == "de" ? "de/" : ""))! }

    /// The form for reports about a scanner, with what the app knows filled in. Whoever sends it sees all of it first.
    static func report(_ scanner: KnownScanner?) -> URL {
        let info = Bundle.main.infoDictionary ?? [:], system = ProcessInfo.processInfo.operatingSystemVersion
        #if arch(arm64)
        let processor = "Apple silicon"
        #else
        let processor = "Intel"
        #endif
        var details = "Stillworks \(info["CFBundleShortVersionString"] as? String ?? "?") (\(info["CFBundleVersion"] as? String ?? "?")), "
            + "macOS \(system.majorVersion).\(system.minorVersion).\(system.patchVersion), \(processor)"
        if let scanner { details += "\nUSB \(USBNumber(vendor: scanner.vendor, product: scanner.product)), \(scanner.driver.isEmpty ? "no driver" : "driver \(scanner.driver)"), \(scanner.level.rawValue)" }
        var form = URLComponents(string: "https://github.com/afternoonwork/stillworks/issues/new")!
        form.queryItems = [URLQueryItem(name: "template", value: "scanner.yml"), URLQueryItem(name: "system", value: details)]
        if let name = scanner?.names.joined(separator: " / ") { form.queryItems! += [URLQueryItem(name: "title", value: "Scanner: \(name)"), URLQueryItem(name: "scanner", value: name)] }
        return form.url!
    }
}
