using System.Text.Json;
using System.Text.Json.Serialization;
using Frameline.Imaging;

namespace Frameline.Model;

public sealed class ExifInfo
{
    public string camera { get; set; } = "";
    public string lens { get; set; } = "";
    public int iso { get; set; }
    public double shutter { get; set; }
    public double aperture { get; set; }
    public double focal { get; set; }
    public double exposureBias { get; set; }

    [JsonIgnore]
    public string Summary
    {
        get
        {
            var p = new List<string>();
            if (iso > 0) p.Add($"ISO {iso}");
            if (focal > 0) p.Add($"{Math.Round(focal)} mm");
            if (aperture > 0) p.Add($"f/{aperture:0.0}");
            if (shutter > 0) p.Add(shutter >= 1 ? $"{shutter:0.0} s" : $"1/{Math.Round(1 / shutter)} s");
            return string.Join("   ", p);
        }
    }
}

public sealed class HistoryStep
{
    public string label { get; set; } = "";
    public DevelopSettings settings { get; set; } = new();
    public DateTime date { get; set; } = DateTime.UtcNow;
}

public sealed class Snapshot
{
    public string id { get; set; } = NewId();
    public string name { get; set; } = "";
    public DevelopSettings settings { get; set; } = new();
    public DateTime date { get; set; } = DateTime.UtcNow;
    public static string NewId() => Guid.NewGuid().ToString().ToUpperInvariant();
}

/// What the AI culler found out about a photo.
public sealed class CullInfo
{
    public double sharpness { get; set; }
    public double subjectSharpness { get; set; }
    public double brightness { get; set; }
    public double clipped { get; set; }
    public double crushed { get; set; }
    public double p05 { get; set; }
    public double p50 { get; set; }
    public double p95 { get; set; }
    public double motion { get; set; } = 1;
    public int edgeFaces { get; set; }
    public int faces { get; set; }
    public int eyesClosed { get; set; }
    public double faceQuality { get; set; }
    public double? aesthetic { get; set; }
    public double score { get; set; }
    public int group { get; set; }
    public int groupSize { get; set; } = 1;
    public bool best { get; set; }
    public bool keeper { get; set; }
    public List<string> issues { get; set; } = new();
}

public sealed class Photo
{
    public string id { get; set; } = Snapshot.NewId();
    public string file { get; set; } = "";            // path relative to Originals, with "/" separators
    public string? linked { get; set; }               // added without copying: the photo's own full path (NAS / external disk)
    public string name { get; set; } = "Photo";
    public bool isRaw { get; set; }
    public int width { get; set; }
    public int height { get; set; }
    public long fileSize { get; set; }
    public DateTime captured { get; set; } = DateTime.UtcNow;
    public DateTime imported { get; set; } = DateTime.UtcNow;
    public DateTime modified { get; set; } = DateTime.UtcNow;
    public int rating { get; set; }
    public int flag { get; set; }                       // 1 pick, −1 reject
    public string label { get; set; } = "";
    public List<string> keywords { get; set; } = new();
    public string caption { get; set; } = "";
    public ExifInfo exif { get; set; } = new();
    public DevelopSettings settings { get; set; } = new();
    public List<Snapshot> snapshots { get; set; } = new();
    public string? virtualCopy { get; set; }
    public List<FaceRef>? faces { get; set; }          // null until the photo is scanned for people
    public double timeShift { get; set; }              // seconds added to the camera clock (multi-camera sync)
    public CullInfo? cull { get; set; }

    [JsonIgnore] public bool Edited => !settings.IsDefault;
    [JsonIgnore] public string DisplayName => virtualCopy == null ? name : $"{name} ({virtualCopy})";
}

/// A face in a photo: box (0…1, top-left origin), identity print and the person it belongs to.
public sealed class FaceRef
{
    public double x { get; set; }
    public double y { get; set; }
    public double w { get; set; }
    public double h { get; set; }
    public string print { get; set; } = "";             // 128 signed bytes, base64
    public string person { get; set; } = "";            // PersonName id; "" not grouped yet, "-" not a person to show
}

public sealed class PersonName
{
    public string id { get; set; } = Snapshot.NewId();
    public string name { get; set; } = "";
}

public sealed class PhotoCollection
{
    public string id { get; set; } = Snapshot.NewId();
    public string name { get; set; } = "";
    public List<string> photoIDs { get; set; } = new();
}

