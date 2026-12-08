using Avalonia;
using Avalonia.Controls;
using Avalonia.Layout;
using Avalonia.Media;

namespace Frameline.App;

/// Multi-Camera Sync: line up the clocks of several cameras and match their colours to one of them.
public static class CameraSyncDialog
{
    public static async Task Show()
    {
        var S = AppState.Current; var lib = S.Library;
        if (lib == null) return;
        var sel = S.Selection.ToList();
        var ids = sel.Count > 1 ? sel : S.Visible().Select(p => p.id).ToList();
        var photos = ids.Select(lib.Photo).Where(p => p != null).Select(p => p!).ToList();
        var groups = CameraSync.Groups(photos);
        if (groups.Count < 2) { await Dialogs.Info("Multi-Camera Sync", groups.Count == 0 ? "Choose the photos of the shoot first." : $"All these photos come from one camera ({groups[0].Camera}). Select photos from two or more cameras."); return; }

        string reference = groups[0].Camera;
        var shifts = groups.ToDictionary(g => g.Camera, g => g.Photos.Count > 0 ? g.Photos.GroupBy(p => p.timeShift).OrderByDescending(x => x.Count()).First().Key : 0);
        var p = new StackPanel { Spacing = 8 };
        p.Children.Add(Ui.Label("Multi-Camera Sync", 18, Ui.Text, FontWeight.SemiBold));
        p.Children.Add(new TextBlock { Text = $"{photos.Count} photos from {groups.Count} cameras. Fix each camera's clock so the photos sort in the right order, and match the colours to one camera.", FontSize = 11.5, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap });
        var pairNote = new TextBlock { FontSize = 11, Foreground = Ui.Dim, TextWrapping = TextWrapping.Wrap,
            Text = "Tip: select exactly two photos of the same moment (one from each camera) before opening this, then press “Use the 2 selected photos”." };
        var rows = new StackPanel { Spacing = 4 };
        var boxes = new Dictionary<string, TextBox>();
        var radios = new List<RadioButton>();
        var selected = sel.Select(lib.Photo).Where(x => x != null).Select(x => x!).ToList();
        void Build()
        {
            rows.Children.Clear(); boxes.Clear(); radios.Clear();
            foreach (var g in groups)
            {
                var rb = new RadioButton { GroupName = "refcam", IsChecked = g.Camera == reference, Content = $"{g.Camera}  ·  {g.Photos.Count} photos  ·  {g.First.ToLocalTime():HH:mm}–{g.Last.ToLocalTime():HH:mm}", Width = 360 };
                var cam = g.Camera;
                rb.IsCheckedChanged += (_, _) => { if (rb.IsChecked == true && reference != cam) { reference = cam; Build(); } };
                radios.Add(rb);
                var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 6 };
                row.Children.Add(rb);
                if (cam != reference)
                {
                    var tb = new TextBox { Width = 100, Text = CameraSync.FormatShift(shifts[cam]), Watermark = "+0:00:00" };
                    ToolTip.SetTip(tb, "Time to add to this camera's clock (h:mm:ss, or e.g. -5m, 90)");
                    boxes[cam] = tb; row.Children.Add(tb);
                    var a = selected.FirstOrDefault(x => CameraSync.CameraOf(x) == reference); var b = selected.FirstOrDefault(x => CameraSync.CameraOf(x) == cam);
                    if (selected.Count == 2 && a != null && b != null)
                        row.Children.Add(Ui.Button("Use the 2 selected photos", () => { shifts[cam] = CameraSync.ShiftFromPair(a, b); tb.Text = CameraSync.FormatShift(shifts[cam]); }));
                }
                else row.Children.Add(new TextBlock { Text = L.T("reference"), Foreground = Ui.Dim, VerticalAlignment = VerticalAlignment.Center });
                rows.Children.Add(row);
            }
        }
        Build();
        p.Children.Add(Ui.Label("Reference camera and clock offsets", 12, Ui.Dim));
        p.Children.Add(rows);
        p.Children.Add(pairNote);
        var colour = new CheckBox { Content = L.T("Match colours to the reference camera (white balance, brightness, saturation)"), IsChecked = true };
        p.Children.Add(colour);
        var err = new TextBlock { Foreground = Brushes.OrangeRed, FontSize = 11.5 };
        p.Children.Add(err);
        bool ok = false;
        var w = new Window { Title = L.T("Multi-Camera Sync"), Width = 640, SizeToContent = SizeToContent.Height, Background = Ui.DialogBg, WindowStartupLocation = WindowStartupLocation.CenterOwner, Content = new Border { Padding = new Thickness(18), Child = p } };
        var bar = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right, Spacing = 6, Margin = new Thickness(0, 8, 0, 0) };
        bar.Children.Add(Ui.Button("Cancel", () => w.Close()));
        bar.Children.Add(Ui.Button("Apply", () =>
        {
            foreach (var (cam, tb) in boxes)
            {
                var v = CameraSync.ParseShift(tb.Text);
                if (v == null) { err.Text = $"Can't read the time for {cam} – use h:mm:ss, like +0:05:30"; return; }
                shifts[cam] = v.Value;
            }
            shifts[reference] = shifts.GetValueOrDefault(reference);
            ok = true; w.Close();
        }, prominent: true));
        p.Children.Add(bar);
        await w.ShowDialog(MainWindow.Instance);
        if (!ok) return;
        // the reference camera keeps its own clock (and any shift it already had)
        S.CameraSyncApply(ids, reference, shifts, colour.IsChecked == true);
    }
}
