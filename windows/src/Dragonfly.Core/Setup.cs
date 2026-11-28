namespace Dragonfly;

/// What a launch of the release exe should do. The downloaded installer is Dragonfly.exe under another name:
/// a copy that isn't the installed one installs itself into the user's folder (no admin), so
/// autostart, the Start menu and updates always point at one place.
public static class SetupPlan
{
    public enum Step
    {
        /// This is the installed copy (or a dev build): start as usual.
        Run,
        /// Nothing installed: ask, then copy in.
        Install,
        /// An older version is installed: offer to replace it.
        Upgrade,
        /// The same or a newer version is installed: open that one instead (never downgrade).
        Open,
    }

    public static Step Decide(bool dev, string running, string installed, string? installedVersion, string version)
    {
        if (dev || Same(running, installed)) return Step.Run;
        if (installedVersion is null) return Step.Install;
        return UpdateChecker.IsNewer(version, installedVersion) ? Step.Upgrade : Step.Open;
    }

    /// Windows paths: case-insensitive, `..` and `/` resolved.
    public static bool Same(string a, string b)
    {
        try { return string.Equals(Path.GetFullPath(a).TrimEnd('\\', '/'), Path.GetFullPath(b).TrimEnd('\\', '/'), StringComparison.OrdinalIgnoreCase); }
        catch { return false; }
    }

    /// Start menu shortcut and Settings › Apps display name.
    public static string ShortcutName(string language) => "Dragonfly";
    public static readonly string[] ShortcutNames = ["Dragonfly"];
    public const string DisplayName = "Dragonfly";
}
