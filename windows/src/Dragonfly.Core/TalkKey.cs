namespace Dragonfly;

/// The key held to talk (Interpretation). Many laptop and compact keyboards have no right Ctrl, so it can
/// be changed in Settings › Interpretation. Settings keep a stable name, not a virtual-key code or a label.
public static class TalkKey
{
    public const string Default = "rcontrol";

    /// One key that can be the talk key. `Label` is the English localization key (or a key name that
    /// reads the same in every language); `Modifier` keys are passed on to other apps and only count
    /// when held alone, the others are kept from them while they are the talk key (Caps Lock would
    /// switch case, the menu key open a menu, Insert switch overtype).
    public sealed record Key(string Name, int Vk, string Label, bool Modifier);

    public static readonly IReadOnlyList<Key> All =
    [
        new("rcontrol", 0xA3, "Right Ctrl", true),
        new("lcontrol", 0xA2, "Left Ctrl", true),
        new("rshift", 0xA1, "Right Shift", true),
        new("lshift", 0xA0, "Left Shift", true),
        new("capslock", 0x14, "Caps Lock", false),
        new("insert", 0x2D, "Insert", false),
        new("pause", 0x13, "Pause", false),
        new("scrolllock", 0x91, "Scroll Lock", false),
        new("apps", 0x5D, "Menu key", false),
        .. Enumerable.Range(1, 24).Select(n => new Key($"f{n}", 0x6F + n, $"F{n}", false)),
    ];

    /// The saved name's key; an unknown or empty one is right Ctrl.
    public static Key Named(string? name) => All.FirstOrDefault(k => k.Name == name) ?? All[0];

    public static Key? FromVk(int vk) => All.FirstOrDefault(k => k.Vk == vk);

    /// What pressing `vk` while choosing a talk key does: the key, or why it can't be one (an English
    /// localization key). Esc is handled before this (it cancels).
    public static (Key? Key, string? Refused) Choose(int vk) => vk switch
    {
        0x5B or 0x5C => (null, "The Windows key opens Start. Try another."),
        // Alt: released alone it opens the window's menu, and right Alt is AltGr on many layouts.
        0x12 or 0xA4 or 0xA5 => (null, "Releasing Alt opens the window's menu. Try another."),
        // VK_CONTROL / VK_SHIFT without a side: what an injected or remapped key may report.
        0x11 => (Named("rcontrol"), null),
        0x10 => (Named("rshift"), null),
        _ => FromVk(vk) is { } k ? (k, null) : (null, "That key is used for typing. Try one you rarely use."),
    };

    /// The grey line under Hold to talk for a key that is also used for other things, else null.
    public static string? Note(Key key) => key.Name switch
    {
        "lcontrol" => "Only when held alone — shortcuts like Ctrl C won't start speaking",
        "lshift" or "rshift" => "Only when held alone — Shift while typing won't start speaking",
        "capslock" => "Won't toggle Caps Lock while held to talk",
        _ => null,
    };
}
