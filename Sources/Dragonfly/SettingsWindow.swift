import AppKit
import Carbon.HIToolbox
import SwiftUI

enum SettingsSection: String, CaseIterable, Identifiable {
    case overlay, language, words, speak, records, ai, diagnostics
    var id: String { rawValue }
    var title: String {
        switch self {
        case .overlay: L("Display")
        case .language: L("Language")
        case .words: L("Word list")
        case .speak: L("Interpreting")
        case .records: L("General")
        case .ai: L("AI Service")
        case .diagnostics: L("Diagnostics")
        }
    }
    var icon: String {
        switch self {
        case .overlay: "captions.bubble"
        case .language: "globe"
        case .words: "character.book.closed"
        case .speak: "mic"
        case .records: "gearshape"
        case .ai: "key"
        case .diagnostics: "waveform.path.ecg"
        }
    }
}

// MARK: - Building blocks

/// A white card of rows separated by hairlines, like System Settings.
struct SettingsCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
    }
}

struct SettingsRow<Trailing: View>: View {
    let title: String
    var detail: String? = nil
    var divider = true
    /// A small state mark before the title, e.g. Them 's.
    var mark: AnyView? = nil
    @ViewBuilder var trailing: Trailing
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if let mark { mark }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13)).foregroundStyle(Palette.ink)
                    if let detail {
                        Text(detail).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                    }
                }
                Spacer(minLength: 12)
                trailing
            }
            .padding(.horizontal, 16).padding(.vertical, 6)
            .frame(minHeight: 46)
            if divider { Divider().padding(.leading, 16) }
        }
    }
}

