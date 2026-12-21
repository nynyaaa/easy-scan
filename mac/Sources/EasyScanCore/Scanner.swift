// Talks to the scanner through ImageCaptureCore, the framework the Mac's own Image Capture app uses.
// Network scanners such as the HP M477 are reached through AirScan without any driver.
//
// A scan goes: find the scanner -> open a session -> select the glass or the feeder -> set it up
// -> requestScan -> one file per page arrives in a temp folder -> close the session.
// The whole feeder stack is scanned as ONE job. Don't change that to one job per page: HP feeders
// grab the next sheet early, and ending the job after each page makes the printer report a feeder error.
//
// Use ScannerController from the main thread only. ImageCaptureCore calls back on the main thread,
// and every completion handler here is called on the main thread too.
import Foundation
import ImageCaptureCore
import UniformTypeIdentifiers

public enum ScanSource: String { case glass, feeder }
public enum ScanMode: String { case color, gray }

public struct Page {
    public var image: CGImage
    public var dpi: Int
    public init(image: CGImage, dpi: Int) { self.image = image; self.dpi = dpi }
}

public struct ScanError: LocalizedError {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

public struct ScanOutcome {
    public let pages: [Page]
    /// Set when some pages came through but the scanner reported a problem at the end.
    public let warning: String?
}

public struct ScannerInfo {
    public let name: String
    public let hasGlass: Bool
    public let hasFeeder: Bool
    public let canScanBothSides: Bool
}

/// Writes a line to the file named by the EASYSCAN_LOG environment variable, if it's set.
public enum Log {
    public static func write(_ text: String) {
        guard let path = ProcessInfo.processInfo.environment["EASYSCAN_LOG"], !path.isEmpty else { return }
        let line = "\(ISO8601DateFormatter().string(from: Date())) \(text)\n"
        if let handle = FileHandle(forWritingAtPath: path) {
            handle.seekToEndOfFile()
            handle.write(Data(line.utf8))
            handle.closeFile()
        } else {
            try? line.write(toFile: path, atomically: false, encoding: .utf8)
        }
    }
}

enum Messages {
    static let notFound = "No scanner found. Check that the printer is on and connected to the same network as this Mac."
    static let busy = "The scanner is already busy with another scan."
    static let duplexNeedsFeeder = "Scanning both sides only works with the document feeder."
    static let stalled = "The scanner stopped responding. Check the printer's screen for a paper jam or an error."

    static func noPages(feeder: Bool, paperLoaded: Bool?, _ error: Error?) -> String {
        if feeder && paperLoaded == true {
            return "The scanner stopped before sending any pages. If a sheet is stuck in the feeder, take it out, then try again." + details(error)
        }
        if feeder {
            return "No pages were scanned. Check that your pages are loaded face up in the document feeder, then try again."
        }
        return "The scan didn't work. Make sure the printer is on and try again." + details(error)
    }

    static func details(_ error: Error?) -> String {
        guard let error = error else { return "" }
        let ns = error as NSError
        return " (\(ns.localizedDescription), code \(ns.code))"
    }
}

public final class ScannerController: NSObject, ICDeviceBrowserDelegate, ICScannerDeviceDelegate {
    public static let shared = ScannerController()

    private let browser = ICDeviceBrowser()
    private var browsing = false
    private var scanners: [ICScannerDevice] = []
    private var listComplete = false
    private var findWaiters: [(ICScannerDevice?) -> Void] = []
    private var findTimeout: DispatchWorkItem?

    private var busy = false
    private var closing = false
    private var closeCount = 0
    private var afterClose: [() -> Void] = []

    // The step that's waiting for ImageCaptureCore. `step` counts up so an old timeout can't fire on a newer step.
    private var step = 0
    private var onOpen: ((Error?) -> Void)?
    private var onSelect: ((ICScannerFunctionalUnit?, Error?) -> Void)?
    private var wantedUnit: ICScannerFunctionalUnitType?
    private var selectAttempts = 0
    /// The unit the scanner last reported as selected in didSelect. `selectedFunctionalUnit` is imported as
    /// non-optional but can be nil right after a session opens, so it's only read once this is set.
    private var selectedType: ICScannerFunctionalUnitType?
    private var onPageFile: ((URL) -> Void)?
    private var onScanDone: ((Error?) -> Void)?
    private var watchdog: DispatchWorkItem?
    /// What the feeder said about paper when the scan was set up, and the last error the scanner
    /// reported during the scan. The scanner reports errors separately: the scan itself then ends
    /// without one.
    private var paperLoaded: Bool?
    private var scannerError: Error?

