// Show-DirTreeStats 3.1.0: sequential, resumable filesystem metadata scanner.
// C# usage: using (var scan = new Scanner(roots, new ScanOptions { RetainDepth = 1 }))
//          { while (scan.Step(4096)) { /* update progress/check cancellation */ }
//            ScanResult result = scan.Result; }
// Step returns true while more work remains. Dispose before completion cancels;
// callers must not present a cancelled Result as a completed inventory.
using System;
using System.Collections.Generic;
using System.IO;
using System.IO.Enumeration;
using System.Security;

namespace DirTreeStats.V3_1_0
{
    public sealed class ScanOptions
    {
        public int ScanDepth { get; set; } = int.MaxValue;
        public int RetainDepth { get; set; } = int.MaxValue;
        public string[] ExcludeDirectory { get; set; } = Array.Empty<string>();
        public string[] ExcludeFile { get; set; } = Array.Empty<string>();
        public bool FailOnError { get; set; }
        public int ErrorSampleLimit { get; set; } = 20;
    }

    public sealed class ScanIssue
    {
        public string Path { get; internal set; }
        public string Operation { get; internal set; }
        public string Message { get; internal set; }
        public string ExceptionType { get; internal set; }
    }

    public sealed class ScanFailureException : Exception
    {
        public string ScanPath { get; }
        public string Operation { get; }
        internal ScanFailureException(string path, string operation, Exception inner)
            : base("Cannot " + operation + " '" + path + "': " + inner.Message, inner)
        {
            ScanPath = path;
            Operation = operation;
        }
    }

    public sealed class Node
    {
        public string Path { get; internal set; }
        public string Name { get; internal set; }
        public string RootPath { get; internal set; }
        public int Depth { get; internal set; }
        public List<Node> Children { get; internal set; }
        public long DirectFiles { get; internal set; }
        public long DirectBytes { get; internal set; }
        public long TotalFiles { get; internal set; }
        public long TotalBytes { get; internal set; }
        // Discovered non-link/non-excluded directory entries, including those at
        // the depth boundary. The root itself is not included in these counts.
        public long DirectDirectories { get; internal set; }
        public long TotalDirectories { get; internal set; }
        public DateTime LastWriteTimeUtc { get; internal set; }
        public DateTime CreationTimeUtc { get; internal set; }
        // Maximum modified time of successfully counted files, not folders.
        public DateTime? NewestFileTimeUtc { get; internal set; }
        public long ScanErrors { get; internal set; }
        public long SkippedDirectories { get; internal set; }
        public long ExcludedDirectories { get; internal set; }
        public long ExcludedFiles { get; internal set; }
        public long SkippedReparsePoints { get; internal set; }
        public bool IsReparsePointRoot { get; internal set; }

        internal Node(string path, string name, string root, int depth, bool retained)
        {
            Path = path;
            Name = name;
            RootPath = root;
            Depth = depth;
            // Hidden nodes exist only as active stack frames, with no child list.
            Children = retained ? new List<Node>() : null;
            LastWriteTimeUtc = DateTime.SpecifyKind(DateTime.MinValue, DateTimeKind.Utc);
            CreationTimeUtc = DateTime.SpecifyKind(DateTime.MinValue, DateTimeKind.Utc);
        }
    }

    public sealed class ScanResult
    {
        public List<Node> Roots { get; } = new List<Node>();
        public List<ScanIssue> Errors { get; } = new List<ScanIssue>();
        public long ScanErrors { get; internal set; }
        public bool Cancelled { get; internal set; }
    }

    // Deterministic sibling/root ordering without invoking a PowerShell callback
    // for every comparison. Null newest-file dates always sort last.
    public static class NodeSorter
    {
        private enum SortKey { Name, Size, Files, Modified, Created, NewestFile, DirectSize, DirectFiles, None }

        private struct IndexedNode
        {
            internal Node Node;
            internal int Index;
        }

