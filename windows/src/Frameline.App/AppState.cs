using System.Collections.Concurrent;
using System.Text.Json.Nodes;
using Avalonia.Threading;


namespace Frameline.App;

public enum Module { Library, Develop, Cull }
public enum Tool { None, Crop, Spot, Mask, WB }

public sealed class LibraryFilter
{
    public string Text = "";
    public int MinRating;
    public int Flag;          // 0 any, 1 picks, 2 unflagged, 3 hide rejected, 4 rejected
    public string Label = "";
    public string Source = "all";   // all, picks, edited, last, raw, vc, cull-best, cull-keep, cull-issues, rejects, or a collection id
    public string Keyword = "";
}
public enum SortOrder { Captured, Imported, Name, Rating }

/// Everything the window shows, and every action. Lives on the UI thread; heavy work runs on the thread pool.
public sealed class AppState
{
    public static AppState Current = null!;
    public readonly Eng Engine = Eng.Shared;

    public Library? Library { get; private set; }
    public event Action? Changed;            // anything (cheap listeners only)
    public event Action? SettingsChanged;    // sliders must re-read
    public event Action? ImageChanged;       // new rendered picture
    public event Action? ActiveChanged;      // another photo
    public event Action? LibraryChanged;     // photos / metadata / presets
    public event Action<string>? Toast;
    public event Action<string?>? Busy;

    public Module Module { get => module; set { if (module == value) return; var old = module; module = value; if (value == Module.Develop && Active != null) LoadSource(); if (old == Module.Develop) Tool = Tool.None; Raise(); } }
    Module module = Module.Library;

    // MARK: library selection
    public LibraryFilter Filter = new();
    public SortOrder Sort = SortOrder.Captured;
    public bool SortDescending;
    public HashSet<string> Selection = new();
    public string? ActiveID { get; private set; }
    public Photo? Active => Library?.Photo(ActiveID);

    // MARK: develop state
    public DevelopSettings Settings = new();
    public List<HistoryStep> History = new();
    public int HistoryIndex = -1;
    public ImageF? Proxy;                 // working source (≤1600 px)
    public ImageF? FullSource;            // full resolution, loaded for zoom
    public ImageF? Rendered;              // what the canvas shows
    public Eng.Histogram? Histo;
    public bool Before, Split;
    public double SplitPos = 0.5;
    public Tool Tool { get => tool; set { if (tool == value) return; var old = tool; tool = value; ToolChanged(old); Raise(); } }
    Tool tool;
    public string? SelectedMask;
    public bool ShowMaskOverlay = true;
    public string? SelectedSpot;
    public bool SpotHeal = true;
    public double SpotSize = 0.02;
    public double BrushSize = 0.04, BrushFlow = 0.8;
    public bool BrushErase;
    public double? Zoom;                  // nil = fit, else screen px per original px
    public (double x, double y) Pan = (0.5, 0.5);
    public double? AsShotKelvin;
    public bool Interacting;              // a slider is being dragged (render small)
    public JsonObject? Clipboard;
    public DevelopSettings? PreviousSettings;
    DevelopSettings? cropBackup;
    public int Balancing;

    public const int ProxyLong = 1600;

    public AppState() { Current = this; }

    public void Raise() => Changed?.Invoke();
    public void Flash(string msg) => Toast?.Invoke(msg);
    public void SetBusy(string? msg) => Busy?.Invoke(msg);

    // MARK: library
    public void OpenLibrary(string root)
    {
        if (Library != null) Library.SaveNow();
        var lib = new Library(root);
        lib.TrashFile = Platform.MoveToRecycleBin;
        Library = lib;
        Engine.LoadMaskFile = f => Codec.LoadMask(Path.Combine(lib.MasksDir, f));
        lib.Changed += () => Dispatcher.UIThread.Post(() => LibraryChanged?.Invoke());
        Prefs.Set("library", root);
        ActiveID = null; Proxy = null; Rendered = null; Selection.Clear();
        Filter = new LibraryFilter();
        var first = Visible().FirstOrDefault();
        if (first != null) SetActive(first.id);
        LibraryChanged?.Invoke(); ActiveChanged?.Invoke(); Raise();
    }

    public List<Photo> Visible()
    {
        var lib = Library; if (lib == null) return new();
        IEnumerable<Photo> q = lib.Photos;
        var f = Filter;
        switch (f.Source)
        {
            case "all": break;
            case "picks": q = q.Where(p => p.flag == 1); break;
            case "rejects": q = q.Where(p => p.flag == -1); break;
            case "edited": q = q.Where(p => p.Edited); break;
            case "last": { var s = lib.LastImport.ToHashSet(); q = q.Where(p => s.Contains(p.id)); break; }
            case "raw": q = q.Where(p => p.isRaw); break;
            case "vc": q = q.Where(p => p.virtualCopy != null); break;
            case "cull-best": q = q.Where(p => p.cull?.best == true); break;
            case "cull-keep": q = q.Where(p => p.cull?.keeper == true); break;
            case "cull-issues": q = q.Where(p => p.cull != null && p.cull.issues.Count > 0); break;
            case var src when src.StartsWith("person:", StringComparison.Ordinal):
            {
                var pid = src[7..];
                q = q.Where(p => p.faces?.Any(x => x.person == pid) == true);
                break;
            }
            default:
            {
                var c = lib.Collections.FirstOrDefault(c => c.id == f.Source);
                if (c != null) { var s = c.photoIDs.ToHashSet(); q = q.Where(p => s.Contains(p.id)); }
                break;
            }
        }
        if (f.MinRating > 0) q = q.Where(p => p.rating >= f.MinRating);
        q = f.Flag switch { 1 => q.Where(p => p.flag == 1), 2 => q.Where(p => p.flag == 0), 3 => q.Where(p => p.flag >= 0), 4 => q.Where(p => p.flag == -1), _ => q };
        if (f.Label != "") q = q.Where(p => p.label == f.Label);
        if (f.Keyword != "") q = q.Where(p => p.keywords.Contains(f.Keyword));
        if (f.Text.Trim() is { Length: > 0 } t)
            q = q.Where(p => p.name.Contains(t, StringComparison.OrdinalIgnoreCase) || p.caption.Contains(t, StringComparison.OrdinalIgnoreCase)
                || p.keywords.Any(k => k.Contains(t, StringComparison.OrdinalIgnoreCase)) || p.exif.camera.Contains(t, StringComparison.OrdinalIgnoreCase)
                || p.exif.lens.Contains(t, StringComparison.OrdinalIgnoreCase));
        q = Sort switch
        {
            SortOrder.Imported => q.OrderBy(p => p.imported).ThenBy(p => p.name),
            SortOrder.Name => q.OrderBy(p => p.name, StringComparer.OrdinalIgnoreCase),
            SortOrder.Rating => q.OrderByDescending(p => p.rating).ThenBy(p => p.captured),
            _ => q.OrderBy(p => p.captured).ThenBy(p => p.name),
        };
        var list = q.ToList();
        if (SortDescending) list.Reverse();
        return list;
    }

