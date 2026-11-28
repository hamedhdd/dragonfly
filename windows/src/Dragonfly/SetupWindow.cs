using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using System.Windows.Shapes;
using System.Windows.Threading;
using static Dragonfly.Strings;

namespace Dragonfly.App;

/// Install, upgrade and uninstall (Install.cs does the work), in onboarding's look: the logo, a big
/// heading with one grey line, one white card, the action bottom right. Installing has one button
/// and two ticks; once done the installed copy opens onboarding, so there's no "finished" page.
sealed class SetupWindow : Window
{
    public enum Mode { Install, Upgrade, Uninstall }
    enum Phase { Ask, Working, Failed, Done }

    readonly Mode mode;
    readonly string? from;
    Phase phase;
    int done;
    string? error;
    bool startMenu = true, autoStart = true, keepRecords = true;
    /// The running Dragonfly is listening: an upgrade waits, an uninstall says it ends the meeting.
    bool busy;
    readonly ContentControl body = new();
    readonly DispatcherTimer poll = new() { Interval = TimeSpan.FromSeconds(2) };

    /// Runs the window as the whole process (no tray, no engines) and returns the exit code.
    public static int Run(Mode mode)
    {
        var app = new Application { ShutdownMode = ShutdownMode.OnMainWindowClose };
#pragma warning disable WPF0001
        app.ThemeMode = ThemeMode.Light;
#pragma warning restore WPF0001
        app.DispatcherUnhandledException += (_, e) => { Log.Debug($"setup: unhandled {e.Exception.GetType().Name}: {e.Exception.Message}"); e.Handled = true; };
        // An upgrade or uninstall speaks the language the user picked; a first install the system's.
        var ui = AppSettings.Load().UiLanguage;
        Strings.Load(Bundled.Strings, ui == "system" ? null : ui);
        Log.Debug($"setup: {mode} {Controller.Version} from {Environment.ProcessPath}");
        return app.Run(new SetupWindow(mode, Install.InstalledVersion()));
    }

    SetupWindow(Mode mode, string? from)
    {
        this.mode = mode;
        this.from = from;
        Title = mode == Mode.Uninstall ? L("Uninstall Dragonfly") : L("Install Dragonfly");
        Width = mode == Mode.Uninstall ? 520 : 600; SizeToContent = SizeToContent.Height; ResizeMode = ResizeMode.CanMinimize;
        Background = Palette.Page; FontFamily = Palette.Font; Icon = AppIcon.Image;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        Content = Ui.Frameless(this, body, resizable: false, captionHeight: 24, close: () => { if (phase != Phase.Working) Close(); });
        poll.Tick += (_, _) => Poll();
        Loaded += (_, _) => { Poll(); poll.Start(); };
        Closed += (_, _) => { poll.Stop(); if (mode == Mode.Uninstall && phase == Phase.Done) Install.RemoveFolderLater(); };
        Render();
    }

    void Poll()
    {
        if (phase != Phase.Ask || mode == Mode.Install) return;
        var now = Install.Listening() == true;
        if (now != busy) { busy = now; Render(); }
    }

    void Render() => body.Content = mode == Mode.Uninstall ? UninstallPage() : InstallPage();