public sealed class UserPreset
{
    public string id { get; set; } = Snapshot.NewId();
    public string name { get; set; } = "";
    public string folder { get; set; } = "";
    public string json { get; set; } = "{}";
    [JsonIgnore] public System.Text.Json.Nodes.JsonObject Dict => SettingsJson.Parse(json) ?? new();
}

public sealed class CatalogFile
{
    public int version { get; set; } = 1;
    public List<Photo> photos { get; set; } = new();
    public List<PhotoCollection> collections { get; set; } = new();
    public List<UserPreset> presets { get; set; } = new();
    public List<string> lastImport { get; set; } = new();
    public List<PersonName> people { get; set; } = new();
}

/// A library is one folder: catalog.json, Originals/, Masks/, History/. Same layout as the Mac app,
/// but the Windows app keeps its own library ("Bildfang Windows").
public sealed class Library
{
    public readonly string Root;
    public List<Photo> Photos { get; private set; } = new();
    public List<PhotoCollection> Collections = new();
    public List<UserPreset> Presets = new();
    public List<string> LastImport = new();
    public List<PersonName> People = new();
    public int Revision { get; private set; }
    public event Action? Changed;

    readonly Dictionary<string, int> index = new();
    readonly object saveLock = new();
    Timer? saveTimer;
    DateTime lastWrite = DateTime.MinValue;

    public string CatalogPath => Path.Combine(Root, "catalog.json");
    public string Originals => Path.Combine(Root, "Originals");
    public string MasksDir => Path.Combine(Root, "Masks");
    public string HistoryDir => Path.Combine(Root, "History");

    static readonly JsonSerializerOptions Json = new(SettingsJson.Options) { WriteIndented = false };

    public Library(string root)
    {
        Root = root;
        foreach (var d in new[] { Root, Originals, MasksDir, HistoryDir }) Directory.CreateDirectory(d);
        Load();
    }

    void Load()
    {
        if (!File.Exists(CatalogPath)) return;
        try
        {
            var cat = JsonSerializer.Deserialize<CatalogFile>(File.ReadAllText(CatalogPath), Json) ?? new();
            Photos = cat.photos.Where(p => IsSafeRelativePath(p.file)).ToList();
            Collections = cat.collections; Presets = cat.presets; LastImport = cat.lastImport; People = cat.people ?? new();
            Reindex();
            lastWrite = File.GetLastWriteTimeUtc(CatalogPath);
        }
        catch
        {
            try { File.Copy(CatalogPath, Path.Combine(Root, $"catalog-unreadable-{DateTimeOffset.UtcNow.ToUnixTimeSeconds()}.json")); } catch { }
        }
    }

    void Reindex()
    {
        index.Clear();
        for (int i = 0; i < Photos.Count; i++) index.TryAdd(Photos[i].id, i);
    }

    void Touch() { Revision++; Changed?.Invoke(); }

    /// Saves a moment after the last change (changes in a burst are written once).
    public void ScheduleSave()
    {
        saveTimer?.Dispose();
        saveTimer = new Timer(_ => SaveNow(), null, 800, Timeout.Infinite);
    }

    public void SaveNow()
    {
        CatalogFile cat;
        lock (saveLock) cat = new CatalogFile { photos = Photos.ToList(), collections = Collections.ToList(), presets = Presets.ToList(), lastImport = LastImport.ToList(), people = People.ToList() };
        var data = JsonSerializer.Serialize(cat, Json);
        lock (saveLock)
        {
            try
            {
                var tmp = CatalogPath + ".tmp";
                File.WriteAllText(tmp, data);
                File.Move(tmp, CatalogPath, true);
                lastWrite = File.GetLastWriteTimeUtc(CatalogPath);
            }
            catch { }
        }
    }

    /// Picks up a catalog written by another computer (e.g. through Google Drive).
    public bool CheckExternalChange()
    {
        try
        {
            var m = File.GetLastWriteTimeUtc(CatalogPath);
            if ((m - lastWrite).TotalSeconds > 2 && saveTimer == null) { Load(); Touch(); return true; }
        }
        catch { }
        return false;
    }

    // MARK: access
    public Photo? Photo(string? id) => id != null && index.TryGetValue(id, out var i) ? Photos[i] : null;

    public void Update(string id, Action<Photo> change)
    {
        if (!index.TryGetValue(id, out var i)) return;
        lock (saveLock) { change(Photos[i]); Photos[i].modified = DateTime.UtcNow; }
        Touch(); ScheduleSave();
    }

    public void NotifyChanged() { Touch(); ScheduleSave(); }