    public int Count(string source)
    {
        var lib = Library; if (lib == null) return 0;
        var save = Filter; Filter = new LibraryFilter { Source = source };
        int n = Visible().Count; Filter = save; return n;
    }

    /// The photos an action applies to: the selection in the library, the active photo in Develop.
    public List<string> Targets
    {
        get
        {
            if (module == Module.Develop || Selection.Count == 0) return ActiveID != null ? new() { ActiveID } : new();
            return Selection.ToList();
        }
    }

    public void SetActive(string? id)
    {
        if (id == ActiveID) return;
        if (ActiveID != null && Library?.Photo(ActiveID) is { } old && old.Edited) PreviousSettings = old.settings.Clone();
        if (tool == Tool.Crop) Tool = Tool.None;
        ActiveID = id;
        Proxy = null; FullSource = null; Rendered = null; Histo = null; Zoom = null; AsShotKelvin = null;
        SelectedMask = null; SelectedSpot = null;
        var p = Active;
        Settings = p?.settings.Clone() ?? new DevelopSettings();
        History = p != null && Library != null ? Library.History(p.id) : new();
        if (History.Count == 0) History.Add(new HistoryStep { label = "Import", settings = new DevelopSettings() });
        HistoryIndex = History.FindLastIndex(h => SettingsJson.Key(h.settings) == SettingsJson.Key(Settings));
        if (HistoryIndex < 0) { History.Add(new HistoryStep { label = "Current", settings = Settings.Clone() }); HistoryIndex = History.Count - 1; }
        if (module == Module.Develop) LoadSource();
        ActiveChanged?.Invoke(); SettingsChanged?.Invoke(); ImageChanged?.Invoke(); Raise();
    }

    // MARK: source loading
    int loadGen;
    public void LoadSource()
    {
        var p = Active; var lib = Library;
        if (p == null || lib == null || Proxy != null) { ScheduleRender(); return; }
        int gen = ++loadGen;
        string path = lib.PathFor(p); string id = p.id;
        Task.Run(() =>
        {
            ImageF? img = null;
            try { img = Codec.Decode(path, ProxyLong); } catch { }
            double? k = p.isRaw ? Codec.AsShotKelvin(path) : null;
            Dispatcher.UIThread.Post(() =>
            {
                if (gen != loadGen || ActiveID != id) return;
                if (img == null) { Flash("This photo could not be read"); return; }
                Proxy = img; AsShotKelvin = k;
                if (p.width == 0 || p.height == 0) { var info = SafeInfo(path); if (info != null) lib.SetSize(id, info.Width, info.Height); }
                ScheduleRender(); Raise();
            });
        });
    }
    static PhotoInfo? SafeInfo(string path) { try { return Codec.Info(path); } catch { return null; } }

    bool loadingFull;
    public void EnsureFull()
    {
        var p = Active; var lib = Library;
        if (p == null || lib == null || FullSource != null || loadingFull) return;
        loadingFull = true; string path = lib.PathFor(p), id = p.id;
        Task.Run(() =>
        {
            ImageF? img = null;
            try { img = Codec.Decode(path); } catch { }
            Dispatcher.UIThread.Post(() =>
            {
                loadingFull = false;
                if (ActiveID != id || img == null) return;
                FullSource = img; ScheduleRender();
            });
        });
    }

    // MARK: rendering (latest wins)
    int renderGen;
    bool rendering, renderAgain;
    public ImageF? ZoomRendered;          // full-resolution render for zoom
    string? zoomKey;
    public void ScheduleRender()
    {
        if (Proxy == null) return;
        if (rendering) { renderAgain = true; return; }
        rendering = true; renderAgain = false;
        int gen = ++renderGen;
        var src = Proxy; var s = Settings.Clone(); string id = ActiveID ?? "";
        bool small = Interacting, before = Before && !Split, crop = tool == Tool.Crop, split = Split;
        string? showMask = ShowMaskOverlay && tool == Tool.Mask ? SelectedMask : null;
        var p = Active; double full = p != null && p.width > 0 ? (double)src.Long / Math.Max(p.width, p.height) : 1;
        string? maskDir = Library?.MasksDir;
        Task.Run(() =>
        {
            ImageF? outImg = null, beforeImg = null; Eng.Histogram? h = null; int inLong = src.Long;
            try
            {
                var input = small && src.Long > 900 ? src.Fit(900) : src;
                inLong = input.Long;
                double fs = full * input.Long / src.Long;
                outImg = Engine.Output(input, s, new Eng.Options { Before = before, CropMode = crop, ShowMask = showMask, FullScale = fs, MaskDir = maskDir });
                if (split && !crop) beforeImg = Engine.Output(input, s, new Eng.Options { Before = true, FullScale = fs, MaskDir = maskDir });
                h = Eng.MakeHistogram(outImg);
            }
            catch (Exception e) { Dispatcher.UIThread.Post(() => Flash("Render error: " + e.Message)); }
            Dispatcher.UIThread.Post(() =>
            {
                rendering = false;
                if (id == ActiveID && outImg != null)
                {
                    Rendered = outImg; RenderedBefore = beforeImg; Histo = h; RenderedInputLong = inLong;
                    ImageChanged?.Invoke();
                }
                if (renderAgain) ScheduleRender();
                else if (Zoom != null && !Interacting && tool != Tool.Crop) RenderZoom();
            });
        });
    }
    public ImageF? RenderedBefore;
    public bool IsRendering => rendering || renderAgain;
    public int RenderedInputLong = 1;

