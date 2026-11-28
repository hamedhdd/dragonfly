using System.Text;
using System.Globalization;

namespace Dragonfly;

/// Where Dragonfly keeps its files: %APPDATA%\Dragonfly (release) or "Dragonfly Dev" (dev builds, so a
/// dev build never touches real records). Tests and the CLI point it elsewhere with DRAGONFLY_HOME.
public static class Paths
{
    public static bool Dev { get; set; } = Environment.GetEnvironmentVariable("DRAGONFLY_DEV") == "1";

    public static string Root
    {
        get
        {
            var home = Environment.GetEnvironmentVariable("DRAGONFLY_HOME");
            if (!string.IsNullOrEmpty(home)) return home;
            var appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
            return Path.Combine(appData, Dev ? "Dragonfly Dev" : "Dragonfly");
        }
    }

    public static string Sessions => Path.Combine(Root, "Sessions");
    public static string Settings => Path.Combine(Root, "settings.json");
    /// One key file per AI service (`ai-key-<service>`).
    public static string KeyFile(string service = "gemini") => Path.Combine(Root, "ai-key-" + service);
    public static string Log => Path.Combine(Path.GetTempPath(), Dev ? "dragonfly-dev-debug.log" : "dragonfly-debug.log");
}

/// The debug log (`%TEMP%\dragonfly-dev-debug.log`): timings and states, never meeting text or the key.
public static class Log
{
    static readonly object Gate = new();
    public static bool Echo { get; set; }

    public static void Debug(string message)
    {
        var line = $"{DateTime.Now:HH:mm:ss.fff} {message}";
        lock (Gate)
        {
            try { File.AppendAllText(Paths.Log, line + Environment.NewLine); } catch { }
            if (Echo) Console.Error.WriteLine(line);
        }
    }
}

public sealed record Lang(string Name, string Code);

/// The languages the Mac app offers (Languages.swift), as translation codes.
public static class Languages
{
    public static readonly Lang[] Sources =
    [
        new("English", "en"), new("فارسی", "fa"), new("Français", "fr"),
        new("Japanese", "ja"), new("Chinese", "zh-CN"), new("Korean", "ko"),
        new("Español", "es"), new("Deutsch", "de"), new("Português", "pt"),
    ];

    public static readonly Lang[] Targets =
    [
        new("English", "en"), new("فارسی", "fa"), new("Français", "fr"),
        new("Chinese (Simplified)", "zh-CN"), new("Chinese (Traditional)", "zh-TW"), new("Japanese", "ja"),
        new("Korean", "ko"), new("Español", "es"), new("Deutsch", "de"), new("Português", "pt"),
    ];

    /// "Simplified Chinese", "Persian", "Japanese": the names prompts use.
    public static string EnglishName(string code) => code switch
    {
        "zh-CN" => "Simplified Chinese",
        "zh-TW" => "Traditional Chinese",
        "fa" => "Persian",
        _ => TryCulture(code)?.EnglishName ?? code,
    };

    static CultureInfo? TryCulture(string code)
    {
        try { return CultureInfo.GetCultureInfo(code); } catch { return null; }
    }

    /// A system UI language ("zh-Hans-CN", "zh-TW", "en-US", "fa-IR", "fr-FR") as a translation code.
    public static string FromSystem(string name)
    {
        var parts = name.Split('-');
        if (parts[0] != "zh") return parts[0];
        return parts.Contains("Hant") || parts.Contains("TW") || parts.Contains("HK") || parts.Contains("MO") ? "zh-TW" : "zh-CN";
    }

    /// Normalizes what the hear model says the language is ("zh", "zh-Hans", "cmn", "fas", "per", "farsi") to a source code.
    public static string Normalize(string? reported, string fallback)
    {
        if (string.IsNullOrWhiteSpace(reported)) return fallback;
        var r = reported.Trim().Trim('.', '`', '"');
        var head = r.Split('-', '_')[0].ToLowerInvariant();
        if (head is "zh" or "cmn" or "yue")
            return r.Contains("TW", StringComparison.OrdinalIgnoreCase) || r.Contains("Hant", StringComparison.OrdinalIgnoreCase) ? "zh-TW" : "zh-CN";
        if (head is "fa" or "fas" or "per" or "persian" or "farsi")
            return "fa";
        if (head is "fr" or "fra" or "fre" or "french")
            return "fr";
        return head.Length is 2 or 3 ? head : fallback;
    }

