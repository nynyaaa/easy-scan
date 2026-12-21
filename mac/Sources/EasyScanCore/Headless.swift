// Scanning and saving without a window, used by the command line and the MCP server.
// The JSON it produces matches the Windows version, so AI tools can use either the same way.
import Foundation

public struct ScanRequest {
    public var source: ScanSource = .glass
    public var bothSides = false
    public var mode: ScanMode = .color
    public var pdf = true
    public var folder: String?    // default: the folder chosen in the window, or ~/Documents/Scans
    public var name: String?      // default: "Scan <date and time>"
    public var outPath: String?   // a full file path; overrides folder, name and the format
    public init() {}
}

public struct ScanResult {
    public let files: [URL]
    public let pages: [Page]
    public let dpi: Int
    public let warning: String?
}

public enum Headless {
    public static func scanAndSave(_ r: ScanRequest, completion: @escaping (Result<ScanResult, ScanError>) -> Void) {
        if r.bothSides && r.source != .feeder {
            completion(.failure(ScanError(Messages.duplexNeedsFeeder)))
            return
        }

        let folder: URL
        let name: String?
        var pdf = r.pdf
        if let out = r.outPath, !out.isEmpty {
            let url = URL(fileURLWithPath: (out as NSString).expandingTildeInPath)
            folder = url.deletingLastPathComponent()
            name = url.lastPathComponent
            switch url.pathExtension.lowercased() {
            case "jpg", "jpeg": pdf = false
            case "pdf": pdf = true
            default: break
            }
        } else {
            if let f = r.folder, !f.isEmpty {
                folder = URL(fileURLWithPath: (f as NSString).expandingTildeInPath, isDirectory: true)
            } else {
                folder = Settings.saveFolder()
            }
            name = r.name
        }

        ScannerController.shared.scan(source: r.source, bothSides: r.bothSides, mode: r.mode, onPage: { _ in }) { result in
            switch result {
            case .failure(let error):
                completion(.failure(error))
            case .success(let outcome):
                do {
                    let files = try Files.save(outcome.pages, asPDF: pdf, folder: folder, name: name)
                    completion(.success(ScanResult(files: files, pages: outcome.pages,
                                                   dpi: outcome.pages.first?.dpi ?? 0, warning: outcome.warning)))
                } catch {
                    completion(.failure(ScanError("The scan worked, but saving failed: \(error.localizedDescription)")))
                }
            }
        }
    }

    public static func resultJSON(_ r: ScanResult) -> [String: Any] {
        var d: [String: Any] = ["ok": true, "pages": r.pages.count, "dpi": r.dpi, "files": r.files.map { $0.path }]
        if let warning = r.warning { d["warning"] = warning }
        return d
    }

    public static func statusJSON(_ result: Result<ScannerInfo, ScanError>) -> [String: Any] {
        var d: [String: Any] = ["default_save_folder": Settings.saveFolder().path]
        switch result {
        case .success(let info):
            d["ok"] = true
            d["scanner"] = info.name
            d["has_glass"] = info.hasGlass
            d["has_document_feeder"] = info.hasFeeder
            d["can_scan_both_sides"] = info.canScanBothSides
        case .failure(let error):
            d["ok"] = false
            d["error"] = error.message
        }
        return d
    }

    public static func errorJSON(_ message: String) -> [String: Any] {
        ["ok": false, "error": message]
    }

    public static func parseSource(_ v: String?) throws -> ScanSource {
        switch (v ?? "glass").lowercased() {
        case "glass", "flatbed": return .glass
        case "feeder", "adf": return .feeder
        default: throw ScanError("source must be 'glass' or 'feeder'")
        }
    }

    public static func parseMode(_ v: String?) throws -> ScanMode {
        switch (v ?? "color").lowercased() {
        case "color", "colour", "photo": return .color
        case "bw", "gray", "grey", "grayscale": return .gray
        default: throw ScanError("mode must be 'color' or 'bw'")
        }
    }

    public static func parseFormat(_ v: String?) throws -> Bool {
        switch (v ?? "pdf").lowercased() {
        case "pdf": return true
        case "jpg", "jpeg": return false
        default: throw ScanError("format must be 'pdf' or 'jpg'")
        }
    }
}

public enum JSON {
    /// One line of JSON, slashes not escaped.
    public static func text(_ object: Any) -> String {
        guard JSONSerialization.isValidJSONObject(object),
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.withoutEscapingSlashes, .sortedKeys]),
              let s = String(data: data, encoding: .utf8) else { return "{}" }
        return s
    }
}