    bool zoomRendering;
    void RenderZoom()
    {
        if (Zoom == null || Zoom < 0.3) return;
        EnsureFull();
        var src = FullSource; if (src == null || zoomRendering) return;
        var s = Settings.Clone(); string key = SettingsJson.Key(s) + Before + ActiveID;
        if (key == zoomKey && ZoomRendered != null) return;
        zoomRendering = true; string id = ActiveID ?? ""; bool before = Before && !Split; string? maskDir = Library?.MasksDir;
        Task.Run(() =>
        {
            ImageF? o = null;
            try { o = Engine.Output(src, s, new Eng.Options { Before = before, FullScale = 1, MaskDir = maskDir }); } catch { }
            Dispatcher.UIThread.Post(() =>
            {
                zoomRendering = false;
                if (id != ActiveID || o == null) return;
                ZoomRendered = o; zoomKey = key; ImageChanged?.Invoke();
                if (Zoom != null && key != SettingsJson.Key(Settings) + Before + ActiveID) RenderZoom();
            });
        });
    }
    public bool ZoomIsCurrent => ZoomRendered != null && zoomKey == SettingsJson.Key(Settings) + Before + ActiveID;

    /// A slider moved (live): renders small and fast.
    public void Live() { ScheduleRender(); SettingsChanged?.Invoke(); }

    // MARK: history
    public void Commit(string label)
    {
        var lib = Library; var id = ActiveID; if (lib == null || id == null) return;
        if (HistoryIndex < History.Count - 1) History.RemoveRange(HistoryIndex + 1, History.Count - HistoryIndex - 1);
        if (History.Count > 0 && SettingsJson.Key(History[^1].settings) == SettingsJson.Key(Settings)) { ScheduleRender(); return; }
        History.Add(new HistoryStep { label = label, settings = Settings.Clone() });
        HistoryIndex = History.Count - 1;
        var s = Settings.Clone();
        lib.Update(id, p => { p.settings = s; p.modified = DateTime.UtcNow; });
        lib.SaveHistory(History, id);
        ScheduleRender(); SettingsChanged?.Invoke(); Raise();
    }
    public void GotoHistory(int i)
    {
        var lib = Library; var id = ActiveID; if (lib == null || id == null || i < 0 || i >= History.Count) return;
        HistoryIndex = i; Settings = History[i].settings.Clone();
        var s = Settings.Clone(); lib.Update(id, p => p.settings = s);
        ScheduleRender(); SettingsChanged?.Invoke(); Raise();
    }
    public void Undo() { if (HistoryIndex > 0) { GotoHistory(HistoryIndex - 1); Flash("Undo: " + History[HistoryIndex + 1].label); } }
    public void Redo() { if (HistoryIndex < History.Count - 1) { GotoHistory(HistoryIndex + 1); Flash("Redo: " + History[HistoryIndex].label); } }

    /// Applies a change to several photos (library selection) or the active photo.
    public void Apply(IEnumerable<string> ids, string label, Func<DevelopSettings, DevelopSettings> change)
    {
        var lib = Library; if (lib == null) return;
        foreach (var id in ids.ToList())
        {
            if (id == ActiveID) { Settings = change(Settings); Commit(label); }
            else
            {
                var p = lib.Photo(id); if (p == null) continue;
                var ns = change(p.settings.Clone());
                var h = lib.History(id);
                if (h.Count == 0) h.Add(new HistoryStep { label = "Import", settings = new DevelopSettings() });
                h.Add(new HistoryStep { label = label, settings = ns.Clone() });
                lib.SaveHistory(h, id);
                lib.Update(id, q => { q.settings = ns; q.modified = DateTime.UtcNow; });
            }
        }
        lib.ScheduleSave();
        LibraryChanged?.Invoke();
    }

    // MARK: presets & tone
    public bool AdaptPresets { get => Prefs.Bool("adaptPresets", true); set { Prefs.Set("adaptPresets", value); Raise(); } }

    public void ApplyPreset(JsonObject dict, string name, bool look, List<string>? ids = null, bool? adapt = null)
    {
        var list = ids ?? Targets; var lib = Library; if (lib == null || list.Count == 0) return;
        double k = 0;
        if (dict["kelvin"] is JsonValue kv && kv.TryGetValue<double>(out k) && k > 1500)
        {
            foreach (var id in list)
            {
                var d = (JsonObject)dict.DeepClone(); d.Remove("kelvin");
                double asShot = 5500;
                if (id == ActiveID && AsShotKelvin is double a) asShot = a;
                else if (lib.Photo(id) is { isRaw: true } p && Codec.AsShotKelvin(lib.PathFor(p)) is double b) asShot = b;
                d["temp"] = WBPreset.Temp(k, asShot);
                Apply(new[] { id }, "Preset: " + name, s => look ? SettingsJson.ApplyLook(d, s) : SettingsJson.Apply(d, s));
            }
        }
        else Apply(list, "Preset: " + name, s => look ? SettingsJson.ApplyLook(dict, s) : SettingsJson.Apply(dict, s));
        if (adapt ?? AdaptPresets) BalanceTone(list, quiet: list.Count > 1);
    }

    public void BalanceTone(List<string>? ids = null, bool quiet = false)
    {
        var lib = Library; if (lib == null) return;
        var list = ids ?? Targets; if (list.Count == 0) return;
        Balancing += list.Count; Raise();
        foreach (var id in list)
        {
            var p = lib.Photo(id); if (p == null) { Balancing--; continue; }
            string path = lib.PathFor(p);
            bool isActive = id == ActiveID;
            var start = isActive ? Settings.Clone() : p.settings.Clone();
            var src = isActive ? Proxy : null;
            string startKey = SettingsJson.Key(start);
            Task.Run(() =>
            {
                Eng.BalanceReport? rep = null;
                try { var source = src != null ? (src.Long > 900 ? src.Fit(900) : src) : Codec.Decode(path, 900); if (source != null) rep = Engine.BalanceTone(source, start); } catch { }
                Dispatcher.UIThread.Post(() =>
                {
                    Balancing--; Raise();
                    if (rep == null || SettingsJson.Key(rep.Settings) == startKey)
                    {
                        if (!quiet && list.Count == 1) Flash("Tone already clean – nothing to change");
                        return;
                    }
                    var current = id == ActiveID ? Settings : Library?.Photo(id)?.settings;
                    if (current == null || SettingsJson.Key(current) != startKey) return;
                    Apply(new[] { id }, "Balance Tone", _ => rep.Settings.Clone());
                    if (!quiet && list.Count == 1) Flash("Balance Tone: " + string.Join(" · ", rep.Notes));
                });
            });
        }
    }

