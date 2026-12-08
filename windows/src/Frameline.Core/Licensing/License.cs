using System.Security.Cryptography;
using System.Text;

namespace Frameline.Licensing;

public enum LicenseState { Valid, Missing, WrongProductKey, BadKey, OtherComputer, OtherPlatform, Expired, ClockBack }

public sealed record LicenseInfo(uint Serial, DateTime? Expires, int Platforms);

/// Bildfang licensing, the same on Mac and Windows.
///
/// A product key (fixed, only its hash is in the app) and a license key made by Haris's private key
/// generator. The license key is an ECDSA P-256 signature over: the product key, a serial number,
/// an optional end date, the platforms and this computer's id. The app only holds the public key, so
/// it can check a license but nobody can make one from it. A license made for one computer does not
/// work on another. Everything is checked offline: no client data or photos are ever sent anywhere.
public static class License
{
    // The public half of the signing key. The private half never leaves Haris's key generator.
    const string PublicKeyB64 = "BLQ7UnaxQcC5M/x0L9hsgScTV6Ijl8ZkwiVOtzy+bMa0f0c5XiTEng+BgEFw5ww6iqqZkzRT8xj5iVzZUksVMCk=";
    // SHA-256 of the product key ("FRAMELINE-PRODUCT-v1|" + key); the key itself is not stored in the app.
    const string ProductHash = "d8d6ba0598e3c0383a6641017214edb35bc8de1ace0bcd5678ecf4e9ce184be8";

    /// The order page of the Bildfang website (e.g. "https://bildfang.pk/"). When set, the activation window
    /// shows a Buy button that opens it with this computer's ID already filled in. Empty: no Buy button.
    public const string StoreUrl = "";
    public static string BuyLink(string computerId) =>
        StoreUrl.Length == 0 ? "" : StoreUrl.TrimEnd('/') + "/?cid=" + Uri.EscapeDataString(computerId) + "#buy";
    public const int PlatformMac = 1, PlatformWindows = 2;
    public const int PayloadLength = 18, SignatureLength = 64;
    static readonly DateTime Epoch = new(2024, 1, 1, 0, 0, 0, DateTimeKind.Utc);
    const string Alphabet = "0123456789ABCDEFGHJKMNPQRSTVWXYZ";

    // MARK: product key
    /// "bild 7q4km-..." → "BILD-7Q4KM-....": spaces, dashes and look-alike letters are forgiven.
    public static string NormalizeProduct(string? s)
    {
        var raw = new string((s ?? "").ToUpperInvariant().Where(char.IsAsciiLetterOrDigit).ToArray());
        if (raw.StartsWith("BILD")) raw = raw[4..];
        raw = raw.Replace('O', '0').Replace('I', '1').Replace('L', '1').Replace('U', 'V');
        if (raw.Length != 20) return "BILD-" + raw;
        return "BILD-" + string.Join("-", Enumerable.Range(0, 4).Select(i => raw.Substring(i * 5, 5)));
    }
    public static bool ProductKeyOk(string? key) => ProductKeyOk(key, ProductHash);
    public static bool ProductKeyOk(string? key, string productHashHex)
    {
        var h = SHA256.HashData(Encoding.UTF8.GetBytes("FRAMELINE-PRODUCT-v1|" + NormalizeProduct(key)));
        byte[] want;
        try { want = Convert.FromHexString(productHashHex); } catch { return false; }
        return CryptographicOperations.FixedTimeEquals(h, want);
    }

    // MARK: computer id
    public static byte[] MachineHash(string rawMachineId) =>
        SHA256.HashData(Encoding.UTF8.GetBytes("FRAMELINE-MACHINE-v1|" + rawMachineId.Trim().ToUpperInvariant()))[..10];
    public static string ComputerId(byte[] machineHash)
    {
        var s = Base32(machineHash);
        return string.Join("-", Enumerable.Range(0, s.Length / 4).Select(i => s.Substring(i * 4, 4)));
    }
    /// The id Windows gives this installation (or /etc/machine-id elsewhere). Not secret, never sent anywhere.
    public static string RawMachineId()
    {
        try
        {
            if (OperatingSystem.IsWindows())
            {
                using var k = Microsoft.Win32.RegistryKey.OpenBaseKey(Microsoft.Win32.RegistryHive.LocalMachine, Microsoft.Win32.RegistryView.Registry64).OpenSubKey(@"SOFTWARE\Microsoft\Cryptography");
                if (k?.GetValue("MachineGuid") is string g && g.Length > 8) return g;
            }
            foreach (var f in new[] { "/etc/machine-id", "/var/lib/dbus/machine-id" })
                if (File.Exists(f)) { var t = File.ReadAllText(f).Trim(); if (t.Length > 8) return t; }
        }
        catch { }
        return Environment.MachineName + "|" + Environment.UserName;
    }
    public static byte[] ThisMachine() => MachineHash(RawMachineId());

