using System.Net.Sockets;
using System.Text.Json.Nodes;

namespace Dragonfly;

/// What the last look at the AI service found, step by step (the Mac's AICheck.swift): can this
/// computer reach it, does it take the key, does the text model answer, and, on the ports, does the
/// hear model take audio. A failed step stops the ones after it, so the settings can say exactly
/// where it broke and offer the one thing that fixes it.
///
/// Most of the time the answer comes from real requests (hearing, notes, translation): every call
/// reports back, so a meeting keeps the steps current without any extra request. An explicit check
/// runs only when the service, model or key changes, at launch, on Recheck, before Start when the
/// service was unreachable, and when the network changes after it was unreachable.
///
/// A value: AIClient changes a copy and swaps it in, since requests report from worker threads.
public sealed class AICheck
{
    /// In order. Hear is the ports' own: they hear through the service (the Mac recognizes on the device).
    public enum StepId { Reach, Key, Text, Hear }

    public enum Reason { Unreachable, Blocked, BadAddress, InvalidKey, ApiDisabled, MgmtKey, NoCredit, NoModel, NoJSON, Deaf, Busy, ServerError }

    public enum Kind { Running, Ok, Busy, Fail, Skipped, Untested }

    /// One step's state. `Seconds`: the request that proved it (null when it came with another
    /// step's request). Busy (429): the service is busy but the key works; it counts as passed.
    public readonly record struct State(Kind Kind, double? Seconds = null, Reason? Why = null, int? Code = null)
    {
        public static State Ok(double? seconds = null) => new(Kind.Ok, seconds);
        public static State Fail(Reason why, int? code = null) => new(Kind.Fail, null, why, code);
        public static readonly State Busy = new(Kind.Busy);
        public static readonly State Skipped = new(Kind.Skipped);
        public static readonly State Running = new(Kind.Running);
        public static readonly State Untested = new(Kind.Untested);
    }

    public enum ProxyKind { SystemOn, AppRunning, None }

    /// Where the proxy stands when the service can't be reached: only read, to word the hint.
    /// SystemOn: a system proxy is on and it still can't connect; AppRunning: nothing in the system
    /// settings, but a proxy app listens on `Port`.
    public readonly record struct ProxyHint(ProxyKind Kind, int Port = 0)
    {
        public override string ToString() => Kind == ProxyKind.AppRunning ? $"appRunning({Port})" : Kind == ProxyKind.SystemOn ? "systemOn" : "none";
    }

    public static readonly StepId[] Order = [StepId.Reach, StepId.Key, StepId.Text, StepId.Hear];

    readonly State[] steps = [State.Untested, State.Untested, State.Untested, State.Untested];
    /// When the newest result came in.
    public DateTimeOffset? At { get; set; }
    /// The newest result came from a real request in a meeting, not from a check.
    public bool Passive { get; set; }
    public ProxyHint? Proxy { get; set; }
    /// OpenRouter only: dollars left (the smaller of the key's limit and the account's credits).
    public double? Balance { get; set; }
    /// A custom service: how long one real sentence took, and whether the model thought first.
    public Speed? Translate { get; set; }
    /// A custom service whose notes go to another model or server: how that one answered (Running,
    /// Ok with seconds, or Fail with why). Null while notes use the translation model (then the
    /// steps say it all). A notes failure doesn't stop translation: Failure and Passed stay about
    /// translation.
    public State? Notes { get; set; }
    /// Translation works but the notes' own model or server doesn't (a busy one fixes itself).
    public bool NotesFailed => Notes is { Kind: Kind.Fail, Why: not Reason.Busy };

    /// A sentence that takes `SlowAfter` seconds often misses the 6 s a translation is given
    /// (Translator) and falls back to Google; a model that thinks first does every time.
    public readonly record struct Speed(double Seconds, bool Thinks)
    {
        public const double SlowAfter = 3;
        public bool Slow => Thinks || Seconds >= SlowAfter;
    }