    public void ResetSettings(List<string>? ids = null) => Apply(ids ?? Targets, "Reset", s => new DevelopSettings { lensProfile = s.lensProfile });
    public void ApplyPrevious()
    {
        if (PreviousSettings == null) { Flash("Edit another photo first – Previous copies its settings"); return; }
        var d = SettingsJson.Pick(PreviousSettings, SettingGroups.DefaultSelection);
        Apply(Targets, "Previous settings", s => SettingsJson.Apply(d, s));
    }
    public void CopySettings(IEnumerable<string> groups) { var g = groups.ToList(); Clipboard = SettingsJson.Pick(Settings, g); Flash($"Copied {g.Count} setting groups"); }
    public void PasteSettings()
    {
        if (Clipboard == null) { Flash("Nothing copied yet (Ctrl+Shift+C)"); return; }
        var ids = Targets; var c = Clipboard;
        Apply(ids, "Paste Settings", s => SettingsJson.Apply(c, s));
        Flash($"Pasted onto {ids.Count} photo{(ids.Count == 1 ? "" : "s")}");
    }
    public void SyncSettings(IEnumerable<string> groups)
    {
        var src = Active; if (src == null) return;
        var s0 = module == Module.Develop ? Settings : src.settings;
        var d = SettingsJson.Pick(s0, groups);
        var others = Selection.Where(i => i != src.id).ToList();
        Apply(others, "Sync Settings", s => SettingsJson.Apply(d, s));
        Flash($"Synced {others.Count} photos");
    }
    public void SavePreset(string name, string folder, IEnumerable<string> groups)
    {
        var lib = Library; if (lib == null) return;
        var s0 = module == Module.Develop ? Settings : Active?.settings ?? Settings;
        var d = SettingsJson.Pick(s0, groups);
        lib.Presets.Add(new UserPreset { name = name, folder = folder, json = d.ToJsonString() });
        lib.SaveNow(); LibraryChanged?.Invoke();
        Flash($"Preset “{name}” saved");
    }
    public void AutoTone()
    {
        if (module == Module.Develop && Proxy != null)
        {
            Settings = Engine.AutoTone(Proxy.Long > 900 ? Proxy.Fit(900) : Proxy, Settings); Commit("Auto Tone"); return;
        }
        var lib = Library; if (lib == null) return;
        foreach (var id in Targets)
        {
            var p = lib.Photo(id); if (p == null) continue;
            string path = lib.PathFor(p); var b = p.settings.Clone();
            Task.Run(() =>
            {
                var src = Codec.Decode(path, 800); if (src == null) return;
                var s = Engine.AutoTone(src, b);
                Dispatcher.UIThread.Post(() => Apply(new[] { id }, "Auto Tone", _ => s));
            });
        }
    }

    /// Night Mode: noise reduction set from the photo's measured noise, Auto Tone when it is dark.
    public void NightMode()
    {
        var lib = Library; if (lib == null) return;
        if (module == Module.Develop && Proxy != null && Active is { } a)
        {
            var r = Night.Apply(Engine, Proxy, Settings, Math.Max(a.width, a.height), a.exif.iso);
            Settings = r.Settings; Commit("Night Mode"); Flash(r.Note); return;
        }
        var ids = Targets; int left = ids.Count;
        if (left == 0) { Flash("Choose photos first"); return; }
        SetBusy($"Night Mode: {left} photo{(left == 1 ? "" : "s")}…");
        foreach (var id in ids)
        {
            var p = lib.Photo(id); if (p == null) { left--; continue; }
            string path = lib.PathFor(p); var b = p.settings.Clone(); double full = Math.Max(p.width, p.height); int iso = p.exif.iso;
            Task.Run(() =>
            {
                Night.Result? r = null;
                try { var src = Codec.Decode(path, 1600); if (src != null) r = Night.Apply(Engine, src, b, full, iso); } catch { }
                Dispatcher.UIThread.Post(() =>
                {
                    if (r != null) Apply(new[] { id }, "Night Mode", _ => r.Settings);
                    if (--left <= 0) { SetBusy(null); Flash(ids.Count == 1 && r != null ? r.Note : $"Night Mode done for {ids.Count} photos"); }
                });
            });
        }
    }

    // MARK: metadata
    public void SetRating(int r) { var lib = Library; if (lib == null) return; foreach (var id in Targets) lib.Update(id, p => p.rating = r); Flash(r == 0 ? "Rating removed" : new string('★', r)); }
    public void SetFlag(int f) { var lib = Library; if (lib == null) return; foreach (var id in Targets) lib.Update(id, p => p.flag = f); Flash(f == 1 ? "Flagged as pick" : f == -1 ? "Flagged as rejected" : "Unflagged"); }
    public void SetLabel(string l) { var lib = Library; if (lib == null) return; var nl = Active?.label == l ? "" : l; foreach (var id in Targets) lib.Update(id, p => p.label = nl); }
    public void AddKeywords(IEnumerable<string> words) { var lib = Library; if (lib == null) return; var w = words.Select(x => x.Trim()).Where(x => x.Length > 0).ToList(); foreach (var id in Targets) lib.Update(id, p => p.keywords = p.keywords.Concat(w).Distinct().OrderBy(x => x).ToList()); }
    public void RemoveKeyword(string w) { var lib = Library; if (lib == null) return; foreach (var id in Targets) lib.Update(id, p => p.keywords.Remove(w)); }

