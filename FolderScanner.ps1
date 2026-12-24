# Folder Properties Scanner v1.1.3 - Business Security Edition
# Target: Windows PowerShell 5.1 / .NET Framework 4.7.2+ / Windows Forms.
# Review with IT before use. This script does not change execution policy,
# permissions, antivirus settings, certificates, or source files.
$ErrorActionPreference = 'Stop'
try {
    Add-Type -AssemblyName System.Windows.Forms
    Add-Type -AssemblyName System.Drawing
    if (-not ('FolderScannerBusinessV113.App' -as [type])) {
        Add-Type -ReferencedAssemblies @('System.dll','System.Core.dll','System.Windows.Forms.dll','System.Drawing.dll') -TypeDefinition @'
using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Drawing;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using System.Windows.Forms;

namespace FolderScannerBusinessV113
{
    internal sealed class ScanStopped : Exception
    {
        public ScanStopped(string message) : base(message) {}
    }

    internal sealed class Options
    {
        public string Source, Destination;
        public int Rate, MaxMinutes;
    }

    internal sealed class Snapshot
    {
        public long Entries, Rows, Issues;
        public string Current, Report, Log, Result, Message;
        public bool Done;
    }

    internal sealed class Row
    {
        public string Name, Type;
        public long Bytes, Files, Folders, Issues;
        public bool Interrupted;
    }

    internal static class Csv
    {
        [DllImport("shlwapi.dll", CharSet = CharSet.Unicode, EntryPoint = "StrFormatByteSizeW", ExactSpelling = true)]
        private static extern IntPtr StrFormatByteSize(long size, StringBuilder buffer, int capacity);

        public static string Size(long bytes)
        {
            StringBuilder b = new StringBuilder(100);
            if (StrFormatByteSize(bytes, b, b.Capacity) == IntPtr.Zero)
                throw new InvalidOperationException("Windows size formatting failed.");
            return b.ToString();
        }

        // Visible, non-formula prefix instead of relying only on apostrophe escaping.
        // The original filesystem name is retained in the plain-text log when changed.
        public static string SafeName(string s)
        {
            if (String.IsNullOrEmpty(s)) return s;
            int i = 0;
            bool control = false;
            while (i < s.Length && (Char.IsWhiteSpace(s[i]) || Char.IsControl(s[i]) ||
                   Char.GetUnicodeCategory(s[i]) == UnicodeCategory.Format))
            {
                if (Char.IsControl(s[i]) || Char.GetUnicodeCategory(s[i]) == UnicodeCategory.Format)
                    control = true;
                i++;
            }
            if (control || (i < s.Length && "=+-@\uFF1D\uFF0B\uFF0D\uFF20".IndexOf(s[i]) >= 0))
                return "TEXT: " + s;
            return s;
        }

        public static string Quote(string s)
        {
            return "\"" + (s ?? "").Replace("\"", "\"\"") + "\"";
        }

        public static string Number(long n) { return n.ToString(CultureInfo.InvariantCulture); }

        public static void WriteRow(StreamWriter w, Row r)
        {
            string status = r.Interrupted || r.Issues > 0 ? "PARTIAL" : "COMPLETE";
            w.WriteLine(String.Join(",", new string[] {
                Quote(SafeName(r.Name)), Quote(r.Type), Quote(Size(r.Bytes)),
                Number(r.Bytes), Number(r.Files), Number(r.Folders), Quote(status), Number(r.Issues)
            }));
        }
    }

    internal sealed class Scanner
    {
        private readonly Options opt;
        private readonly object gate = new object();
        private readonly ManualResetEvent cancel = new ManualResetEvent(false);
        private readonly Stopwatch clock = Stopwatch.StartNew();
        private long entries, rows, issues;
        private string current = "Preparing scan", report = "", logPath = "", result = "", message = "";
        private bool done;
        private long batchStartTick;
        private int batchAttempts;
        private StreamWriter log;
        private string source, destination;
        private int effectiveRate;

        public Scanner(Options options) { opt = options; }

        public void Start()
        {
            Thread thread = new Thread(Run);
            thread.IsBackground = true;
            thread.Name = "FolderScannerWorker";
            thread.Start();
        }

        public void Cancel() { cancel.Set(); }

        public Snapshot Read()
        {
            lock (gate)
            {
                return new Snapshot {
                    Entries = entries, Rows = rows, Issues = issues, Current = current,
                    Report = report, Log = logPath, Result = result, Message = message, Done = done
                };
            }
        }

        public void Release() { cancel.Dispose(); }

        private static string Clean(string s)
        {
            return (s ?? "").Replace("\r", "\\r").Replace("\n", "\\n").Replace("\t", "\\t");
        }

        private void Line(string s)
        {
            log.WriteLine(DateTimeOffset.Now.ToString("o", CultureInfo.InvariantCulture) + "  " + Clean(s));
        }

        private void Issue(Row row, string path, string detail)
        {
            lock (gate) { issues++; if (row != null) row.Issues++; }
            Line("WARNING | " + path + " | " + detail);
        }

        private void CheckStop()
        {
            if (cancel.WaitOne(0)) throw new ScanStopped("Cancelled by user.");
            if (opt.MaxMinutes > 0 && clock.Elapsed >= TimeSpan.FromMinutes(opt.MaxMinutes))
                throw new ScanStopped("Configured time limit reached.");
        }

        // Local scans take no intentional pacing delay. Remote/unknown sources
        // use small batches of enumeration attempts, with a pause only when
        // the batch was faster than the configured average. No catch-up bursts,
        // parallel workers, or claim of a guaranteed server-side IOPS limit.
        private void Pace()
        {
            CheckStop();
            if (effectiveRate == 0) return;
            int batchSize = Math.Max(1, Math.Min(64, effectiveRate / 10));
            if (batchAttempts >= batchSize)
            {
                long targetTick = batchStartTick +
                    (Stopwatch.Frequency * (long)batchAttempts + effectiveRate - 1) / effectiveRate;
                long remaining = targetTick - clock.ElapsedTicks;
                if (remaining > 0)
                {
                    int delayMs = (int)Math.Ceiling(remaining * 1000.0 / Stopwatch.Frequency);
                    if (cancel.WaitOne(delayMs))
                        throw new ScanStopped("Cancelled by user.");
                }
                CheckStop();
                batchAttempts = 0;
            }
            if (batchAttempts == 0) batchStartTick = clock.ElapsedTicks;
            batchAttempts++;
        }

        private void CountEntry()
        {
            lock (gate) { entries++; }
        }

        private static bool IsFsError(Exception e)
        {
            return e is IOException || e is UnauthorizedAccessException ||
                   e is System.Security.SecurityException || e is ArgumentException ||
                   e is NotSupportedException;
        }

        private static string Normalize(string p)
        {
            if (String.IsNullOrWhiteSpace(p)) throw new ArgumentException("A path is required.");
            p = p.Trim().Trim('"');
            // Accept absolute drive or UNC paths only, not device or relative paths.
            if (p.StartsWith(@"\\?\", StringComparison.Ordinal) || p.StartsWith(@"\\.\", StringComparison.Ordinal))
                throw new ArgumentException("Device paths are not supported.");
            bool drive = p.Length >= 3 && Char.IsLetter(p[0]) && p[1] == ':' && (p[2] == '\\' || p[2] == '/');
            bool unc = p.StartsWith(@"\\", StringComparison.Ordinal);
            if (!drive && !unc) throw new ArgumentException("Use an absolute drive or UNC path.");
            return Path.GetFullPath(p);
        }

        private static bool IsLocal(string p)
        {
            if (p.StartsWith(@"\\", StringComparison.Ordinal)) return false;
            try
            {
                DriveType t = new DriveInfo(Path.GetPathRoot(p)).DriveType;
                return t == DriveType.Fixed || t == DriveType.Removable;
            }
            catch { return false; }
        }

        private static bool SameOrInside(string parent, string child)
        {
            string a = parent.TrimEnd('\\', '/');
            string b = child.TrimEnd('\\', '/');
            return b.Equals(a, StringComparison.OrdinalIgnoreCase) ||
                   b.StartsWith(a + "\\", StringComparison.OrdinalIgnoreCase);
        }

        private void Validate()
        {
            source = Normalize(opt.Source);
            destination = Normalize(opt.Destination);
            if (SameOrInside(source, destination))
                throw new ArgumentException("Choose a report folder outside the selected source.");
            // Local-only output policy. Reject visible reparse points in output ancestry.
            if (!IsLocal(destination))
                throw new ArgumentException("Choose an approved local report folder, not a network or unknown drive.");
            DirectoryInfo outDir = new DirectoryInfo(destination);
            if (!outDir.Exists) throw new DirectoryNotFoundException("Report folder does not exist.");
            for (DirectoryInfo d = outDir; d != null; d = d.Parent)
            {
                if ((d.Attributes & FileAttributes.ReparsePoint) != 0)
                    throw new ArgumentException("Report folder or its parent is a link/reparse point. Choose another local folder.");
            }
            // Zero means native-speed local scanning; remote/unknown drives
            // retain adjustable, bounded average pacing from 5 to 2000 attempts/sec.
            effectiveRate = IsLocal(source) ? 0 : Math.Max(5, Math.Min(opt.Rate, 2000));
            CheckStop();
            DirectoryInfo root = new DirectoryInfo(source);
            FileAttributes a = root.Attributes;
            if ((a & FileAttributes.Directory) == 0)
                throw new ArgumentException("Source must be a folder.");
            if ((a & FileAttributes.ReparsePoint) != 0)
                throw new ArgumentException("The selected source is a link/reparse point. Select the actual approved folder instead.");
            CheckStop();
        }

        // One directory at a time, with an explicit stack to avoid recursion overflow.
        // Iterators are disposed even if cancellation or a filesystem error occurs.
        private void Enumerate(DirectoryInfo dir, Row row, Action<FileSystemInfo> consume)
        {
            IEnumerator<FileSystemInfo> it = null;
            CheckStop();
            try
            {
                try {
                    dir.Refresh();
                    if ((dir.Attributes & FileAttributes.ReparsePoint) != 0)
                    {
                        Issue(row, dir.FullName, "Link/reparse point skipped before enumeration.");
                        return;
                    }
                    it = dir.EnumerateFileSystemInfos().GetEnumerator();
                }
                catch (Exception ex) {
                    if (!IsFsError(ex)) throw;
                    Issue(row, dir.FullName, ex.GetType().Name + ": " + ex.Message);
                    return;
                }
                while (true)
                {
                    Pace();
                    bool more;
                    FileSystemInfo item;
                    try
                    {
                        more = it.MoveNext();
                        if (!more) break;
                        item = it.Current;
                    }
                    catch (Exception ex)
                    {
                        if (!IsFsError(ex)) throw;
                        Issue(row, dir.FullName, ex.GetType().Name + ": " + ex.Message);
                        break;
                    }
                    CheckStop();
                    CountEntry();
                    consume(item);
                }
                CheckStop();
            }
            finally { if (it != null) it.Dispose(); }
        }

        private bool Inspect(FileSystemInfo item, Row row, bool nested)
        {
            bool isDir = item is DirectoryInfo;
            if (nested) { if (isDir) row.Folders++; else row.Files++; }
            try
            {
                FileAttributes a = item.Attributes;
                if ((a & FileAttributes.ReparsePoint) != 0)
                {
                    Issue(row, item.FullName, "Link/reparse point skipped; target not traversed or sized.");
                    return false;
                }
                if (!isDir)
                    row.Bytes = checked(row.Bytes + ((FileInfo)item).Length);
                return isDir;
            }
            catch (Exception ex)
            {
                if (!IsFsError(ex) && !(ex is OverflowException)) throw;
                Issue(row, item.FullName, ex.GetType().Name + ": " + ex.Message);
                return false;
            }
        }

        private void ScanTop(FileSystemInfo item, StreamWriter csv)
        {
            Row row = new Row { Name = item.Name, Type = item is DirectoryInfo ? "Folder" : "File" };
            lock (gate) { current = "Scanning: " + item.Name; }
            try
            {
                if (Inspect(item, row, false))
                {
                    Stack<DirectoryInfo> pending = new Stack<DirectoryInfo>();
                    pending.Push((DirectoryInfo)item);
                    while (pending.Count > 0)
                    {
                        CheckStop();
                        DirectoryInfo dir = pending.Pop();
                        // Enumerate rechecks reparse attributes before traversing.
                        Enumerate(dir, row, delegate(FileSystemInfo child) {
                            if (Inspect(child, row, true)) pending.Push((DirectoryInfo)child);
                        });
                    }
                }
                CheckStop();
            }
            catch (ScanStopped)
            {
                row.Interrupted = true;
                Issue(row, item.FullName, "Row interrupted; counts and size may be incomplete.");
                WriteTop(csv, row, item.FullName);
                throw;
            }
            WriteTop(csv, row, item.FullName);
        }

        private void WriteTop(StreamWriter csv, Row row, string fullName)
        {
            if (Csv.SafeName(row.Name) != row.Name)
                Line("CSV NAME PROTECTED | Original: " + fullName);
            Csv.WriteRow(csv, row);
            lock (gate) { rows++; }
        }

        private static StreamWriter NewWriter(string path)
        {
            return new StreamWriter(new FileStream(path, FileMode.CreateNew, FileAccess.Write, FileShare.Read),
                                    new UTF8Encoding(true));
        }

        private void Run()
        {
            string tmpCsv = "", tmpLog = "", finalCsv = "", finalLog = "";
            string outcome = "ERROR", detail = "Scan did not finish.";
            try
            {
                Validate();
                string stem = "Folder_Report_" + DateTime.Now.ToString("yyyyMMdd_HHmmss", CultureInfo.InvariantCulture) +
                    "_" + Guid.NewGuid().ToString("N").Substring(0, 8);
                tmpCsv = Path.Combine(destination, stem + ".csv.tmp");
                tmpLog = Path.Combine(destination, stem + ".log.tmp");
                using (StreamWriter lw = NewWriter(tmpLog))
                {
                    log = lw;
                    Line("Folder Properties Scanner v1.1.3 | Metadata scan; sensitive information.");
                    Line("Source: " + source);
                    Line("Destination: " + destination);
                    Line("Pacing: " + (effectiveRate == 0 ? "LOCAL NATIVE SPEED (no pacing delay)." :
                         "NETWORK/UNKNOWN, average target " + effectiveRate +
                         " enumeration attempts/sec, small batches. Not a server IOPS cap."));
                    Line("Limits: No entry limit; time limit: " +
                         (opt.MaxMinutes == 0 ? "none" : opt.MaxMinutes.ToString(CultureInfo.InvariantCulture) + " minutes") +
                         ". Links skipped.");
                    using (StreamWriter csv = NewWriter(tmpCsv))
                    {
                        csv.WriteLine("Name,Type,Size,Size in Bytes,Files Count,Folders Count,Scan Status,Issue Count");
                        try
                        {
                            Enumerate(new DirectoryInfo(source), null, delegate(FileSystemInfo entry) { ScanTop(entry, csv); });
                            outcome = issues == 0 ? "COMPLETE" : "PARTIAL";
                            detail = issues == 0 ? "Scan completed with no detected errors." :
                                "Scan finished with warnings. Some data is incomplete.";
                        }
                        catch (ScanStopped stop)
                        {
                            outcome = "PARTIAL";
                            detail = stop.Message + " Unvisited items are omitted.";
                            Line("STOP | " + detail);
                        }
                        // Unhandled exceptions intentionally leave .tmp files; not published as normal reports.
                        csv.Flush();
                    }
                    Line("SUMMARY | Status: " + outcome + " | Rows: " + rows + " | Visited entries: " + entries +
                         " | Issues: " + issues + " | Elapsed seconds: " + clock.Elapsed.TotalSeconds.ToString("F1", CultureInfo.InvariantCulture));
                    Line("SUMMARY | " + detail);
                    lw.Flush();
                }
                // Publish log first. CSV name always carries whole-scan status.
                string candidateLog = Path.Combine(destination, stem + "_" + outcome + ".log.txt");
                string candidateCsv = Path.Combine(destination, stem + "_" + outcome + ".csv");
                File.Move(tmpLog, candidateLog);
                finalLog = candidateLog;
                File.Move(tmpCsv, candidateCsv);
                finalCsv = candidateCsv;
            }
            catch (ScanStopped stop)
            {
                outcome = "CANCELLED";
                detail = stop.Message + " No report was created.";
            }
            catch (Exception ex)
            {
                outcome = "ERROR";
                detail = ex.GetType().Name + ": " + ex.Message;
                if (!String.IsNullOrEmpty(tmpCsv) || !String.IsNullOrEmpty(tmpLog))
                    detail += " Unpublished .tmp files may remain in the report folder; do not rely on them.";
            }
            finally
            {
                lock (gate)
                {
                    result = outcome; message = detail; report = finalCsv; logPath = finalLog;
                    current = outcome;
                    done = true;
                }
            }
        }
    }

    internal sealed class ScannerForm : Form
    {
        private readonly TextBox source = new TextBox();
        private readonly TextBox destination = new TextBox();
        private readonly NumericUpDown rate = new NumericUpDown();
        private readonly NumericUpDown maxMinutes = new NumericUpDown();
        private readonly Button browseSource = new Button();
        private readonly Button browseOutput = new Button();
        private readonly Button start = new Button();
        private readonly Button stop = new Button();
        private readonly Button openCsv = new Button();
        private readonly Button openLog = new Button();
        private readonly Button openOutput = new Button();
        private readonly ProgressBar progress = new ProgressBar();
        private readonly Label statistics = new Label();
        private readonly TextBox status = new TextBox();
        private readonly System.Windows.Forms.Timer timer = new System.Windows.Forms.Timer();
        private Stopwatch elapsed;
        private Scanner worker;
        private Snapshot last;
        private bool cancelling;

        private Label LabelAt(string text, int x, int y, int w, int h)
        {
            Label l = new Label { Text = text, Location = new Point(x,y), Size = new Size(w,h) };
            Controls.Add(l); return l;
        }

        private void Place(Control c, int x, int y, int w, int h)
        {
            c.Location = new Point(x,y); c.Size = new Size(w,h); Controls.Add(c);
        }

        private void NumberBox(NumericUpDown box, int min, int max, int value, int x)
        {
            box.Minimum = min; box.Maximum = max; box.Value = value;
            box.ThousandsSeparator = true;
            Place(box, x, 248, 160, 30);
        }

        public ScannerForm()
        {
            Text = "Folder Properties Scanner v1.1.3 - Business Security Edition";
            // Prevent implicit font scaling of only the form before controls are created.
            AutoScaleMode = AutoScaleMode.None;
            SuspendLayout();
            Font = new Font("Segoe UI", 10F);
            BackColor = Color.WhiteSmoke;
            FormBorderStyle = FormBorderStyle.FixedDialog;
            MaximizeBox = false;
            StartPosition = FormStartPosition.CenterScreen;
            try { Icon = System.Drawing.Icon.ExtractAssociatedIcon(Application.ExecutablePath); } catch {}

            Panel header = new Panel { BackColor = Color.FromArgb(23,54,93), Location = new Point(0,0), Size = new Size(760,86), Dock = DockStyle.Top };
            Label title = new Label { Text = "Folder Properties Scanner", ForeColor = Color.White, Font = new Font("Segoe UI", 19, FontStyle.Bold),
                Location = new Point(20,10), Size = new Size(720,38) };
            Label subtitle = new Label { Text = "Business Security Edition  |  Local and network directory reporting",
                ForeColor = Color.WhiteSmoke, Location = new Point(22,51), Size = new Size(716,25) };
            header.Controls.Add(title); header.Controls.Add(subtitle); Controls.Add(header);

            LabelAt("Source folder (drive path or UNC share)", 20, 99, 720, 24);
            Place(source, 20, 124, 590, 30);
            browseSource.Text = "Browse...";
            Place(browseSource, 620, 121, 120, 34);
            browseSource.Click += delegate { Browse(source); };

            LabelAt("Report destination (approved local folder, outside source)", 20, 165, 720, 24);
            destination.Text = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
            Place(destination, 20, 190, 590, 30);
            browseOutput.Text = "Browse...";
            Place(browseOutput, 620, 187, 120, 34);
            browseOutput.Click += delegate { Browse(destination); };

            LabelAt("Network rate / sec", 20, 224, 230, 22);
            LabelAt("Time limit (min; 0 = unlimited)", 360, 224, 380, 22);
            NumberBox(rate, 5, 2000, 500, 20);
            NumberBox(maxMinutes, 0, 60, 15, 360);
            LabelAt("No entry limit. Local: native speed. Network: average pacing (5-2,000/sec).", 20, 280, 720, 25);

            start.Text = "Generate CSV Report"; start.BackColor = Color.RoyalBlue;
            start.ForeColor = Color.White; start.FlatStyle = FlatStyle.Flat;
            Place(start, 20, 310, 470, 40);
            stop.Text = "Cancel Scan"; stop.Enabled = false;
            Place(stop, 500, 310, 240, 40);
            start.Click += delegate { BeginScan(); };
            stop.Click += delegate { RequestCancel(); };

            progress.Style = ProgressBarStyle.Blocks;
            Place(progress, 20, 362, 720, 18);
            Place(statistics, 20, 387, 720, 24);
            statistics.Text = "Entries visited: 0  |  Report rows: 0  |  Issues: 0";
            status.Multiline = true; status.ReadOnly = true; status.ScrollBars = ScrollBars.Vertical;
            status.Text = "Ready. Six original columns plus Scan Status and Issue Count. File and directory links are skipped.";
            Place(status, 20, 416, 720, 86);

            openCsv.Text = "Open Report"; openCsv.Enabled = false;
            openLog.Text = "Open Error Log"; openLog.Enabled = false;
            openOutput.Text = "Open Output Folder";
            Place(openCsv, 20, 513, 230, 35); Place(openLog, 265, 513, 230, 35); Place(openOutput, 510, 513, 230, 35);
            openCsv.Click += delegate { if (last != null) Open(last.Report); };
            openLog.Click += delegate { if (last != null) Open(last.Log); };
            openOutput.Click += delegate { OpenDirectory(last != null && !String.IsNullOrEmpty(last.Report) ? Path.GetDirectoryName(last.Report) : destination.Text); };
            timer.Interval = 250; timer.Tick += delegate { Poll(); };
            FormClosing += delegate(object sender, FormClosingEventArgs e) {
                if (worker != null)
                {
                    e.Cancel = true; RequestCancel();
                }
            };
            ClientSize = new Size(760, 563);
            ResumeLayout(true);
        }

        private void Browse(TextBox box)
        {
            using (FolderBrowserDialog dialog = new FolderBrowserDialog())
            {
                dialog.Description = "Select an approved folder";
                dialog.ShowNewFolderButton = false;
                if (dialog.ShowDialog(this) == DialogResult.OK) box.Text = dialog.SelectedPath;
            }
        }

        private void OpenDirectory(string path)
        {
            if (!Directory.Exists(path))
            {
                MessageBox.Show(this, "Report folder does not exist or is unavailable.", "Unable to open", MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            Open(Path.GetFullPath(path));
        }

        private void Open(string path)
        {
            if (String.IsNullOrWhiteSpace(path)) return;
            try
            {
                Process.Start(new ProcessStartInfo(path) { UseShellExecute = true });
            }
            catch (Exception ex) { MessageBox.Show(this, ex.Message, "Unable to open", MessageBoxButtons.OK, MessageBoxIcon.Warning); }
        }

        private void EnableInputs(bool enabled)
        {
            source.Enabled = destination.Enabled = browseSource.Enabled = browseOutput.Enabled =
                rate.Enabled = maxMinutes.Enabled = start.Enabled = enabled;
            openOutput.Enabled = enabled;
            stop.Enabled = !enabled;
        }

        private void BeginScan()
        {
            if (worker != null) return;
            if (String.IsNullOrWhiteSpace(source.Text) || String.IsNullOrWhiteSpace(destination.Text))
            {
                MessageBox.Show(this, "Enter the source and report destination.", "Paths required",
                    MessageBoxButtons.OK, MessageBoxIcon.Warning);
                return;
            }
            last = null; cancelling = false; openCsv.Enabled = openLog.Enabled = false;
            EnableInputs(false);
            progress.Style = ProgressBarStyle.Marquee; progress.MarqueeAnimationSpeed = 30;
            status.Text = "Preparing scan. Do not run multiple scans on the same share without IT approval.";
            statistics.Text = "Entries visited: 0  |  Report rows: 0  |  Issues: 0";
            status.ForeColor = Color.Black;
            elapsed = Stopwatch.StartNew();
            worker = new Scanner(new Options { Source = source.Text, Destination = destination.Text,
                Rate = (int)rate.Value, MaxMinutes = (int)maxMinutes.Value });
            worker.Start(); timer.Start();
        }

        private void RequestCancel()
        {
            if (worker == null || cancelling) return;
            cancelling = true; worker.Cancel(); stop.Enabled = false;
            status.Text = "Cancellation requested. Waiting for the current filesystem operation to return. A stalled network I/O call may take longer.";
        }

        private void Poll()
        {
            if (worker == null) return;
            Snapshot s = worker.Read();
            TimeSpan duration = elapsed.Elapsed;
            string elapsedText = String.Format(CultureInfo.InvariantCulture, "{0:00}:{1:00}:{2:00}",
                (long)duration.TotalHours, duration.Minutes, duration.Seconds);
            statistics.Text = String.Format(CultureInfo.CurrentCulture,
                "Entries visited: {0:N0}  |  Rows: {1:N0}  |  Issues: {2:N0}  |  Elapsed: {3}",
                s.Entries, s.Rows, s.Issues, elapsedText);
            if (!s.Done)
            {
                if (!cancelling) status.Text = s.Current;
                return;
            }
            timer.Stop(); elapsed.Stop(); last = s; worker.Release(); worker = null;
            progress.MarqueeAnimationSpeed = 0; progress.Style = ProgressBarStyle.Blocks;
            progress.Value = s.Result == "COMPLETE" ? 100 : 0;
            status.ForeColor = s.Result == "COMPLETE" ? Color.DarkGreen :
                s.Result == "PARTIAL" ? Color.DarkOrange : Color.DarkRed;
            status.Text = s.Result + " | " + s.Message + Environment.NewLine +
                (String.IsNullOrEmpty(s.Report) ? "No final CSV published." : "CSV: " + s.Report) +
                (String.IsNullOrEmpty(s.Log) ? "" : Environment.NewLine + "Log: " + s.Log);
            EnableInputs(true);
            openCsv.Enabled = !String.IsNullOrEmpty(s.Report);
            openLog.Enabled = !String.IsNullOrEmpty(s.Log);
        }
    }

    public static class App
    {
        public static void Run()
        {
            if (Thread.CurrentThread.GetApartmentState() == ApartmentState.STA)
            {
                Show();
                return;
            }
            Exception failure = null;
            Thread t = new Thread(delegate() { try { Show(); } catch (Exception e) { failure = e; } });
            t.SetApartmentState(ApartmentState.STA);
            t.Start(); t.Join();
            if (failure != null) throw new InvalidOperationException("GUI startup failed.", failure);
        }
        private static void Show()
        {
            Application.EnableVisualStyles();
            using (ScannerForm form = new ScannerForm()) Application.Run(form);
        }
    }
}
'@
    }
    [FolderScannerBusinessV113.App]::Run()
}
catch {
    [void][System.Windows.Forms.MessageBox]::Show(
        $_.Exception.Message,
        'Folder Scanner startup error',
        [System.Windows.Forms.MessageBoxButtons]::OK,
        [System.Windows.Forms.MessageBoxIcon]::Error
    )
}
