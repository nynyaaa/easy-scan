// Scanner discovery, glass (flatbed) scanning and friendly error messages.
// Glass scans use the Windows Image Acquisition (WIA) scripting API; feeder scans are in FeederScan.cs.
using System;
using System.Collections.Generic;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;

namespace EasyScan
{
    static class Scanner
    {
        // WIA property IDs and values used below.
        const int PropName = 7;
        const int PropModel = 38916;
        const int PropHandlingCaps = 3086;    // flags: 1 feeder, 2 glass, 4 duplex
        const int PropHandlingSelect = 3088;
        const int PropPages = 3096;
        const int PropBedWidth = 3074;        // 1/1000 inch
        const int PropBedHeight = 3075;
        const int PropIntent = 6146;          // 1 color, 2 grayscale
        const int PropDpiX = 6147, PropDpiY = 6148;
        const int PropLeft = 6149, PropTop = 6150, PropWidth = 6151, PropHeight = 6152; // pixels
        const int PropFormat = 4106;
        const int Glass = 2;
        const int Dpi = 300;
        const string FormatJpeg = "{B96B3CAE-0728-11D3-9D7B-0000F81EF32E}";
        const string FormatBmp = "{B96B3CAB-0728-11D3-9D7B-0000F81EF32E}";

        // Scans one page from the glass, or every page in the feeder. Calls onPage for each page.
        public static int Scan(bool feeder, bool duplex, ScanMode mode, Action<Bitmap, float> onPage)
        {
            if (feeder) return FeederScan.Run(duplex, mode, onPage);
            return ScanGlass(mode, onPage);
        }

        public static string FindScannerName()
        {
            dynamic info = FindDevice();
            return info == null ? null : Convert.ToString(GetProp(info.Properties, PropName));
        }

        // Name and abilities of the first scanner, or null if there is none.
        public static Dictionary<string, object> Describe()
        {
            dynamic info = FindDevice();
            if (info == null) return null;
            var d = new Dictionary<string, object>();
            d["scanner"] = Convert.ToString(GetProp(info.Properties, PropName));
            dynamic dev = info.Connect();
            object model = GetProp(dev.Properties, PropModel);
            if (model != null) d["model"] = Convert.ToString(model);
            object caps = GetProp(dev.Properties, PropHandlingCaps);
            int c = caps != null ? Convert.ToInt32(caps) : Glass;
            d["has_glass"] = (c & 2) != 0;
            d["has_document_feeder"] = (c & 1) != 0;
            d["can_scan_both_sides"] = (c & 4) != 0;
            return d;
        }

        static int ScanGlass(ScanMode mode, Action<Bitmap, float> onPage)
        {
            dynamic info = FindDevice();
            if (info == null) throw new ScanException("No scanner found. Make sure the printer is turned on and connected.", null);
            dynamic dev = info.Connect();
            SetProp(dev.Properties, PropHandlingSelect, Glass);
            SetProp(dev.Properties, PropPages, 1);

            dynamic item = dev.Items[1];
            SetProp(item.Properties, PropIntent, mode == ScanMode.Grayscale ? 2 : 1); // set first: it resets the others
            SetProp(item.Properties, PropDpiX, Dpi);
            SetProp(item.Properties, PropDpiY, Dpi);

            // Scan the whole glass.
            object bw = GetProp(dev.Properties, PropBedWidth), bh = GetProp(dev.Properties, PropBedHeight);
            int wThou = bw != null ? Convert.ToInt32(bw) : 8500, hThou = bh != null ? Convert.ToInt32(bh) : 11690;
            SetProp(item.Properties, PropLeft, 0);
            SetProp(item.Properties, PropTop, 0);
            SetProp(item.Properties, PropWidth, wThou * Dpi / 1000);
            SetProp(item.Properties, PropHeight, hThou * Dpi / 1000);

            string format = SetProp(item.Properties, PropFormat, FormatJpeg) ? FormatJpeg : FormatBmp;

            dynamic img;
            try
            {
                Log.Write("glass scan");
                img = item.Transfer(format);
            }
            catch (Exception ex)
            {
                uint code = ErrorCode(ex);
                Log.Write("  failed 0x" + code.ToString("X8"));
                throw new ScanException(FriendlyError(code, false), ex);
            }

            string tmp = Path.Combine(Path.GetTempPath(), "easyscan_" + Guid.NewGuid().ToString("N") + ".img");
            try
            {
                img.SaveFile(tmp);
                onPage(Imaging.LoadPage(File.ReadAllBytes(tmp), Dpi), Dpi);
            }
            finally
            {
                img = null; item = null; dev = null; info = null;
                try { File.Delete(tmp); } catch { }
                ReleaseCom();
            }
            return 1;
        }

        static dynamic FindDevice()
        {
            dynamic dm = Activator.CreateInstance(Type.GetTypeFromProgID("WIA.DeviceManager"));
            foreach (dynamic d in dm.DeviceInfos) { if ((int)d.Type == 1) return d; } // 1 = scanner
            return null;
        }

        static object GetProp(dynamic props, int id)
        {
            foreach (dynamic p in props) if ((int)p.PropertyID == id) return p.Value;
            return null;
        }

        static bool SetProp(dynamic props, int id, object value)
        {
            foreach (dynamic p in props)
            {
                if ((int)p.PropertyID == id)
                {
                    try { p.Value = value; return true; } catch { return false; }
                }
            }
            return false;
        }

        // Releases the scanner connection objects now, so the scanner sees the job as finished right away.
        static void ReleaseCom()
        {
            GC.Collect();
            GC.WaitForPendingFinalizers();
            GC.Collect();
            GC.WaitForPendingFinalizers();
        }

        public static uint ErrorCode(Exception ex)
        {
            var com = ex as COMException;
            return com != null ? unchecked((uint)com.ErrorCode) : unchecked((uint)ex.HResult);
        }

        public static string FriendlyError(uint code, bool feeder)
        {
            switch (code)
            {
                case 0x80210003: return feeder ? "There's no paper in the document feeder. Load your pages face up and try again." : "The scanner reports it has no paper.";
                case 0x80210002: return "Paper jam. Clear the jam in the scanner and try again.";
                case 0x80210006: return "The scanner is busy. Wait a moment and try again.";
                case 0x80210005: return "The scanner is offline. Make sure the printer is turned on and connected to the network.";
                case 0x8021000A: return "The scanner is warming up. Try again in a few seconds.";
                case 0x80210016: return "The scanner lid or cover is open. Close it and try again.";
                case 0x80210064: return "Scanning was cancelled.";
                case 0x80210015: return "The scanner couldn't be reached. Make sure the printer is on and connected.";
                case 0x80004005:
                    // Some network scanners answer a feeder scan with no paper this way.
                    if (feeder) return "The scanner didn't start. Check that your pages are loaded face up in the document feeder, then try again.";
                    goto default;
                default: return "The scan didn't work (error 0x" + code.ToString("X8") + "). Make sure the printer is on and try again.";
            }
        }
    }
}
