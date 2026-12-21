// Writes a PDF with one JPEG image per page. Same layout as the Windows version's PdfWriter.cs:
// object 1 catalog, 2 pages, then three objects per page (page, content, image).
import Foundation

public enum PdfWriter {
    public static func write(_ pages: [Page], to url: URL) throws {
        var out = Data()
        var offsets: [Int] = []
        func w(_ s: String) { out.append(Data(s.utf8)) }
        func beginObject() { offsets.append(out.count) }

        w("%PDF-1.4\n")
        out.append(contentsOf: [0x25, 0xE2, 0xE3, 0xCF, 0xD3, 0x0A])   // marks the file as binary

        let n = pages.count
        beginObject(); w("1 0 obj\n<< /Type /Catalog /Pages 2 0 R >>\nendobj\n")
        let kids = (0..<n).map { "\(3 + $0 * 3) 0 R" }.joined(separator: " ")
        beginObject(); w("2 0 obj\n<< /Type /Pages /Kids [\(kids)] /Count \(n) >>\nendobj\n")

        for (i, page) in pages.enumerated() {
            let image = Imaging.rgb(page.image)
            guard let jpg = Imaging.jpeg(image, quality: 0.8) else { throw ScanError("Couldn't compress page \(i + 1).") }
            let pageObj = 3 + i * 3, contentObj = pageObj + 1, imageObj = pageObj + 2
            let dpi = Double(max(page.dpi, 1))
            let ws = number(Double(image.width) * 72 / dpi)
            let hs = number(Double(image.height) * 72 / dpi)

            beginObject()
            w("\(pageObj) 0 obj\n<< /Type /Page /Parent 2 0 R /MediaBox [0 0 \(ws) \(hs)] " +
              "/Resources << /XObject << /Im0 \(imageObj) 0 R >> >> /Contents \(contentObj) 0 R >>\nendobj\n")

            let content = "q \(ws) 0 0 \(hs) 0 0 cm /Im0 Do Q"
            beginObject()
            w("\(contentObj) 0 obj\n<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream\nendobj\n")

            beginObject()
            w("\(imageObj) 0 obj\n<< /Type /XObject /Subtype /Image /Width \(image.width) /Height \(image.height) " +
              "/ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length \(jpg.count) >>\nstream\n")
            out.append(jpg)
            w("\nendstream\nendobj\n")
        }

        let xref = out.count
        let total = offsets.count + 1
        w("xref\n0 \(total)\n0000000000 65535 f \n")
        for offset in offsets { w(String(format: "%010ld 00000 n \n", offset)) }
        w("trailer\n<< /Size \(total) /Root 1 0 R >>\nstartxref\n\(xref)\n%%EOF\n")

        try out.write(to: url, options: .atomic)
    }

    private static func number(_ v: Double) -> String {
        String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), v)
    }
}
