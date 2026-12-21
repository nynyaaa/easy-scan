// easyscan: Easy Scan for scripts and AI tools. Same commands and JSON as the Windows EasyScanCLI.exe.
//   easyscan status          prints JSON about the scanner
//   easyscan scan [options]  scans, saves, prints JSON with the saved file paths
//   easyscan mcp             runs as an MCP server over stdio (see McpServer.swift)
import Foundation
import EasyScanCore

let usage = """
Easy Scan command line: scan with your Mac's scanner.

  easyscan status
      Prints JSON describing the scanner.

  easyscan scan [--source glass|feeder] [--both-sides] [--mode color|bw]
                [--format pdf|jpg] [--name "File name"] [--folder "/path"] [--out "/path/file.pdf"]
      Scans and saves. Prints JSON: {"ok":true,"pages":1,"dpi":300,"files":["..."]}
      On failure prints {"ok":false,"error":"..."} and exits with code 1.
      Defaults: glass, color, pdf, saved to ~/Documents/Scans (or the folder chosen in Easy Scan).
      --source feeder scans every page in the document feeder.

  easyscan mcp
      Runs as an MCP server over stdio (tools: scanner_status, scan_document).

"""

func emit(_ object: [String: Any]) {
    print(JSON.text(object))
    fflush(stdout)
}

func parseScanArgs(_ args: [String]) throws -> ScanRequest {
    var r = ScanRequest()
    var i = 0
    func value() throws -> String {
        guard i + 1 < args.count else { throw ScanError("Missing value after \(args[i])") }
        i += 1
        return args[i]
    }
    while i < args.count {
        switch args[i].lowercased() {
        case "--source": r.source = try Headless.parseSource(value())
        case "--both-sides", "--duplex": r.bothSides = true
        case "--mode": r.mode = try Headless.parseMode(value())
        case "--format": r.pdf = try Headless.parseFormat(value())
        case "--name": r.name = try value()
        case "--folder": r.folder = try value()
        case "--out": r.outPath = try value()
        default: throw ScanError("Unknown option: \(args[i])")
        }
        i += 1
    }
    return r
}

let args = Array(CommandLine.arguments.dropFirst())
switch args.first?.lowercased() ?? "" {
case "mcp":
    McpServer().run()

case "status":
    ScannerController.shared.status { result in
        let json = Headless.statusJSON(result)
        emit(json)
        exit((json["ok"] as? Bool) == true ? 0 : 1)
    }
    runMainLoopForever()

case "scan":
    do {
        let request = try parseScanArgs(Array(args.dropFirst()))
        Headless.scanAndSave(request) { result in
            switch result {
            case .success(let r):
                emit(Headless.resultJSON(r))
                exit(0)
            case .failure(let error):
                emit(Headless.errorJSON(error.message))
                exit(1)
            }
        }
        runMainLoopForever()
    } catch {
        emit(Headless.errorJSON(error.localizedDescription))
        exit(1)
    }

case "", "help", "--help", "-h":
    print(usage, terminator: "")
    exit(0)

default:
    print(usage, terminator: "")
    exit(1)
}
