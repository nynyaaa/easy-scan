// Writes a PDF with one JPEG image per page. Small and dependency-free.
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Text;

namespace EasyScan
{
    static class PdfWriter
    {
        public static void Write(string path, List<Page> pages)
        {
            var offsets = new List<long>();
            using (var fs = new FileStream(path, FileMode.Create, FileAccess.Write))
            {
                Action<string> w = s => { var b = Encoding.ASCII.GetBytes(s); fs.Write(b, 0, b.Length); };
                Action beginObj = () => offsets.Add(fs.Position);

                w("%PDF-1.4\n");
                fs.Write(new byte[] { (byte)'%', 0xE2, 0xE3, 0xCF, 0xD3, (byte)'\n' }, 0, 6); // marks the file as binary
                int n = pages.Count;
                // object numbers: 1 catalog, 2 pages, then 3 per page: page, content, image
                beginObj(); w("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n");
                var kids = new StringBuilder();
                for (int i = 0; i < n; i++) kids.Append((3 + i * 3) + " 0 R ");
                beginObj(); w("2 0 obj\n<< /Type /Pages /Kids [" + kids + "] /Count " + n + " >>\nendobj\n");

                for (int i = 0; i < n; i++)
                {
                    Page p = pages[i];
                    int pageObj = 3 + i * 3, contentObj = pageObj + 1, imgObj = pageObj + 2;
                    double wPt = p.Image.Width * 72.0 / p.Dpi, hPt = p.Image.Height * 72.0 / p.Dpi;
                    string ws = wPt.ToString("0.##", CultureInfo.InvariantCulture);
                    string hs = hPt.ToString("0.##", CultureInfo.InvariantCulture);

                    beginObj();
                    w(pageObj + " 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 " + ws + " " + hs + "] " +
                      "/Resources << /XObject << /Im0 " + imgObj + " 0 R >> >> /Contents " + contentObj + " 0 R >>\nendobj\n");

                    string content = "q " + ws + " 0 0 " + hs + " 0 0 cm /Im0 Do Q";
                    beginObj();
                    w(contentObj + " 0 obj\n<< /Length " + content.Length + " >>\nstream\n" + content + "\nendstream\nendobj\n");

                    byte[] jpg = Imaging.Jpeg(p.Image, 80);
                    beginObj();
                    w(imgObj + " 0 obj\n<< /Type /XObject /Subtype /Image /Width " + p.Image.Width + " /Height " + p.Image.Height +
                      " /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length " + jpg.Length + " >>\nstream\n");
                    fs.Write(jpg, 0, jpg.Length);
                    w("\nendstream\nendobj\n");
                }

                long xref = fs.Position;
                int total = offsets.Count + 1;
                w("xref\n0 " + total + "\n0000000000 65535 f \n");
                foreach (long off in offsets) w(off.ToString("0000000000") + " 00000 n \n");
                w("trailer\n<< /Size " + total + " /Root 1 0 R >>\nstartxref\n" + xref + "\n%%EOF\n");
            }
        }
    }
}
