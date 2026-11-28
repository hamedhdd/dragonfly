using System.Diagnostics;
using System.Net.Http;
using System.Text;
using System.Text.Json.Nodes;

namespace Dragonfly.App;

/// Discovers local Python runtime and helper scripts (`windows/tools/`) for offline Whisper, Kokoro, and Piper TTS.
static class OfflineTools
{
    static IEnumerable<string> Roots()
    {
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        void Add(string? p) { if (!string.IsNullOrWhiteSpace(p) && Directory.Exists(p)) seen.Add(Path.GetFullPath(p)); }
        void WalkUp(string? start)
        {
            var cur = start;
            for (int i = 0; i < 7 && !string.IsNullOrEmpty(cur); i++)
            {
                Add(cur);
                Add(Path.Combine(cur, "tools"));
                Add(Path.Combine(cur, "windows", "tools"));
                cur = Path.GetDirectoryName(cur);
            }
        }
        WalkUp(AppContext.BaseDirectory);
        WalkUp(Environment.CurrentDirectory);
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        if (!string.IsNullOrEmpty(appData)) Add(Path.Combine(appData, "Dragonfly", "tools"));
        return seen;
    }

    public static string? Script(string name)
    {
        foreach (var dir in Roots())
        {
            var p = Path.Combine(dir, name);
            if (File.Exists(p)) return p;
        }
        return null;
    }

    public static string? Python()
    {
        var env = Environment.GetEnvironmentVariable("DRAGONFLY_PYTHON")?.Trim();
        if (!string.IsNullOrEmpty(env) && File.Exists(env)) return env;
        foreach (var dir in Roots())
        {
            foreach (var rel in new[] { ".venv\\Scripts\\python.exe", "venv\\Scripts\\python.exe" })
            {
                var p = Path.GetFullPath(Path.Combine(dir, rel));
                if (File.Exists(p)) return p;
            }
        }
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        if (!string.IsNullOrEmpty(appData))
        {
            var p = Path.Combine(appData, "Dragonfly", "venv", "Scripts", "python.exe");
            if (File.Exists(p)) return p;
        }
        return "python";
    }

    public static string? KokoroDir()
    {
        bool Valid(string? d) => !string.IsNullOrEmpty(d)
            && File.Exists(Path.Combine(d, "kokoro-v1.0.onnx"))
            && File.Exists(Path.Combine(d, "voices-v1.0.bin"));

        var env = Environment.GetEnvironmentVariable("DRAGONFLY_KOKORO_MODELS")?.Trim();
        if (Valid(env)) return env;
        if (Script("piper_worker.py") is { } script)
        {
            var local = Path.Combine(Path.GetDirectoryName(script)!, "kokoro");
            if (Valid(local)) return local;
        }
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        if (!string.IsNullOrEmpty(appData))
        {
            var p = Path.Combine(appData, "Dragonfly", "models", "kokoro");
            if (Valid(p)) return p;
        }
        return null;
    }

    public static IEnumerable<string> PiperModelDirs()
    {
        var env = Environment.GetEnvironmentVariable("DRAGONFLY_PIPER_MODELS")?.Trim();
        if (!string.IsNullOrEmpty(env) && Directory.Exists(env)) yield return env;
        if (Script("piper_worker.py") is { } script)
        {
            var dir = Path.GetDirectoryName(script)!;
            var local = Path.Combine(dir, "piper", "models");
            if (Directory.Exists(local)) yield return local;
        }
        var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        if (!string.IsNullOrEmpty(appData))
        {
            var p = Path.Combine(appData, "Dragonfly", "models", "piper");
            if (Directory.Exists(p)) yield return p;
        }
    }
}

/// Resident offline neural TTS host implementing IOfflineVoiceCatalog (SRP/ISP).
/// Combines Kokoro-82M ONNX (natural EN/FR) and multi-voice Piper ONNX (FA Mana/Ganji/Amir + fallbacks)
/// in a single warm hidden Python worker process.
sealed class PiperVoice : IOfflineVoiceCatalog, IDisposable
{
    static readonly (string Stem, string Label, string Tags)[] KnownPiper =
    [
        ("fa_IR-mana-medium", "Mana (Piper)", "Female · Offline"),
        ("fa_IR-ganji-medium", "Ganji (Piper)", "Male · Offline"),
        ("fa_IR-reza_ibrahim-medium", "Reza (Piper)", "Male · Offline"),
        ("fa_IR-amir-medium", "Amir (Piper)", "Male · Offline"),
        ("fa_IR-gyro-medium", "Gyro (Piper)", "Male · Offline"),
        ("en_US-lessac-high", "Lessac High (Piper)", "Female · Offline"),
        ("en_US-ryan-high", "Ryan High (Piper)", "Male · Offline"),
        ("en_US-lessac-medium", "Lessac (Piper)", "Female · Offline"),
        ("en_US-lessac-low", "Lessac Low (Piper)", "Female · Offline"),
        ("fr_FR-siwis-medium", "Siwis (Piper)", "Female · Offline"),
        ("fr_FR-upmc-medium", "UPMC (Piper)", "Offline"),
        ("fr_FR-siwis-low", "Siwis Low (Piper)", "Female · Offline"),
    ];