    private override init() { super.init() }

    // MARK: - Public

    /// Finds the first scanner. Network scanners can take a few seconds to show up.
    public func findScanner(timeout: TimeInterval = 8, completion: @escaping (ICScannerDevice?) -> Void) {
        if listComplete, let scanner = scanners.first { completion(scanner); return }
        findWaiters.append(completion)
        if !browsing {
            browsing = true
            browser.delegate = self
            let mask = ICDeviceTypeMask.scanner.rawValue
                | ICDeviceLocationTypeMask.local.rawValue
                | ICDeviceLocationTypeMask.shared.rawValue
                | ICDeviceLocationTypeMask.bonjour.rawValue
                | ICDeviceLocationTypeMask.remote.rawValue
            browser.browsedDeviceTypeMask = ICDeviceTypeMask(rawValue: mask)!
            browser.start()
        }
        // One timeout for everyone waiting, restarted by each new search.
        findTimeout?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.answerFindWaiters() }
        findTimeout = item
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: item)
    }

    /// Scans from the glass (one page) or the feeder (the whole stack, in one job).
    /// `onPage` is called as each page arrives; `completion` once at the end.
    public func scan(source: ScanSource, bothSides: Bool, mode: ScanMode,
                     onPage: @escaping (Page) -> Void,
                     completion: @escaping (Result<ScanOutcome, ScanError>) -> Void) {
        guard !busy else { completion(.failure(ScanError(Messages.busy))); return }
        if bothSides && source != .feeder { completion(.failure(ScanError(Messages.duplexNeedsFeeder))); return }
        busy = true

        let feeder = source == .feeder
        let unitType: ICScannerFunctionalUnitType = feeder ? .documentFeeder : .flatbed
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("EasyScan-\(UUID().uuidString)", isDirectory: true)
        var pages: [Page] = []
        var dpi = 300

        func finish(_ result: Result<ScanOutcome, ScanError>, _ scanner: ICScannerDevice?) {
            cancelWatchdog()
            onPageFile = nil
            onScanDone = nil
            try? FileManager.default.removeItem(at: folder)
            close(scanner)
            busy = false
            if case .failure(let e) = result { Log.write("Scan failed: \(e.message)") }
            completion(result)
        }

        whenIdle {
            self.findScanner { scanner in
                guard let scanner = scanner else { return finish(.failure(ScanError(Messages.notFound)), nil) }
                Log.write("Scanner: \(scanner.name ?? "?"), \(feeder ? "feeder" : "glass"), both sides \(bothSides), \(mode)")

                self.open(scanner) { error in
                    if let error = error {
                        return finish(.failure(ScanError("Couldn't connect to the scanner. It may be busy with another app or computer." + Messages.details(error))), scanner)
                    }
                    self.waitForUnits(scanner) { _ in
                    if !self.offers(scanner, unitType) {
                        return finish(.failure(ScanError(feeder ? "This scanner has no document feeder." : "This scanner has no glass.")), scanner)
                    }

                    self.select(scanner, unitType) { unit, error in
                        guard let unit = unit else {
                            return finish(.failure(ScanError("The scanner didn't switch to the \(feeder ? "document feeder" : "glass"). Try again." + Messages.details(error))), scanner)
                        }
                        do {
                            dpi = try self.configure(unit, bothSides: bothSides, mode: mode)
                            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                        } catch {
                            return finish(.failure(error as? ScanError ?? ScanError(error.localizedDescription)), scanner)
                        }

                        scanner.transferMode = .fileBased
                        scanner.downloadsDirectory = folder
                        scanner.documentName = "Page"
                        scanner.documentUTI = UTType.jpeg.identifier

                        // Pages are decoded on a background queue, in order. ImageCaptureCore delivers the
                        // scanner's data on the main thread, and the feeder fails mid-sheet if the main
                        // thread is busy decoding the previous page when the next one is coming in.
                        // Every page arrives as Page.jpeg, so each is first renamed out of the way.
                        let decodeQueue = DispatchQueue(label: "EasyScan.decode", qos: .userInitiated)
                        var pageNumber = 0
                        self.onPageFile = { url in
                            self.armWatchdog(scanner, seconds: 90)   // the next page should come well within this
                            pageNumber += 1
                            let mine = folder.appendingPathComponent("page-\(pageNumber).\(url.pathExtension)")
                            let file = (try? FileManager.default.moveItem(at: url, to: mine)) != nil ? mine : url
                            decodeQueue.async {
                                let image = Imaging.load(file)
                                try? FileManager.default.removeItem(at: file)
                                DispatchQueue.main.async {
                                    guard let image = image else {
                                        Log.write("Couldn't read the scanned file \(file.lastPathComponent)")
                                        return
                                    }
                                    let page = Page(image: image, dpi: dpi)
                                    pages.append(page)
                                    onPage(page)
                                }
                            }
                        }
                        func finishScan(_ error: Error?) {
                            let error = error ?? self.scannerError
                            if let error = error { Log.write("Scan ended with error" + Messages.details(error)) }
                            if pages.isEmpty, let ours = error as? ScanError {
                                return finish(.failure(ours), scanner)   // stalled or disconnected: say so
                            }
                            if pages.isEmpty {
                                return finish(.failure(ScanError(Messages.noPages(feeder: feeder, paperLoaded: self.paperLoaded, error))), scanner)
                            }
                            let warning: String? = error == nil ? nil :
                                "The scanner reported a problem after \(pages.count) page\(pages.count == 1 ? "" : "s"). Check that every page came through." + Messages.details(error)
                            finish(.success(ScanOutcome(pages: pages, warning: warning)), scanner)
                        }
                        // Finish only after the pages still being decoded have been delivered.
                        self.onScanDone = { error in decodeQueue.async { DispatchQueue.main.async { finishScan(error) } } }
                        self.scannerError = nil
                        self.armWatchdog(scanner, seconds: 120)   // the first page takes longest: the scanner warms up
                        scanner.requestScan()
                    }
                    }
                }
            }
        }
    }

    /// Checks the scanner can be reached and what it can do.
    public func status(completion: @escaping (Result<ScannerInfo, ScanError>) -> Void) {
        guard !busy else { completion(.failure(ScanError(Messages.busy))); return }
        busy = true

        func finish(_ result: Result<ScannerInfo, ScanError>, _ scanner: ICScannerDevice?) {
            close(scanner)
            busy = false
            completion(result)
        }

        whenIdle {
            self.findScanner { scanner in
                guard let scanner = scanner else { return finish(.failure(ScanError(Messages.notFound)), nil) }
                let name = scanner.name ?? "Scanner"
                self.open(scanner) { error in
                    if let error = error {
                        return finish(.failure(ScanError("Found \(name), but couldn't connect to it." + Messages.details(error))), scanner)
                    }
                    self.waitForUnits(scanner) { types in
                    let hasGlass = types.contains(ICScannerFunctionalUnitType.flatbed.rawValue)
                    let hasFeeder = types.contains(ICScannerFunctionalUnitType.documentFeeder.rawValue)
                    guard hasFeeder else {
                        return finish(.success(ScannerInfo(name: name, hasGlass: hasGlass, hasFeeder: false, canScanBothSides: false)), scanner)
                    }
                    // Two-sided support is only known once the feeder is selected.
                    self.select(scanner, .documentFeeder) { unit, _ in
                        let duplex = (unit as? ICScannerFunctionalUnitDocumentFeeder)?.supportsDuplexScanning ?? false
                        finish(.success(ScannerInfo(name: name, hasGlass: hasGlass, hasFeeder: true, canScanBothSides: duplex)), scanner)
                    }
                    }
                }
            }
        }
    }

    // MARK: - Steps

    private func whenIdle(_ work: @escaping () -> Void) {
        if closing { afterClose.append(work) } else { work() }
    }

    private func answerFindWaiters() {
        findTimeout?.cancel()
        findTimeout = nil
        guard !findWaiters.isEmpty else { return }
        let waiters = findWaiters
        findWaiters = []
        let scanner = scanners.first
        waiters.forEach { $0(scanner) }
    }

    private func open(_ scanner: ICScannerDevice, completion: @escaping (Error?) -> Void) {
        scanner.delegate = self
        if scanner.hasOpenSession { completion(nil); return }
        selectedType = nil
        step += 1
        let myStep = step
        onOpen = completion
        scanner.requestOpenSession()
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self = self, self.step == myStep, let waiter = self.onOpen else { return }
            self.onOpen = nil
            waiter(ScanError("the scanner didn't answer"))
        }
    }

    /// Right after a session opens, the scanner reports its glass and feeder and then selects its
    /// default unit on its own. Wait for both (up to `timeout`) before asking for a unit: a request
    /// sent earlier crosses with that automatic selection, its answer arrives after the scan has
    /// started, and the feeder never sends data. On the first session `availableFunctionalUnitTypes`
    /// is empty for a moment; on later ones in the same process it is already filled in.
    private func waitForUnits(_ scanner: ICScannerDevice, timeout: Double = 10,
                              completion: @escaping ([UInt]) -> Void) {
        let start = Date()
        func check() {
            let types = Self.unitTypes(scanner)
            let waited = Date().timeIntervalSince(start)
            if (!types.isEmpty && selectedType != nil) || waited >= timeout {
                Log.write("Units reported: \(types), default unit \(selectedType.map { String($0.rawValue) } ?? "none") after \(String(format: "%.1f", waited))s")
                completion(types)
                return
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { check() }
        }
        check()
    }

    private func offers(_ scanner: ICScannerDevice, _ type: ICScannerFunctionalUnitType) -> Bool {
        let types = Self.unitTypes(scanner)
        return types.isEmpty || types.contains(type.rawValue)   // empty: not reported yet, so just try
    }

    private func select(_ scanner: ICScannerDevice, _ type: ICScannerFunctionalUnitType,
                        completion: @escaping (ICScannerFunctionalUnit?, Error?) -> Void) {
        if selectedType == type { completion(scanner.selectedFunctionalUnit, nil); return }
        step += 1
        let myStep = step
        wantedUnit = type
        selectAttempts = 1
        onSelect = completion
        scanner.requestSelect(type)
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self = self, self.step == myStep, let waiter = self.onSelect else { return }
            self.onSelect = nil
            waiter(nil, ScanError("the scanner didn't answer"))
        }
    }

    /// Sets resolution, colors and scan area. Returns the resolution used.
    private func configure(_ unit: ICScannerFunctionalUnit, bothSides: Bool, mode: ScanMode) throws -> Int {
        paperLoaded = (unit as? ICScannerFunctionalUnitDocumentFeeder)?.documentLoaded
        unit.measurementUnit = .inches
        let dpi = Self.pickResolution(unit.supportedResolutions, wanted: 300)
        unit.resolution = dpi
        unit.pixelDataType = mode == .color ? .RGB : .gray
        unit.bitDepth = .depth8Bits

        if let feeder = unit as? ICScannerFunctionalUnitDocumentFeeder {
            if bothSides && !feeder.supportsDuplexScanning { throw ScanError("This scanner can't scan both sides.") }
            if feeder.supportsDuplexScanning { feeder.duplexScanningEnabled = bothSides }
            feeder.documentType = .typeUSLetter
            let size = feeder.documentSize
            if size.width > 0 && size.height > 0 { feeder.scanArea = NSRect(origin: .zero, size: size) }
        } else {
            let size = unit.physicalSize   // the whole glass
            if size.width > 0 && size.height > 0 { unit.scanArea = NSRect(origin: .zero, size: size) }
        }
        Log.write("Set up: \(dpi) dpi, area \(unit.scanArea), supported resolutions \(Array(unit.supportedResolutions).prefix(20))")
        if let feeder = unit as? ICScannerFunctionalUnitDocumentFeeder {
            Log.write("Feeder: paper loaded \(feeder.documentLoaded), type \(feeder.documentType.rawValue), " +
                      "size \(feeder.documentSize), supported types \(Array(feeder.supportedDocumentTypes)), " +
                      "duplex \(feeder.duplexScanningEnabled), state \(feeder.state.rawValue)")
        }
        return dpi
    }

    private static func unitTypes(_ scanner: ICScannerDevice) -> [UInt] {
        let types: [NSNumber]? = scanner.availableFunctionalUnitTypes
        return (types ?? []).map { $0.uintValue }
    }

    static func pickResolution(_ supported: IndexSet, wanted: Int) -> Int {
        if supported.isEmpty || supported.contains(wanted) { return wanted }
        return supported.min(by: { abs($0 - wanted) < abs($1 - wanted) }) ?? wanted
    }

    private func close(_ scanner: ICScannerDevice?) {
        guard let scanner = scanner, scanner.hasOpenSession else { return }
        closing = true
        closeCount += 1
        let thisClose = closeCount
        selectedType = nil
        scanner.requestCloseSession()
        // If the close is never confirmed, don't block the next scan forever.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            guard let self = self, self.closing, self.closeCount == thisClose else { return }
            self.closeFinished()
        }
    }

    private func closeFinished() {
        closing = false
        let work = afterClose
        afterClose = []
        work.forEach { $0() }
    }

    private func armWatchdog(_ scanner: ICScannerDevice, seconds: Double) {
        watchdog?.cancel()
        let item = DispatchWorkItem { [weak self] in
            guard let self = self, let done = self.onScanDone else { return }
            self.onScanDone = nil
            scanner.cancelScan()
            done(ScanError(Messages.stalled))
        }
        watchdog = item
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: item)
    }

    private func cancelWatchdog() {
        watchdog?.cancel()
        watchdog = nil
    }

    /// The scanner went away (turned off, network lost): fail whatever step is waiting.
    private func failPendingSteps() {
        let lost = ScanError("The scanner was disconnected.")
        if let w = onOpen { onOpen = nil; w(lost) }
        if let w = onSelect { onSelect = nil; w(nil, lost) }
        if let w = onScanDone { onScanDone = nil; w(lost) }
    }

    // MARK: - ICDeviceBrowserDelegate

    public func deviceBrowser(_ browser: ICDeviceBrowser, didAdd device: ICDevice, moreComing: Bool) {
        if let scanner = device as? ICScannerDevice, !scanners.contains(where: { $0 === scanner }) {
            Log.write("Found scanner: \(scanner.name ?? "?"), driver \(scanner.modulePath), connection \(scanner.transportType ?? "?")")
            scanners.append(scanner)
        }
        if !moreComing {
            listComplete = true
            if !scanners.isEmpty { answerFindWaiters() }
        }
    }

    public func deviceBrowser(_ browser: ICDeviceBrowser, didRemove device: ICDevice, moreGoing: Bool) {
        scanners.removeAll { $0 === device }
    }

    // MARK: - ICDeviceDelegate

    public func didRemove(_ device: ICDevice) {
        scanners.removeAll { $0 === device }
        failPendingSteps()
    }

    public func device(_ device: ICDevice, didOpenSessionWithError error: Error?) {
        Log.write("Session opened" + Messages.details(error))
        if let waiter = onOpen { onOpen = nil; waiter(error) }
    }

    public func deviceDidBecomeReady(_ device: ICDevice) {
        Log.write("Device ready")
    }

    public func scannerDeviceDidBecomeAvailable(_ scanner: ICScannerDevice) {
        Log.write("Scanner available")
    }

    public func device(_ device: ICDevice, didCloseSessionWithError error: Error?) {
        Log.write("Session closed" + Messages.details(error))
        closeFinished()
    }

    // MARK: - ICScannerDeviceDelegate

    public func scannerDevice(_ scanner: ICScannerDevice, didSelect functionalUnit: ICScannerFunctionalUnit, error: Error?) {
        Log.write("Selected unit type \(functionalUnit.type.rawValue)" + Messages.details(error))
        if error == nil { selectedType = functionalUnit.type }
        guard let waiter = onSelect, let wanted = wantedUnit else { return }
        if functionalUnit.type == wanted { onSelect = nil; waiter(functionalUnit, nil); return }
        if let error = error { onSelect = nil; waiter(nil, error); return }
        // Right after a session opens the scanner selects its default unit on its own; ask again.
        if selectAttempts < 3 {
            selectAttempts += 1
            scanner.requestSelect(wanted)
        }
    }

    public func scannerDevice(_ scanner: ICScannerDevice, didScanTo url: URL) {
        let size = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber
        Log.write("Page file: \(url.lastPathComponent), \(size?.intValue ?? -1) bytes")
        onPageFile?(url)
    }

    public func device(_ device: ICDevice, didReceiveStatusInformation status: [ICDeviceStatus: Any]) {
        Log.write("Status from scanner: \(status)")
    }

    public func device(_ device: ICDevice, didEncounterError error: Error?) {
        Log.write("Scanner error" + Messages.details(error))
        if let error = error { scannerError = error }
    }

    public func scannerDevice(_ scanner: ICScannerDevice, didCompleteScanWithError error: Error?) {
        Log.write("Scan complete" + Messages.details(error))
        if let done = onScanDone { onScanDone = nil; done(error) }
    }
}
