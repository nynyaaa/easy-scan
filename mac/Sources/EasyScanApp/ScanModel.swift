// What the window shows and does: settings, scanned pages, saving.
import SwiftUI
import AppKit
import EasyScanCore

struct ScannedPage: Identifiable {
    let id: UUID
    var page: Page
    let thumbnail: NSImage

    init(_ page: Page, id: UUID = UUID()) {
        self.id = id
        self.page = page
        let small = Imaging.scaled(page.image, maxSide: 360)
        thumbnail = NSImage(cgImage: small, size: NSSize(width: small.width, height: small.height))
    }
}

final class ScanModel: ObservableObject {
    static let readyMessage = "Put your paper in the scanner, then click Scan."

    @Published var source: ScanSource { didSet { persist() } }
    @Published var bothSides: Bool { didSet { persist() } }
    @Published var mode: ScanMode { didSet { persist() } }
    @Published var folder: URL { didSet { persist() } }

    @Published var pages: [ScannedPage] = []
    @Published var selection: UUID?
    @Published var fileName = ""
    @Published var scanning = false
    @Published var saving = false
    @Published var status = ScanModel.readyMessage
    @Published var statusIsError = false
    @Published var scannerName = "Looking for your scanner…"
    @Published var lastSaved: [URL] = []

    var folderDisplay: String { (folder.path as NSString).abbreviatingWithTildeInPath }
    var busy: Bool { scanning || saving }

    init() {
        let s = Settings.read()
        source = s["source"] == "feeder" ? .feeder : .glass
        bothSides = s["duplex"] == "1"
        mode = s["mode"] == "bw" ? .gray : .color
        folder = Settings.saveFolder()
        refreshScannerName()
    }

    private func refreshScannerName() {
        ScannerController.shared.findScanner { [weak self] scanner in
            self?.scannerName = scanner?.name ?? "No scanner found yet. Check that the printer is on and on the same network."
        }
    }

    private func persist() {
        Settings.write([
            "source": source.rawValue,
            "duplex": bothSides ? "1" : "0",
            "mode": mode == .gray ? "bw" : "color",
            "folder": folder.path,
        ])
    }

    private func show(_ message: String, error: Bool = false) {
        status = message
        statusIsError = error
    }

    // MARK: - Scanning

    func scan() {
        guard !busy else { return }
        scanning = true
        lastSaved = []
        show(source == .feeder ? "Scanning the pages in the feeder…" : "Scanning…")
        let countBefore = pages.count
        // Thumbnails are made off the main thread, in order: the scanner's data arrives on the main
        // thread, and keeping it busy can make the feeder fail mid-sheet.
        let thumbnails = DispatchQueue(label: "EasyScan.thumbnails", qos: .userInitiated)

        ScannerController.shared.scan(
            source: source,
            bothSides: source == .feeder && bothSides,
            mode: mode,
            onPage: { [weak self] page in
                thumbnails.async {
                    let scanned = ScannedPage(page)
                    DispatchQueue.main.async {
                        guard let self = self else { return }
                        self.pages.append(scanned)
                        let n = self.pages.count - countBefore
                        self.show("Scanned \(n) page\(n == 1 ? "" : "s")…")
                    }
                }
            },
            completion: { result in thumbnails.async { DispatchQueue.main.async { [weak self] in
                guard let self = self else { return }
                self.scanning = false
                self.refreshScannerName()
                switch result {
                case .success(let outcome):
                    let n = outcome.pages.count
                    self.selection = self.pages.last?.id
                    if let warning = outcome.warning {
                        self.show(warning, error: true)
                    } else {
                        self.show("Scanned \(n) page\(n == 1 ? "" : "s"). Scan more, or save below.")
                    }
                case .failure(let error):
                    self.show(error.message, error: true)
                }
            } } })
    }

    // MARK: - Pages

    func rotateSelected() {
        guard let id = selection, let i = pages.firstIndex(where: { $0.id == id }) else { return }
        var page = pages[i].page
        page.image = Imaging.rotatedClockwise(page.image)
        pages[i] = ScannedPage(page, id: id)
    }

    func removeSelected() {
        guard let id = selection, let i = pages.firstIndex(where: { $0.id == id }) else { return }
        pages.remove(at: i)
        selection = pages.isEmpty ? nil : pages[min(i, pages.count - 1)].id
        if pages.isEmpty { show(Self.readyMessage) }
    }

    func startOver() {
        pages = []
        selection = nil
        lastSaved = []
        fileName = ""
        show(Self.readyMessage)
    }

    // MARK: - Saving

    func save(asPDF: Bool) {
        let pages = self.pages.map { $0.page }
        guard !pages.isEmpty, !busy else { return }
        let folder = self.folder
        let name = fileName
        saving = true
        show("Saving…")

        DispatchQueue.global(qos: .userInitiated).async {
            let result = Result { try Files.save(pages, asPDF: asPDF, folder: folder, name: name) }
            DispatchQueue.main.async {
                self.saving = false
                switch result {
                case .success(let urls):
                    self.lastSaved = urls
                    self.show(urls.count == 1 ? "Saved “\(urls[0].lastPathComponent)”." : "Saved \(urls.count) pictures.")
                case .failure(let error):
                    self.show("Couldn't save: \(error.localizedDescription)", error: true)
                }
            }
        }
    }

    func showSaved() {
        NSWorkspace.shared.activateFileViewerSelecting(lastSaved)
    }

    func openFolder() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = folder
        panel.prompt = "Choose"
        panel.message = "Choose where Easy Scan saves your scans."
        if panel.runModal() == .OK, let url = panel.url { folder = url }
    }
}
