// A small MCP (Model Context Protocol) server: newline-delimited JSON-RPC 2.0 over stdin/stdout.
// Tools: scanner_status, scan_document. Started with "EasyScanCLI.exe mcp".
using System;
using System.Collections.Generic;
using System.IO;
using System.Text;
using System.Web.Script.Serialization;

namespace EasyScan
{
    static class McpServer
    {
        const string DefaultProtocolVersion = "2025-06-18";
        const int MaxPreviewPages = 5;
        const int PreviewSize = 1400;

        static readonly JavaScriptSerializer Json = new JavaScriptSerializer { MaxJsonLength = int.MaxValue };

        public static void Run(Stream input, StreamWriter output)
        {
            var reader = new StreamReader(input, new UTF8Encoding(false));
            string line;
            while ((line = reader.ReadLine()) != null)
            {
                line = line.Trim();
                if (line.Length == 0) continue;

                Dictionary<string, object> msg;
                try { msg = Json.Deserialize<Dictionary<string, object>>(line); }
                catch { Send(output, ErrorResponse(null, -32700, "Parse error")); continue; }

                object id = Get(msg, "id");
                string method = Get(msg, "method") as string;
                if (method == null || id == null) continue; // notifications and responses need no reply

                try
                {
                    object result;
                    var prms = Get(msg, "params") as Dictionary<string, object>;
                    switch (method)
                    {
                        case "initialize": result = Initialize(prms); break;
                        case "ping": result = new Dictionary<string, object>(); break;
                        case "tools/list": result = ListTools(); break;
                        case "tools/call": result = CallTool(prms); break;
                        default: Send(output, ErrorResponse(id, -32601, "Method not found: " + method)); continue;
                    }
                    Send(output, Obj("jsonrpc", "2.0", "id", id, "result", result));
                }
                catch (Exception ex)
                {
                    Send(output, ErrorResponse(id, -32603, ex.Message));
                }
            }
        }

        static object Initialize(Dictionary<string, object> p)
        {
            string version = Get(p, "protocolVersion") as string ?? DefaultProtocolVersion;
            return Obj(
                "protocolVersion", version,
                "capabilities", Obj("tools", Obj("listChanged", false)),
                "serverInfo", Obj("name", "easy-scan", "version", "1.0.0"),
                "instructions",
                    "Scans paper documents with the user's physical scanner. The user must place the paper first: " +
                    "face down on the glass for one page, or face up in the document feeder for several pages. " +
                    "If you're not sure the paper is ready, ask the user before calling scan_document. " +
                    "Scanned files are saved on the user's PC and their paths are returned.");
        }

        static object ListTools()
        {
            var scanProps = Obj(
                "source", Prop("string", "'glass' scans one page from the flatbed glass. 'feeder' scans every page loaded in the document feeder.", "glass", new[] { "glass", "feeder" }),
                "both_sides", Prop("boolean", "Scan both sides of each page. Only with source 'feeder'.", false, null),
                "mode", Prop("string", "'color' or 'bw' (grayscale).", "color", new[] { "color", "bw" }),
                "format", Prop("string", "'pdf' saves one PDF with all pages. 'jpg' saves one picture per page.", "pdf", new[] { "pdf", "jpg" }),
                "filename", Prop("string", "File name without extension, e.g. 'Electric bill December'. Defaults to 'Scan <date and time>'.", null, null),
                "folder", Prop("string", "Folder to save in. Defaults to the user's Documents\\Scans folder.", null, null),
                "include_preview", Prop("boolean", "Return a preview image of each scanned page (up to " + MaxPreviewPages + ") so you can read or check it.", true, null));

            var status = Obj(
                "name", "scanner_status",
                "description", "Check that the scanner is reachable, and see what it supports (document feeder, two-sided) and where scans are saved by default.",
                "inputSchema", Obj("type", "object", "properties", new Dictionary<string, object>()),
                "annotations", Obj("readOnlyHint", true, "destructiveHint", false, "openWorldHint", false));

