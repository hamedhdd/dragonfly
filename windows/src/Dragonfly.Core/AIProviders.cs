using System.Text.Json.Nodes;
using System.Text.RegularExpressions;

namespace Dragonfly;

/// A model a service recommends, and why: `Note` is an English UI key, localized where shown.
public sealed record AIModel(string Id, string Note = "");

/// One of a service's speech voices; `Gender` is "Female" / "Male" (a UI key) or "".
public sealed record CloudVoice(string Id, string Gender);

/// The AI services Dragonfly can use. Recommended models come first in every menu and are the
/// defaults. For hearing, the first is the one that writes nothing for a clip without speech:
/// a made-up line ends up in the notes and, when interpreting, in the room.
public sealed record AIProvider(string Id, string Name, string? Base, string? Site,
    AIModel[] TextModels, AIModel[] HearModels, AIModel[] VoiceModels, CloudVoice[] Voices, double Spacing = 0.1)
{
    public bool HasVoices => VoiceModels.Length > 0;

    static readonly CloudVoice[] GeminiVoices = [new("Kore", "Female"), new("Aoede", "Female"), new("Charon", "Male"), new("Puck", "Male")];

    /// Google Gemini direct API (AI Studio `AIza...` OpenAI-compatible + Vertex AI Express `AQ....` native + Gemini Studio TTS).
    public static readonly AIProvider Gemini = new("gemini", "Google Gemini", "https://generativelanguage.googleapis.com/v1beta/openai/", "https://aistudio.google.com/apikey",
        [new("gemini-3.5-flash-lite", "Faster, lower cost"), new("gemini-3.8-flash", "More accurate"), new("gemini-3.1-flash-lite", "Fastest")],
        [new("gemini-3.5-flash-lite", "Stays quiet during silence"), new("gemini-3.8-flash", "More accurate"), new("gemini-3.1-flash-lite", "Fastest")],
        [new("gemini-3.8-flash-tts", "Best value"), new("gemini-3.8-flash-lite-tts", "Lower cost")], GeminiVoices, Spacing: 0.2);

    /// ParsPack AI Studio (OpenAI-compatible gateway, https://docs.parspack.com/ai-studio/api-keys/).
    public static readonly AIProvider ParsPack = new("parspack", "ParsPack AI Studio", "https://ai.parspack.com/v1/", "https://docs.parspack.com/ai-studio/api-keys/",
        [new("gemini-2.5-flash", "Faster, lower cost"), new("gpt-4o-mini", "Fast fallback"), new("gemini-2.5-pro", "More accurate")],
        [new("gemini-2.5-flash", "Audio & text"), new("gpt-4o-audio-preview", "Audio input")],
        [], [], Spacing: 0.15);

    /// Zero-API-key local mode backed by faster-whisper / TinyASR + local translation (windows/tools/offline_server.py).
    public static readonly AIProvider Offline = new("offline", "Offline mode (local Whisper)", "http://127.0.0.1:18421/v1/", null,
        [new("offline-local", "Local")],
        [new("whisper-small", "Balanced"), new("whisper-base", "Fastest"), new("whisper-medium", "More accurate"),
         new("tinyasr-en-fa", "TinyASR Persian + English (fast, 36 MB)"), new("tinyasr-fa", "TinyASR Persian (fast, 34 MB)")],
        [], [], Spacing: 0.05);

    public static readonly AIProvider OpenRouter = new("openrouter", "OpenRouter", "https://openrouter.ai/api/v1/", "https://openrouter.ai/settings/keys",
        [new("google/gemini-3.5-flash-lite", "Faster, lower cost"), new("qwen/qwen3.8-flash", "Strong multilingual")],
        [new("qwen/qwen3.8-omni-flash", "Stays quiet during silence"), new("google/gemini-3.1-flash-lite", "Fastest, occasionally transcribes noise")],
        [new("google/gemini-3.8-flash-tts", "Best value"), new("google/gemini-3.8-flash-lite-tts", "Lower cost")], GeminiVoices);

    public static readonly AIProvider ZenMux = new("zenmux", "ZenMux", "https://zenmux.ai/api/v1/", "https://zenmux.ai/settings/keys",
        [new("google/gemini-3.5-flash-lite", "Faster, lower cost"), new("qwen/qwen3.8-flash", "Strong multilingual")],
        [new("qwen/qwen3.8-omni-flash", "Stays quiet during silence"), new("bytedance/doubao-seed-2.0-mini", "Faster"), new("google/gemini-3.1-flash-lite", "Fastest, occasionally transcribes noise")],
        [new("google/gemini-3.8-flash-tts", "Best value"), new("google/gemini-3.8-flash-lite-tts", "Lower cost")], GeminiVoices);

    /// Any OpenAI-compatible address (a company gateway, Ollama…). Its hear model must take audio
    /// in; voices only when the user names a speech model, else local offline/Windows speaks.
    public static readonly AIProvider Custom = new("custom", "Other (OpenAI-compatible)", null, null, [], [], [], []);

    public static readonly AIProvider[] All = [Gemini, ParsPack, Offline, OpenRouter, ZenMux, Custom];

    /// A service never named (or unknown) defaults to Google Gemini.
    public static AIProvider Named(string? id) => All.FirstOrDefault(p => p.Id == id) ?? Gemini;

    /// This computer: a key isn't needed.
    public static bool IsLocal(string hostOrUrl) => Host(hostOrUrl) is "localhost" or "127.0.0.1" or "::1";

    /// This computer or the local network (Ollama, LM Studio, a GPU box at home or work, a Tailscale
    /// address): plain http is allowed and a key isn't needed. Private IPv4 (10/8, 172.16/12,
    /// 192.168/16), link-local, Tailscale's 100.64/10, IPv6 unique and link-local addresses, and
    /// `.local` names.
    public static bool IsNearby(string hostOrUrl)
    {
        var h = Host(hostOrUrl).ToLowerInvariant();
        if (IsLocal(h) || h.EndsWith(".local")) return true;
        var parts = h.Split('.');
        // Exactly four numbers: "10.0.0.5.evil.com" is a name, not a private address.
        if (parts.Length == 4 && parts.All(x => x.Length is > 0 and <= 3 && x.All(char.IsAsciiDigit) && int.Parse(x) <= 255))
        {
            int a = int.Parse(parts[0]), b = int.Parse(parts[1]);
            return a == 10 || a == 192 && b == 168 || a == 169 && b == 254 || a == 172 && b is >= 16 and <= 31 || a == 100 && b is >= 64 and <= 127;
        }
        if (h.Contains(':')) return h.StartsWith("fc") || h.StartsWith("fd") || h.StartsWith("fe80");
        return false;
    }

    static string Host(string hostOrUrl)
    {
        var s = hostOrUrl.Trim();
        var u = s.Contains("://") ? s : "http://" + s;
        return (Uri.TryCreate(u, UriKind.Absolute, out var uri) ? uri.Host : s).Trim('[', ']');
    }

    /// The address as typed, normalized: https, or http only on this computer or the local
    /// network; ends in "/".
    public static string? CustomBase(string? raw)
    {
        var s = (raw ?? "").Trim();
        if (s.Length == 0) return null;
        if (!s.Contains("://")) s = (IsNearby(s) ? "http://" : "https://") + s;
        if (!s.EndsWith('/')) s += "/";
        if (!Uri.TryCreate(s, UriKind.Absolute, out var u) || u.Host.Length == 0) return null;
        if (u.Scheme == "https") return s;
        return u.Scheme == "http" && IsNearby(u.Host) ? s : null;
    }

    static readonly Regex NotChat = new(@"(embed|whisper|tts|asr|transcribe|dall-e|image|moderation|realtime|sora|search|video|seedance|wan\d)");

    /// Model ids from a `/models` reply, recommended ones first: those that answer in text, and for
    /// `hears` only those that take audio in. ZenMux lists modalities at the top level, OpenRouter
    /// under `architecture`; a service that omits modalities (e.g. ParsPack AI Studio, Ollama) keeps
    /// all non-excluded chat models so the user can choose from live catalog IDs.
    public static List<string> Catalog(string json, IEnumerable<string> recommended, bool hears)
    {
        JsonNode? root;
        try { root = JsonNode.Parse(json); } catch (System.Text.Json.JsonException) { root = null; }
        var ids = new List<string>();
        if (root is JsonObject o && o["data"] is JsonArray data)
        {
            var models = data.OfType<JsonObject>().ToList();
            bool hasModalities = models.Any(m => Strs(m["input_modalities"] ?? (m["architecture"] as JsonObject)?["input_modalities"]).Count > 0);
            foreach (var m in models)
            {
                if (Str(m["id"]) is not { Length: > 0 } rawId || rawId.EndsWith(":batch")) continue;
                var id = rawId.StartsWith("models/", StringComparison.Ordinal) ? rawId["models/".Length..] : rawId;
                var arch = m["architecture"] as JsonObject;
                var ins = Strs(m["input_modalities"] ?? arch?["input_modalities"]);
                var outs = Strs(m["output_modalities"] ?? arch?["output_modalities"]);
                if (outs.Count > 0 && !outs.Contains("text")) continue;
                if (ins is ["audio"]) continue; // speech-to-text only: no prompt, no translation
                if (hears && hasModalities && !ins.Contains("audio")) continue;
                if (outs.Count == 0 && NotChat.IsMatch(id)) continue;
                ids.Add(id);
            }
        }
        var rec = recommended.ToList();
        var rest = ids.Where(i => !rec.Contains(i)).Distinct();
        if (hears)
        {
            static bool AudioLikely(string id) => id.Contains("gemini", StringComparison.OrdinalIgnoreCase)
                || id.Contains("audio", StringComparison.OrdinalIgnoreCase)
                || id.Contains("omni", StringComparison.OrdinalIgnoreCase);
            return [.. rec, .. rest.OrderByDescending(AudioLikely).ThenBy(i => i, StringComparer.Ordinal)];
        }
        return [.. rec, .. rest.Order(StringComparer.Ordinal)];
    }

    static string? Str(JsonNode? n) => n is JsonValue v && v.TryGetValue<string>(out var s) ? s : null;
    static List<string> Strs(JsonNode? n) => n is JsonArray a ? a.Select(Str).OfType<string>().ToList() : [];
}

