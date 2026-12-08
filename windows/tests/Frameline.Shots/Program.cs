// Runs the real Frameline window headless (Skia rendering, no screen): the app self-test, then screenshots of every screen.
// Usage: Frameline.Shots <outDir> [demo photos folder]
using System.Diagnostics;
using Avalonia;
using Avalonia.Headless;
using Avalonia.Threading;
using Frameline.App;
using Frameline.Model;
using Frameline.Engine;

string outDir = args.Length > 0 ? args[0] : "shots";
string? demo = args.Length > 1 ? args[1] : null;
Directory.CreateDirectory(outDir);

AppBuilder.Configure<App>().UseSkia().UseHeadless(new AvaloniaHeadlessPlatformOptions { UseHeadlessDrawing = false }).WithInterFont().SetupWithoutStarting();

var cts = new CancellationTokenSource();
int code = 0;
Dispatcher.UIThread.Post(async () =>
{
    try { code = await Script(); }
    catch (Exception e) { Console.WriteLine("CRASH " + e); code = 2; }
    cts.Cancel();
});
Dispatcher.UIThread.MainLoop(cts.Token);
return code;

async Task<int> Script()
{
    var state = new AppState();
    var w = new MainWindow(state, startEmpty: true) { Width = 1480, Height = 920 };
    w.Show();
    await Task.Delay(200);

    int result = await SelfTest.Run(state, w, Path.Combine(outDir, "selftest.txt"));
    if (demo == null) return result;

    async Task<bool> until(Func<bool> c, int seconds = 60) { var sw = Stopwatch.StartNew(); while (!c()) { if (sw.Elapsed.TotalSeconds > seconds) return false; await Task.Delay(50); } return true; }
    async Task snap(string name, int settleMs = 600)
    {
        await Task.Delay(settleMs);
        AvaloniaHeadlessPlatform.ForceRenderTimerTick();
        await Task.Delay(50);
        var frame = w.CaptureRenderedFrame();
        frame?.Save(Path.Combine(outDir, name + ".png"));
        Console.WriteLine("SHOT " + name);
    }

    var lib = Path.Combine(Path.GetTempPath(), "frameline-demo-" + Guid.NewGuid().ToString("N")[..6], LibraryLocations.FolderName);
    state.OpenLibrary(lib);
    bool done = false;
    state.ImportPaths(new[] { demo }, () => done = true);
    await until(() => done, 120);
    state.Module = Module.Library;
    await snap("1-library", 4000);

    var photos = state.Library!.Photos;
    var wed = Presets.Builtin.First(p => p.Folder.StartsWith("Wedding"));
    state.SetActive(photos[Math.Min(1, photos.Count - 1)].id);
    state.Module = Module.Develop;
    await until(() => state.Rendered != null, 30);
    await snap("2-develop", 1500);
    state.ApplyPreset(wed.Dict, wed.Name, true);
    await until(() => state.Balancing == 0, 30);
    await snap("3-develop-preset", 2500);

    state.Split = true; state.ScheduleRender(); state.Raise();
    await snap("4-before-after", 2500);
    state.Split = false; state.ScheduleRender(); state.Raise();

    state.Tool = Tool.Mask; state.AddShapeMask(Frameline.Model.MaskKind.Radial);
    state.CurrentMask!.adj.exposure = 0.6; state.CurrentMask.rx = 0.25; state.CurrentMask.ry = 0.3; state.Commit("mask");
    await snap("5-masks", 2500);
    state.Tool = Tool.Crop; state.SetAspect("4:5");
    await snap("6-crop", 2500);
    state.Tool = Tool.None;

    state.Module = Module.Cull;
    string? s = null;
    w.Cull.Run(photos.Select(p => p.id).ToList(), new CullOptions(), x => s = x);
    await until(() => s != null, 180);
    await snap("7-ai-culling", 4000);
    state.Module = Module.Library;
    await snap("8-library-after-cull", 3000);
    var act = new ActivationWindow(Frameline.Licensing.LicenseState.Missing);
    act.Show();
    await Task.Delay(800);
    AvaloniaHeadlessPlatform.ForceRenderTimerTick(); await Task.Delay(50);
    act.CaptureRenderedFrame()?.Save(Path.Combine(outDir, "0-activation.png"));
    Console.WriteLine("SHOT 0-activation");
    act.Close();
    var ended = new ActivationWindow(Frameline.Licensing.LicenseState.Missing, new Frameline.Licensing.TrialStatus(Frameline.Licensing.TrialPhase.Ended, 0, 0, false));
    ended.Show();
    await Task.Delay(800);
    AvaloniaHeadlessPlatform.ForceRenderTimerTick(); await Task.Delay(50);
    ended.CaptureRenderedFrame()?.Save(Path.Combine(outDir, "0-trial-ended.png"));
    Console.WriteLine("SHOT 0-trial-ended");
    ended.Close();
    w.ShowTrial(new Frameline.Licensing.TrialStatus(Frameline.Licensing.TrialPhase.Active, 5, 0, false));
    await snap("9-trial-bar", 800);
    w.ShowTrial(null);
    try { Directory.Delete(Path.GetDirectoryName(lib)!, true); } catch { }
    return result;
}
