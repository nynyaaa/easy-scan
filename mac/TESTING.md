# Testing the Mac version

This code was written on Windows and has never been compiled or run on a Mac. These are the checks to do the first time. The easiest way is to open this repo in **Claude Code on the Mac** and ask it to go through this list: it can fix build errors and read the log.

Keep a few sheets of paper next to the printer.

## 1. Build

```bash
cd mac
./build.sh
```

- [ ] It builds with no errors.

If it fails, the most likely spots are ImageCaptureCore names that were written from memory, all in `Sources/EasyScanCore/Scanner.swift`:

- `ICDeviceTypeMask(rawValue:)!`
- `requestSelect(_:)`
- `.typeUSLetter`
- `.RGB` / `.gray`
- `.depth8Bits`

## 2. Command line

For each step, note what the command printed.

```bash
export EASYSCAN_LOG=~/easyscan.log
dist/easyscan status
```

- [ ] `status` finds the HP and reports `has_glass`, `has_document_feeder` and `can_scan_both_sides` as true.

Put one page face down on the glass:

```bash
dist/easyscan scan --name "Mac test glass"
```

- [ ] `scan` saves a 1-page PDF in `~/Documents/Scans`, and the page looks right: not cut off or rotated.

Put 3 or more pages face up in the feeder:

```bash
dist/easyscan scan --source feeder --name "Mac test feeder"
```

- [ ] Every page comes through, in order, and the printer shows **no feeder error**. This is the most important check.

Put 2 two-sided pages in the feeder:

```bash
dist/easyscan scan --source feeder --both-sides --name "Mac test duplex"
```

- [ ] The PDF has 4 pages in order.

Run these and check the results:

- [ ] `scan --mode bw --format jpg` saves gray JPGs.
- [ ] `scan --source feeder` with an empty feeder prints the "No pages were scanned…" message and exits with code 1.
- [ ] `scan --both-sides` without `--source feeder` prints an error.

## 3. Window

Open `dist/Easy Scan.app` and check:

- [ ] The scanner's name shows at the top.
- [ ] Glass scan: the page shows up as a thumbnail.
- [ ] Feeder scan: thumbnails appear one by one as pages come in.
- [ ] Rotate, Remove and Start over work on the selected page.
- [ ] Save as PDF and Save as pictures work, and "Show in Finder" selects the files.
- [ ] Change… picks another folder. After quitting and reopening, the folder, source and colors are remembered.
- [ ] The first save to Documents shows macOS's permission prompt, and saving works after you click Allow.

## 4. AI tools

```bash
claude mcp add easy-scan -s user -- "$(pwd)/dist/easyscan" mcp
```

In a new Claude Code session, check:

- [ ] Asking for the scanner status works.
- [ ] Scanning a page from the glass works, and Claude can see the preview.

## If something goes wrong

`~/easyscan.log` lists every step:

- the scanner found
- the session opened
- the glass or feeder selected
- the resolution and scan area
- each page file
- the end of the scan
