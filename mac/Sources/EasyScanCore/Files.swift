// Settings (shared by the app and the command line) and file naming.
import Foundation

/// Settings live in ~/Library/Application Support/Easy Scan/settings.json.
/// Keys match the Windows version: folder, source (glass|feeder), duplex (0|1), mode (color|bw).
public enum Settings {
    public static var fileURL: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Easy Scan", isDirectory: true).appendingPathComponent("settings.json")
    }

    public static var defaultFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Scans", isDirectory: true)
    }

    public static func read() -> [String: String] {
        guard let data = try? Data(contentsOf: fileURL),
              let values = (try? JSONSerialization.jsonObject(with: data)) as? [String: String] else { return [:] }
        return values
    }

    public static func write(_ changes: [String: String]) {
        var values = read()
        for (key, value) in changes { values[key] = value }
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys])
            try data.write(to: fileURL, options: .atomic)
        } catch {
            Log.write("Couldn't save settings: \(error.localizedDescription)")
        }
    }

    /// The folder chosen in the window, or ~/Documents/Scans.
    public static func saveFolder() -> URL {
        if let folder = read()["folder"], !folder.isEmpty { return URL(fileURLWithPath: folder, isDirectory: true) }
        return defaultFolder
    }
}

public enum Files {
    /// `url`, or "name (2).ext", "name (3).ext", ... if it already exists.
    public static func unique(_ url: URL) -> URL {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) { return url }
        let dir = url.deletingLastPathComponent()
        let stem = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        var i = 2
        while true {
            let candidate = dir.appendingPathComponent("\(stem) (\(i)).\(ext)")
            if !fm.fileExists(atPath: candidate.path) { return candidate }
            i += 1
        }
    }

    /// A file name without characters macOS doesn't allow and without a .pdf/.jpg ending.
    public static func cleanName(_ name: String?) -> String {
        guard var name = name else { return "" }
        name = String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        name = name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        while name.hasPrefix(".") { name.removeFirst() }   // a leading dot would hide the file
        for ext in [".pdf", ".jpg", ".jpeg"] where name.lowercased().hasSuffix(ext) {
            name = String(name.dropLast(ext.count))
        }
        return name.trimmingCharacters(in: .whitespaces)
    }

    /// "Scan 2026-12-20 at 1.54.18 PM"
    public static func defaultName() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd 'at' h.mm.ss a"
        return "Scan " + f.string(from: Date())
    }

    /// Saves pages as one PDF, or one JPEG per page. Returns the saved files.
    public static func save(_ pages: [Page], asPDF: Bool, folder: URL, name: String?) throws -> [URL] {
        guard !pages.isEmpty else { throw ScanError("There are no pages to save.") }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var base = cleanName(name)
        if base.isEmpty { base = defaultName() }

        if asPDF {
            let url = unique(folder.appendingPathComponent(base + ".pdf"))
            try PdfWriter.write(pages, to: url)
            return [url]
        }

        var urls: [URL] = []
        for (i, page) in pages.enumerated() {
            let fileName = pages.count == 1 ? base + ".jpg" : "\(base) - page \(i + 1).jpg"
            let url = unique(folder.appendingPathComponent(fileName))
            guard let data = Imaging.jpeg(Imaging.rgb(page.image), quality: 0.9) else {
                throw ScanError("Couldn't compress page \(i + 1).")
            }
            try data.write(to: url, options: .atomic)
            urls.append(url)
        }
        return urls
    }
}