    /// Text works but every sentence is slow (a thinking model): translations will fall back.
    public bool Slow => Failure is null && Translate?.Slow == true;

    public const double LowBalance = 0.5;

    public State this[StepId id]
    {
        get => steps[(int)id];
        set => steps[(int)id] = value;
    }

    public IEnumerable<(StepId Id, State State)> Steps => Order.Select(id => (id, steps[(int)id]));

    public AICheck Clone()
    {
        var c = new AICheck { At = At, Passive = Passive, Proxy = Proxy, Balance = Balance, Translate = Translate, Notes = Notes };
        steps.CopyTo(c.steps, 0);
        return c;
    }

    /// The same states and reasons; how many seconds a request took doesn't count.
    public bool SameSteps(AICheck other) => steps.Zip(other.steps).All(p => p.First with { Seconds = null } == p.Second with { Seconds = null });

    /// The first step that failed, and why.
    public (StepId Step, Reason Why, int? Code)? Failure
    {
        get
        {
            foreach (var id in Order) if (steps[(int)id] is { Kind: Kind.Fail, Why: { } r } s) return (id, r, s.Code);
            return null;
        }
    }

    public bool IsRunning => steps.Any(s => s.Kind == Kind.Running) || Notes?.Kind == Kind.Running;
    public bool IsBusy => steps.Any(s => s.Kind == Kind.Busy);
    /// Every step passed (busy counts; a step nothing has tested yet does not block).
    public bool Passed => At is not null && Failure is null && !IsRunning;
    public bool IsLowBalance => (Balance ?? double.PositiveInfinity) < LowBalance;

    /// Something only the user can fix (a busy service or a server error fixes itself).
    public bool NeedsUser => Failure is { } f ? f.Why is not (Reason.Busy or Reason.ServerError) : IsLowBalance;

    /// What stops listening or the notes until the user changes something (the Mac's
    /// AIServiceStrip.blocking): the tray's dot and the one notification a meeting, beyond the panel.
    /// Not the network, a busy service or a server error (they pass by themselves), nor a low balance
    /// (it still works). Deaf is the ports' own: the hear model is the user's choice to change.
    public static bool Blocks(Reason why) => why is Reason.InvalidKey or Reason.ApiDisabled or Reason.MgmtKey or Reason.NoCredit
        or Reason.NoModel or Reason.BadAddress or Reason.NoJSON or Reason.Deaf;

    public bool Blocking => Failure is { } f && Blocks(f.Why);

    /// Whether a request to `later` must have got past `step`: the hear model's request proves the
    /// address and the key, not the text model, and the text model's says nothing about hearing.
    static bool Needs(StepId later, StepId step) => later == StepId.Hear ? step is StepId.Reach or StepId.Key : step < later;

    /// `step` failed and the steps that need it were never reached. `reached`: a reply came back,
    /// so the steps it needs passed (false when nothing was sent, like a management key).
    public void Fail(StepId step, Reason why, int? code = null, bool reached = true)
    {
        foreach (var id in Order)
        {
            if (id == step) steps[(int)id] = State.Fail(why, code);
            else if (Needs(id, step)) steps[(int)id] = State.Skipped;
            else if (reached && Needs(step, id) && steps[(int)id].Kind != Kind.Ok) steps[(int)id] = State.Ok();
        }
        if (why is not (Reason.Unreachable or Reason.Blocked)) Proxy = null;
    }

    /// One request proved `step` and the steps it needs (a chat proves the address, the key and
    /// the text model). Clears what failed before; steps that need it and were skipped are open again.
    public void Pass(StepId step, double? seconds)
    {
        foreach (var id in Order)
        {
            if (id == step) steps[(int)id] = State.Ok(seconds);
            else if (Needs(step, id) && steps[(int)id].Kind != Kind.Ok) steps[(int)id] = State.Ok();
        }
        // Skipped because a step it needs failed; now nothing it needs has failed.
        foreach (var id in Order)
            if (steps[(int)id].Kind == Kind.Skipped && !Order.Any(n => Needs(id, n) && steps[(int)n].Kind == Kind.Fail)) steps[(int)id] = State.Untested;
        Proxy = null;
    }

