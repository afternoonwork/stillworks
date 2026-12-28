import Foundation
import ImageCaptureCore

/// A scanner that SANE cannot drive, used through its maker's own driver for macOS, which the user installs. Image Capture works the same way.
/// macOS talks to it on the main thread only, so everything here runs there while the caller waits.
/// These drivers offer no infrared picture, so dust cannot be found with them.
final class MakerScanner: NSObject, ICDeviceBrowserDelegate, ICScannerDeviceDelegate, @unchecked Sendable {
    static let driver = "imagecapture"  // its name in scanners.json

    private let known: KnownScanner
    private let browser = ICDeviceBrowser()
    private var device: ICScannerDevice?
    private var ready = false, selected = false, finished = false, files: [URL] = [], problem: (any Error)?

    /// Finds the scanner. Without its driver macOS does not list it.
    init(_ known: KnownScanner, seconds: Double = 15) throws {
        self.known = known
        super.init()
        onMain {
            browser.delegate = self
            browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: ICDeviceTypeMask.scanner.rawValue | ICDeviceLocationTypeMask.local.rawValue)!
            browser.start()
        }
        guard wait(seconds, { self.device != nil }) else { close(); throw ScanError.needsMakerDriver(known.names[0]) }
        onMain { device?.requestOpenSession() }
        guard wait(60, { self.ready || self.problem != nil }), problem == nil else { close(); throw ScanError.notReady }
    }

    func close() {
        onMain {
            browser.stop()
            browser.delegate = nil
            device?.requestCloseSession()
            device?.delegate = nil
            device = nil
        }
    }

    // MARK: Abilities

    func abilities() throws -> Abilities {
        let units = onMain { device?.availableFunctionalUnitTypes.map(\.uintValue) ?? [] }
        var found: [Source] = []
        // film always as positive: for negatives the driver would make a picture of its own
        for (light, type) in [(Source.Light.glass, ICScannerFunctionalUnitType.flatbed), (.film, .positiveTransparency)] where units.contains(type.rawValue) {
            try select(type)
            let source = onMain { () -> Source? in
                guard let unit = device?.selectedFunctionalUnit else { return nil }
                let mm = Self.unit(unit), size = unit.physicalSize
                return Self.source(light, offered: unit.supportedResolutions, finest: Int(min(unit.nativeXResolution, unit.nativeYResolution)),
                                   deep: unit.supportedBitDepths.contains(16), width: size.width * mm, height: size.height * mm)
            }
            if let source { found.append(source) }
        }
        guard !found.isEmpty else { throw ScanError.nothingUsable }
        return Abilities(sources: found)
    }

    /// Nothing is known about the brightness curve of these drivers, so they do not count as straight.
    static func source(_ light: Source.Light, offered: IndexSet, finest: Int, deep: Bool, width: Double, height: Double) -> Source? {
        let list = Source.fractions(of: finest).filter(offered.contains)
        guard !list.isEmpty, width > 1, height > 1 else { return nil }
        return Source(light: light, arguments: [], resolutions: list, left: 0, top: 0, width: width, height: height, perMillimetre: 1, bits: deep ? 16 : 8, straight: false)
    }

    /// Asks for sizes in centimetres if possible and tells how many mm one unit has.
    private static func unit(_ unit: ICScannerFunctionalUnit) -> Double {
        let metric = unit.supportedMeasurementUnits.contains(Int(ICScannerMeasurementUnit.centimeters.rawValue))
        unit.measurementUnit = metric ? .centimeters : .inches
        return metric ? 10 : 25.4
    }

    private func select(_ type: ICScannerFunctionalUnitType) throws {
        if onMain({ device?.selectedFunctionalUnit.type == type }) { return }
        onMain { (selected, problem) = (false, nil); device?.requestSelect(type) }
        guard wait(60, { self.selected || self.problem != nil }), problem == nil else { throw ScanError.connection }
    }

    // MARK: Scanning

    /// Scans into `part`. Blocks.
    func scan(_ request: ScanRequest, to part: URL, stall: Double, cancelled: () -> Bool, progress: (Double) -> Void) throws {
        let folder = part.deletingLastPathComponent().appendingPathComponent(".maker-\(UUID().uuidString)")  // on the same disk, so that the file only moves
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try select(request.source.light == .glass ? .flatbed : .positiveTransparency)
        onMain {
            guard let device else { return }
            let unit = device.selectedFunctionalUnit, mm = Self.unit(unit)
            let a = request.area ?? Area(x: 0, y: 0, width: request.source.width, height: request.source.height)
            unit.pixelDataType = .RGB
            unit.bitDepth = request.source.bits == 16 ? .depth16Bits : .depth8Bits
            unit.resolution = request.dpi
            unit.scanArea = NSRect(x: a.x / mm, y: a.y / mm, width: a.width / mm, height: a.height / mm)
            for feature in unit.vendorFeatures ?? [] { Self.turnOff(feature) }
            (finished, files, problem) = (false, [], nil)
            device.transferMode = .fileBased
            device.downloadsDirectory = folder
            device.documentName = "scan"
            device.documentUTI = "public.tiff"
            device.requestScan()
        }
        var news = Date(), before = -1.0, stopping = false
        while !wait(0.2, { self.finished || self.device == nil }) {
            let done = onMain { Double(device?.selectedFunctionalUnit.scanProgressPercentDone ?? 0) / 100 }
            if done != before { (before, news) = (done, Date()); progress(min(max(done, 0), 0.999)) }
            if stopping {
                if -news.timeIntervalSinceNow > stall { throw ScanError.cancelFailed }
            } else if cancelled() {
                onMain { device?.cancelScan() }
                (stopping, news) = (true, Date())
            } else if -news.timeIntervalSinceNow > stall {
                onMain { device?.cancelScan() }
                throw ScanError.stalled
            }
        }
        if stopping { throw ScanError.cancelled }
        let (gone, error, all) = onMain { (device == nil, problem, files) }
        if gone { throw ScanError.connection }
        if let error { throw ScanError.other(error.localizedDescription) }
        guard let file = all.first else { throw ScanError.other("no picture arrived") }
        try FileManager.default.moveItem(at: file, to: part)
    }

    /// Dust filters, sharpening and colour changes of the maker have no place in a raw scan.
    private static func turnOff(_ feature: ICScannerFeature) {
        if let list = feature as? ICScannerFeatureEnumeration, let none = list.values.first(where: { $0 == 0 }) { list.currentValue = none }  // the list keeps this number alive, the setting does not
        if let flag = feature as? ICScannerFeatureBoolean { flag.value = false }
    }

    // MARK: Waiting for macOS

    private func onMain<T>(_ work: () throws -> T) rethrows -> T { try Thread.isMainThread ? work() : DispatchQueue.main.sync(execute: work) }

    /// Waits until the test holds. The command line tool waits on the main thread itself, so there the answers must still get through.
    private func wait(_ seconds: Double, _ test: @escaping () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        while !onMain(test) {
            if Date() >= end { return false }
            if Thread.isMainThread { RunLoop.main.run(until: Date().addingTimeInterval(0.05)) } else { Thread.sleep(forTimeInterval: 0.05) }
        }
        return true
    }

    func deviceBrowser(_ browser: ICDeviceBrowser, didAdd new: ICDevice, moreComing: Bool) {
        guard device == nil, let new = new as? ICScannerDevice, new.usbVendorID == Int32(known.vendor), new.usbProductID == Int32(known.product) else { return }
        new.delegate = self
        device = new
    }
    func deviceBrowser(_ browser: ICDeviceBrowser, didRemove old: ICDevice, moreGoing: Bool) { if old === device { device = nil } }
    func didRemove(_ old: ICDevice) { if old === device { device = nil } }
    func device(_ device: ICDevice, didOpenSessionWithError error: (any Error)?) { problem = error }
    func device(_ device: ICDevice, didCloseSessionWithError error: (any Error)?) {}
    func deviceDidBecomeReady(_ device: ICDevice) { ready = true }
    func device(_ device: ICDevice, didEncounterError error: (any Error)?) { problem = error }
    func scannerDevice(_ scanner: ICScannerDevice, didSelect unit: ICScannerFunctionalUnit, error: (any Error)?) { (selected, problem) = (true, error) }
    func scannerDevice(_ scanner: ICScannerDevice, didScanTo url: URL) { files.append(url) }
    func scannerDevice(_ scanner: ICScannerDevice, didCompleteScanWithError error: (any Error)?) { (finished, problem) = (true, error) }
}