    static bool IsCjk(Rune r) => r.Value is >= 0x3040 and <= 0x9FFF or >= 0xAC00 and <= 0xD7AF;
    static bool IsRtlRune(Rune r) => r.Value is >= 0x0590 and <= 0x06FF or >= 0x0750 and <= 0x077F or >= 0x08A0 and <= 0x08FF or >= 0xFB50 and <= 0xFDFF or >= 0xFE70 and <= 0xFEFF;

    /// True for right-to-left language codes (Persian, Arabic, Hebrew, Urdu).
    public static bool IsRtlLanguage(string? code)
    {
        if (string.IsNullOrWhiteSpace(code)) return false;
        var head = code.Split('-', '_')[0].ToLowerInvariant();
        return head is "fa" or "ar" or "he" or "iw" or "ur";
    }

    /// True when `text` should render right-to-left (Persian/Arabic/Hebrew script leads or dominates).
    public static bool IsRtlText(string? text)
    {
        if (string.IsNullOrEmpty(text)) return false;
        int letters = 0, rtl = 0;
        bool? firstRtl = null;
        foreach (var r in text.EnumerateRunes())
        {
            if (!Rune.IsLetter(r)) continue;
            letters++;
            bool isRtl = IsRtlRune(r);
            firstRtl ??= isRtl;
            if (isRtl) rtl++;
        }
        return rtl > 0 && (firstRtl == true || rtl * 2 >= letters);
    }

    /// Whether text is in the target's script: CJK targets need CJK, Persian needs Arabic/Persian script,
    /// and Latin targets must not be mostly CJK or Arabic/Persian.
    public static bool InScript(string text, string target)
    {
        int letters = 0, cjk = 0, rtl = 0;
        foreach (var r in text.EnumerateRunes())
        {
            if (!Rune.IsLetter(r)) continue;
            letters++;
            if (IsCjk(r)) cjk++;
            else if (IsRtlRune(r)) rtl++;
        }
        if (letters == 0) return true;
        if (IsRtlLanguage(target)) return rtl > 0;
        bool wantsCjk = target.StartsWith("zh") || target.StartsWith("ja") || target.StartsWith("ko");
        return wantsCjk ? cjk > 0 : cjk * 2 <= letters && rtl * 2 <= letters;
    }

    /// Notes' check: CJK and Persian languages need a fair share of their own script (names/acronyms stay Latin).
    public static bool WrittenIn(string text, string englishLanguage)
    {
        int letters = 0, cjk = 0, rtl = 0;
        foreach (var r in text.EnumerateRunes())
        {
            if (!Rune.IsLetter(r)) continue;
            letters++;
            if (IsCjk(r)) cjk++;
            else if (IsRtlRune(r)) rtl++;
        }
        if (letters == 0) return true;
        if (englishLanguage.Contains("Persian", StringComparison.OrdinalIgnoreCase) || englishLanguage.Contains("Farsi", StringComparison.OrdinalIgnoreCase) || englishLanguage.Contains("Arabic", StringComparison.OrdinalIgnoreCase))
            return rtl * 5 >= letters;
        bool wantsCjk = englishLanguage.Contains("Chinese") || englishLanguage.Contains("Japanese") || englishLanguage.Contains("Korean");
        return wantsCjk ? cjk * 5 >= letters : cjk * 2 < letters && rtl * 2 < letters;
    }

    public static string Clock(double t)
    {
        int s = (int)Math.Max(0, t);
        return s >= 3600 ? $"{s / 3600}:{s / 60 % 60:00}:{s % 60:00}" : $"{s / 60:00}:{s % 60:00}";
    }
}