    // MARK: license key
    public static (LicenseState state, LicenseInfo? info) Check(string? productKey, string? licenseKey, byte[] machine, int platform, DateTime nowUtc) =>
        Check(productKey, licenseKey, machine, platform, nowUtc, PublicKeyB64, ProductHash);

    public static (LicenseState state, LicenseInfo? info) Check(string? productKey, string? licenseKey, byte[] machine, int platform, DateTime nowUtc, string publicKeyB64, string productHashHex)
    {
        if (string.IsNullOrWhiteSpace(productKey) || string.IsNullOrWhiteSpace(licenseKey)) return (LicenseState.Missing, null);
        if (!ProductKeyOk(productKey, productHashHex)) return (LicenseState.WrongProductKey, null);
        var bytes = FromBase32(licenseKey);
        if (bytes == null || bytes.Length != PayloadLength + SignatureLength || bytes[0] != 1) return (LicenseState.BadKey, null);
        var payload = bytes[..PayloadLength];
        var sig = bytes[PayloadLength..];
        var msg = Encoding.UTF8.GetBytes("FRAMELINE-LICENSE-v1|" + NormalizeProduct(productKey) + "|").Concat(payload).ToArray();
        try
        {
            var q = Convert.FromBase64String(publicKeyB64);
            if (q.Length != 65 || q[0] != 4) return (LicenseState.BadKey, null);
            using var ec = ECDsa.Create(new ECParameters { Curve = ECCurve.NamedCurves.nistP256, Q = new ECPoint { X = q[1..33], Y = q[33..65] } });
            if (!ec.VerifyData(msg, sig, HashAlgorithmName.SHA256, DSASignatureFormat.IeeeP1363FixedFieldConcatenation)) return (LicenseState.BadKey, null);
        }
        catch { return (LicenseState.BadKey, null); }
        uint serial = (uint)(payload[1] << 24 | payload[2] << 16 | payload[3] << 8 | payload[4]);
        int expDay = payload[5] << 8 | payload[6];
        DateTime? expires = expDay == 0 ? null : Epoch.AddDays(expDay);
        var info = new LicenseInfo(serial, expires, payload[7]);
        if (!CryptographicOperations.FixedTimeEquals(payload[8..18], machine)) return (LicenseState.OtherComputer, info);
        if ((payload[7] & platform) == 0) return (LicenseState.OtherPlatform, info);
        if (expires != null && nowUtc >= expires.Value.AddDays(1)) return (LicenseState.Expired, info);
        return (LicenseState.Valid, info);
    }

    public static int DayNumber(DateTime utc) => (int)Math.Floor((utc - Epoch).TotalDays);

    public static string Message(LicenseState s) => s switch
    {
        LicenseState.Valid => "Bildfang is activated.",
        LicenseState.Missing => "Enter your product key and license key.",
        LicenseState.WrongProductKey => "That product key is not right.",
        LicenseState.BadKey => "That license key is not valid for Bildfang. Check that it was copied completely.",
        LicenseState.OtherComputer => "This license key was made for another computer. Send Haris the Computer ID shown here.",
        LicenseState.OtherPlatform => "This license key is not for Windows.",
        LicenseState.Expired => "This license has ended. Ask Haris for a new license key.",
        LicenseState.ClockBack => "The computer's date looks wrong. Set the correct date and time, then open Bildfang again.",
        _ => "",
    };