    /// A 429 on `step`: the steps it needs passed, and it is busy (not a failure).
    public void Busy(StepId step)
    {
        Pass(step, null);
        steps[(int)step] = State.Busy;
    }

    /// Which step a failed request stops at, and why. `step` is the step the request was proving
    /// (the text model for a chat, the hear model for audio). Null: says nothing about the service.
    /// `hearElsewhere`: the hear model has an address of its own, so not reaching it says nothing
    /// about the service's address.
    public static (StepId Step, Reason Why, int? Code)? Classify(AIException.Kind kind, int status, StepId step, bool hearElsewhere = false) => kind switch
    {
        AIException.Kind.Network or AIException.Kind.Timeout when hearElsewhere && step == StepId.Hear => (StepId.Hear, Reason.Unreachable, null),
        AIException.Kind.Network or AIException.Kind.Timeout => (StepId.Reach, Reason.Unreachable, null),
        AIException.Kind.RegionBlocked when hearElsewhere && step == StepId.Hear => (StepId.Hear, Reason.Blocked, status == 0 ? 403 : status),
        AIException.Kind.RegionBlocked => (StepId.Reach, Reason.Blocked, status == 0 ? 403 : status),
        AIException.Kind.ApiDisabled => (StepId.Key, Reason.ApiDisabled, status == 0 ? 403 : status),
        AIException.Kind.InvalidKey => (StepId.Key, Reason.InvalidKey, null),
        AIException.Kind.RateLimited => (step, Reason.Busy, null),
        AIException.Kind.Http when status == 402 => (StepId.Key, Reason.NoCredit, 402),
        // A hear model that refuses audio answers 400, 404, 415 or 422 (HearsAudio).
        AIException.Kind.Http when step == StepId.Hear && status is 400 or 404 or 415 or 422 => (StepId.Hear, Reason.Deaf, status),
        AIException.Kind.Http when step == StepId.Text && status is 400 or 404 => (StepId.Text, Reason.NoModel, status),
        AIException.Kind.Http => (step, Reason.ServerError, status),
        _ => null,
    };

    /// The prefix of a key says whose it is: `sk-or-` OpenRouter, `sk-payg` ZenMux, `sk-mgmt` ZenMux's
    /// management key (it can't call models), `AIza` or `AQ.` Google Gemini. Null: nothing to tell.
    public static (string Service, bool Management)? Owner(string key)
    {
        var k = key.Trim();
        if (k.StartsWith("AIza") || k.StartsWith("AQ.")) return ("gemini", false);
        if (k.StartsWith("sk-or-")) return ("openrouter", false);
        if (k.StartsWith("sk-payg")) return ("zenmux", false);
        if (k.StartsWith("sk-mgmt")) return ("zenmux", true);
        return null;
    }

    /// Model ids in a `/models` reply, as listed (null when the reply can't be read or lists none).
    /// Also strips Google's leading `models/` prefix so `gemini-2.5-flash` matches `models/gemini-2.5-flash`.
    public static HashSet<string>? ListedModels(string json)
    {
        JsonNode? root;
        try { root = JsonNode.Parse(json); } catch (System.Text.Json.JsonException) { return null; }
        if (root is not JsonObject o || o["data"] is not JsonArray data) return null;
        var ids = new HashSet<string>();
        foreach (var m in data.OfType<JsonObject>())
            if (m["id"] is JsonValue v && v.TryGetValue<string>(out var s) && s.Length > 0)
            {
                ids.Add(s);
                if (s.StartsWith("models/", StringComparison.Ordinal)) ids.Add(s["models/".Length..]);
            }
        return ids.Count == 0 ? null : ids;
    }