/// What one call needs to know about the service in use, resolved from settings each time.
/// `Base` is null for a custom service without a valid address yet; `VoiceModel` is null when the
/// service can't speak here. `HearBase` is where the hear model is asked: the service's address,
/// or a custom service's own one for it (null: not a valid address).
///
/// A custom service's notes (Live notes, speakers): `NotesModel` is another model, and with
/// Another service (`NotesOwnService`) `NotesBase` is another server with its own key; null means
/// the same as translation. `NotesBadAddress`: Another service with an address that can't be used.
public sealed record AIConfig(AIProvider Provider, string? Base, string TextModel, string HearModel,
    string? VoiceModel = null, string? VoiceBase = null, string? CustomVoice = null, string? HearBase = null,
    string? NotesModel = null, string? NotesBase = null, bool NotesOwnService = false, bool NotesBadAddress = false)
{
    /// Notes go somewhere translation doesn't: they get their own check, result, key and start gate.
    public bool NotesApart => Provider.Id == "custom" && (NotesModel is not null || NotesBase is not null || NotesOwnService);

    /// What a notes call is sent with: notes' model at notes' address, the rest as translation.
    public AIConfig ForNotes => !NotesApart ? this : this with { TextModel = NotesModel ?? TextModel, Base = NotesBase ?? Base };

    public bool HasVoices => VoiceModel is not null && VoiceBase is not null;
    /// What the UI and errors call it ("Other (OpenAI-compatible)" and "Offline mode (local Whisper)" are localized by the caller).
    public string Name => Provider.Id is "custom" or "offline" ? Strings.L(Provider.Name) : Provider.Name;

    /// The cloud voices the room can pick from with this service.
    public IReadOnlyList<CloudVoice> Voices =>
        !HasVoices ? [] : Provider.Id == "custom" ? (CustomVoice is { } v ? [new CloudVoice(v, "")] : []) : Provider.Voices;

    public static AIConfig Default => From(new AppSettings());

    /// The hear model has an address of its own (a custom service's speech server).
    public bool HearElsewhere => HearBase != Base;

    /// Each service configures thinking its own way. A custom service gets `chat_template_kwargs`
    /// (vLLM, SGLang and llama.cpp pass it to the chat template, which is how Qwen3 turns thinking off);
    /// `templateKwargs` false leaves it out for a server that refused it.
    public void Shape(JsonObject body, int maxTokens, bool templateKwargs = true)
    {
        body["max_tokens"] = maxTokens;
        body["temperature"] = 0.2;
        if (Provider.Id == "gemini")
        {
            var model = body["model"] is JsonValue mv && mv.TryGetValue<string>(out var ms) ? ms : TextModel;
            if (model.Contains("2.5", StringComparison.Ordinal))
                body["reasoning_effort"] = "none";
            else
            {
                // Gemini 3 rejects "none": flash-lite supports "minimal", full Flash/Pro uses "low".
                body["reasoning_effort"] = model.Contains("flash-lite", StringComparison.OrdinalIgnoreCase) ? "minimal" : "low";
                // Thinking tokens count toward max_tokens on Gemini 3; ensure short check probes have headroom.
                if (maxTokens < 256) body["max_tokens"] = 256;
            }
        }
        else if (Provider.Id is "openrouter" or "zenmux") body["reasoning"] = new JsonObject { ["enabled"] = false };
        else if (Provider.Id == "custom" && templateKwargs) body["chat_template_kwargs"] = new JsonObject { ["enable_thinking"] = false };
    }

    /// The model thought before answering, which makes every translation slow: a `reasoning_content`
    /// (or `reasoning`) field, reasoning tokens in the usage, or a `<think>` block in the answer.
    /// A server's reasoning parser may put the whole answer in `reasoning_content`, content empty.
    public static bool Thought(JsonNode? root)
    {
        var message = root?["choices"]?[0]?["message"];
        foreach (var k in new[] { "reasoning_content", "reasoning" })
            if (message?[k] is JsonValue v && v.TryGetValue<string>(out var r) && r.Trim().Length > 0) return true;
        if (root?["usage"]?["completion_tokens_details"]?["reasoning_tokens"] is JsonValue n && n.TryGetValue<int>(out var tokens) && tokens > 0) return true;
        return message?["content"] is JsonValue c && c.TryGetValue<string>(out var content) && content.Contains("<think>");
    }

    /// One WAV in a user message: standard `input_audio`, except Qwen omni models want a data URL inside it.
    public JsonObject AudioPart(byte[] wav, string model)
    {
        var b64 = Convert.ToBase64String(wav);
        if (model.Split('/')[^1].StartsWith("qwen")) b64 = "data:audio/wav;base64," + b64;
        return new JsonObject { ["type"] = "input_audio", ["input_audio"] = new JsonObject { ["data"] = b64, ["format"] = "wav" } };
    }

    /// The service, its address and models from the app's settings.
    public static AIConfig From(AppSettings s)
    {
        var p = AIProvider.Named(s.AiProvider);
        string Pick(Dictionary<string, string> table) => table.TryGetValue(p.Id, out var v) ? v.Trim() : "";
        if (p.Id == "custom")
        {
            var b = AIProvider.CustomBase(s.AiCustomBase);
            var voice = Pick(s.AiVoiceModels);
            var voiceBase = s.AiCustomVoiceBase.Trim().Length > 0 ? AIProvider.CustomBase(s.AiCustomVoiceBase) : b;
            var name = s.AiCustomVoice.Trim();
            // The hear model may run as its own server; empty is the text model's address.
            var hearBase = s.AiCustomHearBase.Trim().Length > 0 ? AIProvider.CustomBase(s.AiCustomHearBase) : b;
            var textModel = Pick(s.AiModels);
            var notesModel = s.AiModels.TryGetValue("custom.notes", out var nm) ? nm.Trim() : "";
            var notesAddress = s.AiCustomNotesOwn ? s.AiCustomNotesBase.Trim() : "";
            var notesBase = notesAddress.Length == 0 ? null : AIProvider.CustomBase(notesAddress);
            return new(p, b, textModel, Pick(s.AiHearModels), voice.Length > 0 ? voice : null,
                voice.Length > 0 ? voiceBase : null, name.Length > 0 ? name : null, hearBase,
                NotesModel: notesModel.Length == 0 || notesModel == textModel ? null : notesModel,
                NotesBase: notesBase == b ? null : notesBase, NotesOwnService: s.AiCustomNotesOwn,
                NotesBadAddress: notesAddress.Length > 0 && notesBase is null);
        }
        static string Or(string v, AIModel[] rec) => v.Length > 0 ? v : rec.Length > 0 ? rec[0].Id : "";
        static string? OrOpt(string v, AIModel[] rec) => v.Length > 0 ? v : rec.Length > 0 ? rec[0].Id : null;
        var textPicked = Pick(s.AiModels);
        var hearPicked = Pick(s.AiHearModels);
        if (p.Id == "gemini")
        {
            if (textPicked is "gemini-2.5-flash" or "gemini-2.5-flash-lite") textPicked = p.TextModels[0].Id;
            if (hearPicked is "gemini-2.5-flash" or "gemini-2.5-flash-lite") hearPicked = p.HearModels[0].Id;
        }
        var voiceModel = OrOpt(Pick(s.AiVoiceModels), p.VoiceModels);
        return new(p, p.Base, Or(textPicked, p.TextModels), Or(hearPicked, p.HearModels), voiceModel, voiceModel is not null ? p.Base : null, HearBase: p.Base);
    }
}
