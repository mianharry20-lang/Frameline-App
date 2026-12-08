using System.Security.Cryptography;
using System.Text;

namespace Frameline.Licensing;

public enum TrialPhase { Active, Ended }

/// Where the trial stands. `DaysLeft` counts today: 7 on the first day, 1 on the last.
public sealed record TrialStatus(TrialPhase Phase, int DaysLeft, int StartDay, bool ClockBack);

/// The free trial: Frameline runs fully for 7 days from the first start, then asks for the keys.
/// Works offline like the licence. The first-start day is written in several places, each sealed with this
/// computer's id, so copying a record from another computer, editing it or deleting one copy does not
/// restart the trial, and setting the clock back ends it. The earliest start found wins.
public static class Trial
{
    public const int Days = 7;

    /// One place the trial record is kept (a file, a registry value...). Read returns null when empty.
    public interface ISlot { string? Read(); void Write(string value); }

    static byte[] Key(byte[] machine) => SHA256.HashData(Encoding.UTF8.GetBytes("FRAMELINE-TRIAL-KEY-v1|" + Convert.ToHexString(machine)));
    static string Seal(byte[] machine, int start, int last) =>
        Convert.ToHexString(HMACSHA256.HashData(Key(machine), Encoding.UTF8.GetBytes($"v1|{start}|{last}")))[..32].ToLowerInvariant();

    public static string Encode(byte[] machine, int start, int last) => $"v1.{start}.{last}.{Seal(machine, start, last)}";

    /// (start, last) of a record made on this computer, or null when it is damaged or from elsewhere.
    public static (int start, int last)? Decode(string? record, byte[] machine)
    {
        var p = (record ?? "").Trim().Split('.');
        if (p.Length != 4 || p[0] != "v1" || !int.TryParse(p[1], out var s) || !int.TryParse(p[2], out var l)) return null;
        var want = Encoding.ASCII.GetBytes(Seal(machine, s, l));
        var got = Encoding.ASCII.GetBytes(p[3]);
        if (want.Length != got.Length || !CryptographicOperations.FixedTimeEquals(want, got)) return null;
        return (s, l);
    }

    /// Reads every slot, works out the trial, and writes the up-to-date record back to all of them.
    public static TrialStatus Check(IReadOnlyList<ISlot> slots, byte[] machine, DateTime nowUtc)
    {
        int today = License.DayNumber(nowUtc);
        int? start = null; int last = int.MinValue; bool damaged = false;
        foreach (var slot in slots)
        {
            string? v = null;
            try { v = slot.Read(); } catch { }
            if (string.IsNullOrWhiteSpace(v)) continue;
            var d = Decode(v, machine);
            if (d == null) { damaged = true; continue; }
            start = start == null ? d.Value.start : Math.Min(start.Value, d.Value.start);
            last = Math.Max(last, d.Value.last);
        }
        // a record that was edited or copied from another computer, and no good one: the trial is over
        if (start == null && damaged) return new TrialStatus(TrialPhase.Ended, 0, today - Days, false);
        if (start == null) { start = today; last = today; }
        bool clockBack = today < last - 1;
        int newLast = Math.Max(last, today);
        var record = Encode(machine, start.Value, newLast);
        foreach (var slot in slots) { try { slot.Write(record); } catch { } }
        int left = Days - (today - start.Value);
        if (clockBack || left <= 0) return new TrialStatus(TrialPhase.Ended, 0, start.Value, clockBack);
        return new TrialStatus(TrialPhase.Active, Math.Min(Days, left), start.Value, false);
    }

    /// A slot kept in a text file (folders are made as needed).
    public sealed class FileSlot(string path) : ISlot
    {
        public string? Read() => File.Exists(path) ? File.ReadAllText(path) : null;
        public void Write(string value)
        {
            Directory.CreateDirectory(Path.GetDirectoryName(path)!);
            if (File.Exists(path) && File.ReadAllText(path) == value) return;
            File.WriteAllText(path, value);
        }
    }

    public static string Message(TrialStatus t) => t.Phase == TrialPhase.Active
        ? (t.DaysLeft == 1 ? "Free trial: last day" : $"Free trial: {t.DaysLeft} days left")
        : t.ClockBack ? "Your free trial has ended (the computer's date was set back)."
                      : "Your 7-day free trial has ended. Buy Frameline to keep using it: your photos and edits are all kept.";
}