    /// The photo's file inside Originals. Unsafe catalog paths never resolve outside the library.
    public string PathFor(Photo p) => p.linked != null ? (LinkedPath(p.linked) ?? Path.Combine(Originals, ".invalid-path"))
        : IsSafeRelativePath(p.file) ? Path.Combine(Originals, p.file.Replace('/', Path.DirectorySeparatorChar)) : Path.Combine(Originals, ".invalid-path");

    /// A linked photo's path must be a full path (C:\…, \\NAS\share\… or /…) without "." / ".." parts.
    public static string? LinkedPath(string s)
    {
        if (string.IsNullOrEmpty(s) || s.Contains('\0') || !Path.IsPathFullyQualified(s)) return null;
        foreach (var c in s.Split('/', '\\')) if (c == "." || c == "..") return null;
        return s;
    }
    public bool IsAvailable(Photo p) => File.Exists(PathFor(p));

    public static bool IsSafeRelativePath(string s)
    {
        if (string.IsNullOrEmpty(s) || s.StartsWith('/') || s.StartsWith('~') || s.Contains('\\') || s.Contains('\0') || s.Contains(':')) return false;
        foreach (var c in s.Split('/')) if (c.Length == 0 || c == "." || c == "..") return false;
        return true;
    }
    public static bool IsInside(string path, string folder)
    {
        var f = Path.GetFullPath(folder).TrimEnd(Path.DirectorySeparatorChar) + Path.DirectorySeparatorChar;
        return Path.GetFullPath(path).StartsWith(f, OperatingSystem.IsWindows() ? StringComparison.OrdinalIgnoreCase : StringComparison.Ordinal);
    }

    // MARK: history
    public List<HistoryStep> History(string id)
    {
        try { return JsonSerializer.Deserialize<List<HistoryStep>>(File.ReadAllText(Path.Combine(HistoryDir, id + ".json")), Json) ?? new(); }
        catch { return new(); }
    }
    public void SaveHistory(List<HistoryStep> h, string id)
    {
        var trimmed = h.Count > 120 ? h.Take(1).Concat(h.Skip(h.Count - 119)).ToList() : h;
        try { File.WriteAllText(Path.Combine(HistoryDir, id + ".json"), JsonSerializer.Serialize(trimmed, Json)); } catch { }
    }

    // MARK: import
    public static List<string> Expand(IEnumerable<string> paths)
    {
        var outL = new List<string>();
        foreach (var p in paths)
        {
            if (Directory.Exists(p))
            {
                try
                {
                    foreach (var f in Directory.EnumerateFiles(p, "*", new EnumerationOptions { RecurseSubdirectories = true, IgnoreInaccessible = true, AttributesToSkip = FileAttributes.Hidden | FileAttributes.System }))
                        if (Codec.IsSupported(f)) outL.Add(f);
                }
                catch { }
            }
            else if (File.Exists(p) && Codec.IsSupported(p)) outL.Add(p);
        }
        return outL;
    }