        public static Node[] Sort(IEnumerable<Node> nodes, string sortBy, string order)
        {
            if (nodes == null) throw new ArgumentNullException(nameof(nodes));
            SortKey key;
            // Enum.TryParse accepts integer text, so also require a named member.
            if (sortBy == null || !Enum.TryParse(sortBy, true, out key) ||
                !string.Equals(Enum.GetName(typeof(SortKey), key), sortBy, StringComparison.OrdinalIgnoreCase))
                throw new ArgumentException("Unknown directory sort property.", nameof(sortBy));
            bool descending;
            if (string.Equals(order, "Auto", StringComparison.OrdinalIgnoreCase))
                descending = key != SortKey.Name;
            else if (string.Equals(order, "Ascending", StringComparison.OrdinalIgnoreCase))
                descending = false;
            else if (string.Equals(order, "Descending", StringComparison.OrdinalIgnoreCase))
                descending = true;
            else
                throw new ArgumentException("Sort order must be Auto, Ascending, or Descending.", nameof(order));

            var copy = new List<Node>(nodes);
            for (int i = 0; i < copy.Count; i++)
                if (copy[i] == null) throw new ArgumentException("Directory nodes must not contain null.", nameof(nodes));
            if (copy.Count < 2 || key == SortKey.None) return copy.ToArray();

            var indexed = new IndexedNode[copy.Count];
            for (int i = 0; i < copy.Count; i++) indexed[i] = new IndexedNode { Node = copy[i], Index = i };
            Array.Sort(indexed, (left, right) =>
            {
                Node a = left.Node, b = right.Node;
                int comparison;
                // Treat a null newest-file timestamp as unknown/empty, never as
                // the most recent value when descending order is requested.
                if (key == SortKey.NewestFile && a.NewestFileTimeUtc.HasValue != b.NewestFileTimeUtc.HasValue)
                    return a.NewestFileTimeUtc.HasValue ? -1 : 1;
                switch (key)
                {
                    case SortKey.Name: comparison = StringComparer.OrdinalIgnoreCase.Compare(a.Name, b.Name); break;
                    case SortKey.Size: comparison = a.TotalBytes.CompareTo(b.TotalBytes); break;
                    case SortKey.Files: comparison = a.TotalFiles.CompareTo(b.TotalFiles); break;
                    case SortKey.Modified: comparison = a.LastWriteTimeUtc.CompareTo(b.LastWriteTimeUtc); break;
                    case SortKey.Created: comparison = a.CreationTimeUtc.CompareTo(b.CreationTimeUtc); break;
                    case SortKey.NewestFile: comparison = Nullable.Compare(a.NewestFileTimeUtc, b.NewestFileTimeUtc); break;
                    case SortKey.DirectSize: comparison = a.DirectBytes.CompareTo(b.DirectBytes); break;
                    case SortKey.DirectFiles: comparison = a.DirectFiles.CompareTo(b.DirectFiles); break;
                    default: throw new InvalidOperationException("Unknown directory sort property.");
                }
                if (comparison != 0) return descending ? -comparison : comparison;
                comparison = StringComparer.OrdinalIgnoreCase.Compare(a.Name, b.Name);
                if (comparison != 0) return comparison;
                comparison = StringComparer.Ordinal.Compare(a.Name, b.Name);
                if (comparison != 0) return comparison;
                comparison = StringComparer.Ordinal.Compare(a.Path, b.Path);
                return comparison != 0 ? comparison : left.Index.CompareTo(right.Index);
            });
            var result = new Node[indexed.Length];
            for (int i = 0; i < indexed.Length; i++) result[i] = indexed[i].Node;
            return result;
        }
    }

    // Flat output rows do not retain scanner nodes or child collections. They
    // keep exact values for Export-Csv/JSON and avoid per-row PSObject creation.
    public sealed class ResultRow
    {
        public string Version => "3.1.0";
        public string Path { get; }
        public string Name { get; }
        public string RootPath { get; }
        public string ParentPath { get; }
        public int Depth { get; }
        public long DirectFiles { get; }
        public long DirectBytes { get; }
        public long TotalFiles { get; }
        public long TotalBytes { get; }
        public long DirectDirectories { get; }
        public long TotalDirectories { get; }
        public DateTime LastWriteTimeUtc { get; }
        public DateTime CreationTimeUtc { get; }
        public DateTime? NewestFileTimeUtc { get; }
        public bool Incomplete { get; }
        public bool Truncated { get; }
        public long ScanErrors { get; }
        public long SkippedDirectories { get; }
        public long ExcludedDirectories { get; }
        public long ExcludedFiles { get; }
        public long SkippedReparsePoints { get; }
        public bool HasExclusions { get; }
        public bool IsReparsePointRoot { get; }
        public int OmittedChildren { get; }
        public double PercentOfParent { get; }
        public DateTime ScanStartedUtc { get; }
        public DateTime ScanCompletedUtc { get; }