    // MARK: Crockford base32
    public static string Base32(byte[] data)
    {
        var sb = new StringBuilder();
        int buffer = 0, bits = 0;
        foreach (var b in data)
        {
            buffer = (buffer << 8) | b; bits += 8;
            while (bits >= 5) { sb.Append(Alphabet[(buffer >> (bits - 5)) & 31]); bits -= 5; }
        }
        if (bits > 0) sb.Append(Alphabet[(buffer << (5 - bits)) & 31]);
        return sb.ToString();
    }
    public static byte[]? FromBase32(string s)
    {
        var outp = new List<byte>();
        int buffer = 0, bits = 0;
        foreach (var ch0 in s.ToUpperInvariant())
        {
            if (ch0 is '-' or ' ' or '\n' or '\r' or '\t') continue;
            char ch = ch0 switch { 'O' => '0', 'I' or 'L' => '1', 'U' => 'V', _ => ch0 };
            int v = Alphabet.IndexOf(ch);
            if (v < 0) return null;
            buffer = ((buffer << 5) | v) & 0xFFFF; bits += 5;
            if (bits >= 8) { outp.Add((byte)(buffer >> (bits - 8))); bits -= 8; }
            if (outp.Count > 200) return null;
        }
        return outp.ToArray();
    }
    // MARK: reading keys out of a pasted message
    static readonly System.Text.RegularExpressions.Regex ProductRx =
        new(@"\bBILD(?!FANG)[\s-]*([0-9A-Z]{5})[\s-]*([0-9A-Z]{5})[\s-]*([0-9A-Z]{5})[\s-]*([0-9A-Z]{5})", System.Text.RegularExpressions.RegexOptions.IgnoreCase);
    static readonly System.Text.RegularExpressions.Regex LicenseRx =
        new(@"[0-9A-Z]{6}(?:[ \t]*-\s*[0-9A-Z]{1,6}){12,}", System.Text.RegularExpressions.RegexOptions.IgnoreCase);

    /// Finds the product key and the license key in any pasted text, such as the whole email from Haris,
    /// so a customer never has to pick the keys out by hand. Either part is null when it is not in the text.
    /// When the text holds several license keys (one email for two computers), the first one `accept`
    /// takes is chosen, so each computer picks its own key.
    public static (string? product, string? license) ExtractKeys(string? text, Func<string, string, bool>? accept = null)
    {
        var t = text ?? "";
        string? product = null, license = null;
        var pm = ProductRx.Match(t);
        if (pm.Success)
        {
            product = NormalizeProduct(pm.Value);
            t = t.Remove(pm.Index, pm.Length).Insert(pm.Index, " ");
        }
        var found = LicenseRx.Matches(t).Cast<System.Text.RegularExpressions.Match>()
            .Select(m => Group(new string(m.Value.Where(char.IsAsciiLetterOrDigit).ToArray()).ToUpperInvariant(), 6)).ToList();
        if (found.Count > 0)
            license = (accept != null && product != null ? found.FirstOrDefault(l => accept(product, l)) : null) ?? found.OrderByDescending(l => l.Length).First();
        return (product, license);
    }
    public static string Group(string s, int n) => string.Join("-", Enumerable.Range(0, (s.Length + n - 1) / n).Select(i => s.Substring(i * n, Math.Min(n, s.Length - i * n))));
}

/// Where the activation is kept: %APPDATA%\Bildfang\license.txt (product key, license key, last day seen).
public static class LicenseStore
{
    public static string FilePath => Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData) is { Length: > 0 } a ? a : Path.GetTempPath(), "Bildfang", "license.txt");

    public static (string? product, string? license, int lastDay) Load()
    {
        try
        {
            if (!File.Exists(FilePath) || new FileInfo(FilePath).Length > 4096) return (null, null, 0);
            var l = File.ReadAllLines(FilePath);
            return (l.ElementAtOrDefault(0), l.ElementAtOrDefault(1), int.TryParse(l.ElementAtOrDefault(2), out var d) ? d : 0);
        }
        catch { return (null, null, 0); }
    }
    public static void Save(string product, string license, int lastDay)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(FilePath)!);
        var tmp = FilePath + ".part";
        File.WriteAllLines(tmp, new[] { License.NormalizeProduct(product), license.Trim(), lastDay.ToString() });
        File.Move(tmp, FilePath, true);
    }

    /// Checks the saved activation for this computer. A date more than two days before the last day
    /// Bildfang was used means the clock was turned back (to stretch a time-limited license).
    public static (LicenseState state, LicenseInfo? info) Current()
    {
        var (p, l, last) = Load();
        var now = DateTime.UtcNow;
        var r = License.Check(p, l, License.ThisMachine(), License.PlatformWindows, now);
        if (r.state != LicenseState.Valid) return r;
        int today = License.DayNumber(now);
        if (r.info?.Expires != null && today < last - 2) return (LicenseState.ClockBack, r.info);
        if (today > last) { try { Save(p!, l!, today); } catch { } }
        return r;
    }

    public static (LicenseState state, LicenseInfo? info) Activate(string product, string license)
    {
        var r = License.Check(product, license, License.ThisMachine(), License.PlatformWindows, DateTime.UtcNow);
        if (r.state == LicenseState.Valid) Save(product, license, License.DayNumber(DateTime.UtcNow));
        return r;
    }
}
