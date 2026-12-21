# Scanner on this PC: Easy Scan

This PC has an HP Color LaserJet MFP M477fdn scanner, which you can use through **Easy Scan**. When I ask you to scan something, use it.

## How to scan

**First choice: the `easy-scan` MCP tools.** They are already set up for Claude Code in every project.
- `scanner_status`: checks the scanner can be reached and gives the default save folder.
- `scan_document`: scans and saves. It returns the saved file paths and a preview image of each page (up to 5 pages). All arguments are optional:
  - `source`: `glass` (one page, the default) or `feeder` (every page in the document feeder)
  - `both_sides`: `true` / `false`. Only works with `feeder`.
  - `mode`: `color` (default) or `bw`
  - `format`: `pdf` (one file with all pages, the default) or `jpg` (one picture per page)
  - `filename`: name without the extension, e.g. `Electric bill December`
  - `folder`: where to save. Defaults to `C:\Users\YeNi\OneDrive\Documents\Scans`.
  - `include_preview`: `true` / `false`

**If the MCP tools aren't available, use the command line.** It prints one line of JSON and exits with 0 on success or 1 on failure:

```
"C:\Program Files\Easy Scan\EasyScanCLI.exe" status
"C:\Program Files\Easy Scan\EasyScanCLI.exe" scan --source feeder --name "Lease" [--both-sides] [--mode bw] [--format jpg] [--folder "C:\path"]
```

## How to work with me

- **I have to load the paper.** Before scanning, make sure I've said the pages are loaded. Glass takes one page, face down. The feeder takes several pages, face up.
- **Choose the source from what I say:** "pages", "the stack" or "the feeder" means `feeder`; one sheet means `glass`. If it's unclear, ask.
- **Name the file after the document** (e.g. `Car insurance 2027`), not the default timestamp.
- **After scanning, check the previews.** Tell me how many pages came out, and point out any page that looks blank, cut off or upside down.
- **Feeder scans take about 5–10 seconds a page.** Run the whole stack as one scan: never one scan per page. Splitting the stack makes the printer report a feeder error and push sheets out unscanned.
- **Errors:** if the feeder is empty, the tool says so; ask me to load the pages. If the scanner can't be reached, ask me to check the printer is on and awake.
- **Opening or sharing a scan:** I can open it from the saved path. Don't email, upload or delete scans unless I ask.

## Background (only if needed)

- The installed program is in `C:\Program Files\Easy Scan`, and changing files there needs admin rights.
- Settings are in `%APPDATA%\Easy Scan\EasyScan.settings`.
- The source code is at https://github.com/nynyaaa/easy-scan. It builds with `build.ps1`, using the C# compiler that comes with Windows.
- To log every step to a file, set `EASYSCAN_LOG` to a file path.
