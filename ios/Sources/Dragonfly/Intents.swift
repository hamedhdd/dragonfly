import AppIntents
import Foundation

// Quick start: Start Listening for the Action button, Control Center and Siri, and the Live Activity's Pause and
// End & Save Notes. Compiled into the app and into the DragonflyLive extension (its Control Center button
// names the intent); every intent runs in the app, which hands it to AppModel through `IntentHub`.

@MainActor
enum IntentHub {
    /// Set by AppModel. An intent that comes before it (the app launched by the intent) is kept
    /// in `pending` and run once AppModel is there.
    static var run: ((Action) -> Void)? {
        didSet { if let run, let p = pending { pending = nil; run(p) } }
    }
    static var pending: Action?

    enum Action { case start, stop, togglePause }

    static func send(_ a: Action) {
        if let run { run(a) } else { pending = a }
    }
}

struct StartListeningIntent: AppIntent {
    static let title: LocalizedStringResource = "Start listening"
    static let description = IntentDescription("Listen to the room with the microphone for live bilingual subtitles and notes")
    /// The microphone starts with the app in front: iOS won't start recording from the background.
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentHub.send(.start)
        return .result()
    }
}

struct StopListeningIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "End and summarize"
    static let description = IntentDescription("End the live meeting and generate notes if an AI key is set")

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentHub.send(.stop)
        return .result()
    }
}

struct PauseListeningIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Pause or resume listening"
    static let isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        IntentHub.send(.togglePause)
        return .result()
    }
}

#if !DRAGONFLY_LIVE
/// Siri and Spotlight (the app's only; the extension builds with DRAGONFLY_LIVE). Phrases in the languages people ask in; each must name the app.
struct DragonflyShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: StartListeningIntent(), phrases: [
            "Start listening with \(.applicationName)",
            "\(.applicationName) start listening",
        ], shortTitle: "Start listening", systemImageName: "mic.fill")
        AppShortcut(intent: StopListeningIntent(), phrases: [
            "End meeting with \(.applicationName)",
            "Stop \(.applicationName)",
        ], shortTitle: "End and summarize", systemImageName: "stop.fill")
    }
}
#endif