    /// The models in a `/models` reply that say they take audio in. Null when none says anything
    /// about its input (a custom service): then the list proves nothing about hearing.
    public static HashSet<string>? ListedHearing(string json)
    {
        JsonNode? root;
        try { root = JsonNode.Parse(json); } catch (System.Text.Json.JsonException) { return null; }
        if (root is not JsonObject o || o["data"] is not JsonArray data) return null;
        bool told = false;
        var ids = new HashSet<string>();
        foreach (var m in data.OfType<JsonObject>())
        {
            var ins = m["input_modalities"] ?? (m["architecture"] as JsonObject)?["input_modalities"];
            if (ins is not JsonArray a) continue;
            told = true;
            if (a.Any(x => x is JsonValue v && v.TryGetValue<string>(out var s) && s == "audio") && m["id"] is JsonValue idv && idv.TryGetValue<string>(out var id))
            {
                ids.Add(id);
                if (id.StartsWith("models/", StringComparison.Ordinal)) ids.Add(id["models/".Length..]);
            }
        }
        return told ? ids : null;
    }

    /// OpenRouter: dollars left from `/key` (`limit_remaining`, null without a key limit) and
    /// `/credits` (bought minus used); the smaller one is what the next meeting can spend.
    public static double? BalanceFrom(string? key, string? credits)
    {
        static JsonObject? Data(string? json)
        {
            if (json is null) return null;
            try { return JsonNode.Parse(json)?["data"] as JsonObject; } catch (System.Text.Json.JsonException) { return null; }
        }
        static double? Num(JsonNode? n) => n is JsonValue v && v.TryGetValue<double>(out var d) ? d : null;
        var k = Num(Data(key)?["limit_remaining"]);
        double? c = null;
        if (Data(credits) is { } d && Num(d["total_credits"]) is { } total && Num(d["total_usage"]) is { } used) c = total - used;
        return k is { } a && c is { } b ? Math.Min(a, b) : k ?? c;
    }

    // MARK: Words (English source keys, localized via Strings)

    public static string Title(StepId id, string host) => id switch
    {
        StepId.Reach => Strings.LF("Reach %@", host),
        StepId.Key => Strings.L("Key works"),
        StepId.Text => Strings.L("Notes & translation"),
        _ => Strings.L("Listening"),
    };

    /// Why the failed step failed, in one sentence. `model`: the text model, `hear`: the hear model.
    public string? Message(string service, string host, string model, string hear)
    {
        if (Failure is not { } f) return IsBusy ? Strings.LF("%@ is busy right now — the key is fine. Meetings will retry automatically.", service) : null;
        return f.Why switch
        {
            Reason.Unreachable => Strings.LF("This PC can't reach %@.", host),
            Reason.Blocked => Strings.LF("%@ blocked access from this network (HTTP 403). Enable a VPN or system proxy, or switch to ParsPack AI Studio or Offline mode.", service),
            Reason.BadAddress => Strings.L("The address must use https; services on this PC or your local network can use http."),
            Reason.InvalidKey => Strings.LF("%@ says this key is invalid. It may be incomplete or deleted.", service),
            Reason.ApiDisabled => Strings.LF("%@ recognized this key, but Vertex AI API is disabled on its Google Cloud project. Enable Vertex AI API in Google Cloud Console, or use an AI Studio key or ParsPack AI Studio.", service),
            Reason.MgmtKey => Strings.L("This is a ZenMux management key and can't call models. Paste a key starting with sk-payg."),
            Reason.NoCredit => Strings.LF("%@ is out of credit.", service),
            Reason.NoModel => Strings.LF("%@ doesn't have the model %@.", service, model),
            Reason.NoJSON => Strings.L("This service doesn't support JSON, so notes can't be written; translation still works."),
            Reason.Deaf => Strings.LF("%@ can't hear audio.", hear),
            Reason.Busy => Strings.LF("%@ is busy right now — the key is fine. Meetings will retry automatically.", service),
            _ => Strings.LF("%@ returned an error (HTTP %lld). Try again later.", service, f.Code ?? 0),
        };
    }

