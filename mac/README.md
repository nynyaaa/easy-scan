# Easy Scan for macOS

The Mac version of Easy Scan. It works the same way as the Windows version: the same window steps, the same command-line commands and JSON output, and the same MCP tools for AI apps (`scanner_status`, `scan_document`). The code is separate, written in Swift for macOS.

Tested on macOS 26 (Apple silicon) with an HP Color LaserJet MFP M477fdn over the network: glass scans, two-sided feeder stacks, the window, the command line and the MCP tools. [TESTING.md](TESTING.md) lists the checks.

## How it scans

It uses **ImageCaptureCore**, the framework the Mac's own Image Capture app uses. Network scanners that support AirScan (eSCL) work without installing any driver; the HP Color LaserJet MFP M477fdn does. Feeder scans run as **one job for the whole stack**, like the Windows version.

### If the feeder stops partway

If a feeder scan stops with a sheet stuck halfway and no error on the printer, check which driver macOS uses for the scanner. Run a scan with `EASYSCAN_LOG` set (see [Command line](#command-line)); the first line of the log names it:

```
Found scanner: HP Color LaserJet MFP M477fdn, driver /Library/Image Capture/Devices/HP Scanner 3.app
```

An old vendor driver in `/Library/Image Capture/Devices` takes over from Apple's AirScan driver. On the test Mac, HP Scanner 3 (version 4.25) cut feeder jobs off in 2 of 4 tries; Apple's driver scanned 3 stacks of 8 pages with no errors. To switch, move the vendor driver aside (this keeps a copy you can move back), then restart the Mac's scanner service:

```bash
sudo mv "/Library/Image Capture/Devices/HP Scanner 3.app" ~/Documents/HP-Scanner-3-backup.app
killall icdd
```

The log should then say `driver /System/Library/Image Capture/Devices/AirScanScanner.app`.

## Build

You need macOS 12 or later and Xcode, or just Apple's Command Line Tools:

```bash
xcode-select --install        # only if you don't have Xcode or the tools yet
cd mac
./build.sh
```

This makes:

| File | What it is |
|---|---|
| `dist/Easy Scan.app` | The window |
| `dist/easyscan` | The command line and MCP server |
| `dist/EasyScan-Mac.zip` | Both, zipped |

## Install

```bash
cp -R "dist/Easy Scan.app" /Applications/
sudo mkdir -p /usr/local/bin && sudo cp dist/easyscan /usr/local/bin/
```

Without an admin password, put `easyscan` in a folder of your own that's on your `PATH` instead, such as `~/.local/bin`, and use that path in the AI app settings below.

The first time Easy Scan saves to Documents, macOS asks for permission. Click **Allow**.

If you downloaded the zip instead of building it, macOS says it's from an unidentified developer. Right-click the app, choose **Open**, then **Open** again. Avoiding that warning needs an Apple Developer ID ($99 a year) and notarization.

## Settings

Settings are in `~/Library/Application Support/Easy Scan/settings.json`. They are shared by the app and the command line. Scans go to `~/Documents/Scans` unless you choose another folder.

## Command line

```
easyscan status
easyscan scan [--source glass|feeder] [--both-sides] [--mode color|bw]
              [--format pdf|jpg] [--name "File name"] [--folder "/path"] [--out "/path/file.pdf"]
easyscan mcp
```

Each command prints one line of JSON, and exits with 0 on success or 1 on failure:

```
{"dpi":300,"files":["/Users/me/Documents/Scans/Lease.pdf"],"ok":true,"pages":3}
{"error":"No pages were scanned. Check that your pages are loaded face up in the document feeder, then try again.","ok":false}
```

To record every step to a file, set `EASYSCAN_LOG`:

```bash
EASYSCAN_LOG=~/easyscan.log easyscan scan --source feeder
```

## AI apps (MCP)

**Claude Code:**

```bash
claude mcp add easy-scan -s user -- /usr/local/bin/easyscan mcp
```

**Codex** (`~/.codex/config.toml`):

```toml
[mcp_servers.easy-scan]
command = "/usr/local/bin/easyscan"
args = ["mcp"]
```

**Claude Desktop, Cursor and other apps with an MCP JSON config:**

```json
{
  "mcpServers": {
    "easy-scan": { "command": "/usr/local/bin/easyscan", "args": ["mcp"] }
  }
}
```

## Code layout

| Folder | What's in it |
|---|---|
| `Sources/EasyScanCore` | Scanning (`Scanner.swift`), PDF writing, images, settings and file names, and scanning without a window (`Headless.swift`) |
| `Sources/EasyScanApp` | The SwiftUI window |
| `Sources/easyscan` | The command line and the MCP server |