    FrameworkElement InstallPage()
    {
        var upgrade = mode == Mode.Upgrade;
        if (phase is Phase.Working)
            return Page(upgrade ? L("Updating…") : L("Installing…"), L("Almost done."), Card(Progress()), null);
        if (phase is Phase.Failed)
            return Page(upgrade ? L("The update didn't finish") : L("Dragonfly wasn't installed"), L("Nothing was changed. You can try again."),
                Ui.InfoBar(Ui.Severity.Error, null, error ?? ""), Footer(null, Ui.Button(L("Try Again"), Start, Ui.Kind.Primary, height: 44)));
        if (upgrade)
        {
            var later = Ui.Button(L("Not now"), Close, height: 44);
            var go = Ui.Button(busy ? L("Update after the meeting") : L("Update"), Start, Ui.Kind.Primary, height: 44);
            go.IsEnabled = !busy;
            return Page(L("Update Dragonfly"), LF("From %@ to %@. Your meetings, settings and API key stay as they are.", from ?? "", Controller.Version), null,
                Footer(Ui.Text(busy ? L("Dragonfly is listening: update once this meeting ends") : L("Dragonfly quits, updates and opens again"), 13, Palette.Secondary), later, go));
        }
        var autoStartHelp = Ui.Helper(L("So it's there before your meetings"));
        autoStartHelp.Margin = new Thickness(28, 4, 0, 0);
        var where = Ui.Text(LF("Installs in %@", Install.Folder), 13, Palette.Secondary, wrap: false);
        where.TextTrimming = TextTrimming.CharacterEllipsis; where.ToolTip = Install.Folder;
        return Page(L("Install Dragonfly on this PC"), L("Then find it in the Start menu and at the right of the taskbar. No admin rights needed."),
            Card(Ui.Stack(16, Ui.Check(L("Add Dragonfly to the Start menu"), startMenu, v => startMenu = v),
                Ui.Stack(0, Ui.Check(L("Start Dragonfly when I sign in"), autoStart, v => autoStart = v), autoStartHelp))),
            Footer(Ui.Row(8, Ui.Icon(Icons.Lock, 14, Palette.Secondary), where), Ui.Button(L("Install"), Start, Ui.Kind.Primary, height: 44)));
    }

    FrameworkElement UninstallPage()
    {
        if (phase is Phase.Done)
            return Page(L("Dragonfly is uninstalled"), keepRecords ? LF("Your meetings are still in %@.", Paths.Root) : L("Your meetings and settings were deleted too."), null,
                Footer(null, Ui.Button(L("Got it"), Close, Ui.Kind.Primary, height: 44)), logo: true);
        if (phase is Phase.Working) return Page(L("Uninstalling…"), L("Almost done."), null, null);
        int count = 0;
        try { if (Directory.Exists(Paths.Sessions)) count = Directory.GetDirectories(Paths.Sessions).Length; } catch { }
        var keepHelp = Ui.Helper(L("They come back if you install Dragonfly again, and the Mac app reads them too"));
        keepHelp.Margin = new Thickness(28, 4, 0, 0);
        var card = Card(Ui.Stack(0, Ui.Check(LF("Keep my meetings (%@)", count), keepRecords, v => keepRecords = v), keepHelp));
        var cancel = Ui.Button(L("Cancel"), Close, height: 44);
        var go = Ui.Button(busy ? L("End meeting and uninstall") : L("Uninstall"), Start, Ui.Kind.Danger, height: 44);
        return Page(L("Uninstall Dragonfly?"), L("The Start menu entry, starting at login and Dragonfly itself are removed."),
            phase is Phase.Failed ? Ui.Stack(12, Ui.InfoBar(Ui.Severity.Error, null, error ?? ""), card) : card,
            Footer(busy ? Ui.Text(L("Dragonfly is listening: this meeting is saved first"), 13, Palette.Secondary) : null, cancel, go), logo: false);
    }

    void Start()
    {
        phase = Phase.Working; done = 0; error = null;
        Render();
        var choices = mode == Mode.Install ? (startMenu, autoStart) : ((bool, bool)?)null;
        var keep = keepRecords;
        Task.Run(() =>
        {
            if (mode == Mode.Uninstall) Install.Uninstall(keep);
            else Install.Run(choices, n => Dispatcher.BeginInvoke(() => { done = n; Render(); }));
        }).ContinueWith(t => Dispatcher.BeginInvoke(async () =>
        {
            if (t.Exception?.InnerException is { } e)
            {
                Log.Debug($"setup: failed {e.GetType().Name}: {e.Message}");
                error = Reason(e);
                phase = Phase.Failed;
                Render();
                return;
            }
            if (mode == Mode.Uninstall) { phase = Phase.Done; Render(); return; }
            // Let the last tick show, then the installed copy takes over (onboarding, or a toast).
            await Task.Delay(500);
            Install.Launch(mode == Mode.Install ? "--installed" : "--updated");
            Close();
        }));
    }

