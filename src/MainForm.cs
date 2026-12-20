// The Easy Scan window.
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Runtime.InteropServices;
using System.Threading;
using System.Windows.Forms;

namespace EasyScan
{
    class MainForm : Form
    {
        readonly List<Page> pages = new List<Page>();
        Page selected;

        Label scannerLabel, statusLabel, folderLabel, emptyHint;
        RadioButton rbGlass, rbFeeder, rbColor, rbBw;
        CheckBox cbDuplex;
        Button scanBtn, pdfBtn, jpgBtn, clearBtn, rotateBtn, removeBtn;
        TextBox nameBox;
        FlowLayoutPanel thumbs;
        string saveFolder;
        bool busy;

        static readonly Color Accent = Color.FromArgb(0, 103, 192);
        static readonly Color Muted = Color.FromArgb(96, 96, 96);

        public MainForm()
        {
            Text = "Easy Scan";
            AutoScaleDimensions = new SizeF(96f, 96f);
            AutoScaleMode = AutoScaleMode.Dpi;
            Font = new Font("Segoe UI", 10f);
            BackColor = Color.White;
            ClientSize = new Size(760, 680);
            MinimumSize = new Size(640, 560);
            StartPosition = FormStartPosition.CenterScreen;
            try { Icon = Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch { }

            saveFolder = Settings.DefaultFolder;

            BuildUi();
            LoadSettings();
            UpdateButtons();
            FindScannerAsync();
        }

        Button MakeButton(string text, bool primary)
        {
            var b = new Button();
            b.Text = text;
            b.FlatStyle = FlatStyle.Flat;
            b.Cursor = Cursors.Hand;
            b.AutoSize = false;
            if (primary)
            {
                b.BackColor = Accent; b.ForeColor = Color.White;
                b.FlatAppearance.BorderSize = 0;
                b.Font = new Font("Segoe UI Semibold", 12f);
            }
            else
            {
                b.BackColor = Color.FromArgb(243, 243, 243); b.ForeColor = Color.Black;
                b.FlatAppearance.BorderColor = Color.FromArgb(210, 210, 210);
            }
            return b;
        }

        void BuildUi()
        {
            var root = new TableLayoutPanel();
            root.Dock = DockStyle.Fill;
            root.Padding = new Padding(20, 16, 20, 16);
            root.ColumnCount = 1;
            root.RowCount = 6;
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));   // scanner
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));   // options
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));   // scan button
            root.RowStyles.Add(new RowStyle(SizeType.Percent, 100)); // pages
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));   // page tools
            root.RowStyles.Add(new RowStyle(SizeType.AutoSize));   // save
            Controls.Add(root);

            scannerLabel = new Label();
            scannerLabel.AutoSize = true;
            scannerLabel.ForeColor = Muted;
            scannerLabel.Text = "Looking for your scanner…";
            scannerLabel.Margin = new Padding(0, 0, 0, 10);
            root.Controls.Add(scannerLabel);

            // Options
            var opts = new TableLayoutPanel();
            opts.AutoSize = true; opts.ColumnCount = 2; opts.Dock = DockStyle.Top;
            opts.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 120));
            opts.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));

            var srcRow = new FlowLayoutPanel(); srcRow.AutoSize = true; srcRow.WrapContents = false;
            rbGlass = new RadioButton(); rbGlass.Text = "Glass (one page)"; rbGlass.AutoSize = true; rbGlass.Checked = true;
            rbFeeder = new RadioButton(); rbFeeder.Text = "Document feeder (all pages)"; rbFeeder.AutoSize = true;
            cbDuplex = new CheckBox(); cbDuplex.Text = "Both sides"; cbDuplex.AutoSize = true; cbDuplex.Enabled = false;
            rbFeeder.CheckedChanged += delegate { cbDuplex.Enabled = rbFeeder.Checked; };
            srcRow.Controls.AddRange(new Control[] { rbGlass, rbFeeder, cbDuplex });

            var typeRow = new FlowLayoutPanel(); typeRow.AutoSize = true; typeRow.WrapContents = false;
            rbColor = new RadioButton(); rbColor.Text = "Color"; rbColor.AutoSize = true; rbColor.Checked = true;
            rbBw = new RadioButton(); rbBw.Text = "Black && white"; rbBw.AutoSize = true;
            typeRow.Controls.AddRange(new Control[] { rbColor, rbBw });

            opts.Controls.Add(OptLabel("Paper is on"), 0, 0); opts.Controls.Add(srcRow, 1, 0);
            opts.Controls.Add(OptLabel("Scan in"), 0, 1); opts.Controls.Add(typeRow, 1, 1);
            root.Controls.Add(opts);

            scanBtn = MakeButton("Scan", true);
            scanBtn.Dock = DockStyle.Top;
            scanBtn.Height = 56;
            scanBtn.Margin = new Padding(0, 12, 0, 12);
            scanBtn.Click += delegate { StartScan(); };
            root.Controls.Add(scanBtn);
            AcceptButton = scanBtn;

            // Pages area
            var pagesHost = new Panel();
            pagesHost.Dock = DockStyle.Fill;
            pagesHost.BackColor = Color.FromArgb(246, 246, 246);
            pagesHost.Margin = new Padding(0);

            thumbs = new FlowLayoutPanel();
            thumbs.Dock = DockStyle.Fill;
            thumbs.AutoScroll = true;
            thumbs.Padding = new Padding(10);
            thumbs.BackColor = pagesHost.BackColor;
            thumbs.Click += delegate { Select(null); };

            emptyHint = new Label();
            emptyHint.Dock = DockStyle.Fill;
            emptyHint.TextAlign = ContentAlignment.MiddleCenter;
            emptyHint.ForeColor = Color.FromArgb(140, 140, 140);
            emptyHint.Text = "Put your page on the glass (face down) or in the feeder (face up),\nthen press Scan.\n\nScan more pages to add them to the same document.";

            pagesHost.Controls.Add(thumbs);
            pagesHost.Controls.Add(emptyHint);
            root.Controls.Add(pagesHost);

            // Page tools + status
            var tools = new TableLayoutPanel();
            tools.AutoSize = true; tools.Dock = DockStyle.Top; tools.ColumnCount = 4;
            tools.Margin = new Padding(0, 8, 0, 0);
            tools.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            tools.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            tools.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            tools.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            statusLabel = new Label(); statusLabel.AutoSize = true; statusLabel.Anchor = AnchorStyles.Left; statusLabel.ForeColor = Muted;
            rotateBtn = MakeButton("Rotate page", false); rotateBtn.Size = new Size(110, 32);
            removeBtn = MakeButton("Remove page", false); removeBtn.Size = new Size(110, 32);
            clearBtn = MakeButton("Start over", false); clearBtn.Size = new Size(100, 32);
            rotateBtn.Click += delegate { RotateSelected(); };
            removeBtn.Click += delegate { RemoveSelected(); };
            clearBtn.Click += delegate { ClearAll(true); };
            tools.Controls.Add(statusLabel, 0, 0);
            tools.Controls.Add(rotateBtn, 1, 0);
            tools.Controls.Add(removeBtn, 2, 0);
            tools.Controls.Add(clearBtn, 3, 0);
            root.Controls.Add(tools);

            // Save area
            var save = new TableLayoutPanel();
            save.AutoSize = true; save.Dock = DockStyle.Top; save.ColumnCount = 3;
            save.Margin = new Padding(0, 14, 0, 0);
            save.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            save.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            save.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));

            var nameRow = new TableLayoutPanel(); nameRow.AutoSize = true; nameRow.Dock = DockStyle.Fill; nameRow.ColumnCount = 2;
            nameRow.ColumnStyles.Add(new ColumnStyle(SizeType.AutoSize));
            nameRow.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
            var nl = new Label(); nl.Text = "File name"; nl.AutoSize = true; nl.Anchor = AnchorStyles.Left; nl.Margin = new Padding(0, 6, 8, 0);
            nameBox = new TextBox(); nameBox.Dock = DockStyle.Fill; nameBox.Margin = new Padding(0, 3, 12, 0);
            nameRow.Controls.Add(nl, 0, 0); nameRow.Controls.Add(nameBox, 1, 0);

            pdfBtn = MakeButton("Save as PDF", true); pdfBtn.Size = new Size(150, 40); pdfBtn.Font = new Font("Segoe UI Semibold", 10.5f);
            jpgBtn = MakeButton("Save as pictures", false); jpgBtn.Size = new Size(140, 40); jpgBtn.Margin = new Padding(8, 3, 0, 3);
            pdfBtn.Click += delegate { Save(true); };
            jpgBtn.Click += delegate { Save(false); };
            save.Controls.Add(nameRow, 0, 0);
            save.Controls.Add(pdfBtn, 1, 0);
            save.Controls.Add(jpgBtn, 2, 0);

            folderLabel = new Label(); folderLabel.AutoSize = true; folderLabel.ForeColor = Muted; folderLabel.Margin = new Padding(0, 6, 0, 0);
            var folderLinks = new FlowLayoutPanel(); folderLinks.AutoSize = true; folderLinks.WrapContents = false; folderLinks.Margin = new Padding(0);
            var openLink = new LinkLabel(); openLink.Text = "Open folder"; openLink.AutoSize = true; openLink.Margin = new Padding(8, 6, 0, 0); openLink.LinkColor = Accent;
            var changeLink = new LinkLabel(); changeLink.Text = "Change…"; changeLink.AutoSize = true; changeLink.Margin = new Padding(8, 6, 0, 0); changeLink.LinkColor = Accent;
            openLink.LinkClicked += delegate { Directory.CreateDirectory(saveFolder); Process.Start("explorer.exe", "\"" + saveFolder + "\""); };
            changeLink.LinkClicked += delegate { ChangeFolder(); };
            folderLinks.Controls.AddRange(new Control[] { folderLabel, openLink, changeLink });
            save.Controls.Add(folderLinks, 0, 1);
            save.SetColumnSpan(folderLinks, 3);
            root.Controls.Add(save);

            KeyPreview = true;
            KeyDown += (s, e) =>
            {
                if (e.KeyCode == Keys.Delete && selected != null && !nameBox.Focused) { RemoveSelected(); e.Handled = true; }
            };
            FormClosing += OnClosing;
        }

        Label OptLabel(string text)
        {
            var l = new Label(); l.Text = text; l.AutoSize = true; l.ForeColor = Muted;
            l.Anchor = AnchorStyles.Left; l.Margin = new Padding(0, 6, 0, 0);
            return l;
        }

        void FindScannerAsync()
        {
            var t = new Thread(() =>
            {
                string name = null, err = null;
                try { name = Scanner.FindScannerName(); } catch (Exception ex) { err = ex.Message; }
                BeginInvoke(new Action(() =>
                {
                    if (name != null) { scannerLabel.Text = "● Scanner: " + name; scannerLabel.ForeColor = Color.FromArgb(16, 124, 16); }
                    else { scannerLabel.Text = "● No scanner found — make sure the printer is turned on and connected."; scannerLabel.ForeColor = Color.FromArgb(196, 43, 28); }
                }));
            });
            t.SetApartmentState(ApartmentState.STA);
            t.IsBackground = true;
            t.Start();
        }

        void StartScan()
        {
            if (busy) return;
            busy = true;
            bool feeder = rbFeeder.Checked, duplex = cbDuplex.Checked && feeder;
            ScanMode mode = rbBw.Checked ? ScanMode.Grayscale : ScanMode.Color;
            SaveSettings();
            scanBtn.Text = "Scanning…";
            SetStatus(feeder ? "Scanning pages from the feeder…" : "Scanning…");
            UpdateButtons();

            var t = new Thread(() =>
            {
                string err = null; int got = 0;
                try
                {
                    got = Scanner.Scan(feeder, duplex, mode, (bmp, dpi) =>
                        BeginInvoke(new Action(() => AddPage(bmp, dpi))));
                }
                catch (Exception ex) { err = ex.Message; }
                BeginInvoke(new Action(() =>
                {
                    busy = false;
                    scanBtn.Text = pages.Count > 0 ? "Scan another page" : "Scan";
                    if (err != null)
                    {
                        SetStatus("");
                        MessageBox.Show(this, err, "Easy Scan", MessageBoxButtons.OK, MessageBoxIcon.Information);
                    }
                    else SetStatus(got == 1 ? "Page scanned." : got + " pages scanned.");
                    UpdateButtons();
                }));
            });
            t.SetApartmentState(ApartmentState.STA);
            t.IsBackground = true;
            t.Start();
        }

        void AddPage(Bitmap bmp, float dpi)
        {
            var p = new Page { Image = bmp, Dpi = dpi };
            p.Thumb = Imaging.Shrink(bmp, 130, 170);
            pages.Add(p);
            if (string.IsNullOrWhiteSpace(nameBox.Text))
                nameBox.Text = Files.DefaultName();
            RebuildThumbs();
            thumbs.ScrollControlIntoView(thumbs.Controls[thumbs.Controls.Count - 1]);
        }

        void RebuildThumbs()
        {
            thumbs.SuspendLayout();
            foreach (Control c in thumbs.Controls) c.Dispose();
            thumbs.Controls.Clear();
            for (int i = 0; i < pages.Count; i++)
            {
                Page p = pages[i];
                var cell = new Panel();
                cell.Size = new Size(150, 210);
                cell.Margin = new Padding(6);
                cell.Cursor = Cursors.Hand;
                cell.BackColor = p == selected ? Color.FromArgb(204, 228, 247) : Color.Transparent;

                var pic = new PictureBox();
                pic.Image = p.Thumb;
                pic.SizeMode = PictureBoxSizeMode.CenterImage;
                pic.Bounds = new Rectangle(10, 8, 130, 170);
                pic.BorderStyle = BorderStyle.None;

                var num = new Label();
                num.Text = "Page " + (i + 1);
                num.TextAlign = ContentAlignment.MiddleCenter;
                num.Bounds = new Rectangle(0, 182, 150, 22);
                num.ForeColor = Muted;

                cell.Controls.Add(pic); cell.Controls.Add(num);
                EventHandler click = delegate { Select(p == selected ? null : p); };
                cell.Click += click; pic.Click += click; num.Click += click;
                thumbs.Controls.Add(cell);
            }
            thumbs.ResumeLayout();
            emptyHint.Visible = pages.Count == 0;
            thumbs.Visible = pages.Count > 0;
            UpdateButtons();
        }

        void Select(Page p) { selected = p; RebuildThumbs(); }

        void RotateSelected()
        {
            if (selected == null) return;
            selected.Image.RotateFlip(RotateFlipType.Rotate90FlipNone);
            selected.Thumb.Dispose();
            selected.Thumb = Imaging.Shrink(selected.Image, 130, 170);
            RebuildThumbs();
        }

        void RemoveSelected()
        {
            if (selected == null) return;
            pages.Remove(selected);
            selected.Image.Dispose(); selected.Thumb.Dispose();
            selected = null;
            if (pages.Count == 0) { scanBtn.Text = "Scan"; nameBox.Text = ""; }
            RebuildThumbs();
        }

        void ClearAll(bool ask)
        {
            if (pages.Count == 0) return;
            if (ask && MessageBox.Show(this, "Throw away the " + pages.Count + " scanned page(s) without saving?", "Easy Scan",
                    MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes) return;
            foreach (var p in pages) { p.Image.Dispose(); p.Thumb.Dispose(); }
            pages.Clear();
            selected = null;
            nameBox.Text = "";
            scanBtn.Text = "Scan";
            RebuildThumbs();
        }

        void Save(bool pdf)
        {
            if (pages.Count == 0) return;
            string name = Files.CleanName(nameBox.Text);
            if (name.Length == 0) name = Files.DefaultName();

            try
            {
                Directory.CreateDirectory(saveFolder);
                string first;
                if (pdf)
                {
                    first = Files.Unique(Path.Combine(saveFolder, name + ".pdf"));
                    PdfWriter.Write(first, pages);
                }
                else
                {
                    first = null;
                    for (int i = 0; i < pages.Count; i++)
                    {
                        string fn = pages.Count == 1 ? name + ".jpg" : name + " - page " + (i + 1) + ".jpg";
                        string path = Files.Unique(Path.Combine(saveFolder, fn));
                        File.WriteAllBytes(path, Imaging.Jpeg(pages[i].Image, 90));
                        if (first == null) first = path;
                    }
                }
                int count = pages.Count;
                ClearAll(false);
                SetStatus("Saved " + (pdf ? "\"" + Path.GetFileName(first) + "\"" : count + " picture(s)") + " to " + ShortFolder() + ".");
                Process.Start("explorer.exe", "/select,\"" + first + "\"");
            }
            catch (Exception ex)
            {
                MessageBox.Show(this, "Couldn't save the file:\n" + ex.Message, "Easy Scan", MessageBoxButtons.OK, MessageBoxIcon.Warning);
            }
        }

        void ChangeFolder()
        {
            using (var dlg = new FolderBrowserDialog())
            {
                dlg.Description = "Choose where to save your scans";
                dlg.SelectedPath = saveFolder;
                if (dlg.ShowDialog(this) == DialogResult.OK)
                {
                    saveFolder = dlg.SelectedPath;
                    SaveSettings();
                    UpdateButtons();
                }
            }
        }

        string ShortFolder()
        {
            string home = Environment.GetFolderPath(Environment.SpecialFolder.UserProfile);
            string f = saveFolder;
            if (f.StartsWith(home, StringComparison.OrdinalIgnoreCase)) f = f.Substring(home.Length).TrimStart('\\');
            return f;
        }

        void SetStatus(string s) { statusLabel.Text = s; }

        void UpdateButtons()
        {
            bool has = pages.Count > 0;
            scanBtn.Enabled = !busy;
            scanBtn.BackColor = busy ? Color.FromArgb(120, 160, 200) : Accent;
            pdfBtn.Enabled = has && !busy;
            pdfBtn.BackColor = pdfBtn.Enabled ? Accent : Color.FromArgb(180, 200, 220);
            jpgBtn.Enabled = has && !busy;
            clearBtn.Enabled = has && !busy;
            rotateBtn.Enabled = selected != null && !busy;
            removeBtn.Enabled = selected != null && !busy;
            if (folderLabel != null) folderLabel.Text = "Saves to: " + ShortFolder();
        }

        void OnClosing(object sender, FormClosingEventArgs e)
        {
            SaveSettings();
            if (pages.Count > 0 && MessageBox.Show(this, "You have " + pages.Count + " scanned page(s) that aren't saved. Close anyway?",
                    "Easy Scan", MessageBoxButtons.YesNo, MessageBoxIcon.Question) != DialogResult.Yes)
                e.Cancel = true;
        }

        void LoadSettings()
        {
            try
            {
                if (!File.Exists(Settings.FilePath)) return;
                foreach (string line in File.ReadAllLines(Settings.FilePath))
                {
                    int eq = line.IndexOf('=');
                    if (eq < 0) continue;
                    string k = line.Substring(0, eq), v = line.Substring(eq + 1);
                    if (k == "folder" && v.Length > 0) saveFolder = v;
                    else if (k == "source") { rbFeeder.Checked = v == "feeder"; rbGlass.Checked = v != "feeder"; }
                    else if (k == "duplex") cbDuplex.Checked = v == "1";
                    else if (k == "mode") { rbBw.Checked = v == "bw"; rbColor.Checked = v != "bw"; }
                }
            }
            catch { }
        }

        void SaveSettings()
        {
            try
            {
                Directory.CreateDirectory(Path.GetDirectoryName(Settings.FilePath));
                File.WriteAllLines(Settings.FilePath, new[] {
                    "folder=" + saveFolder,
                    "source=" + (rbFeeder.Checked ? "feeder" : "glass"),
                    "duplex=" + (cbDuplex.Checked ? "1" : "0"),
                    "mode=" + (rbBw.Checked ? "bw" : "color")
                });
            }
            catch { }
        }
    }

    static class Program
    {
        [STAThread]
        static void Main()
        {
            try { SetProcessDPIAware(); } catch { }
            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            Application.Run(new MainForm());
        }

        [DllImport("user32.dll")]
        static extern bool SetProcessDPIAware();
    }
}
