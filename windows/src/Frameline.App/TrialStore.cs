using Avalonia.Media.Imaging;
using Frameline.Licensing;

namespace Frameline.App;

/// The Windows side of the free trial: where the trial record is kept, and the buy link / QR code.
static class TrialStore
{
    /// A copy of the record in the registry (HKEY_CURRENT_USER\Software\Frameline).
    sealed class RegistrySlot : Trial.ISlot
    {
        public string? Read() => OperatingSystem.IsWindows()
            ? Microsoft.Win32.Registry.CurrentUser.OpenSubKey(@"Software\Frameline")?.GetValue("T") as string : null;
        public void Write(string value)
        {
            if (!OperatingSystem.IsWindows()) return;
            using var k = Microsoft.Win32.Registry.CurrentUser.CreateSubKey(@"Software\Frameline");
            if (k.GetValue("T") as string != value) k.SetValue("T", value);
        }
    }

    static IReadOnlyList<Trial.ISlot> Slots()
    {
        string roam = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        string local = Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData);
        var list = new List<Trial.ISlot> { new RegistrySlot() };
        if (roam.Length > 0) list.Add(new Trial.FileSlot(Path.Combine(roam, "Frameline", "trial.dat")));
        if (local.Length > 0) list.Add(new Trial.FileSlot(Path.Combine(local, "Frameline", "state", "t.dat")));
        return list;
    }

    public static TrialStatus Current() => Trial.Check(Slots(), License.ThisMachine(), DateTime.UtcNow);

    public static string ComputerId => License.ComputerId(License.ThisMachine());

    /// The order page with this computer's ID filled in, or "" when the website address is not set yet.
    public static string BuyLink => License.BuyLink(ComputerId);

    /// A QR code of the buy link, so the order can be finished on a phone.
    public static Bitmap? QrCode(string text)
    {
        if (string.IsNullOrEmpty(text)) return null;
        try
        {
            using var gen = new QRCoder.QRCodeGenerator();
            using var data = gen.CreateQrCode(text, QRCoder.QRCodeGenerator.ECCLevel.M);
            var png = new QRCoder.PngByteQRCode(data).GetGraphic(8, new byte[] { 0, 0, 0 }, new byte[] { 255, 255, 255 }, true);
            return new Bitmap(new MemoryStream(png));
        }
        catch { return null; }
    }
}