        internal ResultRow(Node node, Node parent, int omitted, DateTime started, DateTime completed)
        {
            Path = node.Path; Name = node.Name; RootPath = node.RootPath;
            ParentPath = parent == null ? null : parent.Path;
            Depth = node.Depth;
            DirectFiles = node.DirectFiles; DirectBytes = node.DirectBytes;
            TotalFiles = node.TotalFiles; TotalBytes = node.TotalBytes;
            DirectDirectories = node.DirectDirectories; TotalDirectories = node.TotalDirectories;
            LastWriteTimeUtc = node.LastWriteTimeUtc; CreationTimeUtc = node.CreationTimeUtc;
            NewestFileTimeUtc = node.NewestFileTimeUtc;
            ScanErrors = node.ScanErrors; SkippedDirectories = node.SkippedDirectories;
            ExcludedDirectories = node.ExcludedDirectories; ExcludedFiles = node.ExcludedFiles;
            SkippedReparsePoints = node.SkippedReparsePoints;
            Truncated = SkippedDirectories > 0;
            Incomplete = ScanErrors > 0 || Truncated;
            HasExclusions = ExcludedDirectories > 0 || ExcludedFiles > 0 || SkippedReparsePoints > 0;
            IsReparsePointRoot = node.IsReparsePointRoot; OmittedChildren = omitted;
            long parentBytes = parent == null ? node.TotalBytes : parent.TotalBytes;
            PercentOfParent = parentBytes > 0 ? 100.0 * TotalBytes / parentBytes : 0.0;
            ScanStartedUtc = started; ScanCompletedUtc = completed;
        }
    }

    public sealed class DisplayRow
    {
        public bool Marker { get; internal set; }
        public ResultRow Value { get; internal set; }
        public string Label { get; internal set; }
        // The PowerShell renderer fills these once after column-width discovery.
        public string Files { get; set; }
        public string Size { get; set; }
        public string Status { get; set; }
    }

    public static class Projector
    {
        private struct Frame
        {
            internal Node Node;
            internal Node Parent;
            internal string Prefix;
            internal string ChildPrefix;
            internal string Marker;
        }

        public static List<DisplayRow> Build(IEnumerable<Node> roots, int level, int top,
            string sortBy, string order, bool ascii, bool table, DateTime started, DateTime completed)
        {
            if (level < 0) throw new ArgumentOutOfRangeException(nameof(level));
            if (top < 0) throw new ArgumentOutOfRangeException(nameof(top));
            var rows = new List<DisplayRow>();
            var frames = new Stack<Frame>();
            Node[] sortedRoots = NodeSorter.Sort(roots, sortBy, order);
            for (int i = sortedRoots.Length - 1; i >= 0; i--)
                frames.Push(new Frame { Node = sortedRoots[i], Prefix = string.Empty, ChildPrefix = string.Empty });
            while (frames.Count > 0)
            {
                Frame frame = frames.Pop();
                if (frame.Marker != null)
                {
                    rows.Add(new DisplayRow { Marker = true, Label = frame.Marker });
                    continue;
                }
                Node node = frame.Node;
                Node[] children = node.Depth < level
                    ? NodeSorter.Sort(node.Children, sortBy, order) : Array.Empty<Node>();
                int take = top > 0 ? Math.Min(children.Length, top) : children.Length;
                int omitted = children.Length - take;
                string label = table ? new string(' ', checked(node.Depth * 2)) + node.Name : frame.Prefix + node.Name;
                rows.Add(new DisplayRow
                {
                    Value = new ResultRow(node, frame.Parent, omitted, started, completed),
                    Label = TerminalText.SafeLabel(label)
                });
                if (omitted > 0)
                {
                    string branch = ascii ? "\\-- " : "└── ";
                    string prefix = table ? new string(' ', checked((node.Depth + 1) * 2)) : frame.ChildPrefix + branch;
                    frames.Push(new Frame { Marker = prefix + omitted.ToString(System.Globalization.CultureInfo.InvariantCulture) + " more directories (included in totals)" });
                }
                for (int i = take - 1; i >= 0; i--)
                {
                    bool last = i == take - 1 && omitted == 0;
                    string branch = ascii ? (last ? "\\-- " : "+-- ") : (last ? "└── " : "├── ");
                    string continuation = last ? "    " : (ascii ? "|   " : "│   ");
                    frames.Push(new Frame
                    {
                        Node = children[i], Parent = node,
                        Prefix = frame.ChildPrefix + branch,
                        ChildPrefix = frame.ChildPrefix + continuation
                    });
                }
            }
            return rows;
        }
    }