    // MARK: import / remove / copies / snapshots
    public int ImportPresets(IEnumerable<string> paths)
    {
        var lib = Library; if (lib == null) return 0;
        var found = PresetImport.Load(paths);
        foreach (var f in found.Presets)
        {
            string folder = "Imported / " + (string.IsNullOrEmpty(f.Group) ? "Presets" : f.Group);
            var ex = lib.Presets.FirstOrDefault(p => p.folder == folder && p.name == f.Name);
            if (ex != null) ex.json = f.Dict.ToJsonString();
            else lib.Presets.Add(new UserPreset { name = f.Name, folder = folder, json = f.Dict.ToJsonString() });
        }
        lib.SaveNow();
        int n = found.Presets.Count;
        string msg = $"Installed {n} preset{(n == 1 ? "" : "s")}";
        if (found.Skipped.Count > 0) msg += $" · {found.Skipped.Count} file{(found.Skipped.Count == 1 ? "" : "s")} had no usable settings";
        Flash(n == 0 && found.Skipped.Count == 0 ? "No presets found there" : msg);
        LibraryChanged?.Invoke();
        return n;
    }

    public bool Importing;
    /// Copy photos into the library (true) or only add them where they are (false, default: saves disk space).
    public static bool ImportCopies { get => Prefs.Bool("import.copy", false); set => Prefs.Set("import.copy", value); }

    public void ImportPaths(IEnumerable<string> paths, Action? done = null, bool? copy = null)
    {
        var lib = Library; if (lib == null) return;
        var list = paths.ToList(); bool cp = copy ?? ImportCopies;
        Importing = true; SetBusy("Importing photos…");
        var progress = new Progress<(int done, int total)>(p => SetBusy($"Importing photos… {p.done} / {p.total}"));
        Task.Run(() =>
        {
            (List<string> added, int skipped, int failed) r;
            try { r = lib.Import(list, progress, default, cp); } catch (Exception e) { r = (new(), 0, list.Count); Dispatcher.UIThread.Post(() => Flash(e.Message)); }
            Dispatcher.UIThread.Post(() =>
            {
                Importing = false; SetBusy(null);
                string msg = cp ? $"Imported {r.added.Count} photo{(r.added.Count == 1 ? "" : "s")}" : $"Added {r.added.Count} photo{(r.added.Count == 1 ? "" : "s")} (not copied)";
                if (r.skipped > 0) msg += $" · {r.skipped} duplicates skipped";
                if (r.failed > 0) msg += $" · {r.failed} could not be read";
                Flash(msg);
                if (ActiveID == null && r.added.Count > 0) SetActive(r.added[0]);
                LibraryChanged?.Invoke(); Raise(); done?.Invoke();
            });
        });
    }

    public void Remove(bool deleteFiles)
    {
        var lib = Library; if (lib == null) return;
        var ids = Targets.ToHashSet(); if (ids.Count == 0) return;
        var v = Visible(); int idx = Math.Max(0, v.FindIndex(p => p.id == ActiveID));
        var gone = lib.Photos.Where(p => ids.Contains(p.id)).ToList();
        lib.Remove(ids, deleteFiles);
        Thumbs.Forget(lib, gone);
        Selection.Clear();
        var rest = Visible();
        ActiveID = null; Proxy = null;
        SetActive(rest.Count == 0 ? null : rest[Math.Min(idx, rest.Count - 1)].id);
        LibraryChanged?.Invoke(); Raise();
    }
    public void VirtualCopy()
    {
        var lib = Library; var id = ActiveID; if (lib == null || id == null) return;
        var n = lib.VirtualCopy(id); if (n == null) return;
        SetActive(n); Flash("Virtual copy created");
    }
    public void NewSnapshot(string name)
    {
        var lib = Library; var id = ActiveID; if (lib == null || id == null) return;
        var s = Settings.Clone();
        lib.Update(id, p => p.snapshots.Add(new Snapshot { name = name, settings = s }));
        Raise(); LibraryChanged?.Invoke();
    }

    // MARK: tools
    void ToolChanged(Tool old)
    {
        if (old == Tool.Crop && tool != Tool.Crop)
        {
            if (cropBackup != null && (SettingsJson.Encode(cropBackup.crop) != SettingsJson.Encode(Settings.crop) || cropBackup.angle != Settings.angle || cropBackup.aspect != Settings.aspect || cropBackup.flipH != Settings.flipH))
                Commit("Crop & Straighten");
            cropBackup = null;
        }
        if (tool == Tool.Crop) { cropBackup = Settings.Clone(); Zoom = null; }
        if (tool == Tool.WB) Flash("Click a neutral grey or white area");
        ScheduleRender();
    }
    public void CancelCrop()
    {
        if (cropBackup != null) { Settings.crop = cropBackup.crop; Settings.angle = cropBackup.angle; Settings.aspect = cropBackup.aspect; Settings.flipH = cropBackup.flipH; }
        cropBackup = null; tool = Tool.None; ScheduleRender(); SettingsChanged?.Invoke(); Raise();
    }

    // white balance
    (string? id, double temp, double tint)? lastAutoWB;
    public string WhiteBalanceName
    {
        get
        {
            if (Settings.temp == 0 && Settings.tint == 0) return "As Shot";
            if (lastAutoWB is { } a && a.id == ActiveID && a.temp == Settings.temp && a.tint == Settings.tint) return "Auto";
            double b = AsShotKelvin ?? 5500;
            foreach (var p in WBPreset.All) if (WBPreset.Temp(p.Kelvin, b) == Settings.temp && p.Tint == Settings.tint) return p.Name;
            return "Custom";
        }
    }
    public void SetWhiteBalance(string name)
    {
        switch (name)
        {
            case "As Shot": Settings.temp = 0; Settings.tint = 0; break;
            case "Auto":
                if (Proxy == null || Engine.AutoWhiteBalance(Proxy) is not { } wb) { Flash("Auto white balance could not read this photo"); return; }
                Settings.temp = wb.temp; Settings.tint = wb.tint; lastAutoWB = (ActiveID, wb.temp, wb.tint); break;
            case "Custom": return;
            default:
                var p = WBPreset.All.FirstOrDefault(q => q.Name == name); if (p == null) return;
                Settings.temp = WBPreset.Temp(p.Kelvin, AsShotKelvin ?? 5500); Settings.tint = p.Tint; break;
        }
        Commit("White Balance: " + name);
    }
    /// x, y: normalised top-left source coordinates.
    public void PickWhiteBalance(double x, double y)
    {
        var src = Proxy; if (src == null) return;
        var neutral = new DevelopSettings();
        var img = Engine.Developed(src, neutral, new Eng.Options());
        int r = Math.Max(2, (int)(src.W * 0.003)), cx = (int)(x * src.W), cy = (int)(y * src.H);
        var c = img.Average(Math.Max(0, cx - r), Math.Max(0, cy - r), Math.Min(src.W, cx + r + 1), Math.Min(src.H, cy + r + 1));
        if (Eng.WhiteBalancePick(c) is not { } wb) { Flash("That spot is clipped – pick a grey that isn't pure white"); return; }
        Settings.temp = wb.temp; Settings.tint = wb.tint;
        Commit("White Balance (picker)");
        Tool = Tool.None;
    }

