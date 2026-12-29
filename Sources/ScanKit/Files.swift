import Foundation

/// Where the parts that come with the app lie: inside the app, or in the project while developing.
enum Files {
    static func resource(_ name: String, _ type: String) -> URL {
        // Bundle.module stops the program when its bundle is missing, so the app's own folder is asked first
        if let url = Bundle.main.url(forResource: name, withExtension: type) { return url }
        return Bundle.module.url(forResource: name, withExtension: type)!
    }

    static var plenka: URL { sane.deletingLastPathComponent().appendingPathComponent("plenka/plenka") }
    static var nikon: URL { sane.deletingLastPathComponent().appendingPathComponent("nikon/stillworks-nikon") }
    static var minolta: URL { sane.deletingLastPathComponent().appendingPathComponent("minolta/stillworks-minolta.py") }
    static var python: URL {
        #if arch(arm64)
        let processor = "arm64"
        #else
        let processor = "x86_64"
        #endif
        return sane.deletingLastPathComponent().appendingPathComponent("python/\(processor)/bin/stillworks-python")
    }

    /// What has to stay when the app ends.
    static var support: URL { URL.applicationSupportDirectory.appendingPathComponent("Stillworks") }

    /// The folder with `scanimage` and the drivers' settings.
    static var sane: URL {
        if let path = ProcessInfo.processInfo.environment["STILLWORKS_SANE"] { return URL(fileURLWithPath: path) }
        if let inside = Bundle.main.resourceURL?.appendingPathComponent("sane"), FileManager.default.fileExists(atPath: inside.path) { return inside }
        return URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../vendor/sane").standardizedFileURL
    }
}
