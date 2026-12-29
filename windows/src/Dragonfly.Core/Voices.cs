using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Dragonfly;

/// Speaker ID: telling the other side's voices apart, as the Mac does (SpeakerID.swift). A line's
/// audio becomes a voiceprint (WeSpeaker ResNet34-LM, VoxCeleb, CC BY 4.0, compressed to int8 by
/// scripts/compress-voiceprint.py), voiceprints are grouped as lines arrive, and a voice gets a
/// number once it has said enough. Everything runs on this PC; only the numbers are stored.
public interface IVoiceprint
{
    /// A unit-length voiceprint of 16 kHz mono audio, or null (too short, or no model).
    float[]? Embed(short[] samples);
}

/// Kaldi log-mel filterbank, as `torchaudio.compliance.kaldi.fbank` computes it with the defaults the
/// model was trained on: 16 kHz, 25 ms Povey windows every 10 ms, DC removed, pre-emphasis 0.97,
/// 512-point power spectrum, 80 mel bins from 20 Hz to 8 kHz, natural log. Then, as in training,
/// each bin's mean over the clip is taken away.
public static class Fbank
{
    public const int Bins = 80, FrameLength = 400, Shift = 160, FftSize = 512;
    public const double MinSeconds = 0.5, MaxSeconds = 20;

    static readonly double[] window = Enumerable.Range(0, FrameLength).Select(i => Math.Pow(0.5 - 0.5 * Math.Cos(2 * Math.PI * i / (FrameLength - 1)), 0.85)).ToArray();

    // `Bins` rows of FftSize/2+1 weights (the Nyquist column is always zero, as in Kaldi).
    static readonly double[,] banks = MakeBanks();

    static double[,] MakeBanks()
    {
        static double Mel(double f) => 1127 * Math.Log(1 + f / 700);
        int cols = FftSize / 2 + 1;
        double lo = Mel(20), hi = Mel(8000), delta = (hi - lo) / (Bins + 1);
        var w = new double[Bins, cols];
        for (int m = 0; m < Bins; m++)
        {
            double left = lo + m * delta, center = left + delta, right = center + delta;
            for (int k = 0; k < FftSize / 2; k++)
            {
                var x = Mel(k * 16000.0 / FftSize);
                var v = Math.Min((x - left) / (center - left), (right - x) / (right - center));
                if (v > 0) w[m, k] = v;
            }
        }
        return w;
    }

    /// Frames × Bins, row-major, mean-normalised; null when too short for a voiceprint (0.5 s).
    public static float[]? Features(short[] samples)
    {
        if (samples.Length < MinSeconds * 16000) return null;
        int n = Math.Min(samples.Length, (int)(MaxSeconds * 16000));
        int frames = 1 + (n - FrameLength) / Shift;
        if (frames < 50) return null;
        int cols = FftSize / 2 + 1;
        var outp = new float[frames * Bins];
        var re = new double[FftSize]; var im = new double[FftSize];
        var power = new double[cols];
        for (int f = 0; f < frames; f++)
        {
            int start = f * Shift;
            double mean = 0;
            for (int i = 0; i < FrameLength; i++) mean += samples[start + i];
            mean /= FrameLength;
            var frame = new double[FrameLength];
            for (int i = 0; i < FrameLength; i++) frame[i] = samples[start + i] - mean;
            for (int i = FrameLength - 1; i > 0; i--) frame[i] -= 0.97 * frame[i - 1];
            frame[0] -= 0.97 * frame[0];
            Array.Clear(im);
            for (int i = 0; i < FftSize; i++) re[i] = i < FrameLength ? frame[i] * window[i] : 0;
            Fft(re, im);
            for (int k = 0; k < cols; k++) power[k] = re[k] * re[k] + im[k] * im[k];
            for (int b = 0; b < Bins; b++)
            {
                double e = 0;
                for (int k = 0; k < cols; k++) e += banks[b, k] * power[k];
                outp[f * Bins + b] = (float)Math.Log(Math.Max(e, 1.1920929e-07 /* Float.ulpOfOne, as the Mac */));
            }
        }
        for (int b = 0; b < Bins; b++)
        {
            double sum = 0;
            for (int f = 0; f < frames; f++) sum += outp[f * Bins + b];
            var m = (float)(sum / frames);
            for (int f = 0; f < frames; f++) outp[f * Bins + b] -= m;
        }
        return outp;
    }