    // lens
    public void AutoDetectLens()
    {
        var p = Active; if (p == null) return;
        var lp = LensDB.Match(p.exif.lens, p.exif.camera);
        if (lp != null)
        {
            Settings.lensID = lp.Id; Settings.lensFocal = p.exif.focal > 0 ? p.exif.focal : lp.MinFocal;
            Commit("Lens Profile: " + lp.Name); Flash($"Lens found: {lp.Make} {lp.Name}");
        }
        else Flash(p.exif.lens == "" ? "This photo doesn't say which lens was used. Pick it from the list." : $"No profile for “{p.exif.lens}”. Pick the closest lens from the list.");
    }
    public void SetLens(string id)
    {
        Settings.lensID = id;
        var lp = LensDB.Find(id);
        if (lp != null)
        {
            double f = Active?.exif.focal ?? 0;
            Settings.lensFocal = f >= lp.MinFocal * 0.9 && f <= lp.MaxFocal * 1.1 ? f : lp.MinFocal;
            Commit("Lens Profile: " + lp.Name);
        }
        else Commit("Lens Profile: None");
    }

    // masks
    public void AddShapeMask(string kind)
    {
        var m = new Mask { kind = kind, name = $"{MaskKind.Title(kind)} {Settings.masks.Count(q => q.kind == kind) + 1}" };
        if (kind == MaskKind.Brush) m.feather = 30;
        if (kind == MaskKind.Luminance) { m.range.mode = 1; m.range.lo = 60; m.range.hi = 100; }
        if (kind == MaskKind.Color) m.range.mode = 2;
        ShowMaskOverlay = true;
        Settings.masks.Add(m); SelectedMask = m.id;
        Commit("Add " + m.name);
    }
    public void DeleteMask(string id)
    {
        var m = Settings.masks.FirstOrDefault(q => q.id == id); if (m == null) return;
        Settings.masks.Remove(m);
        if (SelectedMask == id) SelectedMask = Settings.masks.LastOrDefault()?.id;
        Commit("Delete " + m.name);
    }
    public Mask? CurrentMask => Settings.masks.FirstOrDefault(m => m.id == SelectedMask);

    public void CreateAIMask(string kind, List<int>? people = null, List<string>? parts = null)
    {
        var lib = Library; var src = Proxy; if (lib == null || src == null) return;
        if (Ai.Instance == null) { Flash("AI masks need the AI models, which are not installed"); return; }
        string file = Guid.NewGuid().ToString().ToUpperInvariant() + ".png";
        string path = Path.Combine(lib.MasksDir, file);
        SetBusy($"Finding {MaskKind.Title(kind).ToLowerInvariant()} with on-device AI…");
        string id = ActiveID ?? "";
        Task.Run(() =>
        {
            string? err = null;
            try
            {
                var plane = Ai.Instance.MakeMask(kind, src, people, parts);
                if (plane == null) err = kind == MaskKind.Sky ? "No sky found in this photo" : kind == MaskKind.People ? "No people found in this photo" : "No subject found in this photo";
                else { Directory.CreateDirectory(lib.MasksDir); Codec.SaveMask(plane, path); }
            }
            catch (Exception e) { err = e.Message; }
            Dispatcher.UIThread.Post(() =>
            {
                SetBusy(null);
                if (err != null) { Flash(err); return; }
                if (id != ActiveID) return;
                var m = new Mask { kind = kind, aiFile = file, feather = kind == MaskKind.People ? 10 : 15 };
                if (people != null) m.people = people.OrderBy(x => x).ToList();
                if (parts != null) m.parts = PersonPart.All.Where(parts.Contains).ToList();
                if (kind == MaskKind.People)
                {
                    string who = people == null || people.Count == 0 ? "All People" : string.Join(", ", people.OrderBy(x => x).Select(x => $"Person {x}"));
                    string what = parts == null || parts.Count == 0 || parts.Contains(PersonPart.Entire) ? "" : " · " + string.Join(", ", PersonPart.All.Where(parts.Contains).Select(PersonPart.Title));
                    m.name = who + what;
                }
                else m.name = $"{MaskKind.Title(kind)} {Settings.masks.Count(q => q.kind == kind) + 1}";
                Settings.masks.Add(m); SelectedMask = m.id; ShowMaskOverlay = true;
                Commit("Add " + m.name);
            });
        });
    }

    // MARK: people (face grouping)
    public Frameline.Vision.VisionAi? Vision => (Ai.Instance as OnnxAi)?.V;

    /// Scans photos not scanned yet for faces, then groups all faces into people.
    public void FindPeopleInLibrary(Action? done = null)
    {
        var lib = Library; var v = Vision;
        if (lib == null) return;
        if (v == null) { Flash("Finding people needs the AI models, which are not installed"); return; }
        var todo = lib.Photos.Where(p => p.faces == null).ToList();
        SetBusy($"Looking for faces: 0 of {todo.Count}…");
        Task.Run(() =>
        {
            int n = 0;
            var found = new System.Collections.Concurrent.ConcurrentDictionary<string, List<FaceRef>>();
            Parallel.ForEach(todo, new ParallelOptions { MaxDegreeOfParallelism = Math.Max(1, Environment.ProcessorCount / 2) }, p =>
            {
                List<FaceRef> faces = new();
                try { if (Codec.Decode(lib.PathFor(p), 1024) is { } img) faces = v.FacePrints(img); } catch { }
                found[p.id] = faces;
                int d = Interlocked.Increment(ref n);
                if (d % 5 == 0) Dispatcher.UIThread.Post(() => SetBusy($"Looking for faces: {d} of {todo.Count}…"));
            });
            Dispatcher.UIThread.Post(() =>
            {
                foreach (var (id, faces) in found) lib.Update(id, q => q.faces = faces);
                int made = FaceGroups.Group(lib);
                lib.ScheduleSave(); LibraryChanged?.Invoke();
                SetBusy(null);
                int shown = lib.People.Count(pp => FaceGroups.PhotosOf(lib, pp.id).Count() >= 1);
                Flash(todo.Count == 0 && made == 0 ? "All photos are already scanned" : $"Found {shown} people in {lib.Photos.Count(p => p.faces?.Count > 0)} photos");
                done?.Invoke();
            });
        });
    }

