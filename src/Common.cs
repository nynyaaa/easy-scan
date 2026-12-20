// Types and helpers shared by the window (EasyScan.exe) and the command line / MCP server (EasyScanCLI.exe).
using System;
using System.Drawing;
using System.Drawing.Imaging;
using System.IO;

namespace EasyScan
{
    // One scanned page.
    class Page
    {
        public Bitmap Image;
        public Bitmap Thumb { get; set; } // only used by the window
        public float Dpi;
    }

    enum ScanMode { Color, Grayscale }

    // A scan problem with a message meant for people.
    class ScanException : ApplicationException
    {
        public ScanException(string message, Exception inner) : base(message, inner) { }
    }

    static class Log
    {
        // Set the EASYSCAN_LOG environment variable to a file path to record what the scanner does.
        public static void Write(string s)
        {
            string path = Environment.GetEnvironmentVariable("EASYSCAN_LOG");
            if (string.IsNullOrEmpty(path)) return;
            try { File.AppendAllText(path, DateTime.Now.ToString("HH:mm:ss.fff") + " " + s + Environment.NewLine); } catch { }
        }
    }

    // Settings saved by the window in %APPDATA%\Easy Scan\EasyScan.settings, and read by the command line too.
    // (Not next to the program, so it can live in a folder only admins can write to, like Program Files.)
    static class Settings
    {
        public static string FilePath
        {
            get
            {
                string dir = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Easy Scan");
                return Path.Combine(dir, "EasyScan.settings");
            }
        }

        public static string DefaultFolder
        {
            get { return Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments), "Scans"); }
        }

        // The folder chosen in the window, or Documents\Scans.
        public static string SaveFolder()
        {
            string v = Read("folder");
            return string.IsNullOrEmpty(v) ? DefaultFolder : v;
        }

        public static string Read(string key)
        {
            try
            {
                if (!File.Exists(FilePath)) return null;
                foreach (string line in File.ReadAllLines(FilePath))
                    if (line.StartsWith(key + "=")) return line.Substring(key.Length + 1);
            }
            catch { }
            return null;
        }
    }

    static class Files
    {
        // path, or "name (2).ext", "name (3).ext", ... if it already exists.
        public static string Unique(string path)
        {
            if (!File.Exists(path)) return path;
            string dir = Path.GetDirectoryName(path), stem = Path.GetFileNameWithoutExtension(path), ext = Path.GetExtension(path);
            for (int i = 2; ; i++)
            {
                string p = Path.Combine(dir, stem + " (" + i + ")" + ext);
                if (!File.Exists(p)) return p;
            }
        }

        // A file name without characters Windows doesn't allow and without a .pdf/.jpg ending.
        public static string CleanName(string name)
        {
            if (name == null) return "";
            foreach (char c in Path.GetInvalidFileNameChars()) name = name.Replace(c.ToString(), "");
            name = name.Trim();
            foreach (string ext in new[] { ".pdf", ".jpg", ".jpeg" })
                if (name.EndsWith(ext, StringComparison.OrdinalIgnoreCase)) name = name.Substring(0, name.Length - ext.Length);
            return name;
        }

        public static string DefaultName()
        {
            return "Scan " + DateTime.Now.ToString("yyyy-MM-dd 'at' h.mm.ss tt");
        }
    }

    static class Imaging
    {
        // Decodes a scanned image file into a plain 24-bit bitmap with the given resolution.
        public static Bitmap LoadPage(byte[] bytes, float dpi)
        {
            Bitmap bmp;
            using (var ms = new MemoryStream(bytes))
            using (var src = new Bitmap(ms))
            {
                bmp = new Bitmap(src.Width, src.Height, PixelFormat.Format24bppRgb);
                using (var g = Graphics.FromImage(bmp))
                {
                    g.Clear(Color.White);
                    g.DrawImage(src, 0, 0, src.Width, src.Height);
                }
            }
            bmp.SetResolution(dpi, dpi);
            return bmp;
        }

        public static byte[] Jpeg(Bitmap bmp, long quality)
        {
            ImageCodecInfo codec = null;
            foreach (var c in ImageCodecInfo.GetImageEncoders()) if (c.MimeType == "image/jpeg") codec = c;
            using (var ps = new EncoderParameters(1))
            using (var ms = new MemoryStream())
            {
                ps.Param[0] = new EncoderParameter(Encoder.Quality, quality);
                bmp.Save(ms, codec, ps);
                return ms.ToArray();
            }
        }

        // A smaller copy that fits in maxW x maxH.
        public static Bitmap Shrink(Bitmap src, int maxW, int maxH)
        {
            double s = Math.Min(1.0, Math.Min((double)maxW / src.Width, (double)maxH / src.Height));
            int w = Math.Max(1, (int)(src.Width * s)), h = Math.Max(1, (int)(src.Height * s));
            var t = new Bitmap(w, h);
            using (var g = Graphics.FromImage(t))
            {
                g.InterpolationMode = System.Drawing.Drawing2D.InterpolationMode.HighQualityBicubic;
                g.DrawImage(src, 0, 0, w, h);
            }
            return t;
        }
    }
}