    // Conservative terminal widths for common CJK/emoji characters. Ambiguous
    // glyph widths still depend on the host font; exact paths stay in ResultRow.
    public static class TerminalText
    {
        public static string SafeLabel(string text)
        {
            if (string.IsNullOrEmpty(text)) return text ?? string.Empty;
            System.Text.StringBuilder builder = null;
            for (int i = 0; i < text.Length; i++)
            {
                char c = text[i];
                var category = char.GetUnicodeCategory(c);
                bool escape = category == System.Globalization.UnicodeCategory.Control ||
                    category == System.Globalization.UnicodeCategory.Format;
                if (escape)
                {
                    if (builder == null)
                    {
                        builder = new System.Text.StringBuilder(text.Length + 8);
                        builder.Append(text, 0, i);
                    }
                    builder.Append("\\u");
                    builder.Append(((int)c).ToString("X4", System.Globalization.CultureInfo.InvariantCulture));
                }
                else if (builder != null) builder.Append(c);
            }
            return builder == null ? text : builder.ToString();
        }

        public static int MeasureCells(string text)
        {
            if (string.IsNullOrEmpty(text)) return 0;
            int width = 0;
            foreach (var rune in text.EnumerateRunes())
            {
                int cp = rune.Value;
                var category = System.Text.Rune.GetUnicodeCategory(rune);
                if (category == System.Globalization.UnicodeCategory.NonSpacingMark ||
                    category == System.Globalization.UnicodeCategory.EnclosingMark) continue;
                bool wide = (cp >= 0x1100 && cp <= 0x115f) ||
                    (cp >= 0x2e80 && cp <= 0xa4cf) || (cp >= 0xac00 && cp <= 0xd7a3) ||
                    (cp >= 0xf900 && cp <= 0xfaff) || (cp >= 0xfe10 && cp <= 0xfe6f) ||
                    (cp >= 0xff01 && cp <= 0xff60) || (cp >= 0x1f300 && cp <= 0x1faff) ||
                    (cp >= 0x20000 && cp <= 0x3fffd);
                width = checked(width + (wide ? 2 : 1));
            }
            return width;
        }

        public static string FitLabel(string text, int cells, bool ascii, bool noClip)
        {
            if (cells < 0) throw new ArgumentOutOfRangeException(nameof(cells));
            text = text ?? string.Empty;
            int width = MeasureCells(text);
            if (noClip || width <= cells) return text + new string(' ', Math.Max(0, cells - width));
            string ending = ascii ? "..." : "…";
            if (ending.Length > cells) ending = ending.Substring(0, cells);
            int budget = Math.Max(0, cells - ending.Length);
            var builder = new System.Text.StringBuilder();
            var enumerator = System.Globalization.StringInfo.GetTextElementEnumerator(text);
            int used = 0;
            while (enumerator.MoveNext())
            {
                string element = enumerator.GetTextElement();
                int elementWidth = MeasureCells(element);
                if (used + elementWidth > budget) break;
                builder.Append(element);
                used += elementWidth;
            }
            builder.Append(ending);
            builder.Append(' ', Math.Max(0, cells - used - ending.Length));
            return builder.ToString();
        }
    }

    public sealed class Scanner : IDisposable
    {
        private enum EntryKind { File, Directory, Link, ExcludedDirectory, ExcludedFile, Error }

        // This value contains no name/path strings for ordinary included files.
        private struct Entry
        {
            internal EntryKind Kind;
            internal string FullPath;
            internal string Name;
            internal long Length;
            internal DateTime ModifiedUtc;
            internal DateTime CreatedUtc;
            internal Exception Error;
        }

        private sealed class Frame
        {
            internal Node Data;
            internal bool Opened;
            internal bool SkipEnumeration;
            internal IEnumerator<Entry> Enumerator;
            internal Frame(Node data) { Data = data; }
        }