    // MARK: multi-camera sync
    /// Sets each camera's clock shift and, when asked, matches its colours to the reference camera.
    public void CameraSyncApply(List<string> ids, string reference, Dictionary<string, double> shifts, bool matchColour)
    {
        var lib = Library; if (lib == null) return;
        var photos = ids.Select(lib.Photo).Where(p => p != null).Select(p => p!).ToList();
        int moved = 0;
        foreach (var p in photos)
        {
            var cam = CameraSync.CameraOf(p);
            if (!shifts.TryGetValue(cam, out var sh) || Math.Abs(sh - p.timeShift) < 0.5) continue;
            lib.Update(p.id, q => CameraSync.SetShift(q, sh)); moved++;
        }
        lib.ScheduleSave(); LibraryChanged?.Invoke();
        if (!matchColour) { Flash(moved > 0 ? $"Clock fixed on {moved} photo{(moved == 1 ? "" : "s")}" : "Nothing to change"); return; }
        var groups = CameraSync.Groups(photos);
        var refGroup = groups.FirstOrDefault(g => g.Camera == reference);
        if (refGroup == null || groups.Count < 2) { Flash("Choose photos from at least two cameras"); return; }
        SetBusy("Matching camera colours…");
        Task.Run(() =>
        {
            var e = Eng.Shared; var o = new Eng.Options { FullScale = 1, MaskDir = lib.MasksDir };
            List<(ImageF img, DevelopSettings s)> Samples(CameraSync.Group g)
            {
                var pick = g.Photos.Count <= 12 ? g.Photos : Enumerable.Range(0, 12).Select(i => g.Photos[i * g.Photos.Count / 12]).ToList();
                var list = new List<(ImageF, DevelopSettings)>();
                foreach (var p in pick) { try { if (Codec.Decode(lib.PathFor(p), 320) is { } im) list.Add((im.Fit(320), p.settings.Clone())); } catch { } }
                return list;
            }
            CameraSync.Stats Measure(List<(ImageF img, DevelopSettings s)> smp, (double temp, double tint, double exposure, double saturation) d) =>
                CameraSync.Measure(smp.Select(x =>
                {
                    var s = x.s.Clone(); s.temp += d.temp; s.tint += d.tint; s.exposure += d.exposure; s.saturation += d.saturation;
                    return e.Output(x.img, s, o);
                }));
            var refStats = Measure(Samples(refGroup), (0, 0, 0, 0));
            var changes = new List<(List<string> ids, (double temp, double tint, double exposure, double saturation) d, string cam)>();
            foreach (var g in groups.Where(g => g.Camera != reference))
            {
                var smp = Samples(g); if (smp.Count == 0) continue;
                var d = CameraSync.Solve(refStats, Measure(smp, (0, 0, 0, 0)), q => Measure(smp, q));
                changes.Add((g.Photos.Select(p => p.id).ToList(), d, g.Camera));
            }
            Dispatcher.UIThread.Post(() =>
            {
                SetBusy(null);
                foreach (var (cids, d, _) in changes)
                    Apply(cids, "Match Camera Colours", s =>
                    {
                        s.temp = Math.Clamp(s.temp + d.temp, -100, 100); s.tint = Math.Clamp(s.tint + d.tint, -100, 100);
                        s.exposure = Math.Clamp(s.exposure + d.exposure, -5, 5); s.saturation = Math.Clamp(s.saturation + d.saturation, -100, 100);
                        return s;
                    });
                Flash($"Matched {changes.Count} camera{(changes.Count == 1 ? "" : "s")} to {reference}" + (moved > 0 ? $" · clock fixed on {moved} photos" : ""));
            });
        });
    }

    // MARK: portrait retouch
    public const string RetouchPrefix = "Retouch · ";

    /// One-click retouch: smooth skin, brighter eyes, whiter teeth, as AI masks the user can still fine-tune.
    /// Works on the photo in Develop or on many photos at once (each gets its own masks).
    public void PortraitRetouch(List<string> ids, double skin, double eyes, double teeth, Action<int, int>? done = null)
    {
        var lib = Library; if (lib == null || ids.Count == 0) return;
        if (Ai.Instance == null) { Flash("Retouch needs the AI models, which are not installed"); return; }
        var activeProxy = module == Module.Develop ? Proxy : null; var activeID = ActiveID;
        SetBusy($"Retouching 0 of {ids.Count}…");
        Task.Run(() =>
        {
            int ok = 0, noFace = 0, n = 0;
            foreach (var id in ids)
            {
                var masks = new List<Mask>();
                try
                {
                    var p = lib.Photo(id);
                    var src = id == activeID && activeProxy != null ? activeProxy : p == null ? null : Codec.Decode(lib.PathFor(p), ProxyLong);
                    if (src != null) masks = RetouchMasks(lib, src, skin, eyes, teeth);
                }
                catch { }
                if (masks.Count > 0) ok++; else noFace++;
                int d = ++n; var ms = masks; var pid = id;
                Dispatcher.UIThread.Post(() =>
                {
                    SetBusy(d < ids.Count ? $"Retouching {d} of {ids.Count}…" : null);
                    if (ms.Count > 0) Apply(new[] { pid }, "Portrait Retouch", st => { st.masks.RemoveAll(m => m.name.StartsWith(RetouchPrefix, StringComparison.Ordinal)); st.masks.AddRange(ms); return st; });
                    if (d == ids.Count)
                    {
                        SetBusy(null);
                        Flash($"Retouched {ok} photo{(ok == 1 ? "" : "s")}" + (noFace > 0 ? $" · {noFace} without a face" : ""));
                        done?.Invoke(ok, noFace);
                    }
                });
            }
        });
    }

