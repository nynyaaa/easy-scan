// Document feeder scanning through Windows' newer scanner API (Windows.Devices.Scanners, the API the
// Windows Scan app uses). It scans the whole stack in ONE job.
//
// Why not WIA like the glass? With network (WSD) scanners the WIA scripting API only does one page
// per job (it rejects "all pages"). Many feeders pick up the next sheet while scanning the current one,
// so ending the job after each page leaves a half-fed sheet: the printer reports a feeder error and
// pushes that sheet out unscanned.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Threading;
using Windows.Devices.Enumeration;
using Windows.Devices.Scanners;
using Windows.Foundation;
using Windows.Graphics.Printing;
using Windows.Storage;

namespace EasyScan
{
    static class FeederScan
    {
        const float WantedDpi = 300;

        public static int Run(bool duplex, ScanMode mode, Action<Bitmap, float> onPage)
        {
            string dir = Path.Combine(Path.GetTempPath(), "easyscan_" + Guid.NewGuid().ToString("N"));
            Directory.CreateDirectory(dir);
            try
            {
                List<string> files = null;
                float dpi = WantedDpi;
                Exception error = null;

                // Run the scan on a multithreaded-apartment thread and wait for it.
                var t = new Thread(() =>
                {
                    try { files = ScanToFolder(duplex, mode, dir, out dpi); }
                    catch (Exception ex) { error = ex; }
                });
                t.SetApartmentState(ApartmentState.MTA);
                t.IsBackground = true;
                t.Start();
                t.Join();

                if (error is ScanException) throw error;
                if (error != null)
                {
                    uint code = Scanner.ErrorCode(error);
                    Log.Write("feeder scan failed: 0x" + code.ToString("X8") + " " + error.Message);
                    throw new ScanException(Scanner.FriendlyError(code, true), error);
                }
                if (files.Count == 0)
                    throw new ScanException(Scanner.FriendlyError(0x80210003, true), null);

                foreach (string f in files) onPage(Imaging.LoadPage(File.ReadAllBytes(f), dpi), dpi);
                return files.Count;
            }
            finally
            {
                try { Directory.Delete(dir, true); } catch { }
            }
        }

        static List<string> ScanToFolder(bool duplex, ScanMode mode, string dir, out float dpi)
        {
            ImageScanner scanner = null;
            foreach (DeviceInformation d in Wait(DeviceInformation.FindAllAsync(ImageScanner.GetDeviceSelector())))
            {
                var s = Wait(ImageScanner.FromIdAsync(d.Id));
                if (s != null && s.IsScanSourceSupported(ImageScannerScanSource.Feeder)) { scanner = s; break; }
            }
            if (scanner == null)
                throw new ScanException("No scanner with a document feeder was found. Make sure the printer is turned on and connected, or use the glass.", null);

            ImageScannerFeederConfiguration f = scanner.FeederConfiguration;
            f.ColorMode = mode == ScanMode.Grayscale ? ImageScannerColorMode.Grayscale : ImageScannerColorMode.Color;

            float want = Math.Min(WantedDpi, f.MaxResolution.DpiX);
            var res = new ImageScannerResolution();
            res.DpiX = want; res.DpiY = want;
            f.DesiredResolution = res;

            if (f.IsFormatSupported(ImageScannerFormat.Jpeg)) f.Format = ImageScannerFormat.Jpeg;
            else if (f.IsFormatSupported(ImageScannerFormat.Png)) f.Format = ImageScannerFormat.Png;
            else f.Format = ImageScannerFormat.DeviceIndependentBitmap;

            if (f.IsPageSizeSupported(PrintMediaSize.NorthAmericaLetter, PrintOrientation.Portrait))
            {
                f.PageSize = PrintMediaSize.NorthAmericaLetter;
                f.PageOrientation = PrintOrientation.Portrait;
            }
            f.Duplex = duplex && f.CanScanDuplex;
            f.MaxNumberOfPages = 0; // every page in the feeder, in one job

            dpi = f.ActualResolution.DpiX > 0 ? f.ActualResolution.DpiX : want;
            Log.Write("feeder scan: color=" + f.ColorMode + " dpi=" + dpi + " format=" + f.Format + " duplex=" + f.Duplex + " size=" + f.PageSize);

            StorageFolder folder = Wait(StorageFolder.GetFolderFromPathAsync(dir));
            var op = scanner.ScanFilesToFolderAsync(ImageScannerScanSource.Feeder, folder);
            op.Progress = (o, n) => Log.Write("  pages so far: " + n);
            using (var done = new ManualResetEvent(false))
            {
                op.Completed = (o, st) => done.Set();
                done.WaitOne();
            }
            if (op.Status != AsyncStatus.Completed) throw Failure(op.Status, op.ErrorCode);

            var files = new List<string>();
            foreach (StorageFile sf in op.GetResults().ScannedFiles) files.Add(sf.Path);
            Log.Write("feeder scan done: " + files.Count + " page(s)");
            return files;
        }

        // Waits for a Windows API call to finish (without the Windows SDK's AsTask helpers).
        static T Wait<T>(IAsyncOperation<T> op)
        {
            using (var done = new ManualResetEvent(false))
            {
                op.Completed = (o, st) => done.Set();
                done.WaitOne();
            }
            if (op.Status != AsyncStatus.Completed) throw Failure(op.Status, op.ErrorCode);
            return op.GetResults();
        }

        static Exception Failure(AsyncStatus status, Exception err)
        {
            if (status == AsyncStatus.Canceled) return new ScanException("Scanning was cancelled.", null);
            return err ?? new ApplicationException("The scanner reported a problem.");
        }
    }
}