    /// Why translations are slow, and what to do (a custom service). The translation timeout is 6 s.
    public string? SlowLine(bool googleOff = false)
    {
        if (!Slow || Translate is not { } t) return null;
        var secs = t.Seconds.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture);
        // When custom-only mode is enabled, slow sentences are not handed to Google.
        if (googleOff)
            return t.Thinks ? Strings.LF("This model thinks before answering, taking %@ s per line — lines over 6 s won't wait for it. Turn off thinking on the server, or switch to a non-thinking model.", secs)
                : Strings.LF("Taking %@ s per line — lines over 6 s won't wait for it. A smaller model will be faster.", secs);
        return t.Thinks ? Strings.LF("This model thinks before answering, taking %@ s per line — lines over 6 s fall back to Google. Turn off thinking on the server, or switch to a non-thinking model.", secs)
            : Strings.LF("Taking %@ s per line — lines over 6 s fall back to Google. A smaller model will be faster.", secs);
    }

    /// The notes' own model or server's problem, in one sentence. `sharedKey`: notes use the
    /// translation key, so a refused key wants one of their own.
    public string? NotesLine(string host, string model, bool sharedKey)
    {
        if (Notes is not { Kind: Kind.Fail, Why: { } why } n) return null;
        return why switch
        {
            Reason.InvalidKey or Reason.ApiDisabled or Reason.MgmtKey => sharedKey ? Strings.LF("%@ didn't accept the key above — give it its own.", host) : Strings.LF("%@ says this key is invalid. It may be incomplete or deleted.", host),
            Reason.Unreachable => Strings.LF("This PC can't reach %@.", host),
            Reason.Blocked => Strings.LF("%@ blocked access from this network (HTTP 403). Enable a VPN or system proxy, or switch to ParsPack AI Studio or Offline mode.", host),
            Reason.BadAddress => Strings.L("The address must use https; services on this PC or your local network can use http."),
            Reason.NoCredit => Strings.LF("%@ is out of credit.", host),
            Reason.NoModel => Strings.LF("%@ doesn't have the model %@.", host, model),
            Reason.NoJSON => Strings.L("This model didn't return JSON as requested, so it can't write notes. Switch to a general-purpose model."),
            Reason.Busy => null,
            _ => Strings.LF("%@ returned an error (HTTP %lld). Try again later.", host, n.Code ?? 0),
        };
    }

    /// The proxy line under "can't reach": what this computer's proxy looks like, and what to do.
    public string? ProxyLine(string service, string host)
    {
        // A server on this PC or the local network: a proxy has nothing to do with it.
        if (Failure?.Why is not (Reason.Unreachable or Reason.Blocked) || Proxy is not { } p || AIProvider.IsNearby(host)) return null;
        return p.Kind switch
        {
            ProxyKind.SystemOn => Strings.LF("A proxy is on, but it still can't connect: try another node, or check whether your proxy bypasses %@.", host),
            // As text: a number would be grouped ("7,890").
            ProxyKind.AppRunning => Strings.LF("A proxy app is running (port %@), but System Proxy is off. Turn on \"System Proxy\" in your proxy app.", p.Port.ToString(System.Globalization.CultureInfo.InvariantCulture)),
            _ => Strings.LF("No proxy is enabled on this PC. A VPN or system proxy may be required to reach %@.", service),
        };
    }

    /// "OpenRouter is running low ($0.40 left)" when it is.
    public string? BalanceLine(string service) =>
        IsLowBalance && Balance is { } b ? Strings.LF("%@ is running low ($%@ left)", service, Math.Max(0, b).ToString("0.00", System.Globalization.CultureInfo.InvariantCulture)) : null;

    /// Debug and logs: "reach=ok key=fail(invalidKey) text=skipped hear=skipped".
    public string Summary
    {
        get
        {
            static string Lower(object o) { var s = o.ToString()!; return char.ToLowerInvariant(s[0]) + s[1..]; }
            static string Step(State s) => s.Kind switch
            {
                Kind.Ok => s.Seconds is { } sec ? $"ok({sec.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture)}s)" : "ok",
                Kind.Fail => $"fail({(s.Why is { } w ? Lower(w) : "?")}{(s.Code is { } c ? $" {c}" : "")})",
                var k => Lower(k),
            };
            var parts = Steps.Select(s => $"{Lower(s.Id)}=" + Step(s.State));
            return string.Join(" ", parts) + (Proxy is { } p ? $" proxy={p}" : "")
                + (Balance is { } b ? $" balance={b.ToString("0.00", System.Globalization.CultureInfo.InvariantCulture)}" : "") + (Passive ? " passive" : "")
                + (Translate is { } t ? $" translate={t.Seconds.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture)}s{(t.Thinks ? " thinks" : "")}" : "")
                + (Notes is { } n ? " notes=" + Step(n) : "");
        }
    }

    /// Windows proxy configuration help.
    public static string HelpUrl => "https://support.microsoft.com/windows/use-a-proxy-server-in-windows";

    /// "12 min ago": when the newest evidence came in, for "used in a meeting %@".
    public static string Ago(DateTimeOffset at, DateTimeOffset now)
    {
        var minutes = (int)Math.Floor((now - at).TotalMinutes);
        if (minutes < 1) return Strings.L("just now");
        if (minutes < 60) return Strings.LF("%lld min ago", minutes);
        var hours = minutes / 60;
        if (hours < 24) return Strings.LF("%lld hr ago", hours);
        return Strings.LF("%lld d ago", hours / 24);
    }
}

