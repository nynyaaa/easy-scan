// A small MCP (Model Context Protocol) server: newline-delimited JSON-RPC 2.0 over stdin/stdout.
// Tools: scanner_status, scan_document. Same tools and arguments as the Windows version.
//
// stdin is read on a background thread; each request is handled on the main thread, because
// ImageCaptureCore calls back there. Requests are handled one at a time, like the Windows version.
import Foundation
import EasyScanCore

/// Keeps the main run loop going (ImageCaptureCore and the main queue need it) until exit() is called.
func runMainLoopForever() -> Never {
    // A timer that never matters, so run() has something to wait on and doesn't return straight away.
    Timer.scheduledTimer(withTimeInterval: 3600, repeats: true) { _ in }
    while true { RunLoop.main.run() }
}

final class McpServer {
    private let defaultProtocolVersion = "2025-06-18"
    private let maxPreviewPages = 5
    private let previewSize = 1400

    func run() -> Never {
        let reader = Thread {
            while let line = readLine(strippingNewline: true) {
                let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty { continue }
                let finished = DispatchSemaphore(value: 0)
                DispatchQueue.main.async { self.handle(trimmed) { finished.signal() } }
                finished.wait()
            }
            exit(0)   // the client closed stdin
        }
        reader.start()
        runMainLoopForever()
    }

    private func handle(_ line: String, done: @escaping () -> Void) {
        guard let data = line.data(using: .utf8),
              let msg = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            send(errorResponse(id: NSNull(), code: -32700, message: "Parse error"))
            done()
            return
        }
        // Notifications and responses need no reply.
        guard let method = msg["method"] as? String, let id = msg["id"], !(id is NSNull) else { done(); return }
        let params = msg["params"] as? [String: Any] ?? [:]

        func reply(_ result: Any) {
            send(["jsonrpc": "2.0", "id": id, "result": result])
            done()
        }

        switch method {
        case "initialize": reply(initialize(params))
        case "ping": reply([String: Any]())
        case "tools/list": reply(listTools())
        case "tools/call": callTool(params) { reply($0) }
        default:
            send(errorResponse(id: id, code: -32601, message: "Method not found: \(method)"))
            done()
        }
    }

    private func initialize(_ p: [String: Any]) -> [String: Any] {
        [
            "protocolVersion": p["protocolVersion"] as? String ?? defaultProtocolVersion,
            "capabilities": ["tools": ["listChanged": false]],
            "serverInfo": ["name": "easy-scan", "version": "1.0.0"],
            "instructions":
                "Scans paper documents with the user's physical scanner. The user must place the paper first: " +
                "face down on the glass for one page, or face up in the document feeder for several pages. " +
                "If you're not sure the paper is ready, ask the user before calling scan_document. " +
                "Scanned files are saved on the user's Mac and their paths are returned.",
        ]
    }

    private func listTools() -> [String: Any] {
        func prop(_ type: String, _ description: String, _ def: Any? = nil, _ options: [String]? = nil) -> [String: Any] {
            var d: [String: Any] = ["type": type, "description": description]
            if let def = def { d["default"] = def }
            if let options = options { d["enum"] = options }
            return d
        }
        let scanProps: [String: Any] = [
            "source": prop("string", "'glass' scans one page from the flatbed glass. 'feeder' scans every page loaded in the document feeder.", "glass", ["glass", "feeder"]),
            "both_sides": prop("boolean", "Scan both sides of each page. Only with source 'feeder'.", false),
            "mode": prop("string", "'color' or 'bw' (grayscale).", "color", ["color", "bw"]),
            "format": prop("string", "'pdf' saves one PDF with all pages. 'jpg' saves one picture per page.", "pdf", ["pdf", "jpg"]),
            "filename": prop("string", "File name without extension, e.g. 'Electric bill December'. Defaults to 'Scan <date and time>'."),
            "folder": prop("string", "Folder to save in. Defaults to the user's ~/Documents/Scans folder."),
            "include_preview": prop("boolean", "Return a preview image of each scanned page (up to \(maxPreviewPages)) so you can read or check it.", true),
        ]
        let status: [String: Any] = [
            "name": "scanner_status",
            "description": "Check that the scanner is reachable, and see what it supports (document feeder, two-sided) and where scans are saved by default.",
            "inputSchema": ["type": "object", "properties": [String: Any]()],
            "annotations": ["readOnlyHint": true, "destructiveHint": false, "openWorldHint": false],
        ]
        let scan: [String: Any] = [
            "name": "scan_document",
            "description": "Scan paper with the user's physical scanner and save it as a PDF or JPG on their Mac. Returns the saved file path(s) and, by default, preview images of the pages. " +
                "The paper must already be in place (face down on the glass, or face up in the feeder); confirm with the user if unsure. Takes about 5-10 seconds per page.",
            "inputSchema": ["type": "object", "properties": scanProps],
            "annotations": ["readOnlyHint": false, "destructiveHint": false, "openWorldHint": false],
        ]
        return ["tools": [status, scan]]
    }

    private func callTool(_ p: [String: Any], completion: @escaping ([String: Any]) -> Void) {
        let name = p["name"] as? String ?? ""
        let args = p["arguments"] as? [String: Any] ?? [:]
        func finish(_ content: [[String: Any]], isError: Bool) {
            completion(["content": content, "isError": isError])
        }

        switch name {
        case "scanner_status":
            ScannerController.shared.status { result in
                let json = Headless.statusJSON(result)
                finish([self.text(JSON.text(json))], isError: (json["ok"] as? Bool) != true)
            }

        case "scan_document":
            do {
                var r = ScanRequest()
                r.source = try Headless.parseSource(string(args["source"]))
                r.bothSides = bool(args["both_sides"], default: false)
                r.mode = try Headless.parseMode(string(args["mode"]))
                r.pdf = try Headless.parseFormat(string(args["format"]))
                r.name = string(args["filename"])
                r.folder = string(args["folder"])
                let wantPreview = bool(args["include_preview"], default: true)

                Headless.scanAndSave(r) { result in
                    switch result {
                    case .failure(let error):
                        finish([self.text(error.message)], isError: true)
                    case .success(let scan):
                        var content = [self.text(JSON.text(Headless.resultJSON(scan)))]
                        if wantPreview {
                            for page in scan.pages.prefix(self.maxPreviewPages) {
                                let small = Imaging.scaled(page.image, maxSide: self.previewSize)
                                if let jpg = Imaging.jpeg(Imaging.rgb(small), quality: 0.75) {
                                    content.append(["type": "image", "mimeType": "image/jpeg", "data": jpg.base64EncodedString()])
                                }
                            }
                        }
                        finish(content, isError: false)
                    }
                }
            } catch {
                finish([text(error.localizedDescription)], isError: true)
            }

        default:
            finish([text("Unknown tool: \(name)")], isError: true)
        }
    }

    // MARK: - Small helpers

    private func send(_ object: [String: Any]) {
        print(JSON.text(object))
        fflush(stdout)
    }

    private func errorResponse(id: Any, code: Int, message: String) -> [String: Any] {
        ["jsonrpc": "2.0", "id": id, "error": ["code": code, "message": message]]
    }

    private func text(_ s: String) -> [String: Any] { ["type": "text", "text": s] }

    private func string(_ v: Any?) -> String? {
        guard let v = v, !(v is NSNull) else { return nil }
        return v as? String ?? "\(v)"
    }

    private func bool(_ v: Any?, default def: Bool) -> Bool {
        if let s = v as? String { return s.lowercased() == "true" }
        if let b = v as? Bool { return b }
        return def
    }
}
