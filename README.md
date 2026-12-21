# Easy Scan

A simple scanning app for Windows, plus a command line and an MCP server so AI assistants (Claude, Codex, Cursor, …) can scan too.

Easy Scan was built as a replacement for heavyweight vendor scanning apps. It talks to any scanner Windows already knows about, so no vendor software is needed, only the driver. It was developed and tested with an HP Color LaserJet MFP M477fdn connected over the network.

![Easy Scan window](docs/screenshot.png)

- **One big Scan button.** Choose the glass (one page) or the document feeder (every page, optionally both sides), and color or black & white.
- **Multi-page documents.** Each scan adds pages. You can rotate or remove pages, then save everything as one PDF or as JPG pictures.
- **No installer and no dependencies.** It's built with the C# compiler that ships with Windows.

**macOS:** a separate Mac version, with the same window, command line and MCP tools, is in [`mac/`](mac/README.md). It was tested on macOS 26 with the same HP printer.

## Build

Requires Windows 10 or 11.

```powershell
powershell -ExecutionPolicy Bypass -File build.ps1
```

This creates:

| File | What it is |
|---|---|
| `bin\EasyScan.exe` | The app window |
| `bin\EasyScanCLI.exe` | The command line and MCP server |

Copy both files to `C:\Program Files\Easy Scan` (or any folder) and make a desktop shortcut to `EasyScan.exe`. A folder only admins can write to, like Program Files, is best: programs running as you, AI tools included, then can't change what gets run. The window remembers its settings in `%APPDATA%\Easy Scan\EasyScan.settings`. Scans are saved to `Documents\Scans` unless you choose another folder.

## Command line

```
EasyScanCLI.exe status
EasyScanCLI.exe scan [--source glass|feeder] [--both-sides] [--mode color|bw]
                     [--format pdf|jpg] [--name "File name"] [--folder "C:\path"] [--out "C:\path\file.pdf"]
```

Each command prints one line of JSON, and the exit code is 0 on success and 1 on failure:

```json
{"ok":true,"pages":3,"dpi":300,"files":["C:\\Users\\you\\Documents\\Scans\\Lease.pdf"]}
{"ok":false,"error":"There's no paper in the document feeder. Load your pages face up and try again."}
```

## MCP server (for AI assistants)

`EasyScanCLI.exe mcp` runs an MCP server over stdio.

**Claude Code:**

```powershell
claude mcp add --scope user easy-scan -- "C:\Program Files\Easy Scan\EasyScanCLI.exe" mcp
```

**Codex** (`~/.codex/config.toml`):

```toml
[mcp_servers.easy-scan]
command = 'C:\Program Files\Easy Scan\EasyScanCLI.exe'
args = ["mcp"]
```

**Apps with a JSON MCP config** (Claude Desktop, Cursor, …):

```json
{
  "mcpServers": {
    "easy-scan": { "command": "C:\\Program Files\\Easy Scan\\EasyScanCLI.exe", "args": ["mcp"] }
  }
}
```

### Tools

| Tool | What it does |
|---|---|
| `scanner_status` | Checks that the scanner is reachable and what it supports. Also gives the default save folder. |
| `scan_document` | Scans and saves. Returns the saved file path(s) and a preview image of each page (up to 5) so the assistant can read the document. |

`scan_document` arguments (all optional):

| Argument | Values | Default |
|---|---|---|
| `source` | `glass` (one page) or `feeder` (every page in the feeder) | `glass` |
| `both_sides` | `true` / `false`, feeder only | `false` |
| `mode` | `color` or `bw` (grayscale) | `color` |
| `format` | `pdf` (one file) or `jpg` (one picture per page) | `pdf` |
| `filename` | File name without extension | `Scan <date and time>` |
| `folder` | Where to save | `Documents\Scans` |
| `include_preview` | Return page previews | `true` |

Someone has to put the paper in the scanner first. The server tells the assistant to ask the user if it isn't sure the paper is ready.

## How it works

| Source file | What it does |
|---|---|
| `src/Scanner.cs` | Glass scans through the WIA scripting API, plus scanner discovery and friendly error messages |
| `src/FeederScan.cs` | Feeder scans through `Windows.Devices.Scanners`, the API the Windows Scan app uses |
| `src/PdfWriter.cs` | A small PDF writer: one JPEG image per page |
| `src/MainForm.cs` | The window |
| `src/Cli.cs`, `src/McpServer.cs` | The command line and the MCP server |
| `src/Common.cs` | Shared helpers: settings, file names, images |

**Why two scanner APIs?** With network (WSD) scanners, the WIA scripting API only scans one page per job: it rejects "all pages". Many document feeders pick up the next sheet while scanning the current one. Ending the job after each page leaves a half-fed sheet, so the printer reports a feeder error and pushes that sheet out unscanned. `Windows.Devices.Scanners` scans the whole stack in one job.

**Troubleshooting:** set the `EASYSCAN_LOG` environment variable to a file path to record every scanner step to that file.

## License

[MIT](LICENSE)