/// A few mutually exclusive choices side by side, the chosen one raised.
struct Segments: View {
    let options: [(id: String, title: String)]
    let value: String
    var fill = false
    /// Darker on a grey card, where `Palette.fill` would vanish.
    var track = Palette.fill
    let onPick: (String) -> Void
    var body: some View {
        HStack(spacing: 2) {
            ForEach(options, id: \.id) { o in
                let on = o.id == value
                Button { onPick(o.id) } label: {
                    Text(o.title).font(.system(size: 12, weight: on ? .semibold : .regular))
                        .foregroundStyle(on ? Palette.ink : Palette.secondary).lineLimit(1)
                        .padding(.horizontal, fill ? 6 : 10).frame(maxWidth: fill ? .infinity : nil).frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 7).fill(on ? Color.white : .clear)
                            .shadow(color: .black.opacity(on ? 0.08 : 0), radius: 1.5, y: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(3)
        .background(RoundedRectangle(cornerRadius: 9).fill(track))
        .fixedSize(horizontal: !fill, vertical: false)
    }
}

/// Subtitle bar: shown while someone talks, or always. Settings and the menu bar panel.
@MainActor func overlayAutoSegments(model: AppModel, fill: Bool = false, track: Color = Palette.fill) -> some View {
    Segments(options: [("auto", L("While someone talks")), ("always", L("Always"))],
                    value: model.settings.overlayAuto ? "auto" : "always", fill: fill, track: track) { model.setOverlayAuto($0 == "auto") }
}

/// Subtitle bar: how long it waits after the last words before tucking away.
@MainActor func hideAfterSegments(settings: AppSettings, fill: Bool = false, track: Color = Palette.fill) -> some View {
    Segments(options: [2.0, 4, 8].map { (String(Int($0)), L("\(Int($0)) s")) },
             value: String(Int(settings.overlayHideAfter)), fill: fill, track: track) { settings.overlayHideAfter = Double($0) ?? 4 }
}

/// The choices.
let subtitleOptions: [(id: String, title: String)] = [("both", L("Both")), ("translation", L("Translation")), ("original", L("Original"))]

/// A grey pill that opens a menu: the value and a small chevron.
struct PillMenu: View {
    let value: String
    let options: [(id: String, title: String)]
    let onPick: (String) -> Void
    var body: some View {
        Menu {
            ForEach(options, id: \.id) { o in Button(o.title) { onPick(o.id) } }
        } label: {
            HStack(spacing: 6) {
                Text(value).font(.system(size: 13)).foregroundStyle(Palette.ink).lineLimit(1)
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(Palette.ground))
            .contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
    }
}

struct SoftButton: View {
    let title: String
    var dark = false
    /// White, for a button sitting on a grey card.
    var onGrey = false
    let action: () -> Void
    init(_ title: String, dark: Bool = false, onGrey: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.dark = dark
        self.onGrey = onGrey
        self.action = action
    }
    var body: some View {
        Button(action: action) {
            Text(title).font(.system(size: 12, weight: .semibold))
                .foregroundStyle(dark ? Color.white : Palette.ink)
                .padding(.horizontal, 12).frame(height: 28)
                .background(RoundedRectangle(cornerRadius: 7).fill(dark ? Palette.ink : onGrey ? Color.white : Color(white: 0.925)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Shortcut field

/// Shows a shortcut as key caps; click it, then press the new keys (esc cancels).
/// The talk key also accepts the right ⌥ on its own.
struct ShortcutField: View {
    @ObservedObject var model: AppModel
    let role: AppModel.ShortcutRole
    @State private var recording = false
    @State private var error: String?
    @State private var monitor: Any?
    @State private var rightDown = false

    private var current: Shortcut { role == .talk ? model.settings.talkKey : model.settings.toggleKey }
    private var standard: Shortcut { role == .talk ? .defaultTalk : .defaultToggle }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            HStack(spacing: 6) {
                if current != standard && !recording {
                    Button { error = model.setShortcut(standard, for: role) } label: {
                        Image(systemName: "arrow.counterclockwise").font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Palette.secondary).frame(width: 24, height: 24).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help("Reset (\(standard.display))")
                }
                Button { recording ? stop() : start() } label: {
                    HStack(spacing: 4) {
                        if recording {
                            Text(role == .talk ? L("Press a combination, or right ⌥ alone") : L("Press a new combination"))
                                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.accentInk)
                        } else {
                            ForEach(Array(current.keys.enumerated()), id: \.offset) { KeyCap($0.element) }
                        }
                    }
                    .padding(.horizontal, 8).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 7).fill(recording ? Palette.accentPale : Palette.ground))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(recording ? Palette.accent : .clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(recording ? L("Press esc to cancel") : L("Click to change"))
            }
            if let error {
                Text(error).font(.system(size: 11)).foregroundStyle(Palette.accentInk)
            }
        }
        .onDisappear { stop() }
        // Another app grabbed the keys (its launcher came up): stop waiting for them.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in stop() }
    }

    private func start() {
        error = nil
        recording = true
        rightDown = false
        model.suspendShortcuts(true)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { e in
            handle(e)
            return nil
        }
    }

    private func stop() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard recording else { return }
        recording = false
        model.suspendShortcuts(false)
    }

    private func handle(_ e: NSEvent) {
        let flags = e.modifierFlags.intersection(.deviceIndependentFlagsMask)
        switch e.type {
        case .keyDown:
            if e.keyCode == UInt16(kVK_Escape) && flags.isEmpty { stop(); return }
            commit(Shortcut(keyCode: e.keyCode, flags: flags))
        case .flagsChanged:
            if role == .talk && e.keyCode == UInt16(kVK_RightOption) {
                // Right ⌥ pressed and released with nothing else: that's the choice.
                if e.modifierFlags.rawValue & 0x40 != 0 { rightDown = true } else if rightDown { commit(.rightOption) }
            } else {
                rightDown = false
            }
        default:
            break
        }
    }

    private func commit(_ s: Shortcut) {
        error = model.setShortcut(s, for: role)
        stop()
    }
}

/// is missing for the right ⌥ key: one line and a button.
struct TalkKeyPermissionRow: View {
    @ObservedObject var model: AppModel
    var body: some View {
        SettingsRow(title: L("One more step: allow “Input Monitoring”"),
                    detail: L("“Hold right ⌥ to talk” needs this. Turn on \(appDisplayName) in System Settings, then come back")) {
            SoftButton(L("Allow"), dark: true) { model.allowTalkKey() }
        }
    }
}

/// A check, an exclamation mark, or (speaking off) a grey dash, in a small circle.
struct HealthMark: View {
    let ok: Bool
    let on: Bool
    /// On a tinted problem row the pale circle would vanish.
    var onTint = false
    var body: some View {
        ZStack {
            Circle().fill(onTint ? Color.white : !ok ? Palette.accentPale : on ? Palette.okPale : Palette.fill)
            Image(systemName: !ok ? "exclamationmark" : on ? "checkmark" : "minus")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(!ok ? Palette.accent : on ? Palette.ok : Palette.tertiary)
        }
        .frame(width: 20, height: 20)
    }
}

// MARK: - Virtual microphone checklist

/// The one place the virtual mic is set up: onboarding step 4 and the settings window.
/// Not ready → a three-step checklist with one button that does the next step.
/// Ready → one line with a status dot and the sound test.
struct MicSetupCard: View {
    @ObservedObject var installer: VirtualMicInstaller
    /// Re-read the device list when the app's copy changes.
    var deviceName: String?

    private var onDisk: Bool { installer.isOnDisk || deviceName != nil }
    private var loaded: Bool { deviceName != nil }

    var body: some View {
        if loaded && installer.passed && installer.state != .testing {
            ready
        } else {
            checklist
        }
    }

    private var ready: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Circle().fill(Color(red: 0.12, green: 0.62, blue: 0.33)).frame(width: 9, height: 9)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Virtual microphone ready").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text("\(deviceName ?? "BlackHole 2ch") · sound test passed, they can hear you").font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                }
                Spacer()
                SoftButton(L("Try Again")) { installer.runTest() }
            }
            if let t = installer.test { TestResultView(result: t) }
        }
        .padding(16)
    }

    private var checklist: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Virtual microphone").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
                Spacer()
                Text(statusTag).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(installer.busy ? Palette.accentInk : Palette.tertiary)
            }
            step(1, L("Install"), L("Enter your Mac password once"), done: onDisk,
                 active: installer.state == .downloading || installer.state == .installing,
                 activeText: installer.state == .downloading ? L("Downloading…") : L("Installing…"))
            step(2, L("Load it"), L("Audio cuts out for about 1 s"), done: loaded,
                 active: installer.state == .reloading, activeText: L("Loading…"))
            step(3, L("Sound Test"), L("Plays a phrase to check they can hear it"), done: installer.passed,
                 active: installer.state == .testing, activeText: L("Testing…"))
            if let t = installer.test, !t.heard, installer.state != .testing {
                TestResultView(result: t)
            }
            if case .failed(let msg) = installer.state {
                Text(msg).font(.system(size: 12)).foregroundStyle(Palette.accentInk)
            }
            if !installer.busy {
                SoftButton(buttonTitle, dark: true) { installer.next() }
            }
        }
        .padding(16)
    }

    private var statusTag: String {
        if installer.busy { return L("In progress") }
        if !onDisk { return L("Not installed") }
        if !loaded { return L("Not loaded yet") }
        return installer.test == nil ? L("Not tested yet") : L("No sound heard")
    }

    private var buttonTitle: String {
        if !onDisk { return L("Install") }
        if !loaded { return L("Load it") }
        return installer.test == nil ? L("Sound Test") : L("Try Again")
    }

    private func step(_ n: Int, _ title: String, _ detail: String, done: Bool, active: Bool, activeText: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? Palette.ink : active ? Palette.accentPale : Palette.ground)
                if done {
                    Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                } else if active {
                    ProgressView().controlSize(.mini)
                } else {
                    Text("\(n)").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.secondary)
                }
            }
            .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(active ? activeText : title).font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(done || active ? Palette.ink : Palette.secondary)
                if !done && !active {
                    Text(detail).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                }
            }
            .padding(.top, 2)
        }
    }
}

