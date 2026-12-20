# Builds Easy Scan with the C# compiler that ships with Windows (.NET Framework 4.x). No SDK needed.
#   bin\EasyScan.exe     the window
#   bin\EasyScanCLI.exe  command line and MCP server
$ErrorActionPreference = 'Stop'
$root = Split-Path -Parent $MyInvocation.MyCommand.Path
$src = Join-Path $root 'src'
$bin = Join-Path $root 'bin'
New-Item -ItemType Directory -Force $bin | Out-Null

# Draw the app icon (a page coming out of a scanner) and save it as a PNG-based .ico.
Add-Type -AssemblyName System.Drawing
function New-RoundRect($x, $y, $w, $h, $r) {
    $p = New-Object System.Drawing.Drawing2D.GraphicsPath
    $p.AddArc($x, $y, $r, $r, 180, 90); $p.AddArc($x + $w - $r, $y, $r, $r, 270, 90)
    $p.AddArc($x + $w - $r, $y + $h - $r, $r, $r, 0, 90); $p.AddArc($x, $y + $h - $r, $r, $r, 90, 90)
    $p.CloseFigure(); $p
}
$bmp = New-Object System.Drawing.Bitmap 256, 256
$g = [System.Drawing.Graphics]::FromImage($bmp)
$g.SmoothingMode = 'AntiAlias'
$g.Clear([System.Drawing.Color]::Transparent)
$g.FillPath([System.Drawing.Brushes]::White, (New-RoundRect 64 20 128 150 16))
$g.DrawPath((New-Object System.Drawing.Pen ([System.Drawing.Color]::FromArgb(160, 160, 160)), 6), (New-RoundRect 64 20 128 150 16))
foreach ($y in 56, 84, 112) { $g.FillRectangle((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(190, 190, 190))), 88, $y, 80, 10) }
$g.FillPath((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(0, 103, 192))), (New-RoundRect 16 130 224 106 28))
$g.FillRectangle((New-Object System.Drawing.SolidBrush ([System.Drawing.Color]::FromArgb(120, 220, 255))), 44, 168, 168, 12)
$g.Dispose()
$png = New-Object System.IO.MemoryStream
$bmp.Save($png, [System.Drawing.Imaging.ImageFormat]::Png)
$bytes = $png.ToArray()
$ico = New-Object System.IO.MemoryStream
$w = New-Object System.IO.BinaryWriter $ico
$w.Write([uint16]0); $w.Write([uint16]1); $w.Write([uint16]1)               # header: icon, 1 image
$w.Write([byte]0); $w.Write([byte]0); $w.Write([byte]0); $w.Write([byte]0)   # 256x256, no palette
$w.Write([uint16]1); $w.Write([uint16]32); $w.Write([uint32]$bytes.Length); $w.Write([uint32]22)
$w.Write($bytes); $w.Flush()
$iconPath = Join-Path $bin 'EasyScan.ico'
[System.IO.File]::WriteAllBytes($iconPath, $ico.ToArray())

$fw = Join-Path $env:WINDIR 'Microsoft.NET\Framework64\v4.0.30319'
$wm = Join-Path $env:WINDIR 'System32\WinMetadata'
$csc = Join-Path $fw 'csc.exe'
$refs = @(
    '/r:System.Windows.Forms.dll', '/r:System.Drawing.dll', '/r:Microsoft.CSharp.dll', '/r:System.Core.dll',
    # Windows' newer scanner API (Windows.Devices.Scanners), used for the document feeder
    "/r:$fw\System.Runtime.dll", "/r:$fw\System.Threading.Tasks.dll", "/r:$fw\System.Runtime.InteropServices.WindowsRuntime.dll",
    "/r:$wm\Windows.Foundation.winmd", "/r:$wm\Windows.Devices.winmd", "/r:$wm\Windows.Storage.winmd", "/r:$wm\Windows.Graphics.winmd"
)
$shared = 'Common.cs', 'Scanner.cs', 'FeederScan.cs', 'PdfWriter.cs' | ForEach-Object { Join-Path $src $_ }

& $csc /nologo /target:winexe /optimize+ /main:EasyScan.Program "/out:$bin\EasyScan.exe" "/win32icon:$iconPath" `
    $refs $shared (Join-Path $src 'MainForm.cs')
if ($LASTEXITCODE -ne 0) { throw 'Build failed: EasyScan.exe' }

& $csc /nologo /target:exe /optimize+ /main:EasyScan.CliProgram "/out:$bin\EasyScanCLI.exe" "/win32icon:$iconPath" `
    $refs /r:System.Web.Extensions.dll $shared (Join-Path $src 'Cli.cs') (Join-Path $src 'McpServer.cs')
if ($LASTEXITCODE -ne 0) { throw 'Build failed: EasyScanCLI.exe' }

"Built bin\EasyScan.exe and bin\EasyScanCLI.exe"