        private readonly string[] _roots;
        private readonly int _scanDepth;
        private readonly int _retainDepth;
        private readonly bool _failOnError;
        private readonly int _errorSampleLimit;
        private readonly string[] _excludeDirectories;
        private readonly string[] _excludeFiles;
        private readonly EnumerationOptions _enumerationOptions;
        private readonly FileSystemEnumerable<Entry>.FindTransform _transform;
        private readonly Stack<Frame> _frames = new Stack<Frame>();
        private int _nextRoot;
        private bool _disposed;
        private bool _failed;

        public bool IsComplete { get; private set; }
        public ScanResult Result { get; } = new ScanResult();
        public long FilesVisited { get; private set; }
        public long DirectoriesVisited { get; private set; }
        public long BytesVisited { get; private set; }
        public long EntriesVisited { get; private set; }
        public string CurrentPath { get; private set; } = string.Empty;
        public string Phase { get; private set; } = "Ready";

        public Scanner(string[] roots, ScanOptions options)
        {
            if (roots == null || roots.Length == 0)
                throw new ArgumentException("At least one filesystem root is required.", nameof(roots));
            if (options == null) throw new ArgumentNullException(nameof(options));
            if (options.ScanDepth < 0) throw new ArgumentOutOfRangeException(nameof(options.ScanDepth));
            if (options.RetainDepth < 0) throw new ArgumentOutOfRangeException(nameof(options.RetainDepth));
            if (options.ErrorSampleLimit < 0 || options.ErrorSampleLimit > 10000)
                throw new ArgumentOutOfRangeException(nameof(options.ErrorSampleLimit));

            _roots = new string[roots.Length];
            for (int i = 0; i < roots.Length; i++)
            {
                if (string.IsNullOrWhiteSpace(roots[i]))
                    throw new ArgumentException("Root paths must not be blank.", nameof(roots));
                _roots[i] = System.IO.Path.GetFullPath(roots[i]);
            }
            _scanDepth = options.ScanDepth;
            _retainDepth = options.RetainDepth;
            _failOnError = options.FailOnError;
            _errorSampleLimit = options.ErrorSampleLimit;
            _excludeDirectories = CopyPatterns(options.ExcludeDirectory, nameof(options.ExcludeDirectory));
            _excludeFiles = CopyPatterns(options.ExcludeFile, nameof(options.ExcludeFile));
            _enumerationOptions = new EnumerationOptions
            {
                AttributesToSkip = 0,
                IgnoreInaccessible = false,
                RecurseSubdirectories = false,
                ReturnSpecialDirectories = false,
                MatchType = MatchType.Simple,
                MatchCasing = MatchCasing.CaseInsensitive
            };
            _transform = Transform;
        }

        // Budget covers entries, opening directories, and completing frames.
        // It bounds managed work, not the duration of any single OS I/O request.
        public bool Step(int maxEntries)
        {
            if (_disposed) throw new ObjectDisposedException(nameof(Scanner));
            if (maxEntries < 1) throw new ArgumentOutOfRangeException(nameof(maxEntries));
            if (IsComplete) return false;

            try
            {
                for (int work = 0; work < maxEntries && !IsComplete; work++)
                {
                    if (_frames.Count == 0)
                    {
                        if (_nextRoot == _roots.Length)
                        {
                            Complete();
                            break;
                        }
                        StartRoot(_roots[_nextRoot++]);
                        continue;
                    }

                    Frame frame = _frames.Peek();
                    CurrentPath = frame.Data.Path;
                    if (!frame.Opened)
                    {
                        OpenFrame(frame);
                        continue;
                    }
                    if (frame.Enumerator == null)
                    {
                        FinishFrame();
                        continue;
                    }

                    Phase = "Scanning";
                    bool found;
                    try
                    {
                        found = frame.Enumerator.MoveNext();
                    }
                    catch (Exception exception) when (IsFilesystemError(exception))
                    {
                        RecordIssue(frame.Data, frame.Data.Path, "enumerate directory", exception);
                        FinishFrame();
                        continue;
                    }
                    if (!found)
                    {
                        FinishFrame();
                        continue;
                    }
                    checked { EntriesVisited++; }
                    ProcessEntry(frame, frame.Enumerator.Current);
                }

                if (_frames.Count == 0 && _nextRoot == _roots.Length) Complete();
                return !IsComplete;
            }
            catch
            {
                _failed = true;
                Phase = "Failed";
                ReleaseFrames();
                _disposed = true;
                throw;
            }
        }

