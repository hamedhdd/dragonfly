using System.Diagnostics;
using System.Runtime.InteropServices;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;
using System.Windows.Media;
using static Dragonfly.Strings;

namespace Dragonfly.App;

/// Folder export (FolderExport.cs): the folder as Explorer names it, the choice of folder, and the
/// record's line under its title. As the Mac's FolderExportViews.swift.
static class FolderExportUi
{
    [StructLayout(LayoutKind.Sequential, CharSet = CharSet.Unicode)]
    struct FileInfo
    {
        public IntPtr Icon; public int IconIndex; public uint Attributes;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 260)] public string DisplayName;
        [MarshalAs(UnmanagedType.ByValTStr, SizeConst = 80)] public string TypeName;
    }
    [DllImport("shell32.dll", CharSet = CharSet.Unicode)] static extern IntPtr SHGetFileInfo(string path, uint attributes, ref FileInfo info, uint size, uint flags);
    const uint DisplayNameFlag = 0x200;

    /// Explorer's name for a folder ("" for Documents, "Windows (C:)" for a drive); null when it
    /// isn't there.
    static string? ShellName(string path)
    {
        var info = new FileInfo();
        return SHGetFileInfo(path, 0, ref info, (uint)Marshal.SizeOf<FileInfo>(), DisplayNameFlag) != IntPtr.Zero && info.DisplayName is { Length: > 0 } n ? n : null;
    }

    /// " › Dragonfly".
    public static string ShortPath(string folder) => FolderExportFormat.ShortPath(folder, ShellName);

    /// Not SettingsWindow.OpenFolder: that makes the folder, and on a drive that's gone it would throw.
    public static void Open(string folder)
    {
        if (!Directory.Exists(folder)) return;
        Process.Start(new ProcessStartInfo("explorer.exe", $"\"{folder}\"") { UseShellExecute = true });
    }

    public static void Reveal(string file)
    {
        if (File.Exists(file)) Process.Start(new ProcessStartInfo("explorer.exe", $"/select,\"{file}\"") { UseShellExecute = true });
        else if (Path.GetDirectoryName(file) is { } dir) Open(dir);
    }

    /// Windows Security › , where controlled folder access lets an app through.
    public static void OpenSecurity()
    {
        try { Process.Start(new ProcessStartInfo("windowsdefender://ransomwareprotection") { UseShellExecute = true }); }
        catch (Exception e) { Log.Debug($"folder export: security page not opened {e.GetType().Name}"); }
    }

    /// Save where: an Obsidian vault first (a new Dragonfly folder in it), then  › Dragonfly, or any folder.
    public static string? Choose(Window? owner, string? current)
    {
        var options = new List<(string Title, string? Detail, string? Path)>();
        foreach (var v in FolderExportFormat.ObsidianVaults().Take(3))
            options.Add((LF("Obsidian vault “%@”", FolderExportFormat.LastName(v)), L("A new Dragonfly folder inside it"), Path.Combine(v, "Dragonfly")));
        var documents = FolderExportFormat.DocumentsFolder;
        options.Add((ShortPath(documents), null, documents));
        options.Add((L("Another folder…"), null, null));
        if (Dialogs.Pick(owner, L("Save where"), options.Select(o => (o.Title, o.Detail)).ToList(), L("Save here")) is not { } i) return null;
        if (options[i].Path is { } chosen) return chosen;
        var dialog = new Microsoft.Win32.OpenFolderDialog { Title = L("After each meeting, notes and transcript are saved here as Markdown") };
        var start = current is not null && Directory.Exists(current) ? current : Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        if (Directory.Exists(start)) dialog.InitialDirectory = start;
        return dialog.ShowDialog(owner) == true ? dialog.FolderName : null;
    }

    /// The record's line under its title: where its file is, or why it isn't there yet. Null when
    /// there is nothing to say.
    public static FrameworkElement? Line(Controller app, Session s)
    {
        var ex = app.FolderExport;
        if (!ex.On || ex.Folder is not { } folder || !ex.Ready(s)) return null;
        var pending = ex.IsPending(s.Id);
        FrameworkElement Grey(string text) => Ui.Text(text, 12, Palette.Tertiary, wrap: false);
        FrameworkElement line;
        if (ex.FileFor(s.Id) is { } file && !pending)
            line = Ui.Row(4, Grey(LF("Saved to %@ ·", ShortPath(folder))), Ui.LinkText(L("Show in File Explorer"), () => Reveal(file), 12));
        else if (pending && ex.Trouble is not null)
            line = Ui.Row(4, Grey(L("Not saved to the folder ·")), Ui.LinkText(L("Settings"), app.ShowFolderSettings, 12));
        else if (pending)
            line = Grey(LF("Saves to %@ once the notes are ready", ShortPath(folder)));
        else return null;
        line.Margin = new Thickness(0, 8, 0, 0);
        return line;
    }

    /// What the line shows, for MainWindow's PageKey.
    public static string Key(Controller app, string id) =>
        $"{app.FolderExport.On}|{app.FolderExport.FileFor(id)}|{app.FolderExport.IsPending(id)}|{app.FolderExport.Trouble?.Kind}";
}