    /// In-place radix-2 FFT.
    static void Fft(double[] re, double[] im)
    {
        int n = re.Length;
        for (int i = 1, j = 0; i < n; i++)
        {
            int bit = n >> 1;
            for (; (j & bit) != 0; bit >>= 1) j ^= bit;
            j ^= bit;
            if (i < j) { (re[i], re[j]) = (re[j], re[i]); (im[i], im[j]) = (im[j], im[i]); }
        }
        for (int len = 2; len <= n; len <<= 1)
        {
            double ang = -2 * Math.PI / len, wr = Math.Cos(ang), wi = Math.Sin(ang);
            for (int i = 0; i < n; i += len)
            {
                double cr = 1, ci = 0;
                for (int k = 0; k < len / 2; k++)
                {
                    int a = i + k, b = a + len / 2;
                    double tr = re[b] * cr - im[b] * ci, ti = re[b] * ci + im[b] * cr;
                    re[b] = re[a] - tr; im[b] = im[a] - ti;
                    re[a] += tr; im[a] += ti;
                    (cr, ci) = (cr * wr - ci * wi, cr * wi + ci * wr);
                }
            }
        }
    }
}

/// Groups voiceprints as lines arrive, never revising a line already labelled. A line joins the
/// closest voice when similar enough; a long line unlike every voice starts a new one; anything
/// else stays unlabelled (the other side). Tuned on AMI dev meetings (the Mac's VoiceClusterer).
public sealed class VoiceClusterer
{
    public const double NewSeconds = 2.0, AdaptSeconds = 1.5;
    public const float Join = 0.56f, StartNew = 0.52f, AdaptSimilarity = 0.64f;
    readonly List<float[]> sums = [];

    public int? Label(float[] v, double seconds)
    {
        int best = -1; float bestSim = -1;
        for (int i = 0; i < sums.Count; i++)
        {
            float dot = 0, sq = 0;
            for (int k = 0; k < v.Length; k++) { dot += v[k] * sums[i][k]; sq += sums[i][k] * sums[i][k]; }
            var sim = dot / Math.Max(MathF.Sqrt(sq), float.Epsilon);
            if (sim > bestSim) { bestSim = sim; best = i; }
        }
        if (best >= 0 && bestSim >= Join)
        {
            if (seconds >= AdaptSeconds && bestSim >= AdaptSimilarity)
                for (int k = 0; k < v.Length; k++) sums[best][k] += v[k];
            return best;
        }
        if (seconds >= NewSeconds && (sums.Count == 0 || bestSim < StartNew))
        {
            sums.Add((float[])v.Clone());
            return sums.Count - 1;
        }
        return null;
    }
}

/// What the transcript shows for the other side's lines (the Mac's SpeakerLabels). A voice gets a
/// number only once it has `ShownAfter` lines, and only when at least two voices have, so a
/// one-to-one call stays the other side. Numbers follow the order voices got there, so a number never moves.
public static class SpeakerLabels
{
    public const int ShownAfter = 5;

    /// Speaker ID is on (AppSettings.SpeakerVoices; TranscriptExport.voices on the Mac): when off,
    /// notes and exports name no speakers. Kept in step by the app.
    public static bool Voices { get; set; } = true;

    /// Speaker number → the name the user gave it, else the AI service's guess (SpeakerLabels.names); an
    /// empty name the user set clears the guess.
    public static Dictionary<int, string> Names(Session s)
    {
        var outp = new Dictionary<int, string>();
        if (s.VoiceNames is null && s.VoiceGuesses is null) return outp;
        foreach (var (v, n) in VoiceNumbers(s.Lines))
        {
            var key = v.ToString(System.Globalization.CultureInfo.InvariantCulture);
            if (s.VoiceNames?.TryGetValue(key, out var mine) == true) { if (mine.Length > 0) outp[n] = mine; }
            else if (s.VoiceGuesses?.TryGetValue(key, out var g) == true) outp[n] = g.Name;
        }
        return outp;
    }

    /// Long enough to say whose voice it is: three words, or four characters of CJK.
    public static bool Substantive(string text)
    {
        var words = text.Split((char[]?)null, StringSplitOptions.RemoveEmptyEntries).Count(w => w.Any(char.IsLetter));
        if (words >= 3) return true;
        return text.Count(c => c is >= '\u4E00' and <= '\u9FFF' or >= '\u3400' and <= '\u4DBF' or >= '\u3040' and <= '\u30FF' or >= '\uAC00' and <= '\uD7AF') >= 4;
    }