    /// Adds photos. copy: true copies them into Originals/yyyy/MM-dd; false leaves them where they are (a NAS or
    /// external disk) and only remembers their path. Duplicates (same name and size) are skipped.
    public (List<string> added, int skipped, int failed) Import(IEnumerable<string> paths, IProgress<(int done, int total)>? progress = null, CancellationToken ct = default, bool copy = true)
    {
        var files = Expand(paths);
        HashSet<string> existing;
        lock (saveLock) existing = Photos.Where(p => p.virtualCopy == null).Select(p => $"{p.name}|{p.fileSize}").ToHashSet();
        var added = new List<Photo>();
        int skipped = 0, failed = 0;
        for (int i = 0; i < files.Count; i++)
        {
            if (ct.IsCancellationRequested) break;
            progress?.Report((i, files.Count));
            var f = files[i];
            long size;
            try { size = new FileInfo(f).Length; } catch { failed++; continue; }
            var name = Path.GetFileName(f);
            if (existing.Contains($"{name}|{size}")) { skipped++; continue; }
            var info = Codec.Info(f);
            var taken = info.Taken ?? File.GetLastWriteTime(f);
            if (!copy)
            {
                var full = Path.GetFullPath(f);
                if (LinkedPath(full) == null) { failed++; continue; }
                added.Add(new Photo
                {
                    file = $"linked/{Snapshot.NewId()}/{name}", linked = full, name = name, isRaw = Codec.IsRaw(f), width = info.Width, height = info.Height, fileSize = size,
                    captured = taken.ToUniversalTime(),
                    exif = new ExifInfo { camera = info.Camera, lens = info.Lens, iso = (int)info.Iso, shutter = info.Shutter, aperture = info.Aperture, focal = info.Focal },
                });
                existing.Add($"{name}|{size}");
                continue;
            }
            var sub = $"{taken:yyyy}/{taken:MM-dd}";
            var dir = Path.Combine(Originals, taken.ToString("yyyy"), taken.ToString("MM-dd"));
            Directory.CreateDirectory(dir);
            var dest = Path.Combine(dir, name);
            int n = 2;
            while (File.Exists(dest)) { dest = Path.Combine(dir, $"{Path.GetFileNameWithoutExtension(f)}-{n}{Path.GetExtension(f)}"); n++; }
            try { File.Copy(f, dest); } catch { failed++; continue; }
            var p = new Photo
            {
                file = $"{sub}/{Path.GetFileName(dest)}", name = name, isRaw = Codec.IsRaw(f), width = info.Width, height = info.Height, fileSize = size,
                captured = taken.ToUniversalTime(),
                exif = new ExifInfo { camera = info.Camera, lens = info.Lens, iso = (int)info.Iso, shutter = info.Shutter, aperture = info.Aperture, focal = info.Focal },
            };
            added.Add(p);
            existing.Add($"{name}|{size}");
        }
        progress?.Report((files.Count, files.Count));
        lock (saveLock)
        {
            Photos.AddRange(added);
            Reindex();
            if (added.Count > 0) LastImport = added.Select(p => p.id).ToList();
        }
        SaveNow(); Touch();
        return (added.Select(p => p.id).ToList(), skipped, failed);
    }

    /// Fixes the stored size of a photo once its real (oriented) size is known.
    public void SetSize(string id, int w, int h)
    {
        if (!index.TryGetValue(id, out var i)) return;
        var p = Photos[i];
        if (p.width == w && p.height == h) return;
        p.width = w; p.height = h; ScheduleSave();
    }

    // MARK: catalog operations
    public Action<string>? TrashFile;   // set by the app (Recycle Bin); falls back to deleting

    public void Remove(ISet<string> ids, bool deleteFiles)
    {
        List<Photo> gone;
        lock (saveLock)
        {
            gone = Photos.Where(p => ids.Contains(p.id)).ToList();
            Photos.RemoveAll(p => ids.Contains(p.id));
            Reindex();
            foreach (var c in Collections) c.photoIDs.RemoveAll(ids.Contains);
        }
        if (deleteFiles)
            foreach (var p in gone)
            {
                if (p.linked != null || Photos.Any(q => q.file == p.file)) continue;   // never delete a photo that was not copied in
                var u = PathFor(p);
                if (!IsSafeRelativePath(p.file) || !IsInside(u, Originals)) continue;
                try { if (TrashFile != null) TrashFile(u); else File.Delete(u); } catch { }
            }
        foreach (var p in gone) try { File.Delete(Path.Combine(HistoryDir, p.id + ".json")); } catch { }
        SaveNow(); Touch();
    }

    public string? VirtualCopy(string id)
    {
        var p = Photo(id);
        if (p == null) return null;
        var c = JsonSerializer.Deserialize<Photo>(JsonSerializer.Serialize(p, Json), Json)!;
        c.id = Snapshot.NewId(); c.imported = DateTime.UtcNow; c.snapshots = new();
        lock (saveLock) { c.virtualCopy = $"Copy {Photos.Count(q => q.file == p.file) + 1}"; Photos.Add(c); Reindex(); }
        SaveNow(); Touch();
        return c.id;
    }
}

/// Where libraries can live. Google Drive for desktop on Windows shows up as a drive (usually G:) with "My Drive".
public static class LibraryLocations
{
    public const string FolderName = "Bildfang Windows";

    public static string? GoogleDrive
    {
        get
        {
            try
            {
                foreach (var d in DriveInfo.GetDrives())
                {
                    if (!d.IsReady) continue;
                    foreach (var name in new[] { "My Drive", "Meine Ablage", "Mon Drive", "Mi unidad" })
                    {
                        var md = Path.Combine(d.RootDirectory.FullName, name);
                        if (Directory.Exists(md)) return Path.Combine(md, FolderName);
                    }
                }
            }
            catch { }
            return null;
        }
    }
    public static string Pictures => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.MyPictures) is { Length: > 0 } p ? p : Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), FolderName);
}
