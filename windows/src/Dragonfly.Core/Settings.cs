using System.Globalization;
using System.Text.Json.Serialization;

namespace Dragonfly;

/// The app's settings, in settings.json beside the records (never an AI key: each has its own file).
public sealed class AppSettings
{
    /// What subtitles translate into; "system" follows the Windows display language.
    [JsonPropertyName("target")] public string Target { get; set; } = "system";
    /// NotesLanguage: the notes' language code; "system" is the same as the subtitles'.
    [JsonPropertyName("notesLanguage")] public string NotesLanguage { get; set; } = "system";
    /// Optional legacy text model field kept for JSON compatibility.
    [JsonPropertyName("model")] public string Model { get; set; } = "";
    /// AI service and per-service model overrides.
    [JsonPropertyName("aiProvider")] public string AiProvider { get; set; } = "gemini";
    [JsonPropertyName("aiModels")] public Dictionary<string, string> AiModels { get; set; } = [];
    [JsonPropertyName("aiHearModels")] public Dictionary<string, string> AiHearModels { get; set; } = [];
    [JsonPropertyName("aiVoiceModels")] public Dictionary<string, string> AiVoiceModels { get; set; } = [];
    [JsonPropertyName("aiCustomBase")] public string AiCustomBase { get; set; } = "";
    [JsonPropertyName("aiCustomVoiceBase")] public string AiCustomVoiceBase { get; set; } = "";
    [JsonPropertyName("aiCustomVoice")] public string AiCustomVoice { get; set; } = "";
    /// A custom service's hear model at its own address (the Mac's key); empty: the same one.
    [JsonPropertyName("aiCustomHearBase")] public string AiCustomHearBase { get; set; } = "";
    /// Custom-only mode (the Mac's key): with the custom service, Google Translate is never
    /// asked. Kept when another service is picked, but only acts on the custom one (GoogleOff).
    [JsonPropertyName("aiCustomOnly")] public bool AiCustomOnly { get; set; }
    /// A custom service's notes (the Mac's keys): Separate notes server (its own address, empty: the same one, and
    /// its own key in the `custom-notes` key file). Off keeps the address, so switching back and
    /// forth loses nothing. The notes model is AiModels["custom.notes"] (empty: the translation model).
    [JsonPropertyName("aiCustomNotesOwn")] public bool AiCustomNotesOwn { get; set; }
    [JsonPropertyName("aiCustomNotesBase")] public string AiCustomNotesBase { get; set; } = "";
    [JsonIgnore] public bool GoogleOff => AiProvider == "custom" && AiCustomOnly;
    /// Turn mic on: "both" while the mic is on (default on Windows so starting listening captures
    /// both PC audio and the room microphone), else "system". Not persisted across launches.
    [JsonIgnore] public string ListenSourceValue { get; set; } = ListenSource.Both;
    [JsonIgnore] public string Listens => ListenSource.Parse(ListenSourceValue);
    [JsonIgnore] public bool ListensToRoom => Listens == ListenSource.Room;
    [JsonIgnore] public bool HearsBoth => Listens == ListenSource.Both;
    /// "notes" (the notes window, default) or "subtitles" (the subtitle bar).
    [JsonPropertyName("view")] public string View { get; set; } = "notes";
    /// Whether Dragonfly is still in the taskbar corner was shown, after the first × on a window.
    [JsonPropertyName("trayHintShown")] public bool TrayHintShown { get; set; }
    /// the other side: let the notes window and subtitles show up in screen sharing.
    [JsonPropertyName("showInCapture")] public bool ShowInCapture { get; set; }
    [JsonPropertyName("onboarded")] public bool Onboarded { get; set; }
    /// The setup checklist (Window › Setup checklist): the onboarding heard the PC's sound / played the sample.
    [JsonPropertyName("heardSystemAudio")] public bool HeardSystemAudio { get; set; }
    [JsonPropertyName("sampleSeen")] public bool SampleSeen { get; set; }
    /// The UI language: "system", "zh-Hans", "en", "ja" or "ko".
    [JsonPropertyName("uiLanguage")] public string UiLanguage { get; set; } = "system";
    /// Subtitle text size, in px.
    [JsonPropertyName("subtitleSize")] public int SubtitleSize { get; set; } = 24;
    /// SaveMeeting (the Mac's key): keep what was heard as system.m4a in the meeting's folder.
    [JsonPropertyName("recordAudio")] public bool RecordAudio { get; set; } = true;
    /// Folder export (the Mac's keys): settled meetings are also written as Markdown into exportFolder
    /// (a path; empty until one is chosen). FolderExport.cs.
    [JsonPropertyName("exportOn")] public bool ExportOn { get; set; }
    [JsonPropertyName("exportFolder")] public string ExportFolder { get; set; } = "";
    /// Speaker ID: tell the other side's voices apart (on by default, as on the Mac).
    [JsonPropertyName("speakerVoices")] public bool SpeakerVoices { get; set; } = true;
    /// Misheard word fixes (the Mac's key): finished sentences carry the word list to the AI service,
    /// which points out misheard words (Correction). On by default; does nothing without a service.
    [JsonPropertyName("fixMisheard")] public bool FixMisheard { get; set; } = true;
    /// Ask before fixing unfamiliar names: a new name is asked about once instead of left as heard.
    [JsonPropertyName("askNames")] public bool AskNames { get; set; } = true;
    /// Interpretation: hold the talk key to speak into the meeting in its language.
    [JsonPropertyName("speak")] public bool Speak { get; set; }
    /// The talk key, a TalkKey name ("rcontrol", "f13"…): not every keyboard has right Ctrl.
    [JsonPropertyName("talkKey")] public string TalkKey { get; set; } = Dragonfly.TalkKey.Default;
    /// Language I speak: "system" or a source code.
    [JsonPropertyName("speakFrom")] public string SpeakFrom { get; set; } = "system";
    /// the other sideHearingLanguage: "room" (what the other side speaks) or a target code.
    [JsonPropertyName("speakTo")] public string SpeakTo { get; set; } = "room";
    /// The voice for each language the room hears ("en" → "hear model:US_Emma", or "system").
    [JsonPropertyName("speakVoices")] public Dictionary<string, string> SpeakVoices { get; set; } = [];
    /// The one-time "Dragonfly is still listening" notice after the panel is first collapsed while listening.
    [JsonPropertyName("toldStillListening")] public bool ToldStillListening { get; set; }
    /// Auto-end (MeetingEnd.cs), the Mac's keys: end when the meeting app hangs up; when nobody
    /// speaks, "prompt" (count down, then end), "end" or "off", after silenceMinutes.
    [JsonPropertyName("endWithApp")] public bool EndWithApp { get; set; } = true;
    [JsonPropertyName("silenceEnd")] public string SilenceEnd { get; set; } = "prompt";
    [JsonPropertyName("silenceMinutes")] public double SilenceMinutes { get; set; } = 10;
    /// When GitHub Releases last answered an update check (UpdateChecker).
    [JsonPropertyName("updateLastChecked")] public DateTimeOffset? UpdateLastChecked { get; set; }
    /// The version the update notification was last shown for: one per version.
    [JsonPropertyName("updateNotified")] public string? UpdateNotified { get; set; }
    /// The startup notification that VB-Cable holds the speaker was shown (CableDefaults.ShouldNotify);
    /// cleared when a real speaker is back.
    [JsonPropertyName("cableSpeakerNotified")] public bool CableSpeakerNotified { get; set; }
    [JsonPropertyName("diagnostics")] public bool Diagnostics { get; set; }

    [JsonIgnore] public string TargetCode => Target == "system" ? Languages.FromSystem(CultureInfo.CurrentUICulture.Name) : Target;
    /// The AI service in use, its address and models (what AIClient calls with).
    public AIConfig AIConfig() => Dragonfly.AIConfig.From(this);
    [JsonIgnore] public string NotesCode => NotesLanguage == "system" ? TargetCode : NotesLanguage;

    public static AppSettings Load()
    {
        try
        {
            if (File.Exists(Paths.Settings) && Json.Read<AppSettings>(File.ReadAllText(Paths.Settings)) is { } s) return s;
        }
        catch (Exception e) { Log.Debug($"settings: unreadable, defaults used ({e.GetType().Name})"); }
        return new AppSettings();
    }

    public void Save()
    {
        try
        {
            Directory.CreateDirectory(Paths.Root);
            File.WriteAllText(Paths.Settings, Json.Write(this));
        }
        catch (Exception e) { Log.Debug($"settings: save failed {e.GetType().Name}"); }
    }
}