/// Words the "can't reach the AI service" hint. Read-only on purpose: the app never sets or uses a
/// proxy of its own (HttpClient already goes through the system proxy); it only tells the user which
/// of three situations they are in. The system settings come from the app (the registry on Windows).
/// When to look at the AI service again after the system proxy changed (the app polls the
/// settings while this says so). It watches from the first unreachable result until a check
/// finishes reachable, and keeps watching while a check runs: a change made during that check
/// counts once it is over (the check may have gone out on the old settings).
public sealed class ProxyWatch
{
    string? seen;

    /// After every change to the check. True while the settings should be polled.
    public bool Update(bool unreachable, bool running, Func<string> settings)
    {
        if (!unreachable && !running) { seen = null; return false; }
        if (seen is null)
        {
            if (!unreachable) return false; // a check from a good state: nothing to watch yet
            seen = settings();
        }
        return true;
    }

    /// A poll: true when the settings differ from the last ones seen and no check is running.
    public bool Changed(string now, bool running)
    {
        if (seen is null || running || now == seen) return false;
        seen = now;
        return true;
    }
}

public static class ProxyProbe
{
    /// Ports common proxy apps listen on (Clash 7890, Clash Verge 7897, SOCKS 1080).
    public static readonly int[] Ports = [7890, 7897, 1080];

    public static async Task<AICheck.ProxyHint> Hint(Func<bool> systemOn)
    {
        if (systemOn() || EnvProxy()) return new(AICheck.ProxyKind.SystemOn);
        foreach (var port in Ports) if (await Listening(port)) return new(AICheck.ProxyKind.AppRunning, port);
        return new(AICheck.ProxyKind.None);
    }

    /// An HTTPS proxy set for programs started from here (HttpClient reads it too).
    static bool EnvProxy() => new[] { "HTTPS_PROXY", "https_proxy" }.Any(n => Environment.GetEnvironmentVariable(n) is { Length: > 0 });

    /// Something accepts a TCP connection on 127.0.0.1:`port` within 0.3 s. Nothing is sent.
    public static async Task<bool> Listening(int port)
    {
        using var tcp = new TcpClient();
        using var cts = new CancellationTokenSource(TimeSpan.FromMilliseconds(300));
        try { await tcp.ConnectAsync("127.0.0.1", port, cts.Token); return true; }
        catch { return false; }
    }
}
