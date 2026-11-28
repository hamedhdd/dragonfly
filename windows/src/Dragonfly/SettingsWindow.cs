using System.Diagnostics;
using System.Windows;
using System.Windows.Controls;
using System.Windows.Media;
using static Dragonfly.Strings;

namespace Dragonfly.App;

/// Settings, as the Mac's settings window with no title bar: the categories as plain words on the left,
/// the chosen one on a white pill, and its page on the right under a big title, the settings in
/// white cards on the grey ground with each control at the right.
sealed partial class SettingsWindow : Window
{
    readonly Controller app;
    readonly ScrollViewer scroll = new() { VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(40, 44, 40, 40) };
    readonly StackPanel nav = new() { Margin = new Thickness(12, 52, 12, 12) };
    readonly Dictionary<string, FrameworkElement> sections = [];
    readonly PasswordBox keyBox = new();
    bool editingKey;
    // A custom service's notes key (Separate notes server), typed until Save & Check; Change shows the field again.
    readonly PasswordBox notesKeyBox = new();
    bool editingNotesKey;
    string current = "ai";
    // AI Service: Choose models unfolded, and a model being typed by hand ("hear", "text", "voice").
    bool modelsOpen;
    string? typing;
    // A custom service's address and models as typed, kept across re-renders until Save & Check.
    readonly Dictionary<string, TextBox> customFields = [];
    // Other (OpenAI-compatible): the per-use rows unfolded ("text", "voice", "hear"); null until the page first shows.
    HashSet<string>? open;
    /// A pasted key that belongs elsewhere: what it is, and (another service's key) where it fits.
    (string Text, string? Service, string Key)? keyHint;