    /// Voice id → 1-based speaker number, for the voices on show.
    public static Dictionary<int, int> VoiceNumbers(IReadOnlyList<TranscriptLine> lines)
    {
        var count = new Dictionary<int, int>();
        var reached = new Dictionary<int, int>();
        for (int i = 0; i < lines.Count; i++)
        {
            var l = lines[i];
            if (l.Speaker != "them" || l.Voice is not { } v || !Substantive(l.Src)) continue;
            count[v] = count.GetValueOrDefault(v) + 1;
            if (count[v] == ShownAfter) reached[v] = i;
        }
        if (reached.Count < 2) return [];
        return reached.OrderBy(kv => kv.Value).Select((kv, n) => (kv.Key, n + 1)).ToDictionary(x => x.Key, x => x.Item2);
    }

    /// Line id → 1-based speaker number; lines without one show as the other side.
    public static Dictionary<string, int> Numbers(IReadOnlyList<TranscriptLine> lines)
    {
        var number = VoiceNumbers(lines);
        var outp = new Dictionary<string, int>();
        foreach (var l in lines)
            if (l.Speaker == "them" && l.Voice is { } v && number.TryGetValue(v, out var n)) outp[l.Id] = n;
        return outp;
    }

    public static MeetingNotes Named(MeetingNotes notes, IReadOnlyDictionary<int, string> names)
    {
        if (names.Count == 0) return notes;
        string Swap(string text)
        {
            if (!(text.Contains("说话人", StringComparison.Ordinal) || text.Contains("Speaker", StringComparison.Ordinal))) return text;
            foreach (var (n, name) in names.OrderByDescending(kv => kv.Key))
                foreach (var form in new[] { $"说话人 {n}", $"说话人{n}", $"Speaker {n}" })
                    text = text.Replace(form, name, StringComparison.Ordinal);
            return text;
        }
        return new MeetingNotes
        {
            Title = notes.Title,
            Covered = notes.Covered,
            Final = notes.Final,
            UpdatedAt = notes.UpdatedAt,
            Terms = notes.Terms,
            Summary = Swap(notes.Summary),
            Topics = notes.Topics.Select(t => new NoteTopic
            {
                Start = t.Start,
                PointTimes = t.PointTimes,
                Title = Swap(t.Title),
                Summary = Swap(t.Summary),
                Points = t.Points.Select(Swap).ToList(),
                Fishbone = t.Fishbone is { } f ? new Fishbone
                {
                    Question = Swap(f.Question),
                    Branches = f.Branches.Select(b => new FishboneBranch
                    {
                        Label = Swap(b.Label),
                        Detail = Swap(b.Detail),
                        T = b.T,
                        Support = b.Support,
                    }).ToList(),
                } : null,
            }).ToList(),
            Conclusions = notes.Conclusions.Select(i => new NoteItem
            {
                Text = Swap(i.Text),
                Owner = i.Owner is null ? null : Swap(i.Owner),
                T = i.T,
                Support = i.Support,
            }).ToList(),
            Todos = notes.Todos.Select(i => new NoteItem
            {
                Text = Swap(i.Text),
                Owner = i.Owner is null ? null : Swap(i.Owner),
                T = i.T,
                Support = i.Support,
            }).ToList(),
        };
    }
}

public static class SpeakerNameGuess
{
    public const int EvidenceReach = 2;

    public const string Instruction =
        "Who are the people labelled Speaker N? Name one only when the transcript makes it clear: they "
        + "introduce themselves on a line labelled with their own Speaker N; someone addresses them by name just "
        + "before or after they speak (\"Thanks, George\" right after Speaker 1's answer: Speaker 1 is George); "
        + "or others name them as they speak. Greeting someone else at the start of their own turn (\"Hi Sarah, "
        + "I'm Tom\") names the person greeted, not the speaker (the speaker is Tom). "
        + "Never invent or extrapolate a nickname from a common word. "
        + "If two different people introduce themselves on lines with the same Speaker N, leave that Speaker N out. "
        + "A name on a Them line, or far from any line of Speaker N (an advert, "
        + "a clip, people introducing themselves on another show), is not theirs. Speech recognition writes "
        + "names by ear and often misspells them: for a public figure (an official, an executive, a presenter) "
        + "recognisable from the name and what is said, write the name as the news spells it (\"Jensen Hwang\" "
        + "→ \"Jensen Huang\"); otherwise as written. Leave out anyone "
        + "you are unsure of. Reply as JSON: {\"speakers\": [{\"speaker\": 2, \"name\": \"George\", \"evidence\": \"L12\"}]}, "
        + "the evidence being the line with the name; an empty list if none. Check each name's spelling before replying.";