        private void StartRoot(string path)
        {
            var directory = new DirectoryInfo(path);
            string name = directory.Name;
            if (string.IsNullOrEmpty(name)) name = directory.FullName;
            var node = new Node(directory.FullName, name, directory.FullName, 0, true);
            Result.Roots.Add(node);
            var frame = new Frame(node);
            CurrentPath = node.Path;
            Phase = "Scanning";
            try
            {
                FileAttributes attributes = directory.Attributes;
                if ((int)attributes == -1)
                    throw new DirectoryNotFoundException("The root directory disappeared or is unavailable.");
                if ((attributes & FileAttributes.Directory) == 0)
                    throw new IOException("The requested root is not a directory.");
                node.LastWriteTimeUtc = directory.LastWriteTimeUtc;
                node.CreationTimeUtc = directory.CreationTimeUtc;
                node.IsReparsePointRoot = (attributes & FileAttributes.ReparsePoint) != 0;
            }
            catch (Exception exception) when (IsFilesystemError(exception))
            {
                frame.SkipEnumeration = true;
                RecordIssue(node, node.Path, "read root metadata", exception);
            }
            _frames.Push(frame);
        }

        private void OpenFrame(Frame frame)
        {
            frame.Opened = true;
            if (frame.SkipEnumeration) return;
            checked { DirectoriesVisited++; }
            Phase = "Scanning";
            try
            {
                frame.Enumerator = new FileSystemEnumerable<Entry>(
                    frame.Data.Path, _transform, _enumerationOptions).GetEnumerator();
            }
            catch (Exception exception) when (IsFilesystemError(exception))
            {
                RecordIssue(frame.Data, frame.Data.Path, "open directory", exception);
            }
        }

        private Entry Transform(ref FileSystemEntry entry)
        {
            try
            {
                FileAttributes attributes = entry.Attributes;
                if ((int)attributes == -1)
                    throw new FileNotFoundException("The filesystem entry disappeared while reading metadata.");
                if ((attributes & FileAttributes.ReparsePoint) != 0)
                    return new Entry { Kind = EntryKind.Link };

                if ((attributes & FileAttributes.Directory) != 0)
                {
                    if (MatchesAny(_excludeDirectories, entry.FileName))
                        return new Entry { Kind = EntryKind.ExcludedDirectory };
                    return new Entry
                    {
                        Kind = EntryKind.Directory,
                        FullPath = entry.ToFullPath(),
                        Name = entry.FileName.ToString(),
                        ModifiedUtc = entry.LastWriteTimeUtc.UtcDateTime,
                        CreatedUtc = entry.CreationTimeUtc.UtcDateTime
                    };
                }

                if (MatchesAny(_excludeFiles, entry.FileName))
                    return new Entry { Kind = EntryKind.ExcludedFile };
                // Read every required field before reporting a counted file.
                long length = entry.Length;
                if (length < 0) throw new IOException("The filesystem returned a negative file length.");
                DateTime modifiedUtc = entry.LastWriteTimeUtc.UtcDateTime;
                return new Entry { Kind = EntryKind.File, Length = length, ModifiedUtc = modifiedUtc };
            }
            catch (Exception exception) when (IsFilesystemError(exception))
            {
                return new Entry
                {
                    Kind = EntryKind.Error,
                    FullPath = entry.ToFullPath(),
                    Error = exception
                };
            }
        }