/// Settings › Privacy & startup › After the meeting (the Mac has it in General, under the records' location, which on
/// Windows is this page).
sealed partial class SettingsWindow
{
    IEnumerable<FrameworkElement> ExportCards()
    {
        var ex = app.FolderExport;
        yield return Label(L("After the meeting"));
        var cards = new List<FrameworkElement>
        {
            Card(null, L("Save to folder"), L("Notes and transcript as Markdown; wherever the folder syncs, they go too"), Ui.Switch(ex.On, ToggleExport, L("Save to folder"))),
        };
        if (ex.On && ex.Folder is { } folder)
        {
            var shortPath = FolderExportUi.ShortPath(folder);
            if (ex.Checking) cards.Add(Card(null, LF("Checking Dragonfly can write to %@…", shortPath), null, new Border()));
            else if (ex.Trouble is { } problem) cards.Add(ProblemRow(problem, folder, shortPath));
            // Ui.Row spaces only the children it is given.
            var place = new List<UIElement>();
            if (FolderExportFormat.Vault(folder) is not null) place.Add(Ui.Badge(L("Obsidian vault")));
            place.Add(Ui.Button(L("Open"), () => FolderExportUi.Open(folder), height: 32));
            place.Add(Ui.Button(L("Change…"), ChooseExportFolder, height: 32));
            cards.Add(Card(null, L("Location"), shortPath, Ui.Row(8, [.. place])));
            var left = ex.Unwritten.Count;
            if (left > 0) cards.Add(Card(null, L("Earlier meetings"), LF("%lld not saved yet", left), Ui.Button(L("Save them too"), ex.WriteAll, height: 32)));
        }
        yield return Group([.. cards]);
        if (ex.On && ex.State.LastFile is { } name && ex.State.LastAt is { } at)
        {
            var local = at.ToLocalTime();
            var last = Ui.Text(LF("Last saved %@ · %@", local.ToString(L("MMM d HH:mm"), Strings.Culture), name), 12, Palette.Tertiary, wrap: false);
            last.TextTrimming = TextTrimming.CharacterEllipsis;
            // Section sets each part's margin: the indent goes on a wrapper.
            yield return new Border { Padding = new Thickness(6, 0, 0, 0), Child = last };
        }
    }

    /// Access denied looks the same whoever said no; inside the folders controlled folder access
    /// protects, Windows Security is the likely fix.
    FrameworkElement ProblemRow(FolderExporter.Problem problem, string folder, string shortPath)
    {
        var waiting = app.FolderExport.State.Pending.Count;
        var shielded = FolderExportFormat.Protected(folder);
        var (title, detail) = problem.Kind switch
        {
            FolderExporter.Kind.Denied => (LF("Not allowed to write to %@", shortPath),
                waiting > 0 ? LF("%lld meetings not saved; they save once allowed", waiting)
                : shielded ? L("Allow Dragonfly in Windows Security, or pick another folder") : L("Pick another folder, or allow writing in its Properties")),
            FolderExporter.Kind.Missing => (LF("Can't find %@", shortPath), L("Saves once it's back, or pick another folder")),
            _ => (L("Not saved"), problem.Message ?? ""),
        };
        var text = Ui.Stack(2, Ui.Text(title, 13, Palette.Ink, FontWeights.SemiBold), Ui.Helper(detail));
        var dock = new DockPanel();
        if (problem.Kind == FolderExporter.Kind.Denied && shielded)
        {
            var open = Ui.Button(L("Open Windows Security"), FolderExportUi.OpenSecurity, height: 32);
            open.Margin = new Thickness(12, 0, 0, 0);
            open.VerticalAlignment = VerticalAlignment.Center;
            DockPanel.SetDock(open, Dock.Right);
            dock.Children.Add(open);
        }
        dock.Children.Add(text);
        return new Border
        {
            Background = problem.Kind == FolderExporter.Kind.Denied ? Palette.AccentPale : Palette.Mica,
            CornerRadius = new CornerRadius(9), Padding = new Thickness(12, 10, 12, 10), Margin = new Thickness(0, 8, 0, 8), Child = dock,
        };
    }

    void ToggleExport(bool on)
    {
        var ex = app.FolderExport;
        if (!on) ex.TurnOff();
        else if (ex.Folder is { } folder) ex.Choose(folder);
        else ChooseExportFolder();
        Render();
    }

    void ChooseExportFolder()
    {
        if (FolderExportUi.Choose(this, app.FolderExport.Folder) is { } folder) app.FolderExport.Choose(folder);
        Render();
    }

    /// The exporter's state changed: only Privacy & startup shows it.
    public void ExportChanged() { if (current == "privacy") Render(); }
}