    readonly SemaphoreSlim gate = new(1, 1);
    Process? proc;
    StreamWriter? stdin;
    StreamReader? stdout;
    bool disposed;

    public IReadOnlyList<VoiceOption> Voices(string language)
    {
        if (OfflineTools.Script("piper_worker.py") is null) return [];
        var head = VoiceCatalog.Key(language).ToLowerInvariant();
        var list = new List<VoiceOption>();
        var seen = new HashSet<string>(StringComparer.OrdinalIgnoreCase);

        // 1. Kokoro-82M ONNX studio-grade offline voices for English & French
        if (OfflineTools.KokoroDir() is not null)
        {
            if (head == "en")
            {
                list.Add(new(VoiceCatalog.OfflinePrefix + "kokoro:af_heart", "Kokoro · Heart", "Female · US · Offline"));
                list.Add(new(VoiceCatalog.OfflinePrefix + "kokoro:am_michael", "Kokoro · Michael", "Male · US · Offline"));
                list.Add(new(VoiceCatalog.OfflinePrefix + "kokoro:bf_emma", "Kokoro · Emma", "Female · UK · Offline"));
                list.Add(new(VoiceCatalog.OfflinePrefix + "kokoro:bm_george", "Kokoro · George", "Male · UK · Offline"));
            }
            else if (head == "fr")
            {
                list.Add(new(VoiceCatalog.OfflinePrefix + "kokoro:ff_siwis", "Kokoro · Siwis", "Female · Offline"));
            }
        }

        // 2. Installed Piper ONNX models for this language (preferred voices first)
        var installed = new HashSet<string>(StringComparer.OrdinalIgnoreCase);
        foreach (var dir in OfflineTools.PiperModelDirs())
        {
            try
            {
                foreach (var file in Directory.EnumerateFiles(dir, "*.onnx"))
                {
                    var stem = Path.GetFileNameWithoutExtension(file);
                    if (!(stem.StartsWith(head + "_", StringComparison.OrdinalIgnoreCase)
                          || stem.StartsWith(head + "-", StringComparison.OrdinalIgnoreCase))) continue;
                    if (File.Exists(file + ".json") || File.Exists(Path.ChangeExtension(file, ".onnx.json")))
                        installed.Add(stem);
                }
            }
            catch { }
        }
        foreach (var (stem, label, tags) in KnownPiper)
        {
            if (installed.Contains(stem) && seen.Add(stem))
                list.Add(new(VoiceCatalog.OfflinePrefix + "piper:" + stem, label, tags));
        }
        foreach (var stem in installed.Order(StringComparer.OrdinalIgnoreCase))
        {
            if (!seen.Add(stem)) continue;
            var parts = stem.Split('-');
            var nice = parts.Length >= 2 ? char.ToUpperInvariant(parts[1][0]) + parts[1][1..] : stem;
            list.Add(new(VoiceCatalog.OfflinePrefix + "piper:" + stem, $"{nice} (Piper)", "Offline"));
        }
        return list;
    }

    public bool Has(string language) => Voices(language).Count > 0;

    public Task<(byte[] pcm, int rate)?> Speak(string text, string language) => Speak(text, language, null);