        private void ProcessEntry(Frame frame, Entry entry)
        {
            Node node = frame.Data;
            checked
            {
                switch (entry.Kind)
                {
                    case EntryKind.File:
                        node.DirectFiles++;
                        node.DirectBytes += entry.Length;
                        node.TotalFiles++;
                        node.TotalBytes += entry.Length;
                        FilesVisited++;
                        BytesVisited += entry.Length;
                        node.NewestFileTimeUtc = Later(node.NewestFileTimeUtc, entry.ModifiedUtc);
                        break;
                    case EntryKind.Directory:
                        node.DirectDirectories++;
                        node.TotalDirectories++;
                        if (node.Depth >= _scanDepth)
                        {
                            node.SkippedDirectories++;
                            break;
                        }
                        int depth = node.Depth + 1;
                        bool retained = depth <= _retainDepth;
                        var child = new Node(entry.FullPath, entry.Name, node.RootPath, depth, retained)
                        {
                            LastWriteTimeUtc = entry.ModifiedUtc,
                            CreationTimeUtc = entry.CreatedUtc
                        };
                        if (retained) node.Children.Add(child);
                        _frames.Push(new Frame(child));
                        break;
                    case EntryKind.Link:
                        node.SkippedReparsePoints++;
                        break;
                    case EntryKind.ExcludedDirectory:
                        node.ExcludedDirectories++;
                        break;
                    case EntryKind.ExcludedFile:
                        node.ExcludedFiles++;
                        break;
                    case EntryKind.Error:
                        RecordIssue(node, entry.FullPath ?? node.Path, "read entry metadata", entry.Error);
                        break;
                    default:
                        throw new InvalidOperationException("Unknown filesystem entry kind.");
                }
            }
        }

        private void FinishFrame()
        {
            Frame frame = _frames.Pop();
            if (frame.Enumerator != null)
            {
                frame.Enumerator.Dispose();
                frame.Enumerator = null;
            }
            Phase = "Aggregating";
            if (_frames.Count == 0) return;
            Node child = frame.Data;
            Node parent = _frames.Peek().Data;
            checked
            {
                parent.TotalFiles += child.TotalFiles;
                parent.TotalBytes += child.TotalBytes;
                parent.TotalDirectories += child.TotalDirectories;
                parent.ScanErrors += child.ScanErrors;
                parent.SkippedDirectories += child.SkippedDirectories;
                parent.ExcludedDirectories += child.ExcludedDirectories;
                parent.ExcludedFiles += child.ExcludedFiles;
                parent.SkippedReparsePoints += child.SkippedReparsePoints;
            }
            parent.NewestFileTimeUtc = Later(parent.NewestFileTimeUtc, child.NewestFileTimeUtc);
        }

        private void RecordIssue(Node node, string path, string operation, Exception exception)
        {
            checked { node.ScanErrors++; Result.ScanErrors++; }
            if (Result.Errors.Count < _errorSampleLimit)
            {
                Result.Errors.Add(new ScanIssue
                {
                    Path = path,
                    Operation = operation,
                    Message = exception.Message,
                    ExceptionType = exception.GetType().FullName
                });
            }
            if (_failOnError) throw new ScanFailureException(path, operation, exception);
        }

        private static bool IsFilesystemError(Exception exception)
        {
            return exception is IOException || exception is UnauthorizedAccessException || exception is SecurityException;
        }

        private static string[] CopyPatterns(string[] patterns, string parameter)
        {
            if (patterns == null) return Array.Empty<string>();
            var copy = (string[])patterns.Clone();
            for (int i = 0; i < copy.Length; i++)
                if (string.IsNullOrEmpty(copy[i]))
                    throw new ArgumentException("Exclusion patterns must not be null or empty.", parameter);
            return copy;
        }

        private static bool MatchesAny(string[] patterns, ReadOnlySpan<char> name)
        {
            for (int i = 0; i < patterns.Length; i++)
                if (FileSystemName.MatchesSimpleExpression(patterns[i].AsSpan(), name, true)) return true;
            return false;
        }

        private static DateTime? Later(DateTime? first, DateTime? second)
        {
            if (!second.HasValue) return first;
            if (!first.HasValue || second.Value > first.Value) return second;
            return first;
        }

        private void Complete()
        {
            IsComplete = true;
            Phase = "Complete";
            CurrentPath = string.Empty;
        }

        private void ReleaseFrames()
        {
            while (_frames.Count > 0)
            {
                Frame frame = _frames.Pop();
                try { if (frame.Enumerator != null) frame.Enumerator.Dispose(); }
                catch { /* Cleanup must not mask the original failure or cancellation. */ }
            }
        }

        public void Dispose()
        {
            if (_disposed) return;
            if (!IsComplete && !_failed)
            {
                Result.Cancelled = true;
                Phase = "Cancelled";
            }
            ReleaseFrames();
            _disposed = true;
        }
    }
}
