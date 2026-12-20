// EasyScanCLI.exe: Easy Scan for scripts and AI tools.
//   EasyScanCLI.exe status          prints JSON about the scanner
//   EasyScanCLI.exe scan [options]  scans, saves, prints JSON with the saved file paths
//   EasyScanCLI.exe mcp             runs as an MCP server over stdio (see McpServer.cs)
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Web.Script.Serialization;

namespace EasyScan
{
    class ScanRequest
    {
        public bool Feeder;
        public bool Duplex;
        public ScanMode Mode = ScanMode.Color;
        public bool Pdf = true;
        public string Folder;   // default: the folder chosen in the window, or Documents\Scans
        public string Name;     // default: "Scan <date and time>"
        public string OutPath;  // a full file path; overrides Folder, Name and the format
    }

    class ScanResult
    {
        public List<string> Files = new List<string>();
        public List<Page> Pages = new List<Page>();
        public float Dpi;
    }

    // Scanning and saving without a window, shared by the command line and the MCP server.
    static class Headless
    {
        public static ScanResult ScanAndSave(ScanRequest r)
        {
            if (r.Duplex && !r.Feeder) throw new ArgumentException("Scanning both sides only works with the document feeder.");

            var result = new ScanResult();
            Scanner.Scan(r.Feeder, r.Duplex, r.Mode, (bmp, dpi) =>
            {
                result.Pages.Add(new Page { Image = bmp, Dpi = dpi });
                result.Dpi = dpi;
            });

            string folder, name;
            if (!string.IsNullOrEmpty(r.OutPath))
            {
                string full = Path.GetFullPath(r.OutPath);
                folder = Path.GetDirectoryName(full);
                name = Files.CleanName(Path.GetFileName(full));
                string ext = Path.GetExtension(full).ToLowerInvariant();
                if (ext == ".jpg" || ext == ".jpeg") r.Pdf = false;
                else if (ext == ".pdf") r.Pdf = true;
            }
            else
            {
                folder = string.IsNullOrEmpty(r.Folder) ? Settings.SaveFolder() : r.Folder;
                name = Files.CleanName(r.Name);
            }
            if (name.Length == 0) name = Files.DefaultName();
            Directory.CreateDirectory(folder);

            if (r.Pdf)
            {
                string path = Files.Unique(Path.Combine(folder, name + ".pdf"));
                PdfWriter.Write(path, result.Pages);
                result.Files.Add(path);
            }
            else
            {
                for (int i = 0; i < result.Pages.Count; i++)
                {
                    string fn = result.Pages.Count == 1 ? name + ".jpg" : name + " - page " + (i + 1) + ".jpg";
                    string path = Files.Unique(Path.Combine(folder, fn));
                    File.WriteAllBytes(path, Imaging.Jpeg(result.Pages[i].Image, 90));
                    result.Files.Add(path);
                }
            }
            return result;
        }

        public static Dictionary<string, object> ToJson(ScanResult res)
        {
            var d = new Dictionary<string, object>();
            d["ok"] = true;
            d["pages"] = res.Pages.Count;
            d["dpi"] = (int)res.Dpi;
            d["files"] = res.Files;
            return d;
        }

        public static Dictionary<string, object> Status()
        {
            var d = new Dictionary<string, object>();
            var info = Scanner.Describe();
            d["ok"] = info != null;
            if (info == null) d["error"] = "No scanner found. The printer may be off or disconnected.";
            else foreach (var kv in info) d[kv.Key] = kv.Value;
            d["default_save_folder"] = Settings.SaveFolder();
            return d;
        }

        public static Dictionary<string, object> Error(string message)
        {
            var d = new Dictionary<string, object>();
            d["ok"] = false;
            d["error"] = message;
            return d;
        }

        public static bool ParseSource(string v)
        {
            v = (v ?? "glass").ToLowerInvariant();
            if (v == "glass" || v == "flatbed") return false;
            if (v == "feeder" || v == "adf") return true;
            throw new ArgumentException("source must be 'glass' or 'feeder'");
        }

        public static ScanMode ParseMode(string v)
        {
            v = (v ?? "color").ToLowerInvariant();
            if (v == "color" || v == "colour" || v == "photo") return ScanMode.Color;
            if (v == "bw" || v == "gray" || v == "grey" || v == "grayscale") return ScanMode.Grayscale;
            throw new ArgumentException("mode must be 'color' or 'bw'");
        }

        public static bool ParseFormat(string v)
        {
            v = (v ?? "pdf").ToLowerInvariant();
            if (v == "pdf") return true;
            if (v == "jpg" || v == "jpeg") return false;
            throw new ArgumentException("format must be 'pdf' or 'jpg'");
        }
    }

    static class CliProgram
    {
        const string Usage =
@"Easy Scan command line: scan with your Windows scanner.

  EasyScanCLI.exe status
      Prints JSON describing the scanner.

  EasyScanCLI.exe scan [--source glass|feeder] [--both-sides] [--mode color|bw]
                       [--format pdf|jpg] [--name ""File name""] [--folder ""C:\path""] [--out ""C:\path\file.pdf""]
      Scans and saves. Prints JSON: {""ok"":true,""pages"":1,""dpi"":300,""files"":[""...""]}
      On failure prints {""ok"":false,""error"":""...""} and exits with code 1.
      Defaults: glass, color, pdf, saved to Documents\Scans (or the folder chosen in Easy Scan).
      --source feeder scans every page in the document feeder.

  EasyScanCLI.exe mcp
      Runs as an MCP server over stdio (tools: scanner_status, scan_document).
";

        [STAThread]
        static int Main(string[] args)
        {
            var stdout = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false));
            stdout.AutoFlush = true;
            var json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };
            string cmd = args.Length > 0 ? args[0].ToLowerInvariant() : "";
            try
            {
                switch (cmd)
                {
                    case "mcp":
                        McpServer.Run(Console.OpenStandardInput(), stdout);
                        return 0;
                    case "status":
                        var st = Headless.Status();
                        stdout.WriteLine(json.Serialize(st));
                        return (bool)st["ok"] ? 0 : 1;
                    case "scan":
                        var res = Headless.ScanAndSave(ParseScanArgs(args));
                        stdout.WriteLine(json.Serialize(Headless.ToJson(res)));
                        return 0;
                    case "":
                    case "help":
                    case "--help":
                    case "-h":
                    case "/?":
                        stdout.Write(Usage);
                        return 0;
                    default:
                        stdout.Write(Usage);
                        return 1;
                }
            }
            catch (Exception ex)
            {
                stdout.WriteLine(json.Serialize(Headless.Error(ex.Message)));
                return 1;
            }
        }

        static ScanRequest ParseScanArgs(string[] args)
        {
            var r = new ScanRequest();
            for (int i = 1; i < args.Length; i++)
            {
                string a = args[i].ToLowerInvariant();
                Func<string> value = () =>
                {
                    if (i + 1 >= args.Length) throw new ArgumentException("Missing value after " + args[i]);
                    return args[++i];
                };
                if (a == "--source") r.Feeder = Headless.ParseSource(value());
                else if (a == "--both-sides" || a == "--duplex") r.Duplex = true;
                else if (a == "--mode") r.Mode = Headless.ParseMode(value());
                else if (a == "--format") r.Pdf = Headless.ParseFormat(value());
                else if (a == "--name") r.Name = value();
                else if (a == "--folder") r.Folder = value();
                else if (a == "--out") r.OutPath = value();
                else throw new ArgumentException("Unknown option: " + args[i]);
            }
            return r;
        }
    }
}