            var scan = Obj(
                "name", "scan_document",
                "description", "Scan paper with the user's physical scanner and save it as a PDF or JPG on their PC. Returns the saved file path(s) and, by default, preview images of the pages. " +
                    "The paper must already be in place (face down on the glass, or face up in the feeder); confirm with the user if unsure. Takes about 5-10 seconds per page.",
                "inputSchema", Obj("type", "object", "properties", scanProps),
                "annotations", Obj("readOnlyHint", false, "destructiveHint", false, "openWorldHint", false));

            return Obj("tools", new object[] { status, scan });
        }

        static object CallTool(Dictionary<string, object> p)
        {
            string name = Get(p, "name") as string;
            var args = Get(p, "arguments") as Dictionary<string, object> ?? new Dictionary<string, object>();
            var content = new List<object>();
            bool isError = false;

            try
            {
                if (name == "scanner_status")
                {
                    var st = Headless.Status();
                    content.Add(Text(Json.Serialize(st)));
                    isError = !(bool)st["ok"];
                }
                else if (name == "scan_document")
                {
                    var r = new ScanRequest();
                    r.Feeder = Headless.ParseSource(Str(args, "source"));
                    r.Duplex = Bool(args, "both_sides", false);
                    r.Mode = Headless.ParseMode(Str(args, "mode"));
                    r.Pdf = Headless.ParseFormat(Str(args, "format"));
                    r.Name = Str(args, "filename");
                    r.Folder = Str(args, "folder");

                    var res = Headless.ScanAndSave(r);
                    content.Add(Text(Json.Serialize(Headless.ToJson(res))));
                    if (Bool(args, "include_preview", true))
                    {
                        for (int i = 0; i < res.Pages.Count && i < MaxPreviewPages; i++)
                        {
                            using (var small = Imaging.Shrink(res.Pages[i].Image, PreviewSize, PreviewSize))
                                content.Add(Obj("type", "image", "mimeType", "image/jpeg", "data", Convert.ToBase64String(Imaging.Jpeg(small, 75))));
                        }
                    }
                    foreach (var pg in res.Pages) pg.Image.Dispose();
                }
                else
                {
                    content.Add(Text("Unknown tool: " + name));
                    isError = true;
                }
            }
            catch (Exception ex)
            {
                content.Add(Text(ex.Message));
                isError = true;
            }

            return Obj("content", content, "isError", isError);
        }

        // ---- small JSON helpers ----

        static void Send(StreamWriter w, object o) { w.WriteLine(Json.Serialize(o)); }

        static object ErrorResponse(object id, int code, string message)
        {
            return Obj("jsonrpc", "2.0", "id", id, "error", Obj("code", code, "message", message));
        }

        // Obj("a", 1, "b", 2) -> {"a":1,"b":2}
        static Dictionary<string, object> Obj(params object[] kv)
        {
            var d = new Dictionary<string, object>();
            for (int i = 0; i + 1 < kv.Length; i += 2) d[(string)kv[i]] = kv[i + 1];
            return d;
        }

        static Dictionary<string, object> Prop(string type, string description, object def, string[] options)
        {
            var d = Obj("type", type, "description", description);
            if (def != null) d["default"] = def;
            if (options != null) d["enum"] = options;
            return d;
        }

        static Dictionary<string, object> Text(string s) { return Obj("type", "text", "text", s); }

        static object Get(Dictionary<string, object> d, string key)
        {
            object v;
            return d != null && d.TryGetValue(key, out v) ? v : null;
        }

        static string Str(Dictionary<string, object> a, string key)
        {
            object v = Get(a, key);
            return v != null ? Convert.ToString(v) : null;
        }

        static bool Bool(Dictionary<string, object> a, string key, bool def)
        {
            object v = Get(a, key);
            if (v == null) return def;
            if (v is bool) return (bool)v;
            return string.Equals(Convert.ToString(v), "true", StringComparison.OrdinalIgnoreCase);
        }
    }
}