    public SettingsWindow(Controller app)
    {
        this.app = app;
        Title = L("Settings") + " · " + L("Dragonfly");
        Width = 1000; Height = Math.Min(780, SystemParameters.WorkArea.Height - 24); MinWidth = 760; MinHeight = 480;
        Background = Palette.Page; FontFamily = Palette.Font; Icon = AppIcon.Image;
        WindowStartupLocation = WindowStartupLocation.CenterScreen;
        System.Windows.Automation.AutomationProperties.SetName(keyBox, L("API key"));
        keyBox.PasswordChanged += (_, _) => KeyPlaceholder();
        System.Windows.Automation.AutomationProperties.SetName(notesKeyBox, L("Notes") + " key");
        notesKeyBox.PasswordChanged += (_, _) => { if (notesKeyPlaceholder is { } h) h.Visibility = notesKeyBox.Password.Length == 0 ? Visibility.Visible : Visibility.Collapsed; };
        var grid = new Grid();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(200) });
        grid.ColumnDefinitions.Add(new ColumnDefinition());
        Grid.SetColumn(scroll, 1);
        grid.Children.Add(nav); grid.Children.Add(scroll);
        Content = Ui.Frameless(this, grid);
        scroll.ScrollChanged += (_, e) => { if (e.ViewportWidthChange != 0 && scroll.Content is FrameworkElement p) p.Width = PageWidth(); };
        app.AI.Changed += OnAIChanged;
        Closed += (_, _) => app.AI.Changed -= OnAIChanged;
        // While a talk key is being chosen no key reaches any app: leaving the window ends it.
        Deactivated += (_, _) => StopChoosingKey();
        Closed += (_, _) => { if (choosingKey) app.StopChoosingTalkKey(); };
        Render();
    }

    void OnAIChanged() => Dispatcher.BeginInvoke(Render);

    void Render()
    {
        var offset = scroll.VerticalOffset;
        sections.Clear();
        var page = new StackPanel { Width = PageWidth(), HorizontalAlignment = HorizontalAlignment.Left };
        Section(page, "ai", L("AI Service"), AICards().ToArray());
        Section(page, "lang", L("Language"), Group(
            Card(Icons.Globe, L("Translate to"), null, Ui.Choice(Ui.TargetOptions(), app.Settings.Target, app.SetTarget)),
            Card(null, L("Notes language"), null, Ui.Choice([("system", L("Same as subtitles")), .. Languages.Targets.Select(t => (t.Code, t.Name))], app.Settings.NotesLanguage, v => { app.Settings.NotesLanguage = v; Save(); })),
            Card(null, L("App language"), L("Takes effect after you restart Dragonfly"), Ui.Choice([("system", L("Follow system")), ("en", "English"), ("fa", "فارسی"), ("fr", "Français")], app.Settings.UiLanguage, v => { app.Settings.UiLanguage = v; Save(); }))));
        if (current == "words") Section(page, "words", L("Word list"), WordCards());
        var size = new Slider { Minimum = 18, Maximum = 32, Value = app.Settings.SubtitleSize, Width = 200, IsSnapToTickEnabled = true, TickFrequency = 1, VerticalAlignment = VerticalAlignment.Center };
        System.Windows.Automation.AutomationProperties.SetName(size, L("Subtitle text size"));
        size.ValueChanged += (_, e) => { app.Settings.SubtitleSize = (int)e.NewValue; Save(); };
        Section(page, "listen", L("While listening"), Group(
            Card(Icons.Subtitles, L("While listening, show"), null, Ui.Segmented([("notes", L("Notes")), ("subtitles", L("Subtitle bar"))], app.Settings.View, app.SetView)),
            Card(null, L("Subtitle text size"), null, size),
            Card(Icons.Keyboard, L("Start or stop listening"), app.HotkeyRegistered ? L("Works in any app") : L("This shortcut is already in use by another app"), Keys(Hotkey.Label))));
        Section(page, "speak", L("Interpreting"), SpeakCards().ToArray());
        Section(page, "end", L("End Meeting"), EndCards());
        Section(page, "privacy", L("Privacy & startup"), [Group(
            Card(Icons.Eye, L("Show when sharing screen"), L("When off, notes and subtitles are hidden from screenshots and screen sharing"), Ui.Switch(app.Settings.ShowInCapture, app.SetShowInCapture, L("Show when sharing screen"))),
            Card(Icons.List, L("Speaker identification"), L("Labels lines Speaker 1, 2… by voice, on this PC only"), Ui.Switch(app.Settings.SpeakerVoices, v => { app.Settings.SpeakerVoices = v; Save(); }, L("Speaker identification"))),
            Card(Icons.Wave, L("Save meeting audio"), L("Stored only on this PC"), Ui.Switch(app.Settings.RecordAudio, v => { app.Settings.RecordAudio = v; Save(); }, L("Save meeting audio"))),
            Card(Icons.Power, L("Start Dragonfly when I sign in"), null, Ui.Switch(AutoStart.Enabled, v => AutoStart.Enabled = v, L("Start Dragonfly when I sign in"))),
            Card(Icons.Folder, L("Meeting records folder"), $"{Paths.Sessions} · {L("Uses the same format as Dragonfly for Mac")}", Ui.Button(L("Open folder"), () => OpenFolder(Paths.Sessions), height: 32))),
            .. ExportCards()]);
        // Uninstall as in Settings › Apps, with the same confirmation; only an installed copy offers it.
        FrameworkElement[] about =
        [
            Card(null, LF("Dragonfly %@", Controller.Version), UpdateDetail(), UpdateControl(), AppIcon.Small(24)),
            Card(null, L("Website"), "silversky.ir/dragonfly", Ui.LinkText("https://silversky.ir/dragonfly", () => AICheckView.Open("https://silversky.ir/dragonfly"))),
            Card(null, L("Log"), null, Ui.LinkText(L("Open Log"), () => OpenFolder(Path.GetDirectoryName(Paths.Log)!))),
            .. (!Paths.Dev && File.Exists(Install.Exe) ? new[] { Card(null, L("Uninstall Dragonfly"), L("Your meetings are kept unless you say otherwise"), Ui.LinkText(L("Uninstall…"), () => Install.Launch("--uninstall"))) } : []),
        ];
        Section(page, "about", L("About"), Group(about),
            Credit());
        scroll.Content = page;
        scroll.ScrollToVerticalOffset(shownPage == current ? offset : 0);
        shownPage = current;
        Nav();
    }

    string? shownPage;

    /// The page column is one width whatever it shows (a check running, failed or passed): 640, or
    /// less in a narrow window. Sized by its content it jumped between states.
    double PageWidth() => scroll.ViewportWidth > 0 ? Math.Min(640, scroll.ViewportWidth) : 640;

    /// What to do with the download: the installer upgrades itself; an older release has only the zip.
    public static string UpdateHint(UpdateChecker.Update u) => u.Setup is not null ? L("Reopens after installing") : L("Unzip it and replace the old Dragonfly");

    static FrameworkElement Credit() { var t = Ui.Helper(L("Speaker identification uses the WeSpeaker voiceprint model (CC BY 4.0)")); t.Margin = new Thickness(6, 0, 0, 0); return t; }

    /// Opens one category's page (the debug pipe's `show settings about`; `ai models` unfolds
    /// Choose models).
    public void Show(string id)
    {
        var parts = id.Split(' ');
        current = parts[0];
        if (current == "ai") modelsOpen = parts.Contains("models");
        Render();
    }

    /// An update was found or a check finished: only About shows it.
    public void UpdatesChanged() { if (current == "about") Render(); }

    // The Mac's AppRows version row: what the last check found, and Check for Updates or Download.
    string? UpdateDetail()
    {
        if (app.Updates.Available is { } u)
            return app.UpdateProgress is { } p ? LF("Downloading %@: %lld%%", u.Version, (long)(p * 100))
                : app.UpdateFailure is { } f ? (app.UpdatePageOpened ? LF("Couldn’t update automatically: %@. Opened the download page", f) : LF("Couldn’t update automatically: %@", f))
                : LF("Version %@ is available", u.Version) + " · " + UpdateHint(u);
        if (app.UpdateCheck is { } c) return c;
        if (app.Updates.LastChecked is not { } d) return null;
        var local = d.ToLocalTime();
        return LF("Last checked %@", local.ToString(local.Date == DateTime.Today ? "HH:mm" : L("MMM d HH:mm"), Strings.Culture));
    }

    FrameworkElement UpdateControl()
    {
        if (app.Updates.Available is not null)
        {
            var install = Ui.Button(app.Updates.Available.Setup is null ? L("Download") : L("Install and Reopen"), app.InstallUpdate, Ui.Kind.Primary, height: 32);
            install.IsEnabled = app.UpdateProgress is null;
            return Ui.Row(12, Ui.LinkText(L("Release Notes"), app.OpenReleaseNotes), install);
        }
        var check = Ui.Button(L("Check for Updates"), () => _ = app.CheckForUpdates(), height: 32);
        check.IsEnabled = app.UpdateCheck != L("Checking…");
        return check;
    }

    void Nav()
    {
        nav.Children.Clear();
        (string id, string icon, string label)[] items =
        [
            ("ai", Icons.Key, L("AI Service")), ("lang", Icons.Globe, L("Language")), ("words", Icons.List, L("Word list")), ("listen", Icons.Wave, L("While listening")),
            ("speak", Icons.Mic, L("Interpreting")), ("end", Icons.Stop, L("End Meeting")), ("privacy", Icons.Shield, L("Privacy & startup")), ("about", Icons.Info, L("About")),
        ];
        foreach (var (id, icon, label) in items)
        {
            var on = id == current;
            var content = new Grid();

            _ = icon;
            content.Children.Add(Ui.Text(label, 14, Palette.Ink, on ? FontWeights.Bold : FontWeights.Normal, wrap: false));
            var b = new Button { HorizontalAlignment = HorizontalAlignment.Stretch, Content = content, Height = 38, Padding = new Thickness(12, 0, 12, 0), HorizontalContentAlignment = HorizontalAlignment.Left, Background = on ? Palette.Surface : Brushes.Transparent, BorderThickness = new Thickness(0), Cursor = System.Windows.Input.Cursors.Hand, Margin = new Thickness(0, 0, 0, 2) };
            b.Template = NavTemplate();
            b.Click += (_, _) => { current = id; Render(); };
            System.Windows.Automation.AutomationProperties.SetName(b, label);
            nav.Children.Add(b);
        }
    }

    static ControlTemplate NavTemplate()
    {
        var t = new ControlTemplate(typeof(Button));
        var border = new FrameworkElementFactory(typeof(Border), "bg");
        border.SetValue(Border.CornerRadiusProperty, new CornerRadius(10));
        border.SetBinding(Border.BackgroundProperty, new System.Windows.Data.Binding("Background") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
        border.SetBinding(Border.PaddingProperty, new System.Windows.Data.Binding("Padding") { RelativeSource = System.Windows.Data.RelativeSource.TemplatedParent });
        var content = new FrameworkElementFactory(typeof(ContentPresenter));
        content.SetValue(ContentPresenter.VerticalAlignmentProperty, VerticalAlignment.Center);
        border.AppendChild(content);
        t.VisualTree = border;
        var hover = new MultiTrigger();
        hover.Conditions.Add(new Condition(UIElement.IsMouseOverProperty, true));
        hover.Conditions.Add(new Condition(Control.BackgroundProperty, Brushes.Transparent));
        hover.Setters.Add(new Setter(Border.BackgroundProperty, Palette.Selected, "bg"));
        t.Triggers.Add(hover);
        return t;
    }

    /// One category's page: only the chosen one is shown, under its name in big type (and, for
    /// Interpretation, its on/off switch beside it).
    void Section(StackPanel page, string id, string title, params FrameworkElement[] groups)
    {
        if (id != current) return;
        FrameworkElement h = Ui.Text(title, 28, Palette.Ink, FontWeights.Bold);
        if (id == "speak") h = Ui.Spread(h, Ui.Switch(app.Settings.Speak, v => { app.Settings.Speak = v; Save(); }, L("Interpreting")));
        // The service menu in the page's header, Google Gemini first and recommended.
        if (id == "ai") h = Ui.Spread(h, Ui.Choice(AIProvider.All.Select(p => (p.Id, p.Id == "gemini" ? p.Name + L(" (Recommended)") : L(p.Name))), app.Settings.AiProvider,
            v => { editingKey = false; editingNotesKey = false; notesKeyBox.Clear(); typing = null; keyHint = null; customFields.Clear(); open = null; app.SetAIProvider(v); }, 220));
        h.Margin = new Thickness(0, 0, 0, 20);
        sections[id] = h;
        page.Children.Add(h);
        foreach (var g in groups) { g.Margin = new Thickness(0, 0, 0, 12); page.Children.Add(g); }
    }

    /// A grey label over a group, as the Mac's settings sections.
    static FrameworkElement Label(string text) { var t = Ui.Text(text, 13, Palette.Secondary); t.Margin = new Thickness(6, 8, 0, 0); return t; }

    /// Cards that belong together on one white card, with hairlines between them.
    static FrameworkElement Group(params FrameworkElement[] cards)
    {
        var s = new StackPanel();
        for (int i = 0; i < cards.Length; i++)
            s.Children.Add(new Border { BorderBrush = Palette.Line, BorderThickness = new Thickness(0, i == 0 ? 0 : 1, 0, 0), Margin = new Thickness(20, 0, 20, 0), Child = cards[i] });
        return new Border { Background = Palette.Surface, CornerRadius = new CornerRadius(16), Child = s, Padding = new Thickness(0, 2, 0, 2) };
    }

    /// One setting: icon, name, one grey line, and its control on the right.
    static FrameworkElement Card(string? icon, string title, string? description, FrameworkElement control, FrameworkElement? image = null)
    {
        // No icons: the Mac's rows are words and a control. (`icon` stays for the call sites.)
        _ = icon;
        var dock = new DockPanel { MinHeight = 40, Margin = new Thickness(0, 10, 0, 10) };
        if (image is not null) { image.Margin = new Thickness(0, 0, 14, 0); DockPanel.SetDock(image, Dock.Left); dock.Children.Add(image); }
        control.VerticalAlignment = VerticalAlignment.Center;
        control.Margin = new Thickness(16, 0, 0, 0);
        DockPanel.SetDock(control, Dock.Right);
        dock.Children.Add(control);
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(Ui.Text(title, 14, Palette.Ink));
        if (description is not null) { var d = Ui.Helper(description); d.Margin = new Thickness(0, 2, 0, 0); text.Children.Add(d); }
        dock.Children.Add(text);
        return dock;
    }

    string? cableProgress;

    /// Interpretation: the switch, the virtual mic, the two languages and the room's voice.
    /// Auto-end: when a meeting ends by itself (MeetingEnd.cs), as the Mac's settings say it.
    FrameworkElement EndCards()
    {
        var s = app.Settings;
        var cards = new List<FrameworkElement>
        {
            Card(Icons.Stop, L("End when the meeting app hangs up"), L("Zoom, Tencent Meeting, Lark, Teams and others"), Ui.Switch(s.EndWithApp, v => { s.EndWithApp = v; Save(); }, L("End when the meeting app hangs up"))),
            Card(null, L("When no one speaks"), L("Counts recognized words, not background music"),
                Ui.Segmented([("prompt", L("Ask, then end")), ("end", L("End")), ("off", L("Keep going"))], s.SilenceEnd, v => { s.SilenceEnd = v; Save(); Render(); })),
        };
        if (s.SilenceEnd != "off")
            cards.Add(Card(null, L("Silent for"), null,
                Ui.Segmented(new[] { 5, 10, 15, 30 }.Select(m => (m.ToString(), LF("%lld min", m))), ((int)s.SilenceMinutes).ToString(), v => { s.SilenceMinutes = double.Parse(v); Save(); })));
        return Group(cards.ToArray());
    }

    IEnumerable<FrameworkElement> SpeakCards()
    {
        var s = app.Settings;
        var cable = Endpoints.Cable() is not null;
        FrameworkElement cableControl = cable
            ? new Border { Background = Palette.Mica, CornerRadius = new CornerRadius(10), Padding = new Thickness(12, 7, 12, 8), Child = Ui.Row(8, Ui.Dot(Palette.Success, 7), Ui.Text(L("VB-Cable installed"), 13, Palette.Ink, wrap: false)) }
            : cableProgress is { } busy ? Ui.Text(busy, 13, Palette.Secondary, wrap: false)
            : Ui.Button(L("Install"), () => _ = InstallCable(), Ui.Kind.Primary, height: 32);
        var target = app.Speak.Target;
        var config = app.AI.Config;
        var voices = VoiceCatalog.Options(target, config, app.WindowsVoice.Has(target), app.PiperVoice.Has(target), app.PiperVoice.Voices(target))
            .Select(v => (v.Id, v.Id == VoiceCatalog.PiperId ? L("Piper (Offline)") : v.Id == VoiceCatalog.SystemId ? L("Built into Windows") : v.Tags.Length == 0 ? v.Name : $"{v.Name} · {string.Join(" · ", v.Tags.Split(" · ").Select(L))}")).ToList();
        var chosen = app.Speak.ChosenVoice(target);
        var voice = Ui.Row(8,
            Ui.Choice(voices, chosen, v => { s.SpeakVoices[VoiceCatalog.Key(target)] = v; previewNote = null; Save(); Render(); }, 280),
            Ui.Button(app.Previewing ? L("Stop") : L("Preview"), () => { if (app.Previewing) app.StopPreview(); else _ = RunPreview(); }, height: 32));
        // No voice at all for the language (Windows has none, the service speaks none): say so before
        // Preview is pressed, as it would after.
        var note = previewNote ?? (voices.Count == 0 ? PreviewNote(Controller.PreviewResult.NoVoice, target) : null);
        var mine = Languages.Sources.FirstOrDefault(x => x.Code == Languages.FromSystem(System.Globalization.CultureInfo.CurrentUICulture.Name))?.Name ?? "";
        var key = PushToTalk.Current;
        FrameworkElement keyControl = choosingKey ? ChoosingKeyBox()
            : Ui.Row(10, Ui.Keycap(PushToTalk.Label, big: true), Ui.Button(L("Change"), StartChoosingKey, height: 32));
        var keyHelp = choosingKey ? L(keyRefused ?? "Esc to cancel")
            : TalkKey.Note(key) is { } n ? L(n) : LF("Hold %@ to speak. People online hear the translated voice.", PushToTalk.Label);
        yield return Label(L("Speaking"));
        yield return Group(
            Card(null, L("Hold to talk"), keyHelp, keyControl),
            Card(null, L("Language I speak"), null, Ui.Choice([("system", LF("Follow system (%@)", mine)), .. Languages.Sources.Select(x => (x.Code, x.Name))], s.SpeakFrom, v => { s.SpeakFrom = v; Save(); Render(); })),
            Card(null, L("Language people online hear"), s.SpeakTo == "room" ? LF("Currently %@", Ui.TargetName(target)) : null,
                Ui.Choice([("room", L("Language they speak")), .. Languages.Targets.Select(t => (t.Code, t.Name))], s.SpeakTo, v => { s.SpeakTo = v; Save(); Render(); })),
            note is null ? Card(null, LF("Voice people online hear (%@)", Ui.TargetName(target)), null, voice)
                : Ui.Stack(0, Card(null, LF("Voice people online hear (%@)", Ui.TargetName(target)), null, voice), PreviewNoteBox(note.Value)));
        yield return Label(L("Microphone"));
        var mic = Card(null, L("Send the translation into the meeting"), cable ? L("In your meeting app, set the microphone to CABLE Output") : L("Requires the free VB-Cable driver. Windows will ask you to confirm."), cableControl);
        if (cable && Endpoints.SpeakerIsCable())
        {
            var strip = CableInstaller.SpeakerStrip(this, Render);
            strip.Margin = new Thickness(0, 4, 0, 12);
            yield return Group(mic, strip);
        }
        else yield return Group(mic);
    }

    // Hold to talk's Change: waiting for a key, and why the last one pressed can't be it.
    bool choosingKey;
    string? keyRefused;

    public void StartChoosingKey()
    {
        choosingKey = true; keyRefused = null;
        app.ChooseTalkKey(KeyPressed);
        Render();
    }

    void StopChoosingKey()
    {
        if (!choosingKey) return;
        choosingKey = false; keyRefused = null;
        app.StopChoosingTalkKey();
        Render();
    }

    void KeyPressed(int vk)
    {
        if (!choosingKey) return;
        if (vk == 0x1B) { StopChoosingKey(); return; }
        var (key, refused) = TalkKey.Choose(vk);
        if (key is null) { keyRefused = refused; app.ChooseTalkKey(KeyPressed); Render(); return; }
        choosingKey = false; keyRefused = null;
        app.SetTalkKey(key);
        Render();
    }

    /// "Press a key…" in a dashed accent box where the keycap was.
    static FrameworkElement ChoosingKeyBox()
    {
        var box = new Grid { Width = 176, Height = 36 };
        box.Children.Add(new System.Windows.Shapes.Rectangle { Fill = Palette.AccentPale, Stroke = Palette.AccentFill, StrokeThickness = 1.5, StrokeDashArray = [4, 3], RadiusX = 8, RadiusY = 8 });
        var t = Ui.Text(L("Press a key…"), 13, Palette.AccentText, wrap: false);
        t.HorizontalAlignment = HorizontalAlignment.Center; t.VerticalAlignment = VerticalAlignment.Center;
        box.Children.Add(t);
        System.Windows.Automation.AutomationProperties.SetName(box, L("Press a key…"));
        return box;
    }

    // Preview's result, shown under the voice until another voice is picked or Preview is pressed again.
    (string Title, string Help, bool VoiceSettings)? previewNote;

    public async Task RunPreview()
    {
        var target = app.Speak.Target;
        previewNote = null;
        var playing = app.Preview(target);
        Render();
        var result = await playing;
        previewNote = PreviewNote(result, target);
        Render();
    }

    (string Title, string Help, bool VoiceSettings)? PreviewNote(Controller.PreviewResult result, string target) => result switch
    {
        Controller.PreviewResult.NoVoice => (LF("This PC has no %@ voice, so nothing played.", Ui.TargetName(target)), L("Add a voice for this language in Windows Settings, or pick an AI service voice."), true),
        Controller.PreviewResult.NoSpeaker => (L("Nothing played: no speakers found."), L("Check that headphones or speakers are connected."), false),
        Controller.PreviewResult.FellBack => (LF("Couldn't reach the %@ voice, so that was the Windows voice.", app.AI.Config.Name), L("Meetings fall back the same way, so you're never silent."), false),
        Controller.PreviewResult.Failed => (L("Nothing played."), L("Try again, or pick another voice."), false),
        _ => null,
    };

    static FrameworkElement PreviewNoteBox((string Title, string Help, bool VoiceSettings) note)
    {
        // One wrapping line with the link inline: English runs wider than the card.
        var help = Ui.Helper(note.Help);
        help.TextWrapping = TextWrapping.Wrap;
        if (note.VoiceSettings)
        {
            var link = new System.Windows.Documents.Hyperlink(new System.Windows.Documents.Run(L("Open speech settings"))) { Foreground = Palette.AccentText, TextDecorations = null, Cursor = System.Windows.Input.Cursors.Hand };
            link.Click += (_, _) => { try { Process.Start(new ProcessStartInfo("ms-settings:speech") { UseShellExecute = true }); } catch { } };
            help.Inlines.Add(new System.Windows.Documents.Run(" "));
            help.Inlines.Add(link);
        }
        var text = Ui.Stack(3, Ui.Text(note.Title, 13, Palette.Ink), help);
        return new Border { Background = Palette.Mica, CornerRadius = new CornerRadius(8), Padding = new Thickness(12, 9, 12, 10), Margin = new Thickness(0, 0, 0, 12), Child = text };
    }

    async Task InstallCable()
    {
        cableProgress = L("Downloading…"); Render();
        var result = await CableInstaller.Install(p => Dispatcher.BeginInvoke(() => { cableProgress = p; Render(); }));
        cableProgress = null;
        Render();
        if (result != CableInstaller.Result.Installed)
            Dialogs.Tell(this, L("Couldn't install the virtual microphone"), result switch
            {
                CableInstaller.Result.DownloadFailed => L("Download failed. Check your connection and try again."),
                CableInstaller.Result.BadPackage => L("The downloaded installer didn't match what we expected, so it wasn't installed for your safety."),
                CableInstaller.Result.Declined => L("Select Yes in the Windows prompt to install."),
                _ => L("Installation didn't finish. Restart your PC and try again."),
            });
    }

    /// AI Service (the Mac's AISettings): a custom service's address and models, the key, what works
    /// with this service, its models folded away (the recommended ones are already chosen), and
    /// what is sent where. The service menu is in the page's header.
    IEnumerable<FrameworkElement> AICards()
    {
        var c = app.AI.Config;
        var p = c.Provider;
        if (p.Id == "custom")
        {
            foreach (var e in CustomCards()) yield return e;
            yield break;
        }
        yield return KeyCard();
        var host = (c.Base ?? "").Split("//")[^1].Split('/')[0];
        if (host.Length == 0) host = L("the URL you entered");
        var lockLine = Ui.Helper(p.Id == "offline" ? L("Runs on your own machine, with no usage charges. ")
            : p.Id == "custom" ? LF("Stored only for this account on this computer, sent only to %@", host)
            : LF("Stored only for this account on this computer, sent only to %1$@ (%2$@)", c.Name, host));
        lockLine.Margin = new Thickness(6, -4, 0, 0);
        yield return lockLine;
        yield return Label(L("What works now"));
        yield return Group(UsesRows().ToArray());
        var fold = Ui.LinkText(L("Choose models yourself") + (modelsOpen ? " ⌄" : " ›"), () => { modelsOpen = !modelsOpen; Render(); });
        fold.Foreground = Palette.Secondary;
        fold.Margin = new Thickness(6, 4, 0, 0);
        yield return fold;
        if (modelsOpen) yield return Group(ModelRows().ToArray());
        var sent = p.Id == "custom" ? host : c.Name;
        var foot = Ui.Helper(p.Id == "offline" ? L("Runs on your own machine, with no usage charges. ")
            : L("Billed by the models you choose. ") + LF("While listening, your computer's audio is sent to %@.", sent));
        foot.Margin = new Thickness(6, 0, 0, 0);
        yield return foot;
    }

    /// Capabilities: shows what works with the active provider (hearing, notes, translation, fixes, voice).
    IEnumerable<FrameworkElement> UsesRows()
    {
        var ai = app.AI;
        var c = ai.Config;
        var check = ai.Health;
        var reason = check.Failure?.Why;
        var down = ai.HasKey && reason is AICheck.Reason.Unreachable or AICheck.Reason.Blocked or AICheck.Reason.BadAddress or AICheck.Reason.InvalidKey or AICheck.Reason.ApiDisabled or AICheck.Reason.MgmtKey or AICheck.Reason.NoCredit;
        var on = ai.Usable && !down;
        var textOn = on && reason != AICheck.Reason.NoModel;
        var notesOn = textOn && reason != AICheck.Reason.NoJSON;
        var uses = LF("Uses %@", c.Name);
        FrameworkElement Row(string title, string tag, string style, string note)
        {
            var (bg, fg) = style switch
            {
                "ok" => ((Brush)new SolidColorBrush(Color.FromRgb(0xE3, 0xF1, 0xE8)), (Brush)Palette.Success),
                "warn" => (Palette.WarnBg, Palette.WarnIcon),
                "local" => (Palette.Mica, Palette.Body),
                _ => (Palette.Subtle, Palette.Tertiary),
            };
            return Card(null, title, note, Ui.Badge(tag, bg, fg));
        }
        var later = !ai.HasKey ? L("Available once a key is set") : reason is AICheck.Reason.Unreachable or AICheck.Reason.Blocked ? LF("Available once %@ is reachable", ai.ServiceName) : L("Available with a working key");
        var off = ai.HasKey ? L("Unavailable") : L("Needs key");
        var hear = !on ? (off, "off", later)
            : ai.Hears == false ? (L("Unavailable"), "off", LF("%@ can't hear audio.", ai.HearName))
            : (uses, "ok", c.HearModel);
        yield return Row(L("Listening"), hear.Item1, hear.Item2, hear.Item3);
        yield return notesOn && check.IsBusy ? Row(L("Live notes"), L("Busy"), "warn", L("Retries automatically; notes may be a little late"))
            : notesOn ? Row(L("Live notes"), uses, "ok", L("Updated every 45 s during a meeting"))
            : Row(L("Live notes"), off, "off", reason == AICheck.Reason.NoJSON ? L("This service doesn't support JSON") : reason == AICheck.Reason.NoModel ? L("Available with another model") : later);
        yield return textOn ? Row(L("Translation"), uses, "ok", L("Used for full sentences; falls back to Google")) : Row(L("Translation"), "Google", "off", ai.HasKey ? L("Google Translate for now") : L("Works without a key"));
        var fixOn = textOn && app.Settings.FixMisheard;
        yield return Row(L("Fix misheard words"), fixOn ? uses : textOn ? L("Off") : off, fixOn ? "ok" : "off",
            fixOn ? L("One more text request per finished sentence") : textOn ? L("Turn on in Word list") : later);
        // Local Kokoro/Piper or Windows speaks when the service can't.
        var speaks = ai.Speaks && !down;
        var hasPiper = app.PiperVoice.Has(app.Speak.Target);
        yield return speaks ? Row(L("Interpreting voice"), uses, "ok", ai.LastVoice is { } last ? (last.Ok ? L("Worked last time it interpreted") : L("Silent last time; the Windows voice spoke instead")) : c.VoiceModel!)
            : hasPiper ? Row(L("Interpreting voice"), L("Offline"), "local", L("Piper (Offline)"))
            : down ? Row(L("Interpreting voice"), L("On-device"), "local", L("Using the Windows voice for now"))
            : on ? Row(L("Interpreting voice"), L("On-device"), "local", L("No voice model set; using the Windows voice"))
            : Row(L("Interpreting voice"), L("On-device"), "local", L("Uses the Windows voice until a key is added"));
    }

    /// Choose models: what hears, what writes, what speaks for this service.
    IEnumerable<FrameworkElement> ModelRows()
    {
        var c = app.AI.Config;
        var p = c.Provider;
        yield return Card(null, L("Listening model"), L("Used for Listen and for Speak"), ModelMenu("hear", c.HearModel, p.HearModels, app.AI.HearCatalog));
        yield return Card(null, L("Text model"), L("Notes and sentence translation"), ModelMenu("text", c.TextModel, p.TextModels, app.AI.TextCatalog));
        if (p.HasVoices) yield return Card(null, L("Voice model"), L("Speaks to the room when interpreting"), ModelMenu("voice", c.VoiceModel ?? "", p.VoiceModels, []));
    }

    /// Recommended models first, with why, then everything the service lists that fits; or a
    /// name typed by hand.
    FrameworkElement ModelMenu(string kind, string current, AIModel[] recommended, IReadOnlyList<string> listed)
    {
        if (typing == kind)
        {
            var box = new TextBox { Text = current };
            var field = Ui.Field(box); field.Width = 240; field.Height = 34;
            void Done() { typing = null; app.SetAIModel(kind, box.Text.Trim()); Render(); }
            box.KeyDown += (_, e) => { if (e.Key == System.Windows.Input.Key.Enter) Done(); };
            Dispatcher.BeginInvoke(() => box.Focus());
            return Ui.Row(8, field, Ui.Button(L("Save"), Done, Ui.Kind.Primary, height: 34), Ui.Button(L("Cancel"), () => { typing = null; Render(); }, height: 34));
        }
        var options = recommended.Select(m => (m.Id, m.Note.Length > 0 ? $"{m.Id} · {L(m.Note)}" : m.Id)).ToList();
        foreach (var id in listed.Append(current))
            if (id.Length > 0 && !options.Any(o => o.Item1 == id)) options.Add((id, id));
        options.Add(("", L("Enter manually…")));
        var menu = Ui.Choice(options, current, v => { if (v.Length == 0) { typing = kind; Render(); } else if (v != current) app.SetAIModel(kind, v); }, 280);
        // The button shows the id alone; the menu says why.
        if (menu.Content is DockPanel d && d.Children.OfType<TextBlock>().FirstOrDefault() is { } label) { label.Text = current; label.TextTrimming = TextTrimming.CharacterEllipsis; }
        return menu;
    }

    /// One of a custom service's fields, with a grey hint while empty.
    FrameworkElement CustomField(string name, string value, string hint)
    {
        if (!customFields.TryGetValue(name, out var box)) customFields[name] = box = new TextBox { Text = value };
        if (box.Parent is Grid old) old.Children.Remove(box);
        var hintText = Ui.Text(hint, 14, Palette.Tertiary, wrap: false);
        hintText.IsHitTestVisible = false; hintText.VerticalAlignment = VerticalAlignment.Center;
        void Hint() => hintText.Visibility = box.Text.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        box.TextChanged += (_, _) => Hint();
        Hint();
        Ui.StyleField(box);
        var frame = Ui.FieldFrame(new Grid { Children = { box, hintText } }, box);
        frame.Width = 260; frame.Height = 34;
        return frame;
    }

    // MARK: Own service

    /// Other (OpenAI-compatible) (AISettings.swift › customPage): one card with a row per use, each at its
    /// own address if need be (a text model, a hear model and a speech model often run as separate
    /// servers), each saying whether it works and how fast. What isn't set up or doesn't work yet
    /// opens where it needs filling in.
    IEnumerable<FrameworkElement> CustomCards()
    {
        var ai = app.AI;
        var c = ai.Config;
        var check = ai.Health;
        open ??= !check.Passed || check.Slow || check.NotesFailed ? new HashSet<string> { "text" } : new HashSet<string>();
        var intro = Ui.Helper(L("Each can use a different machine; services on this PC or your local network can use http."));
        intro.Margin = new Thickness(6, -8, 0, 0);
        yield return intro;
        yield return Group(TextSection(), VoiceSection(), HearSection());
        yield return Group(OnlyRow());
        var lockLine = Ui.Helper(LF("Stored only for this account on this computer, sent only to %@", KeyHosts()));
        lockLine.Margin = new Thickness(6, -4, 0, 0);
        yield return lockLine;
        // What it costs depends on where it runs; what is sent where is the port's own line (it hears through the service).
        var cost = c.Base is { } b && AIProvider.IsNearby(b) ? L("Runs on your own machine, with no usage charges. ") : L("Charges are set by this service. ");
        var foot = Ui.Helper(cost + (app.Settings.AiCustomOnly
            ? LF("Meeting audio and text go only to %@, never through Google or other outside services.", CustomHosts())
            : LF("While listening, your computer's audio is sent to %@.", ai.HearHost.Length > 0 ? ai.HearHost : L("the URL you entered"))));
        foot.Margin = new Thickness(6, 0, 0, 0);
        yield return foot;
    }

    /// Custom-only mode (AISettings.swift › onlyRow): Google is never asked. The grey line says
    /// what it costs, and while the service can't be reached, that new lines show the original
    /// (Windows has no translation of its own to stand in).
    FrameworkElement OnlyRow()
    {
        var s = app.Settings;
        var ai = app.AI;
        var check = ai.Health;
        var down = s.AiCustomOnly && ai.HasKey && !check.IsRunning && check.Failure is not null && !check.IsBusy;
        var detail = down ? L("Unreachable: new subtitles show the original only for now") : L("No Google Translate; translation appears after each sentence ends");
        return Card(null, L("Send audio and text only to your service"), detail,
            Ui.Switch(s.AiCustomOnly, v => { s.AiCustomOnly = v; s.Save(); app.AIChanged(); Render(); }, L("Send audio and text only to your service")));
    }

    /// Where the custom service's audio and text go: one host when text, hearing, voice and notes
    /// share it, two by name.
    string CustomHosts() => Hosts(notes: true);

    /// Where the custom service's key is sent: every use's address, the notes' only while they share it.
    string KeyHosts() => Hosts(notes: !app.AI.NotesHasOwnKey);

    string Hosts(bool notes)
    {
        var ai = app.AI;
        var c = ai.Config;
        var hosts = new List<string> { ai.ServiceHost, ai.HearHost };
        if (notes && c.NotesApart) hosts.Add(HostOf(c.ForNotes.Base));
        if (c.HasVoices) hosts.Add(HostOf(c.VoiceBase));
        var set = hosts.Where(h => h.Length > 0).Distinct().ToList();
        return set.Count switch { 1 => set[0], 2 => LF("%@ and %@", set[0], set[1]), _ => L("the URL you entered") };
    }

    static string HostOf(string? url) => url is not null && Uri.TryCreate(url, UriKind.Absolute, out var u) ? u.Host : "";

    /// A row that opens to its fields: a state dot, the use, what it runs on, and how it's doing.
    FrameworkElement SectionHeader(string id, string title, string detail, Brush dot, string? trailing, Brush? trailingColor = null)
    {
        var isOpen = open!.Contains(id);
        var dock = new DockPanel { MinHeight = 40, Margin = new Thickness(0, 10, 0, 10), Background = Brushes.Transparent, Cursor = System.Windows.Input.Cursors.Hand };
        var chevron = Ui.Text(isOpen ? "⌄" : "›", 15, Palette.Secondary, wrap: false);
        chevron.VerticalAlignment = VerticalAlignment.Center; chevron.Margin = new Thickness(12, 0, 0, 0);
        DockPanel.SetDock(chevron, Dock.Right);
        dock.Children.Add(chevron);
        if (trailing is not null)
        {
            var t = Ui.Text(trailing, 13, trailingColor ?? Palette.Tertiary, wrap: false);
            t.VerticalAlignment = VerticalAlignment.Center; t.Margin = new Thickness(12, 0, 0, 0);
            DockPanel.SetDock(t, Dock.Right);
            dock.Children.Add(t);
        }
        var d = Ui.Dot(dot);
        d.Margin = new Thickness(0, 0, 12, 0);
        DockPanel.SetDock(d, Dock.Left);
        dock.Children.Add(d);
        var text = new StackPanel { VerticalAlignment = VerticalAlignment.Center };
        text.Children.Add(Ui.Text(title, 14, Palette.Ink));
        var sub = Ui.Text(detail, 12, Palette.Secondary, wrap: false);
        sub.TextTrimming = TextTrimming.CharacterEllipsis; sub.Margin = new Thickness(0, 2, 0, 0);
        text.Children.Add(sub);
        dock.Children.Add(text);
        dock.MouseLeftButtonUp += (_, _) => { if (!open.Remove(id)) open.Add(id); Render(); };
        System.Windows.Automation.AutomationProperties.SetName(dock, title);
        return dock;
    }

    /// A row's fields, under its title.
    static FrameworkElement Body(params FrameworkElement[] parts)
    {
        var s = new StackPanel { Margin = new Thickness(20, 0, 0, 12) };
        foreach (var x in parts) s.Children.Add(x);
        return s;
    }

    static FrameworkElement Line(string text, Brush color)
    {
        var t = Ui.Text(text, 13, color);
        t.Margin = new Thickness(0, 4, 0, 4);
        return t;
    }

    FrameworkElement SaveButton()
    {
        var check = app.AI.Health;
        var b = Ui.Button(check.IsRunning ? L("Checking…") : L("Save and check"), () => _ = SaveKey(), Ui.Kind.Primary, height: 32);
        b.IsEnabled = !check.IsRunning;
        return b;
    }

    static string Secs(double s) => s.ToString("0.0", System.Globalization.CultureInfo.InvariantCulture);

    /// TranslationNotes: Translation's address, key and model; then Notes, the same service (another model at most)
    /// or another one with its own address and key; how long a sentence took and whether the model
    /// thinks; the steps when something failed.
    FrameworkElement TextSection()
    {
        var ai = app.AI;
        var c = ai.Config;
        var s = app.Settings;
        var check = ai.Health;
        var textFailed = check.Failure is { Step: not AICheck.StepId.Hear };
        // Translation works, the notes' own model or server doesn't.
        var notesDown = !textFailed && check.NotesFailed;
        var trailing = check.IsRunning ? L("Checking…")
            : textFailed && ai.HasKey ? AICheckView.Status(check)
            : notesDown ? L("Can't write notes")
            : check.Translate is { } sp ? LF("%@ s a sentence", Secs(sp.Seconds)) : null;
        Brush dot = !ai.HasKey ? Palette.Toggle : check.IsRunning ? Palette.Live : textFailed ? Palette.Danger
            : check.Slow || check.IsBusy || check.NotesFailed ? Palette.WarnIcon : check.Passed ? Palette.Success : Palette.Toggle;
        var header = SectionHeader("text", L("Translation and notes"), TextDetail(), dot, trailing, textFailed || notesDown ? Palette.Danger : check.Slow ? Palette.WarnIcon : null);
        if (!open!.Contains("text")) return header;
        var model = ModelField("text", s.AiModels.GetValueOrDefault("custom", ""), L("e.g. qwen3:14b"), null, ai.TextCatalog, ai.ServiceHost,
            () => _ = ai.FetchCatalog(), v => app.SetAIModel("text", v));
        var address = CustomField("base", s.AiCustomBase, "http://192.168.1.20:8000/v1");
        var parts = new List<FrameworkElement>
        {
            GroupTitle(L("Translation")),
            Card(null, L("URL"), null, address),
            BadAddressLine(customFields["base"]),
            Card(null, "key", null, CustomKey()),
            Card(null, L("Model"), null, model),
            new Border { Height = 1, Background = Palette.Line, Margin = new Thickness(0, 6, 0, 6) },
        };
        parts.AddRange(NotesGroup());
        parts.Add(Card(null, "", null, SaveButton()));
        if (check.SlowLine(app.Settings.GoogleOff) is { } slow) parts.Add(Line(slow, Palette.WarnIcon));
        var key = ai.CurrentKey();
        if (key is not null && (check.IsRunning || textFailed || check.IsBusy || check.At is not null && !check.Passed && check.Failure is null))
            parts.Add(AICheckView.Steps(app, ChangeKey, recheckInStep: false));
        else if (check.At is not null && !check.IsRunning && check.Failure is null or { Step: AICheck.StepId.Hear })
        {
            if (c.NotesApart && check.Translate is { } t) parts.Add(CheckRows(t));
            else
            {
                var facts = new List<string> { L("Can write notes") };
                if (check.Translate is { } t2) facts.Add(t2.Thinks ? L("Thinks first") : L("Doesn't think"));
                parts.Add(Line(string.Join(" · ", facts), Palette.Tertiary));
            }
        }
        return new StackPanel { Children = { header, Body([.. parts]) } };
    }

    /// "192.168.1.20 · qwen-mt-turbo", then the notes' model, or their own server after a bar.
    string TextDetail()
    {
        var ai = app.AI;
        var c = ai.Config;
        if (ai.ServiceHost.Length == 0 || c.TextModel.Length == 0) return L("Add an address and a model");
        var line = $"{ai.ServiceHost} · {c.TextModel}";
        if (!c.NotesApart) return line;
        var n = c.ForNotes;
        if (n.Base != c.Base && HostOf(n.Base) is { Length: > 0 } host) return line + $" | {host} · {n.TextModel}";
        return n.TextModel == c.TextModel ? line : line + $" · {n.TextModel}";
    }

    /// Notes: the same service as translation, or another one with its own address and key (switching
    /// back keeps what was typed); then the notes' model, Same as translation model first. The grey line says what
    /// it's for, or in red why notes can't be written.
    IEnumerable<FrameworkElement> NotesGroup()
    {
        var ai = app.AI;
        var c = ai.Config;
        var s = app.Settings;
        var own = s.AiCustomNotesOwn;
        var notesHost = HostOf(c.ForNotes.Base) is { Length: > 0 } h ? h : ai.ServiceHost;
        var elsewhere = c.ForNotes.Base != c.Base;
        yield return GroupTitle(L("Notes"), Ui.Segmented([("same", L("Same service")), ("own", L("Another service"))], own ? "own" : "same",
            v => { s.AiCustomNotesOwn = v == "own"; s.Save(); app.AIChanged(); Render(); }));
        if (own)
        {
            var address = CustomField("notesBase", s.AiCustomNotesBase, L("Same as above"));
            yield return Card(null, L("URL"), null, address);
            yield return BadAddressLine(customFields["notesBase"]);
            yield return Card(null, "key", null, NotesKey());
        }
        yield return Card(null, L("Model"), null, ModelField("notesModel", s.AiModels.GetValueOrDefault("custom.notes", ""), L("Same as translation"), L("Same as translation"),
            elsewhere ? ai.NotesCatalog : ai.TextCatalog, notesHost,
            () => _ = elsewhere ? ai.FetchNotesCatalog() : ai.FetchCatalog(), v => app.SetAIModel("notes", v)));
        yield return ai.Health.NotesLine(notesHost, c.ForNotes.TextModel, sharedKey: !ai.NotesHasOwnKey) is { } why
            ? Line(why, Palette.Danger)
            : Line(L("For live notes and telling speakers apart. Same as translation unless you pick one."), Palette.Tertiary);
    }

    /// A group's name in the TranslationNotes row (Translation, Notes), with its control on the right.
    static FrameworkElement GroupTitle(string text, FrameworkElement? control = null)
    {
        var title = Ui.Text(text, 14, Palette.Ink, FontWeights.SemiBold, wrap: false);
        title.VerticalAlignment = VerticalAlignment.Center;
        FrameworkElement row = control is null ? title : Ui.Spread(title, control);
        row.Margin = new Thickness(0, 8, 0, 2);
        return row;
    }

    /// As typed (AISettings.swift › textSection): an http address out on the internet is refused,
    /// and without a key no check runs to say so.
    static FrameworkElement BadAddressLine(TextBox box)
    {
        var bad = Line(L("The address must use https; services on this PC or your local network can use http."), Palette.Danger);
        void Bad() => bad.Visibility = box.Text.Trim().Length > 0 && AIProvider.CustomBase(box.Text) is null ? Visibility.Visible : Visibility.Collapsed;
        box.TextChanged += (_, _) => Bad();
        Bad();
        return bad;
    }

    /// A custom service's model: the names its `/models` lists (ModelPicker, picking saves and
    /// checks), or without a list a field saved by Save & Check, with Refresh to ask for the list again.
    FrameworkElement ModelField(string name, string value, string hint, string? sameLabel, IReadOnlyList<string> catalog, string host,
        Action refetch, Action<string> pick)
    {
        if (catalog.Count > 0)
        {
            customFields.Remove(name);
            return ModelPicker.Make(value, sameLabel, catalog, host, refetch, pick);
        }
        var field = CustomField(name, value, hint);
        field.ToolTip = L("This address lists no models. Type the name.");
        return host.Length == 0 ? field : Ui.Row(8, field, Ui.Button(L("Refresh"), refetch, height: 34));
    }

    /// After a check with notes apart: one row each, what it runs and how it did.
    FrameworkElement CheckRows(AICheck.Speed t)
    {
        var c = app.AI.Config;
        var notes = app.AI.Health.Notes;
        var notesText = notes switch
        {
            { Kind: AICheck.Kind.Ok, Seconds: { } secs } => LF("Writes notes · %@ s", Secs(secs)),
            { Kind: AICheck.Kind.Ok } => L("Can write notes"),
            { Kind: AICheck.Kind.Fail, Why: AICheck.Reason.InvalidKey or AICheck.Reason.MgmtKey } => L("Wrong key"),
            { Kind: AICheck.Kind.Fail } => L("Can't write notes"),
            { Kind: AICheck.Kind.Running } => L("Checking…"),
            _ => "",
        };
        static FrameworkElement Row(string use, string model, bool ok, string result)
        {
            var color = ok ? Palette.Success : Palette.Danger;
            var dock = new DockPanel { MinHeight = 36 };
            var r = Ui.Text(result, 13, color, wrap: false);
            r.VerticalAlignment = VerticalAlignment.Center; r.Margin = new Thickness(8, 0, 0, 0);
            DockPanel.SetDock(r, Dock.Right);
            var d = Ui.Dot(color, 6);
            d.Margin = new Thickness(0, 0, 10, 0);
            DockPanel.SetDock(d, Dock.Left);
            var u = Ui.Text(use, 13, Palette.Ink, wrap: false);
            u.MinWidth = 40; u.VerticalAlignment = VerticalAlignment.Center; u.Margin = new Thickness(0, 0, 8, 0);
            DockPanel.SetDock(u, Dock.Left);
            var m = Ui.Text(model, 13, Palette.Secondary, wrap: false);
            m.TextTrimming = TextTrimming.CharacterEllipsis; m.VerticalAlignment = VerticalAlignment.Center;
            m.FontFamily = new FontFamily("Cascadia Mono, Consolas");
            dock.Children.Add(r); dock.Children.Add(d); dock.Children.Add(u); dock.Children.Add(m);
            return dock;
        }
        return new Border
        {
            BorderBrush = Palette.Line, BorderThickness = new Thickness(1), CornerRadius = new CornerRadius(10), Padding = new Thickness(12, 0, 12, 0),
            Margin = new Thickness(0, 4, 0, 4),
            Child = new StackPanel
            {
                Children =
                {
                    Row(L("Translation"), c.TextModel, true, LF("%@ s a sentence", Secs(t.Seconds)) + " · " + (t.Thinks ? L("Thinks first") : L("Doesn't think"))),
                    new Border { Height = 1, Background = Palette.Line },
                    Row(L("Notes"), c.ForNotes.TextModel, notes?.Kind != AICheck.Kind.Fail, notesText),
                },
            },
        };
    }

    // The grey hint in a custom service's key field (a PasswordBox has none), shown while it's empty.
    TextBlock? keyPlaceholder;
    void KeyPlaceholder() { if (keyPlaceholder is { } h) h.Visibility = keyBox.Password.Length == 0 ? Visibility.Visible : Visibility.Collapsed; }
    TextBlock? notesKeyPlaceholder;

    /// The key of a custom service: optional on this computer and the local network.
    FrameworkElement CustomKey()
    {
        var saved = app.Key.Read();
        if (saved is { Length: > 0 } && !editingKey)
            return Ui.Row(8, Ui.Text(AIKey.Masked(saved), 13, Palette.Ink, wrap: false),
                Ui.Button(L("Change"), ChangeKey, height: 32),
                Ui.Button(L("Delete"), () => { app.Key.Remove(); app.AIChanged(); }, height: 32));
        if (keyBox.Parent is Panel old) old.Children.Remove(keyBox);
        if (keyBox.Parent is Border oldBorder) oldBorder.Child = null;
        var typed = customFields.TryGetValue("base", out var b) ? b.Text : app.Settings.AiCustomBase;
        var hint = Ui.Text(AIProvider.IsNearby(typed) ? L("Optional on this PC or your local network") : "sk-…", 14, Palette.Tertiary, wrap: false);
        hint.IsHitTestVisible = false; hint.VerticalAlignment = VerticalAlignment.Center;
        keyPlaceholder = hint;
        KeyPlaceholder();
        Ui.StyleField(keyBox);
        var frame = Ui.FieldFrame(new Grid { Children = { keyBox, hint } }, keyBox);
        // Wide enough for the hint in English, Japanese and Korean ("Optional on this PC or your local network").
        frame.Width = 340; frame.Height = 34;
        return frame;
    }

    /// The notes' own key (Separate notes server): empty, the key above is used; saved by Save & Check, sent only
    /// to the notes' address. A refused one is framed red.
    FrameworkElement NotesKey()
    {
        var ai = app.AI;
        var saved = ai.NotesHasOwnKey ? app.Key.Read(AIClient.NotesKeyName) : null;
        if (saved is { Length: > 0 } && !editingNotesKey)
            return Ui.Row(8, Ui.Text(AIKey.Masked(saved), 13, Palette.Ink, wrap: false),
                Ui.Button(L("Change"), () => { editingNotesKey = true; notesKeyBox.Clear(); Render(); notesKeyBox.Focus(); }, height: 32),
                Ui.Button(L("Remove"), () => { ai.RemoveNotesKey(); editingNotesKey = false; app.AIChanged(); }, height: 32));
        if (notesKeyBox.Parent is Panel old) old.Children.Remove(notesKeyBox);
        var hint = Ui.Text(L("Empty: the key above"), 14, Palette.Tertiary, wrap: false);
        hint.IsHitTestVisible = false; hint.VerticalAlignment = VerticalAlignment.Center;
        hint.Visibility = notesKeyBox.Password.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        notesKeyPlaceholder = hint;
        Ui.StyleField(notesKeyBox);
        var frame = Ui.FieldFrame(new Grid { Children = { notesKeyBox, hint } }, notesKeyBox);
        frame.Width = 340; frame.Height = 34;
        if (ai.Health.Notes?.Why is AICheck.Reason.InvalidKey or AICheck.Reason.MgmtKey) frame.BorderBrush = Palette.Danger;
        return frame;
    }

    /// interpretingVoice: a speech model (`/audio/speech`), its voice and address; else Windows speaks.
    FrameworkElement VoiceSection()
    {
        var ai = app.AI;
        var c = ai.Config;
        var s = app.Settings;
        var voiceModel = s.AiVoiceModels.GetValueOrDefault("custom", "").Trim();
        var host = c.VoiceBase is { } vb && Uri.TryCreate(vb, UriKind.Absolute, out var u) ? u.Host : ai.ServiceHost;
        var detail = voiceModel.Length == 0 ? L("Not set: the Windows voice")
            : string.Join(" · ", new[] { host, voiceModel, s.AiCustomVoice.Trim() }.Where(x => x.Length > 0));
        var last = ai.LastVoice;
        Brush dot = voiceModel.Length == 0 || last is null ? Palette.Toggle : last.Value.Ok ? Palette.Success : Palette.Danger;
        var trailing = voiceModel.Length == 0 ? L("On-device") : last is { } l ? (l.Ok ? L("Worked last time") : L("Silent last time")) : null;
        var header = SectionHeader("voice", L("Interpreting voice"), detail, dot, trailing, last is { Ok: false } ? Palette.Danger : null);
        if (!open!.Contains("voice")) return header;
        return new StackPanel
        {
            Children =
            {
                header,
                Body(Line(L("Must support /audio/speech; without one, interpreting uses the Windows voice"), Palette.Tertiary),
                    Card(null, L("Model"), null, CustomField("voice", voiceModel, L("e.g. kokoro"))),
                    Card(null, L("Voice"), null, CustomField("voiceName", s.AiCustomVoice, L("e.g. af_heart"))),
                    Card(null, L("URL"), null, CustomField("voiceBase", s.AiCustomVoiceBase, L("Same as above"))),
                    Card(null, "", null, SaveButton())),
            },
        };
    }

    /// Listening: the hear model (it takes audio in: listening and I speak both use it) and its own
    /// address if it runs elsewhere; the status is the check's hear step.
    FrameworkElement HearSection()
    {
        var ai = app.AI;
        var c = ai.Config;
        var s = app.Settings;
        var check = ai.Health;
        var state = check[AICheck.StepId.Hear];
        var detail = c.HearModel.Length == 0 ? L("Incomplete") : string.Join(" · ", new[] { ai.HearHost, c.HearModel }.Where(x => x.Length > 0));
        Brush dot = c.HearModel.Length == 0 ? Palette.Toggle : state.Kind switch
        {
            AICheck.Kind.Ok => Palette.Success,
            AICheck.Kind.Busy => Palette.WarnIcon,
            AICheck.Kind.Fail => Palette.Danger,
            AICheck.Kind.Running => Palette.Live,
            _ => Palette.Toggle,
        };
        var trailing = state is { Kind: AICheck.Kind.Ok, Seconds: { } sec } ? LF("hearing %@ s", Secs(sec)) : state.Kind == AICheck.Kind.Fail ? L("Can't hear audio") : null;
        var header = SectionHeader("hear", L("Listening"), detail, dot, trailing, state.Kind == AICheck.Kind.Fail ? Palette.Danger : null);
        if (!open!.Contains("hear")) return header;
        var parts = new List<FrameworkElement>
        {
            Line(L("Must take audio in: used for Listen and for Speak"), Palette.Tertiary),
            Card(null, L("Model"), null, CustomField("hear", s.AiHearModels.GetValueOrDefault("custom", ""), L("e.g. qwen3-omni"))),
            Card(null, L("URL"), null, CustomField("hearBase", s.AiCustomHearBase, L("Same as above"))),
        };
        if (check.Failure is { Step: AICheck.StepId.Hear } && check.Message(ai.ServiceLabel, ai.HearHost, c.TextModel, ai.HearName) is { } why)
            parts.Add(Line(why, Palette.Danger));
        parts.Add(Card(null, "", null, SaveButton()));
        return new StackPanel { Children = { header, Body([.. parts]) } };
    }

    FrameworkElement KeyCard()
    {
        var ai = app.AI;
        var c = ai.Config;
        var p = c.Provider;
        var check = ai.Health;
        var key = ai.CurrentKey();
        var title = key is { Length: > 0 } ? AIKey.Masked(key) : key is not null ? L("Local service, no key needed") : p.Id == "custom" ? L("Incomplete") : L("No API key yet");
        // One line under the key: what failed (the steps below say why), busy, or all passed in short.
        string? desc = null;
        Brush color = Palette.Secondary;
        if (key is not null)
        {
            if (AICheckView.Status(check) is { } status) { desc = status; color = check.IsRunning ? Palette.Secondary : Palette.Danger; }
            else if (check.IsBusy) { desc = LF("%@ is busy right now", ai.ServiceName); color = Palette.WarnIcon; }
            else if (AICheckView.Summary(check) is { } passed) { desc = passed; color = Palette.Success; }
        }
        FrameworkElement control;
        if (editingKey || key is null)
        {
            if (keyBox.Parent is Panel old) old.Children.Remove(keyBox);
            if (keyBox.Parent is Border oldBorder) oldBorder.Child = null;
            var field = Ui.Field(keyBox); field.Width = 260; field.Height = 34;
            var buttons = new List<UIElement> { field, Ui.Button(L("Save and check"), () => _ = SaveKey(), Ui.Kind.Primary, height: 34) };
            if (editingKey) buttons.Add(Ui.Button(L("Cancel"), () => { editingKey = false; keyHint = null; Render(); }, height: 34));
            control = Ui.Row(8, [.. buttons]);
        }
        else
        {
            var change = Ui.Button(L("Change"), ChangeKey, height: 32);
            var recheck = Ui.Button(check.IsRunning ? L("Checking…") : L("Check again"), () => _ = p.Id == "offline" ? app.CheckWithOfflineServer() : ai.Check(), height: 32);
            recheck.IsEnabled = !check.IsRunning;
            control = p.Id == "offline" ? recheck : key.Length == 0 ? Ui.Row(8, change, recheck) : Ui.Row(8, change, Ui.Button(L("Delete"), () => { app.Key.Remove(); app.AIChanged(); }, height: 32), recheck);
        }
        var card = Card(Icons.Key, title, desc, control);
        if (desc is not null && card is DockPanel dock && dock.Children.OfType<StackPanel>().LastOrDefault() is { Children.Count: > 1 } text && text.Children[1] is TextBlock line)
            line.Foreground = color;
        var rows = new List<FrameworkElement> { card };
        // A pasted key that belongs elsewhere, before it is saved: what it is, and where it fits.
        if (keyHint is { } kh)
        {
            var (hintText, service, pasted) = kh;
            var words = Ui.Text(hintText, 13, Palette.Danger);
            FrameworkElement hint = words;
            if (service is not null)
                hint = Ui.Spread(words, Ui.Button(LF("Switch to %@", AIProvider.Named(service).Name), () => { keyHint = null; editingKey = false; keyBox.Clear(); app.SwitchService(service, pasted); }, Ui.Kind.Primary, height: 30));
            hint.Margin = new Thickness(0, 0, 0, 12);
            rows.Add(hint);
        }
        // Where it broke and the one thing that fixes it; all passed folds into the line above.
        if (key is not null && (check.IsRunning || check.Failure is not null || check.IsBusy || check.At is not null && !check.Passed))
            rows.Add(AICheckView.Steps(app, ChangeKey, recheckInStep: false));
        if (check.BalanceLine(ai.ServiceName) is { } low)
        {
            var strip = Ui.Spread(Ui.Text(low, 13, Palette.WarnIcon), Ui.Button(L("Add credits"), () => AICheckView.Open(AICheckView.TopUp(p)), height: 30));
            rows.Add(new Border { Background = Palette.WarnBg, CornerRadius = new CornerRadius(10), Padding = new Thickness(12, 8, 8, 8), Margin = new Thickness(0, 4, 0, 12), Child = strip });
        }
        // Where to get one, while there is none.
        if (p.Site is { } site && key is null)
            rows.Add(Card(null, LF("Open %@", c.Name), new Uri(site).Host, Ui.IconButton(Icons.OpenExternal, LF("Open %@", c.Name), () => Process.Start(new ProcessStartInfo(site) { UseShellExecute = true }), Palette.Secondary, 32, 16)));
        return Group([.. rows]);
    }

    void ChangeKey() { editingKey = true; keyHint = null; keyBox.Clear(); Render(); keyBox.Focus(); }

    async Task SaveKey()
    {
        var s = app.Settings;
        if (s.AiProvider == "custom")
        {
            // The address and models typed so far, kept even before a key.
            string F(string name, string fallback) => customFields.TryGetValue(name, out var b) ? b.Text.Trim() : fallback;
            s.AiCustomBase = F("base", s.AiCustomBase);
            s.AiModels["custom"] = F("text", s.AiModels.GetValueOrDefault("custom", ""));
            s.AiHearModels["custom"] = F("hear", s.AiHearModels.GetValueOrDefault("custom", ""));
            s.AiVoiceModels["custom"] = F("voice", s.AiVoiceModels.GetValueOrDefault("custom", ""));
            s.AiCustomVoice = F("voiceName", s.AiCustomVoice);
            s.AiCustomVoiceBase = F("voiceBase", s.AiCustomVoiceBase);
            s.AiCustomHearBase = F("hearBase", s.AiCustomHearBase);
            s.AiCustomNotesBase = F("notesBase", s.AiCustomNotesBase);
            // The notes model typed by hand (no list): empty is the translation model.
            if (customFields.TryGetValue("notesModel", out var nm))
            {
                if (nm.Text.Trim().Length > 0) s.AiModels["custom.notes"] = nm.Text.Trim(); else s.AiModels.Remove("custom.notes");
            }
            s.Save();
            // Notes' own key (Separate notes server): saved here too; it goes only to the notes' address.
            if (s.AiCustomNotesOwn && notesKeyBox.Password.Trim().Length > 0 && app.AI.SaveNotesKey(notesKeyBox.Password))
            {
                notesKeyBox.Clear();
                editingNotesKey = false;
            }
        }
        var text = keyBox.Password.Trim();
        keyHint = null;
        // The prefix says whose key it is: a management key can't call models, and another
        // service's key goes there with one click (never a silent switch). A custom address may
        // well take an aggregator's key.
        if (s.AiProvider != "custom" && AICheck.Owner(text) is { } whose)
        {
            var (owner, management) = whose;
            if (management) { keyHint = (L("This is a ZenMux management key, which can't call models. Paste a key that starts with sk-payg."), null, ""); Render(); return; }
            if (owner != s.AiProvider) { keyHint = (LF("This key is for %@.", AIProvider.Named(owner).Name), owner, text); Render(); return; }
        }
        // Aggregators' keys start with sk-; Gemini, ParsPack AI Studio, and custom gateways may use any prefix.
        var okPrefix = s.AiProvider is "custom" or "gemini" or "parspack" || text.StartsWith("sk-");
        if (text.Length > 0 && okPrefix)
        {
            if (!app.Key.Save(text)) return;
            keyBox.Clear();
        }
        else if (text.Length > 0)
        {
            keyHint = (L("Paste a key that starts with sk-"), null, "");
            Render();
            return;
        }
        editingKey = false;
        app.AIChanged();
        Render();
        await Task.CompletedTask;
    }

    static FrameworkElement Keys(string combo)
    {
        return Ui.Shortcut(combo);
    }

    void Save() { app.Settings.Save(); app.SettingsChanged(); }

    static void OpenFolder(string path)
    {
        Directory.CreateDirectory(path);
        Process.Start(new ProcessStartInfo("explorer.exe", $"\"{path}\"") { UseShellExecute = true });
    }
}
