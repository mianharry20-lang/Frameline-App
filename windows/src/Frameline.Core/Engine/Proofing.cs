using System.Reflection;
using System.Text;
using System.Text.Json;
using System.Text.RegularExpressions;

using Frameline.Model;

namespace Frameline.Engine;

/// Client proofing: an offline web page (index.html + photos/) the client opens on any phone or computer.
/// They heart the photos they like and send back a short code: [BILDFANG-PICKS|gallery id|name|1-3,7,12].
/// The gallery is remembered as a collection whose id is the gallery id, so the numbers map back to photos.
public static class Proofing
{
    public const string CollectionPrefix = "Client Gallery · ";

    public static string Template()
    {
        using var s = typeof(Proofing).Assembly.GetManifestResourceStream("proofing.html") ?? throw new IOException("proofing page missing");
        using var r = new StreamReader(s, Encoding.UTF8);
        return r.ReadToEnd();
    }

    /// The gallery page with its data filled in. srcs[i] ("photos/001.jpg" or a data: URI) is photo number i + 1.
    public static string Page(string id, string title, string by, IReadOnlyList<string> srcs)
    {
        var data = new
        {
            id, title, by,
            photos = srcs.Select((f, i) => new { n = i + 1, src = f }).ToArray(),
        };
        var json = JsonSerializer.Serialize(data).Replace("</", "<\\/");
        return Regex.Replace(Template(), @"/\*DATA\*/.*?/\*END\*/", "/*DATA*/" + json.Replace("$", "$$") + "/*END*/", RegexOptions.Singleline);
    }

    public sealed record Picks(string GalleryId, string Who, List<int> Numbers);

    /// Every selection code found in pasted text (a client may paste several messages at once).
    public static List<Picks> Parse(string text)
    {
        var all = new List<Picks>();
        foreach (Match m in Regex.Matches(text ?? "", @"\[BILDFANG-PICKS\|([A-Za-z0-9_-]+)\|([^|\]]*)\|([0-9,\-\s]*)\]"))
        {
            var nums = new SortedSet<int>();
            foreach (var part in m.Groups[3].Value.Split(',', StringSplitOptions.RemoveEmptyEntries | StringSplitOptions.TrimEntries))
            {
                var ab = part.Split('-');
                if (ab.Length == 2 && int.TryParse(ab[0], out var a) && int.TryParse(ab[1], out var b) && a <= b && b - a < 100000)
                    for (int k = a; k <= b; k++) nums.Add(k);
                else if (int.TryParse(part, out var one)) nums.Add(one);
            }
            var who = m.Groups[2].Value.Trim();
            all.Add(new Picks(m.Groups[1].Value, who == "" ? "client" : who, nums.Where(n => n > 0).ToList()));
        }
        return all;
    }

    public static string Ranges(IEnumerable<int> numbers)
    {
        var s = numbers.Distinct().OrderBy(x => x).ToList(); var o = new List<string>();
        for (int i = 0; i < s.Count; i++)
        {
            int j = i; while (j + 1 < s.Count && s[j + 1] == s[j] + 1) j++;
            o.Add(j > i + 1 ? $"{s[i]}-{s[j]}" : j == i + 1 ? $"{s[i]},{s[j]}" : $"{s[i]}");
            i = j;
        }
        return string.Join(",", o);
    }

    /// Remembers a new gallery: a collection holding its photos in page order.
    public static PhotoCollection Remember(Library lib, string title, IEnumerable<string> photoIDs)
    {
        var c = new PhotoCollection { name = CollectionPrefix + title, photoIDs = photoIDs.ToList() };
        lib.Collections.Add(c); lib.NotifyChanged();
        return c;
    }

    public sealed record Applied(string Gallery, string Who, int Found, int Missing, PhotoCollection? Collection);

    /// Marks the picked photos as Picks and gathers them in a collection “Picks · name · gallery”.
    public static List<Applied> Apply(Library lib, string text)
    {
        var res = new List<Applied>();
        foreach (var pk in Parse(text))
        {
            var g = lib.Collections.FirstOrDefault(c => c.id == pk.GalleryId);
            if (g == null) { res.Add(new Applied("", pk.Who, 0, pk.Numbers.Count, null)); continue; }
            var title = g.name.StartsWith(CollectionPrefix) ? g.name[CollectionPrefix.Length..] : g.name;
            var ids = new List<string>(); int missing = 0;
            foreach (var n in pk.Numbers)
            {
                var id = n <= g.photoIDs.Count ? g.photoIDs[n - 1] : null;
                var p = id == null ? null : lib.Photo(id);
                if (p == null) { missing++; continue; }
                p.flag = 1; ids.Add(id!);
            }
            var name = $"Picks · {pk.Who} · {title}";
            var col = lib.Collections.FirstOrDefault(c => c.name == name);
            if (col == null) { col = new PhotoCollection { name = name }; lib.Collections.Add(col); }
            col.photoIDs = ids;
            res.Add(new Applied(title, pk.Who, ids.Count, missing, col));
        }
        if (res.Any(r => r.Found > 0)) lib.NotifyChanged();
        return res;
    }

}
