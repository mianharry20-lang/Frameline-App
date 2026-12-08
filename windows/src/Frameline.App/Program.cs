using Avalonia;
using Avalonia.Controls;
using Avalonia.Controls.ApplicationLifetimes;
using Avalonia.Themes.Fluent;

namespace Frameline.App;

public static class Program
{
    public static string[] Args = Array.Empty<string>();

    [STAThread]
    public static int Main(string[] args)
    {
        Args = args;
        return BuildAvaloniaApp().StartWithClassicDesktopLifetime(args);
    }
    public static AppBuilder BuildAvaloniaApp() => AppBuilder.Configure<App>().UsePlatformDetect().WithInterFont().LogToTrace();
}

public sealed class App : Application
{
    public override void Initialize()
    {
        Styles.Add(new FluentTheme());
        RequestedThemeVariant = Avalonia.Styling.ThemeVariant.Dark;
    }
    public override void OnFrameworkInitializationCompleted()
    {
        if (ApplicationLifetime is IClassicDesktopStyleApplicationLifetime d)
        {
            var state = new AppState();
            int i = Array.IndexOf(Program.Args, "--selftest");
            if (i >= 0)
            {
                string outFile = i + 1 < Program.Args.Length ? Program.Args[i + 1] : Path.Combine(Path.GetTempPath(), "frameline-selftest.txt");
                var w = new MainWindow(state, startEmpty: true);
                d.MainWindow = w;
                w.Opened += async (_, _) => { int code = await SelfTest.Run(state, w, outFile); d.Shutdown(code); };
            }
            else d.MainWindow = new MainWindow(state);
        }
        base.OnFrameworkInitializationCompleted();
    }
}