    public async Task<(byte[] pcm, int rate)?> Speak(string text, string language, string? voiceId)
    {
        if (disposed || string.IsNullOrWhiteSpace(text) || !Has(language)) return null;
        await gate.WaitAsync();
        try
        {
            if (!await EnsureWorker()) return null;
            var req = new JsonObject
            {
                ["cmd"] = "speak",
                ["text"] = text,
                ["lang"] = VoiceCatalog.Key(language),
            };
            if (!string.IsNullOrWhiteSpace(voiceId)) req["voice"] = voiceId;
            await stdin!.WriteLineAsync(req.ToJsonString());
            await stdin.FlushAsync();
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(30));
            var line = await stdout!.ReadLineAsync(cts.Token);
            if (string.IsNullOrWhiteSpace(line)) { ResetWorker(); return null; }
            var node = JsonNode.Parse(line);
            if (node?["ok"]?.GetValue<bool>() != true)
            {
                Log.Debug($"offline tts: {node?["error"]?.GetValue<string>() ?? "failed"}");
                return null;
            }
            var b64 = node["pcm_b64"]?.GetValue<string>();
            var rate = node["rate"]?.GetValue<int>() ?? 24000;
            if (string.IsNullOrEmpty(b64)) return null;
            return (Convert.FromBase64String(b64), rate);
        }
        catch (Exception e)
        {
            Log.Debug($"offline tts: speak failed {e.GetType().Name}: {e.Message}");
            ResetWorker();
            return null;
        }
        finally { gate.Release(); }
    }

    async Task<bool> EnsureWorker()
    {
        if (proc is { HasExited: false } && stdin is not null && stdout is not null) return true;
        ResetWorker();
        var script = OfflineTools.Script("piper_worker.py");
        var py = OfflineTools.Python();
        if (script is null || py is null) return false;
        try
        {
            var psi = new ProcessStartInfo(py, $"\"{script}\"")
            {
                UseShellExecute = false,
                CreateNoWindow = true,
                RedirectStandardInput = true,
                RedirectStandardOutput = true,
                RedirectStandardError = true,
                StandardInputEncoding = Encoding.UTF8,
                StandardOutputEncoding = Encoding.UTF8,
            };
            proc = Process.Start(psi);
            if (proc is null) return false;
            stdin = proc.StandardInput;
            stdout = proc.StandardOutput;
            using var cts = new CancellationTokenSource(TimeSpan.FromSeconds(15));
            var hello = await stdout.ReadLineAsync(cts.Token);
            if (string.IsNullOrWhiteSpace(hello)) { ResetWorker(); return false; }
            var node = JsonNode.Parse(hello);
            if (node?["ready"]?.GetValue<bool>() != true)
            {
                Log.Debug($"offline tts: worker not ready: {node?["error"]?.GetValue<string>()}");
                ResetWorker();
                return false;
            }
            Log.Debug($"offline tts: worker ready (kokoro={node?["kokoro"]}, langs={node?["langs"]?.ToJsonString()})");
            return true;
        }
        catch (Exception e)
        {
            Log.Debug($"offline tts: start failed {e.GetType().Name}");
            ResetWorker();
            return false;
        }
    }

    void ResetWorker()
    {
        try { if (proc is { HasExited: false }) proc.Kill(entireProcessTree: true); } catch { }
        try { proc?.Dispose(); } catch { }
        proc = null; stdin = null; stdout = null;
    }

    public void Dispose()
    {
        disposed = true;
        ResetWorker();
        gate.Dispose();
    }
}

/// Manages the companion local OpenAI-compatible faster-whisper server on 127.0.0.1:18421
/// whenever `AIProvider.Offline` is active (SRP).
sealed class OfflineServerHost : IDisposable
{
    public const int Port = 18421;
    static readonly Uri HealthUri = new($"http://127.0.0.1:{Port}/health");
    static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(1.5) };
    readonly object gate = new();
    Process? proc;

    public async Task<bool> EnsureRunning()
    {
        if (await Healthy()) return true;
        var script = OfflineTools.Script("offline_server.py");
        var py = OfflineTools.Python();
        if (script is null || py is null)
        {
            Log.Debug("offline server: offline_server.py or python not found");
            return false;
        }
        lock (gate)
        {
            if (proc is not { HasExited: false })
            {
                try
                {
                    proc = Process.Start(new ProcessStartInfo(py, $"\"{script}\" --port {Port}")
                    {
                        UseShellExecute = false,
                        CreateNoWindow = true,
                        RedirectStandardOutput = false,
                        RedirectStandardError = false,
                    });
                    Log.Debug($"offline server: started pid={proc?.Id}");
                }
                catch (Exception e)
                {
                    Log.Debug($"offline server: launch failed {e.GetType().Name}");
                    return false;
                }
            }
        }
        for (int i = 0; i < 32; i++)
        {
            if (await Healthy()) return true;
            await Task.Delay(250);
        }
        Log.Debug("offline server: timed out waiting for /health");
        return false;
    }

    static async Task<bool> Healthy()
    {
        try
        {
            using var res = await Http.GetAsync(HealthUri);
            return res.IsSuccessStatusCode;
        }
        catch { return false; }
    }

    public void Stop()
    {
        lock (gate)
        {
            try { if (proc is { HasExited: false }) proc.Kill(entireProcessTree: true); } catch { }
            try { proc?.Dispose(); } catch { }
            proc = null;
        }
    }

    public void Dispose() => Stop();
}