    static List<Mask> RetouchMasks(Library lib, ImageF src, double skin, double eyes, double teeth)
    {
        var list = new List<Mask>();
        Mask? Make(string title, string[] parts, Action<LocalAdjust> adj)
        {
            var plane = Ai.Instance!.MakeMask(MaskKind.People, src, null, parts.ToList());
            if (plane == null) return null;
            string file = Guid.NewGuid().ToString().ToUpperInvariant() + ".png";
            Directory.CreateDirectory(lib.MasksDir);
            Codec.SaveMask(plane, Path.Combine(lib.MasksDir, file));
            var m = new Mask { kind = MaskKind.People, aiFile = file, feather = 6, name = RetouchPrefix + title, parts = parts.ToList() };
            adj(m.adj);
            return m;
        }
        if (skin > 0 && Make("Skin", new[] { PersonPart.FaceSkin, PersonPart.BodySkin }, a => { a.smooth = skin; a.clarity = -skin * 0.1; }) is { } s) list.Add(s);
        if (list.Count == 0 && skin > 0) return list;   // no face found: nothing else will be either
        if (eyes > 0 && Make("Eyes", new[] { PersonPart.Eyes }, a => { a.exposure = eyes / 100 * 0.5; a.clarity = eyes * 0.25; a.saturation = eyes * 0.1; }) is { } e) list.Add(e);
        if (teeth > 0 && Make("Teeth", new[] { PersonPart.Teeth }, a => { a.exposure = teeth / 100 * 0.35; a.saturation = -teeth * 0.7; a.temp = -teeth * 0.15; }) is { } t) list.Add(t);
        return list;
    }

    // MARK: crop helpers
    public static readonly (string key, string title)[] Aspects =
    {
        ("original", "Original"), ("free", "Free"), ("1:1", "1 × 1"), ("4:5", "4 × 5 / 8 × 10"), ("5:7", "5 × 7"), ("2:3", "2 × 3 / 4 × 6"),
        ("3:4", "3 × 4"), ("9:16", "9 × 16"), ("16:9", "16 × 9"), ("3:2", "3 × 2"), ("4:3", "4 × 3"),
    };
    public (double w, double h) FrameSize => Proxy != null ? (Proxy.W, Proxy.H) : (3, 2);
    public double? CropRatio
    {
        get
        {
            var a = Settings.aspect; var (W, H) = FrameSize;
            if (a == "free") return null;
            if (a == "original") return W / Math.Max(H, 1);
            var parts = a.Split(':').Select(x => double.TryParse(x, System.Globalization.NumberStyles.Float, System.Globalization.CultureInfo.InvariantCulture, out var v) ? v : 0).ToArray();
            if (parts.Length != 2 || parts[1] <= 0) return null;
            if (parts[0] == parts[1]) return 1;
            double r = parts[0] / parts[1];
            bool landscape = Settings.crop.w * W >= Settings.crop.h * H;
            return landscape == (r >= 1) ? r : 1 / r;
        }
    }
    public void SetAspect(string a)
    {
        Settings.aspect = a;
        if (CropRatio is not double ratio) { ScheduleRender(); return; }
        var (W, H) = FrameSize; var c = Settings.crop;
        double cx = c.x + c.w / 2, cy = c.y + c.h / 2, areaW = c.w * W, areaH = c.h * H;
        double w = areaW, h = areaW / ratio;
        if (h > areaH) { h = areaH; w = areaH * ratio; }
        double nw = w / W, nh = h / H, k = Math.Min(1, Math.Min(1 / nw, 1 / nh)); nw *= k; nh *= k;
        Settings.crop = new CropRect { w = nw, h = nh, x = Math.Clamp(cx - nw / 2, 0, 1 - nw), y = Math.Clamp(cy - nh / 2, 0, 1 - nh) };
        ScheduleRender(); SettingsChanged?.Invoke();
    }
    public void SwapCropOrientation()
    {
        var (W, H) = FrameSize; var c = Settings.crop;
        double pw = c.w * W, ph = c.h * H, cx = (c.x + c.w / 2) * W, cy = (c.y + c.h / 2) * H;
        double nw = ph, nh = pw, k = Math.Min(1, Math.Min(W / nw, H / nh)); nw *= k; nh *= k;
        Settings.crop = new CropRect { x = Math.Max(0, Math.Min(W - nw, cx - nw / 2)) / W, y = Math.Max(0, Math.Min(H - nh, cy - nh / 2)) / H, w = nw / W, h = nh / H };
        ScheduleRender(); SettingsChanged?.Invoke();
    }

    // MARK: navigation
    public void Step(int d)
    {
        var v = Visible(); if (v.Count == 0) return;
        int i = v.FindIndex(p => p.id == ActiveID);
        int n = Math.Clamp(i < 0 ? 0 : i + d, 0, v.Count - 1);
        Selection.Clear(); SetActive(v[n].id); LibraryChanged?.Invoke();
    }
}

/// Windows helpers that the core library cannot reach.
public static class Platform
{
    public static void MoveToRecycleBin(string path)
    {
        if (OperatingSystem.IsWindows())
        {
            try { Microsoft.VisualBasic.FileIO.FileSystem.DeleteFile(path, Microsoft.VisualBasic.FileIO.UIOption.OnlyErrorDialogs, Microsoft.VisualBasic.FileIO.RecycleOption.SendToRecycleBin); return; }
            catch { }
        }
        try { File.Delete(path); } catch { }
    }
    public static void Reveal(string path)
    {
        try
        {
            path = Path.GetFullPath(path);
            if (!File.Exists(path) || path.Contains('"')) return;
            if (OperatingSystem.IsWindows()) System.Diagnostics.Process.Start("explorer.exe", $"/select,\"{path}\"");
            else System.Diagnostics.Process.Start("xdg-open", Path.GetDirectoryName(path) ?? path);
        }
        catch { }
    }
    /// Opens a folder in Explorer. Only real folders: never a file or a link that would run something.
    public static void Open(string folder)
    {
        try
        {
            var full = Path.GetFullPath(folder);
            if (!Directory.Exists(full) || new DirectoryInfo(full).LinkTarget != null) return;
            if (OperatingSystem.IsWindows()) System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("explorer.exe") { ArgumentList = { full }, UseShellExecute = false });
            else System.Diagnostics.Process.Start(new System.Diagnostics.ProcessStartInfo("xdg-open") { ArgumentList = { full } });
        }
        catch { }
    }
}
