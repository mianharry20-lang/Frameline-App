using System.Diagnostics;
using Avalonia.Threading;

namespace Frameline.App;

/// Build-machine test of the real app window (--selftest out.txt): import, develop, presets, masks, export, privacy and safety.
public static class SelfTest
{
    public static async Task<int> Run(AppState S, MainWindow w, string outFile)
    {
        var lines = new List<string>();
        bool ok = true;
        void check(string name, bool cond, string extra = "") { lines.Add($"{(cond ? "PASS" : "FAIL")} {name}{(extra != "" ? "  (" + extra + ")" : "")}"); if (!cond) ok = false; }
        void time(string name, double ms, double limit) { lines.Add($"TIME {name}: {ms:F0} ms (limit {limit:F0})"); if (ms > limit) { ok = false; lines.Add("FAIL " + name + " too slow"); } }
        async Task<bool> until(Func<bool> c, int seconds = 60) { var sw = Stopwatch.StartNew(); while (!c()) { if (sw.Elapsed.TotalSeconds > seconds) return false; await Task.Delay(50); } return true; }

        string root = Path.Combine(Path.GetTempPath(), "bildfang-selftest-" + Guid.NewGuid().ToString("N")[..8]);
        try
        {
            var inbox = Path.Combine(root, "inbox"); Directory.CreateDirectory(inbox);
            // test photos
            for (int k = 0; k < 3; k++)
            {
                var img = new ImageF(1800, 1200);
                for (int y = 0; y < img.H; y++) for (int x = 0; x < img.W; x++)
                {
                    int i = (y * img.W + x) * 3; double u = (double)x / img.W, v = (double)y / img.H;
                    img.P[i] = (float)(0.05 + 0.6 * u * (k + 1) / 3); img.P[i + 1] = (float)(0.08 + 0.4 * v); img.P[i + 2] = (float)(0.25 * (1 - u) + 0.05);
                    if (Math.Abs(x - 900) < 120 && Math.Abs(y - 600) < 160) { img.P[i] = 0.02f; img.P[i + 1] = 0.025f; img.P[i + 2] = 0.06f; } // navy block
                }
                File.WriteAllBytes(Path.Combine(inbox, $"test{k + 1}.jpg"), Codec.EncodeJpeg(img, 92));
            }
            var decoy = Path.Combine(root, "decoy.txt"); File.WriteAllText(decoy, "outside the library");

            var libDir = Path.Combine(root, LibraryLocations.FolderName);
            S.OpenLibrary(libDir);
            check("library opens", S.Library != null);
            bool imported = false;
            S.ImportPaths(new[] { inbox }, () => imported = true, copy: true);
            check("import finishes", await until(() => imported));
            check("three photos imported", S.Library!.Photos.Count == 3, $"{S.Library.Photos.Count}");
            check("originals copied inside the library", S.Library.Photos.All(p => Library.IsInside(S.Library.PathFor(p), S.Library.Originals) && File.Exists(S.Library.PathFor(p))));
            bool again = false; S.ImportPaths(new[] { inbox }, () => again = true, copy: true); await until(() => again);
            check("duplicates are skipped", S.Library.Photos.Count == 3);

            // library grid
            S.Module = Module.Library;
            await Task.Delay(300);
            check("library shows the photos", S.Visible().Count == 3);

            // develop
            S.SetActive(S.Library.Photos[0].id);
            var sw = Stopwatch.StartNew();
            S.Module = Module.Develop;
            check("photo opens in Develop", await until(() => S.Rendered != null, 30));
            time("open a photo in Develop", sw.Elapsed.TotalMilliseconds, 4000);

            // slider responsiveness: live (small) render and full render
            S.Interacting = true; S.Settings.exposure = 0.5;
            sw.Restart(); var before = S.Rendered; S.ScheduleRender();
            await until(() => S.Rendered != before, 10);
            time("live preview while dragging a slider", sw.Elapsed.TotalMilliseconds, 700);
            S.Interacting = false; S.Commit("Exposure");
            sw.Restart(); before = S.Rendered; await until(() => S.Rendered != before, 10);
            time("full preview after letting go", sw.Elapsed.TotalMilliseconds, 2500);
            check("edit saved to the catalog", S.Library.Photo(S.ActiveID)!.settings.exposure == 0.5);

            // undo / redo
            S.Undo(); check("undo", S.Settings.exposure == 0);
            S.Redo(); check("redo", S.Settings.exposure == 0.5);

            // preset (wedding) + Balance Tone, navy stays navy
            var preset = Presets.Builtin.First(p => p.Folder.StartsWith("Wedding"));
            S.ApplyPreset(preset.Dict, preset.Name, true);
            await until(() => S.Balancing == 0, 20);
            await Task.Delay(200);
            check("preset applied", S.History.Any(h => h.label.StartsWith("Preset")));
            before = S.Rendered; S.ScheduleRender(); await until(() => S.Rendered != before, 10);
            var r = S.Rendered!;
            var navy = r.Average(r.W / 2 - 40, r.H / 2 - 40, r.W / 2 + 40, r.H / 2 + 40);
            check("navy suit stays navy-blue after a preset", navy.b >= navy.r && navy.b >= navy.g * 0.9, $"r {navy.r:F3} g {navy.g:F3} b {navy.b:F3}");

            // masks, spots, crop
            S.Tool = Tool.Mask; S.AddShapeMask(MaskKind.Radial); S.CurrentMask!.adj.exposure = 1; S.Commit("mask");
            check("radial mask added", S.Settings.masks.Count == 1);
            check("on-device AI is installed (faces, eyes, people, subject, sky)", Ai.Instance != null && Culler.FaceFinder != null);
            if (Ai.Instance != null)
            {
                sw.Restart(); S.CreateAIMask(MaskKind.Subject);
                bool made = await until(() => S.Settings.masks.Count == 2, 60);
                check("AI subject mask is made", made);
                if (made) time("AI subject mask", sw.Elapsed.TotalMilliseconds, 15000);
            }
            S.Tool = Tool.Crop; S.SetAspect("1:1"); S.Tool = Tool.None;
            check("crop to 1:1", Math.Abs(S.Settings.crop.w * S.FrameSize.w - S.Settings.crop.h * S.FrameSize.h) < 2);
            S.ScheduleRender(); await Task.Delay(30); await until(() => !S.IsRendering, 10);
            check("cropped render is square", Math.Abs(S.Rendered!.W - S.Rendered.H) <= 2, $"{S.Rendered.W}×{S.Rendered.H}");

            // copy / paste to another photo
            S.CopySettings(SettingGroups.DefaultSelection);
            S.Module = Module.Library; S.Selection = new HashSet<string> { S.Library.Photos[1].id };
            S.PasteSettings();
            check("paste settings onto another photo", S.Library.Photos[1].settings.exposure == S.Library.Photos[0].settings.exposure);

            // ratings & flags
            S.SetRating(4); S.SetFlag(1);
            check("rating and flag", S.Library.Photos[1].rating == 4 && S.Library.Photos[1].flag == 1);

            // AI culling (without AI models: sharpness, exposure, similar shots)
            S.Module = Module.Cull; string? culled = null;
            w.Cull.Run(S.Library.Photos.Select(p => p.id).ToList(), new CullOptions { KeepManual = false }, s => culled = s);
            check("AI culling finishes", await until(() => culled != null, 60), culled ?? "");
            check("every photo has a cull score", S.Library.Photos.All(p => p.cull != null));
            if (Ai.Instance != null)
            {
                bool scanned = false; S.FindPeopleInLibrary(() => scanned = true);
                check("Find People scans every photo", await until(() => scanned, 60) && S.Library.Photos.All(p => p.faces != null));
            }

            // client gallery: one page with the photos inside, then the client's code comes back as Picks
            {
                var galDir = Path.Combine(root, "gallery"); Directory.CreateDirectory(galDir);
                string? page = null; var all = S.Library.Photos.Select(p => p.id).ToList();
                ProofingDialog.Make(S.Library, all, galDir, "Self test", "Studio", true, new ExportOptions { Resize = true, LongEdge = 800, Quality = 80 }, f => page = f);
                bool made = await until(() => page != null, 60);
                var html = made ? File.ReadAllText(page!) : "";
                int imgs = System.Text.RegularExpressions.Regex.Matches(html, "data:image/jpeg;base64,").Count;
                check("client gallery page has every photo inside", made && imgs == all.Count, $"{imgs} of {all.Count}");
                var gal = S.Library.Collections.Last(c => c.name.StartsWith(Proofing.CollectionPrefix));
                foreach (var p in S.Library.Photos) p.flag = 0;
                var res = Proofing.Apply(S.Library, $"Selection\n[BILDFANG-PICKS|{gal.id}|Client|1,2]");
                check("client picks come back as Picks", res.Count == 1 && res[0].Found == Math.Min(2, all.Count) && S.Library.Photo(all[0])!.flag == 1);
            }

            // album: auto layout, window opens, a spread renders with the photos
            {
                int albumsBefore = Album.List(S.Library).Count;
                S.Module = Module.Library; S.Selection = S.Library.Photos.Select(p => p.id).ToHashSet();
                AlbumWindow.Open();
                await Task.Delay(800);
                var al = Album.List(S.Library);
                check("album is laid out and saved", al.Count == albumsBefore + 1 && al.Any(a => a.spreads.Sum(x => x.photos.Count) == S.Library.Photos.Count));
                var aw = w.OwnedWindows.OfType<AlbumWindow>().FirstOrDefault();
                check("album window opens", aw != null);
                var a0 = al.Last(a => a.spreads.Count > 0);
                sw.Restart();
                var (aw2, ah2) = Album.Pixels(a0, 100);
                var spread = Album.Render(a0, a0.spreads[0], aw2, ah2, (id, le) => AlbumWindow.RenderPhoto(S.Library, id, le));
                time("album spread render (100 dpi)", sw.Elapsed.TotalMilliseconds, 15000);
                var mid = spread.Average(0, 0, aw2, ah2);
                check("album spread has the photos on it", spread.W == aw2 && (mid.r + mid.g + mid.b) / 3 < 0.9, $"{aw2}×{ah2}");
                aw?.Close();
            }


            // export: no camera metadata, no GPS
            var outDir = Path.Combine(root, "export"); Directory.CreateDirectory(outDir);
            bool exported = false;
            sw.Restart();
            ExportDialog.Run(S.Library.Photos.Select(p => p.id).ToList(), outDir, new ExportOptions { Watermark = true, WatermarkText = "© Test" }, (a, b) => exported = true);
            check("export finishes", await until(() => exported, 60));
            time("export 3 photos", sw.Elapsed.TotalMilliseconds, 20000);
            var files = Directory.GetFiles(outDir, "*.jpg");
            check("three JPEGs exported", files.Length == 3, string.Join(", ", files.Select(Path.GetFileName)));
            check("exported files contain no EXIF / GPS", files.All(f => !HasExif(f)));

            // Instagram story size with a logo watermark
            var logo = Path.Combine(root, "logo.png");
            using (var lb = new SkiaSharp.SKBitmap(200, 100)) { lb.Erase(new SkiaSharp.SKColor(255, 0, 0, 255)); using var d = lb.Encode(SkiaSharp.SKEncodedImageFormat.Png, 100); File.WriteAllBytes(logo, d.ToArray()); }
            var igDir = Path.Combine(root, "insta"); Directory.CreateDirectory(igDir);
            bool ig = false;
            ExportDialog.Run(new List<string> { S.Library.Photos[0].id }, igDir, new ExportOptions { Social = 2, SocialFit = 1, Watermark = true, LogoPath = logo, LogoSize = 20, WatermarkOpacity = 100, WatermarkPos = 4 }, (a, b) => ig = true);
            check("Instagram story export finishes", await until(() => ig, 60));
            var igFile = Directory.GetFiles(igDir, "*.jpg").FirstOrDefault();
            using (var got = igFile == null ? null : SkiaSharp.SKBitmap.Decode(igFile))
            {
                check("story export is 1080×1920", got != null && got.Width == 1080 && got.Height == 1920, got == null ? "none" : $"{got.Width}×{got.Height}");
                var c = got?.GetPixel(40 + 108, 40 + 54) ?? default;
                check("logo is drawn at the top left", c.Red > 200 && c.Green < 60 && c.Blue < 60, $"{c}");
            }

            // safety: tampered catalog paths are refused, deleting never touches files outside the library
            check("rejects ../ paths", !Library.IsSafeRelativePath("../decoy.txt") && !Library.IsSafeRelativePath("2026/../../decoy.txt") && !Library.IsSafeRelativePath("C:/Windows/x") && !Library.IsSafeRelativePath("a\\..\\b"));
            check("rejects mask names with paths", !Eng.IsSafeFileName("..\\..\\x.png") && !Eng.IsSafeFileName("C:x.png"));
            var evil = new Photo { file = "../decoy.txt", name = "x" };
            check("escaping path is redirected inside the library", Library.IsInside(S.Library.PathFor(evil), S.Library.Root) || !File.Exists(S.Library.PathFor(evil)));
            S.Library.Photos.Add(evil);
            S.Selection = S.Library.Photos.Select(p => p.id).ToHashSet(); S.Module = Module.Library;
            var removedIds = S.Selection.ToList();
            S.Remove(true);
            check("no cached previews of removed photos remain", !Directory.Exists(Prefs.ThumbDir) || !removedIds.Any(id => Directory.EnumerateFiles(Prefs.ThumbDir, id + "-*").Any()));
            check("decoy outside the library survives delete-all", File.Exists(decoy));
            check("catalog empty after delete-all", S.Library.Photos.Count == 0);

            // studio branding and the welcome screen
            {
                string oldName = Branding.Name, oldTag = Branding.Tagline; bool hadLogo = File.Exists(Branding.LogoPath);
                Branding.Name = "  SBH – Shot by Haris  "; Branding.Tagline = "Weddings";
                bool nameOk = Branding.Name == "SBH – Shot by Haris" && Branding.Tagline == "Weddings";
                Branding.NotifyChanged();
                bool logoOk = true, removeOk = true;
                if (!hadLogo)
                {
                    var big = Path.Combine(root, "logo.png");
                    using (var bmp = new SkiaSharp.SKBitmap(1200, 600)) { bmp.Erase(new SkiaSharp.SKColor(200, 30, 60, 255)); using var im = SkiaSharp.SKImage.FromBitmap(bmp); using var d = im.Encode(SkiaSharp.SKEncodedImageFormat.Png, 100); File.WriteAllBytes(big, d.ToArray()); }
                    logoOk = Branding.SetLogo(big) && Branding.Logo() is { } lb && Math.Max(lb.PixelSize.Width, lb.PixelSize.Height) <= 512;
                    Branding.RemoveLogo(); removeOk = !File.Exists(Branding.LogoPath) && Branding.Logo() == null;
                }
                var q1 = Branding.NextQuote(); var q2 = Branding.NextQuote();
                check("studio branding: name and tagline saved, trimmed", nameOk);
                check("studio branding: logo stored at most 512 px, and can be removed", logoOk && removeOk);
                check("welcome screen: a different motivational line each start", q1 != q2 && Branding.Quotes.Length >= 20);
                check("no welcome screen or questions during automated tests", Branding.Automated && !BrandingDialog.IsOpen);
                Branding.Name = oldName; Branding.Tagline = oldTag; Branding.NotifyChanged();
            }

            // preferences hold no photo data
            var prefs = File.Exists(Path.Combine(Prefs.Dir, "prefs.json")) ? File.ReadAllText(Path.Combine(Prefs.Dir, "prefs.json")) : "";
            check("preferences hold no photo names or settings", !prefs.Contains("test1") && !prefs.Contains("exposure"));
        }
        catch (Exception e) { check("no crash", false, e.ToString()); }
        finally { try { Directory.Delete(root, true); } catch { } }
        lines.Add(ok ? "RESULT PASS" : "RESULT FAIL");
        try { File.WriteAllLines(outFile, lines); } catch { }
        Console.WriteLine(string.Join("\n", lines));
        return ok ? 0 : 1;
    }

    static bool HasExif(string file)
    {
        try
        {
            var dirs = MetadataExtractor.ImageMetadataReader.ReadMetadata(file);
            return dirs.Any(d => d is MetadataExtractor.Formats.Exif.ExifIfd0Directory || d is MetadataExtractor.Formats.Exif.GpsDirectory || d is MetadataExtractor.Formats.Exif.ExifSubIfdDirectory);
        }
        catch { return false; }
    }
}