    static string Reason(Exception e) => e switch
    {
        IOException io when (io.HResult & 0xFFFF) is 112 or 39 => L("The disk is full. Free some space and try again."),
        UnauthorizedAccessException or IOException => L("A file is in use or was blocked by antivirus. Try again in a moment."),
        _ => e.Message,
    };

    FrameworkElement Progress()
    {
        string[] steps = [L("Copy Dragonfly"), L("Add it to the Start menu"), L("Add it to Settings › Apps, to uninstall from there")];
        var bar = new Grid { Height = 4, Margin = new Thickness(0, 0, 0, 18) };
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(Math.Max(done, 0.15), GridUnitType.Star) });
        bar.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(steps.Length - Math.Min(done, steps.Length), GridUnitType.Star) });
        var track = new Border { Background = Palette.Line, CornerRadius = new CornerRadius(2) };
        Grid.SetColumnSpan(track, 2);
        bar.Children.Add(track);
        bar.Children.Add(new Border { Background = Palette.Ink, CornerRadius = new CornerRadius(2) });
        var list = new StackPanel();
        list.Children.Add(bar);
        for (int i = 0; i < steps.Length; i++)
        {
            FrameworkElement lead = i < done ? Ui.Icon(Icons.Check, 14, Palette.Success, stroke: 1.8)
                : new Ellipse { Width = 8, Height = 8, Fill = i == done ? Palette.Ink : Palette.Line, Margin = new Thickness(3), VerticalAlignment = VerticalAlignment.Center };
            var row = Ui.Row(10, lead, Ui.Text(steps[i], 14, i <= done ? Palette.Ink : Palette.Secondary, wrap: false));
            row.Margin = new Thickness(0, i == 0 ? 0 : 10, 0, 0);
            list.Children.Add(row);
        }
        return list;
    }

    static Border Card(UIElement child) => new()
    {
        Background = Brushes.White, CornerRadius = new CornerRadius(18), Padding = new Thickness(22, 20, 22, 20), Child = child,
    };

    static FrameworkElement Footer(UIElement? left, params Button[] buttons)
    {
        var right = new StackPanel { Orientation = Orientation.Horizontal, HorizontalAlignment = HorizontalAlignment.Right };
        foreach (var b in buttons) { b.MinWidth = 96; b.Margin = new Thickness(8, 0, 0, 0); right.Children.Add(b); }
        var dock = new DockPanel { LastChildFill = true };
        DockPanel.SetDock(right, Dock.Right);
        dock.Children.Add(right);
        if (left is FrameworkElement l) { l.VerticalAlignment = VerticalAlignment.Center; l.Margin = new Thickness(0, 0, 16, 0); dock.Children.Add(l); }
        return dock;
    }

    static FrameworkElement Page(string title, string text, UIElement? card, FrameworkElement? footer, bool logo = true)
    {
        var s = new StackPanel { Margin = new Thickness(40, 36, 40, 32) };
        if (logo) { var icon = AppIcon.Small(48); icon.HorizontalAlignment = HorizontalAlignment.Left; icon.Margin = new Thickness(0, 0, 0, 18); s.Children.Add(icon); }
        s.Children.Add(Ui.Text(title, 26, Palette.Ink, FontWeights.Bold));
        var p = Ui.Text(text, 14, Palette.Secondary);
        p.Margin = new Thickness(0, 8, 0, 0); p.LineHeight = 22;
        s.Children.Add(p);
        if (card is FrameworkElement c) { c.Margin = new Thickness(0, 22, 0, 0); s.Children.Add(c); }
        if (footer is not null) { footer.Margin = new Thickness(0, 26, 0, 0); s.Children.Add(footer); }
        return s;
    }
}