    public static List<TranscriptLine> Sample(IReadOnlyList<TranscriptLine> lines) =>
        lines.Count <= 400 ? [.. lines] : [.. lines.Take(120), .. lines.TakeLast(280)];

    public static string? Content(Session s)
    {
        var numbers = SpeakerLabels.Numbers(s.Lines);
        if (numbers.Count == 0) return null;
        var lines = Sample(s.Lines);
        var b = new StringBuilder("Meeting transcript. Speakers: You = the user; Speaker N = one person on the other side, told apart by voice; Them = someone on the other side, not identified.\n");
        for (int i = 0; i < lines.Count; i++)
        {
            var l = lines[i];
            var who = l.Speaker == "me" ? "You" : numbers.TryGetValue(l.Id, out var n) ? $"Speaker {n}" : "Them";
            b.Append($"[L{i + 1} {Languages.Clock(l.T)} {who}] {l.Shown}\n");
        }
        return b.ToString();
    }

    public static bool IsSelfGreeting(string name, string text)
    {
        if (!text.Contains($"{name}好", StringComparison.Ordinal)) return false;
        return !text.Contains($"叫{name}", StringComparison.Ordinal)
            && !text.Contains($"是{name}", StringComparison.Ordinal)
            && !text.Contains($"叫我{name}", StringComparison.Ordinal);
    }

    public static Dictionary<int, VoiceGuess> Parse(string reply, Session s) => Read(reply, s).Found;

    public static (Dictionary<int, VoiceGuess> Found, Dictionary<int, string> Refuted) Read(string reply, Session s)
    {
        var text = reply;
        int a = text.IndexOf('{'), b = text.LastIndexOf('}');
        if (a >= 0 && b > a) text = text[a..(b + 1)];
        JsonObject? obj;
        try { obj = JsonNode.Parse(text) as JsonObject; }
        catch (JsonException) { return ([], []); }
        if (obj?["speakers"] is not JsonArray list) return ([], []);
        var voiceOf = SpeakerLabels.VoiceNumbers(s.Lines).ToDictionary(kv => kv.Value, kv => kv.Key);
        var lines = Sample(s.Lines);
        int Count(int v) => s.Lines.Count(l => l.Voice == v);
        var found = new Dictionary<int, VoiceGuess>();
        var refuted = new Dictionary<int, string>();
        foreach (var item in list.OfType<JsonObject>())
        {
            int? n = item["speaker"] is JsonValue sv
                ? sv.TryGetValue<int>(out var si) ? si : sv.TryGetValue<string>(out var ss) && int.TryParse(ss, out var sp) ? sp : null
                : null;
            if (n is null || !voiceOf.TryGetValue(n.Value, out var v)) continue;
            var name = item["name"] is JsonValue nv && nv.TryGetValue<string>(out var ns) ? ns.Trim() : "";
            if (name.Length == 0 || name.Length > 40) continue;
            var e = item["evidence"] is JsonValue ev
                ? ev.TryGetValue<string>(out var es) ? es : ev.ToString()
                : "";
            var digits = new string(e.SkipWhile(c => !char.IsDigit(c)).TakeWhile(char.IsDigit).ToArray());
            if (!int.TryParse(digits, out var num) || num - 1 is not (var i and >= 0) || i >= lines.Count
                || (lines[i].Voice == v && IsSelfGreeting(name, lines[i].Shown))
                || !Enumerable.Range(Math.Max(0, i - EvidenceReach), Math.Min(lines.Count - 1, i + EvidenceReach) - Math.Max(0, i - EvidenceReach) + 1)
                    .Any(k => lines[k].Speaker == "them" && lines[k].Voice == v))
            {
                refuted[v] = name;
                continue;
            }
            var other = found.FirstOrDefault(kv => kv.Value.Name == name);
            if (other.Value is not null)
            {
                if (Count(other.Key) >= Count(v)) continue;
                found.Remove(other.Key);
            }
            var l = lines[i];
            var shown = l.Shown.Length > 60 ? l.Shown[..60] + "…" : l.Shown;
            found[v] = new VoiceGuess { Name = name, Evidence = $"{Languages.Clock(l.T)} “{shown}”" };
        }
        return (found, refuted);
    }
}