struct TestResultView: View {
    let result: VirtualMicInstaller.TestResult
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            if result.heard { HStack(alignment: .center, spacing: 2) {
                ForEach(Array(result.levels.enumerated()), id: \.offset) { _, l in
                    Capsule().fill(result.heard ? Palette.accent : Color(white: 0.8))
                        .frame(width: 3, height: max(3, CGFloat(min(1, l * 2.5)) * 24))
                }
            }
            .frame(height: 24) }
            if result.heard {
                (Text("They will hear: ") + Text(result.text.isEmpty ? L("a sound") : "“\(result.text)”").bold())
                    .font(.system(size: 12)).foregroundStyle(Palette.ink)
            } else {
                Text(result.problem ?? L("The virtual microphone got no sound; try again")).font(.system(size: 12)).foregroundStyle(Palette.accentInk)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 9).fill(result.heard ? Palette.ground : Palette.accentPale))
    }
}

// MARK: - Settings window

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var installer: VirtualMicInstaller

    var body: some View {
        HStack(spacing: 0) {
            sidebar.frame(width: 190)
            ScrollView { page }
        }
        .frame(width: 720, height: 600)
        .background(Color(red: 0.965, green: 0.969, blue: 0.976))
    }

    /// The current section without the scroll view (also drawn by the `settingsRender` debug command).
    var page: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text(model.settingsSection.title).font(.system(size: 20, weight: .bold)).foregroundStyle(Palette.ink)
                Spacer()
                if model.settingsSection == .ai { AIServiceMenu(model: model, settings: settings) }
                if model.settingsSection == .speak {
                    Toggle("Translate what I say for them", isOn: Binding(get: { settings.speakEnabled }, set: { model.enableSpeaking($0) }))
                        .toggleStyle(.switch).labelsHidden().tint(Palette.ink)
                }
            }
            switch model.settingsSection {
            case .speak: speak
            case .overlay: overlay
            case .language: LanguageSettings(model: model, settings: settings)
            case .words: WordListSettings(model: model, settings: settings, vocabulary: model.vocabulary, ai: model.ai)
            case .records: records
            case .ai: AISettingsView(model: model, ai: model.ai, settings: settings)
            case .diagnostics: DiagnosticsView(diagnostics: model.diagnostics, service: settings.aiConfig)
            }
        }
        .padding(.leading, 12).padding(.trailing, 28).padding(.top, 40).padding(.bottom, 28)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(SettingsSection.allCases.filter { $0 != .diagnostics || settings.diagnostics }) { s in
                let on = s == model.settingsSection
                if s == .diagnostics {
                    Rectangle().fill(Palette.line).frame(height: 1).padding(.horizontal, 10).padding(.vertical, 6)
                }
                Button { model.settingsSection = s } label: {
                    HStack(spacing: 10) {
                        Image(systemName: s.icon).font(.system(size: 13))
                            .foregroundStyle(on ? Palette.accent : Palette.secondary).frame(width: 18)
                        Text(s.title).font(.system(size: 13, weight: on ? .semibold : .regular)).foregroundStyle(Palette.ink)
                        Spacer()
                        if s == .speak && settings.speakEnabled && model.virtualMic == nil {
                            Circle().fill(Palette.accent).frame(width: 6, height: 6)
                        }
                    }
                    .padding(.horizontal, 10).frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 8).fill(on ? Color.white : .clear))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(on ? Palette.line : .clear, lineWidth: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
            // Diagnostics is for chasing slowness: off it leaves no trace in the sidebar.
            HStack(spacing: 8) {
                Text("Diagnostics").font(.system(size: 12)).foregroundStyle(settings.diagnostics ? Palette.ink : Palette.secondary)
                    .fixedSize()
                Toggle("Diagnostics", isOn: Binding(get: { settings.diagnostics }, set: { model.setDiagnostics($0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.mini).tint(Palette.ink)
                Spacer()
                Text(Self.version).font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.tertiary).fixedSize()
            }
            .padding(.horizontal, 10).padding(.top, 10)
            .overlay(alignment: .top) { Rectangle().fill(Palette.line).frame(height: 1) }
        }
        .padding(.horizontal, 10).padding(.top, 44).padding(.bottom, 14)
    }

    private static let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""

    // MARK: Sections

    /// One card says whether the room hears you; it opens into a checklist only when something
    /// is wrong. Below it, plain settings: what you say with, and which microphones.
    private var speak: some View {
        VStack(alignment: .leading, spacing: 14) {
            if model.virtualMic == nil {
                SettingsCard { MicSetupCard(installer: installer, deviceName: nil) }
            } else {
                speakHealth
            }
            group(L("Speaking")) {
                SettingsRow(title: L("Hold to talk")) { ShortcutField(model: model, role: .talk) }
                // Hands-free runs only while listening, and pauses with the room mic on (`AppModel.handsFreeSetting`).
                SettingsRow(title: L("Hands-free"),
                            detail: !settings.speakHandsFree ? L("Translates as you speak, sent after a 1-second pause")
                                : settings.hearsRoom ? L("Paused while the mic is on") : model.running ? L("Translates as you speak, sent after a 1-second pause") : L("Starts when you start listening")) {
                    Toggle("Hands-free", isOn: $settings.speakHandsFree)
                        .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
                }
                SettingsRow(title: L("You speak \(settings.speakFromLang.name), they hear")) {
                    PillMenu(value: settings.speakTo == "room" ? L("Follow them (\(targetName(model.speak.targetCode)))") : targetName(settings.speakTo),
                             options: [("room", L("Follow them"))] + targetLanguages.map { ($0.code, $0.name) }) {
                        settings.speakTo = $0
                        model.objectWillChange.send()
                    }
                }
                VoiceSection(model: model, settings: settings, ai: model.ai)
            }
            if model.virtualMic != nil { micSettings }
        }
        .sheet(isPresented: $model.speakTestShown) {
            SpeakTestView(model: model, tester: model.speakTester) {
                if model.speakTester.busy { model.speakTester.cancel() }
                model.speakTestShown = false
            }
        }
        .sheet(item: $model.micGuide) { user in
            MicGuideView(model: model, bundleID: user.bundleID, name: user.name) { model.micGuide = nil }
        }
    }

    private func group<C: View>(_ title: String, @ViewBuilder _ content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.tertiary).padding(.horizontal, 4)
            SettingsCard { content() }
        }
        .padding(.top, 4)
    }

    /// Something keeping the room from hearing you, with the one button that fixes it.
    private struct SpeakProblem: Identifiable {
        let id: String
        let text: String
        let button: String
        let action: () -> Void
    }

    private var speakProblems: [SpeakProblem] {
        var out: [SpeakProblem] = []
        if settings.speakEnabled && model.talkNeedsPermission {
            out.append(.init(id: "key", text: L("The key needs Input Monitoring"), button: L("Allow"), action: model.allowTalkKey))
        }
        // A switched-away or never-restored system mic matters even with speaking off.
        let virtual = model.virtualMic?.name ?? "BlackHole 2ch"
        switch model.systemMicState {
        case .notRestored:
            out.append(.init(id: "sysmic", text: L("System mic is still \(virtual); other apps can't hear you"), button: L("Restore"), action: model.restoreSystemMic))
        case .moved(let to):
            out.append(.init(id: "sysmic", text: L("System mic changed to \(to)"), button: L("Switch back"), action: model.switchSystemMic))
        case .off where model.wantsSystemMic:
            out.append(.init(id: "sysmic", text: L("System mic isn't \(virtual) yet"), button: L("Switch"), action: model.switchSystemMic))
        default: break
        }
        if settings.speakEnabled {
            for user in model.micUsers where user.state.isOther {
                let text: String
                if case .otherMic(let mic) = user.state, !mic.isEmpty { text = L("\(user.name) still uses \(mic)") }
                else { text = L("\(user.name) isn't on the virtual mic") }
                out.append(.init(id: user.bundleID, text: text, button: L("How to fix"), action: { model.micGuide = user }))
            }
        }
        return out
    }

    /// What already works, listed above the problems so the broken step reads in context.
    private var speakOK: [String] {
        var out = [L("Virtual mic \(model.virtualMic?.name ?? "BlackHole 2ch")")]
        if case .switched = model.systemMicState { out.append(L("System mic switched; it goes back when you turn this off")) }
        if settings.speakEnabled {
            out += model.micUsers.filter { $0.state == .virtualMic }.map { L("\($0.name) is on the virtual mic") }
        }
        return out
    }

    private var speakHealth: some View {
        let problems = speakProblems
        let on = settings.speakEnabled
        let ok = problems.isEmpty
        return SettingsCard {
            HStack(spacing: 12) {
                HealthMark(ok: ok, on: on)
                VStack(alignment: .leading, spacing: 2) {
                    Text(!ok ? L("People online can't hear you") : on ? L("People online can hear you") : L("Interpreting is off"))
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(ok ? Palette.ink : Palette.accentInk)
                    Text(latencyLine).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                Button { model.speakTestShown = true } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "play.fill").font(.system(size: 9))
                        Text("Try it").font(.system(size: 12, weight: .semibold))
                    }
                    .foregroundStyle(ok ? Color.white : Palette.ink).padding(.horizontal, 12).frame(height: 28)
                    .background(RoundedRectangle(cornerRadius: 7).fill(ok ? Palette.ink : Palette.fill))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Say one sentence, hear what they hear, and see how long each step takes")
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            if !ok {
                ForEach(speakOK, id: \.self) { line in
                    Divider().padding(.leading, 16)
                    HStack(spacing: 12) {
                        HealthMark(ok: true, on: true)
                        Text(line).font(.system(size: 13)).foregroundStyle(Palette.ink)
                        Spacer()
                    }
                    .padding(.horizontal, 16).frame(minHeight: 40)
                }
                ForEach(problems) { p in
                    Divider().padding(.leading, 16)
                    HStack(spacing: 12) {
                        HealthMark(ok: false, on: true, onTint: true)
                        Text(p.text).font(.system(size: 13)).foregroundStyle(Palette.accentInk)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 8)
                        SoftButton(p.button, dark: true, action: p.action)
                    }
                    .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 46)
                    .background(Palette.accentPale)
                }
            }
        }
        // The tinted problem rows would otherwise square off the card's corners.
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(ok ? Color.clear : Palette.accent.opacity(0.35), lineWidth: 1))
    }

    /// The last measured press, else what to expect.
    private var latencyLine: String {
        guard let v = model.lastSpeakLatency else {
            // Measured with : the AI service's voice ~3 s after release, the Mac's ~1 s.
            let mac = model.voiceID(for: model.speak.targetCode)?.hasPrefix("system:") ?? true
            return mac ? L("Hold to talk; about 1 s after you let go, they hear the translation") : L("Hold to talk; about 3 s after you let go, they hear the translation")
        }
        return L("Last time: they heard the translation \(String(format: "%.1f", v)) s after you let go")
    }

    /// : the virtual mic as the system default while speaking, the real mic Dragonfly records
    /// from, and where the spoken translation goes. Their state shows in the card above.
    private var micSettings: some View {
        let virtual = model.virtualMic?.name ?? "BlackHole 2ch"
        let inputs = model.systemMic.realInputs
        // A chosen mic that's unplugged reads as until it's back.
        let chosen = inputs.first { $0.uid == settings.speakMic }?.name
        let auto = model.systemMic.recordingDevice?.name
        return group(L("Microphone")) {
            SettingsRow(title: L("Switch the system mic to \(virtual) while on")) {
                Toggle("Switch the system microphone", isOn: Binding(get: { settings.autoSystemMic }, set: { model.setAutoSystemMic($0) }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
            }
            SettingsRow(title: L("\(appDisplayName) listens through")) {
                PillMenu(value: chosen ?? (auto.map { L("Auto (\($0))") } ?? L("Auto")),
                         options: [("", L("Auto"))] + inputs.map { ($0.uid, $0.name) }) {
                    settings.speakMic = $0
                }
            }
            // Only virtual mics: the translation is for the people online, never the speakers.
            SettingsRow(title: L("Send the translation to"), detail: L("Only people online hear it, never the speakers"), divider: false) {
                PillMenu(value: outputName,
                         options: [("", L("Virtual microphone (auto)"))] + model.outputs.filter(\.isVirtualMic).map { ($0.uid, $0.name) }) {
                    settings.speakOutput = $0
                    model.applySystemMic()
                }
            }
        }
    }

    private var outputName: String {
        if settings.speakOutput.isEmpty { return L("Virtual microphone (auto)") }
        return model.outputs.first { $0.uid == settings.speakOutput && $0.isVirtualMic }?.name ?? L("Virtual microphone (auto)")
    }

    private var overlay: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsRow(title: L("While listening, show"), detail: L("Every mode still saves the meeting and writes notes")) {
                    Segments(options: [("notes", L("Live notes")), ("bar", L("Subtitle bar")), ("none", L("None"))],
                             value: settings.displayMode) { model.setDisplayMode($0) }
                }
                SettingsRow(title: L("Switch display"), detail: model.toggleKeyTaken ? L("Taken by another app; click to change") : L("Live notes → Subtitle bar → None"), divider: false) {
                    ShortcutField(model: model, role: .toggle)
                }
            }
            Text("Live notes").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.secondary).padding(.top, 4)
            SettingsCard {
                SettingsRow(title: L("Show when sharing screen"), detail: L("Recordings too. When off, only you see the notes window"), divider: false,
                            mark: AnyView(CapturableMark(on: settings.notesCapturable, size: 8).frame(width: 16, height: 16))) {
                    Toggle("Show when sharing screen", isOn: Binding(get: { settings.notesCapturable }, set: { model.setNotesCapturable($0) }))
                        .toggleStyle(.switch).labelsHidden().tint(Palette.accent)
                }
            }
            Text("Subtitle bar").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.secondary).padding(.top, 4)
            SettingsCard {
                SettingsRow(title: L("Show subtitle bar")) {
                    overlayAutoSegments(model: model)
                }
                if settings.overlayAuto {
                    SettingsRow(title: L("Tuck away after quiet for")) {
                        hideAfterSegments(settings: settings)
                    }
                }
                SettingsRow(title: L("Position and size"), detail: L("Hover to drag it; drag the bottom-right corner to resize"), divider: false) {
                    SoftButton(L("Reset")) { model.overlay.resetPosition() }
                }
            }
        }
    }

    private var records: some View {
        VStack(alignment: .leading, spacing: 14) {
            SettingsCard {
                SettingsRow(title: L("Save meeting audio"), detail: L("Stored only on this Mac")) {
                    Toggle("Save meeting audio", isOn: $settings.recordAudio)
                        .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
                }
                SettingsRow(title: L("Open the microphone when listening starts"), detail: L("Off: only the Mac's audio; open it by hand when a meeting starts")) {
                    Toggle("Open the microphone when listening starts", isOn: $settings.autoMicOnStart)
                        .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
                }
                SettingsRow(title: L("Speaker identification"), detail: L("Labels lines Speaker 1, 2… by voice, on this Mac only")) {
                    Toggle("Speaker identification", isOn: $settings.speakerVoices)
                        .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
                }
                SettingsRow(title: L("Speaker on every line"), detail: L("Repeat the tag on every line, not only when the speaker changes")) {
                    Toggle("Speaker on every line", isOn: $settings.speakerEveryLine)
                        .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
                        .disabled(!settings.speakerVoices)
                }
                SettingsRow(title: L("Remember speakers"), detail: L("Recognizes people by voice, on this Mac only")) {
                    Toggle("Remember speakers", isOn: $settings.speakerMemory)
                        .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
                }
                SettingsRow(title: L("People"), detail: L("\(model.speakerProfiles.count) saved · voiceprints and notes")) {
                    SoftButton(L("Manage")) { model.speakerLibraryShown = true }
                }
                SettingsRow(title: L("Records folder"), divider: false) {
                    SoftButton(L("Open")) { NSWorkspace.shared.open(model.store.root) }
                }
            }
            Text("After the meeting").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.secondary).padding(.top, 4)
            FolderExportSettings(model: model, settings: settings, exporter: model.folderExport)
            Text("Imported files").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.secondary).padding(.top, 4)
            SettingsCard {
                SettingsRow(title: L("Spoken in the file"), detail: L("Translated into your Translate to language")) {
                    Picker("Spoken in the file", selection: $settings.importLanguage) {
                        Text("Auto-detect").tag("auto")
                        ForEach(sourceLanguages, id: \.locale) { Text($0.name).tag($0.locale) }
                    }
                    .labelsHidden().fixedSize()
                }
                SettingsRow(title: L("Write notes when done"),
                            detail: Recognition.cloudOnly ? L("Both file transcription and notes require a AI key") : L("Needs a AI key; the transcript works without one"),
                            divider: false) {
                    Toggle("Write notes when done", isOn: $settings.importNotes)
                        .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
                }
            }
            Text("End Meeting").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.secondary).padding(.top, 4)
            SettingsCard {
                SettingsRow(title: L("End when the meeting app hangs up"), detail: L("Zoom, Tencent Meeting, Lark, Teams and others")) {
                    Toggle("End when the meeting app hangs up", isOn: $settings.endWithApp)
                        .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
                }
                SettingsRow(title: L("When no one speaks"), detail: L("Counts recognized words, not background music"), divider: settings.silenceEnd != "off") {
                    Segments(options: [("prompt", L("Ask, then end")), ("end", L("End")), ("off", L("Keep going"))],
                             value: settings.silenceEnd) { settings.silenceEnd = $0 }
                }
                if settings.silenceEnd != "off" {
                    SettingsRow(title: L("Silent for"), divider: false) {
                        Segments(options: [5.0, 10, 15, 30].map { (String(Int($0)), L("\(Int($0)) min")) },
                                 value: String(Int(settings.silenceMinutes))) { settings.silenceMinutes = Double($0) ?? 10 }
                    }
                }
            }
            AppRows(updates: model.updates, loginItem: model.loginItem, model: model)
        }
        .sheet(isPresented: $model.speakerLibraryShown) {
            SpeakerLibraryView(model: model)
        }
    }
}
