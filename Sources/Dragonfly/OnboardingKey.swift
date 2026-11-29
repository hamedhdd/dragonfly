import AppKit
import SwiftUI

/// Onboarding step 3: connect an AI key (Google Gemini by default). Notes, AI translation and
/// natural voices use it, but it comes after the sample meeting once people have seen what the app
/// does. Skipping is allowed: "Skip for now" first shows what still works and what waits for a key.
struct OnboardingKeyStep: View {
    @ObservedObject var model: AppModel
    @ObservedObject var ai: AIClient
    @ObservedObject var settings: AppSettings
    /// "Skip for now" was clicked: the card shows what skipping leaves out until Back or OK, skip for now.
    @Binding var skipping: Bool
    @State private var draft = ""
    @State private var clipboardEmpty = false
    /// A pasted key that belongs elsewhere: what it is, and (for another service's key) where it fits.
    @State private var keyHint: (text: String, service: AIProvider.Kind?, key: String)?
    /// Showing another service instead of Google Gemini.
    private var other: Bool { settings.provider.id != .gemini }

    private static let others: [AIProvider] = [.parspack, .offline, .openrouter, .zenmux]

    static let platform = AIProvider.gemini.site!

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if other && !skipping {
                VStack(alignment: .leading, spacing: 8) {
                    Text(L("Use another service")).font(.system(size: 26, weight: .bold)).foregroundStyle(Palette.ink)
                    Text(L("Notes and translation work out of the box with recommended models selected.")).font(.system(size: 14)).foregroundStyle(Palette.secondary)
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Connect Google Gemini for live notes & translation")).font(.system(size: 26, weight: .bold)).foregroundStyle(Palette.ink)
                    HStack(spacing: 6) {
                        let items = Recognition.cloudOnly
                            ? [L("Live translated subtitles"), L("Live notes"), L("Natural interpreting voice")]
                            : [L("Live notes"), L("Sharper translation"), L("Natural interpreting voice")]
                        ForEach(items, id: \.self) { item in
                            Text("✓ " + item).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.ok)
                                .padding(.horizontal, 8).padding(.vertical, 3)
                                .background(RoundedRectangle(cornerRadius: 6).fill(Palette.okPale))
                        }
                    }
                }
            }
            if case .ok = ai.keyState { connected } else if skipping { withoutKey } else if other { otherEntry } else { entry }
            if !skipping, !isConnected {
                HStack(spacing: 10) {
                    if other {
                        Button(L("‹ Use Google Gemini instead")) { switchTo(.gemini) }.buttonStyle(.plain)
                            .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    } else {
                        Text(L("Free tier available")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.accentInk)
                            .padding(.horizontal, 9).padding(.vertical, 3)
                            .background(Capsule().fill(Palette.accentPale))
                        Text(L("Supports AI Studio (AIza…) & Vertex AI Express (AQ.…) keys"))
                            .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                        Spacer()
                        Button(L("Use another service?")) { switchTo(.parspack) }.buttonStyle(.plain)
                            .font(.system(size: 12)).foregroundStyle(Palette.secondary).underline()
                    }
                }
            }
        }
    }

    private var isConnected: Bool { if case .ok = ai.keyState { true } else { false } }

    private func switchTo(_ p: AIProvider) {
        draft = ""
        clipboardEmpty = false
        keyHint = nil
        guard settings.aiProvider != p.id.rawValue else { return }
        settings.aiProvider = p.id.rawValue
        model.applyAIService()
    }

    // MARK: Another service

    private var otherEntry: some View {
        let p = settings.provider
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Segments(options: Self.others.map { ($0.id.rawValue, $0.name) }, value: p.id.rawValue) { id in
                    switchTo(AIProvider.named(id))
                }
                Spacer()
                if let site = p.site {
                    Button { NSWorkspace.shared.open(site) } label: {
                        HStack(spacing: 5) {
                            Text(L("Open \(p.name)"))
                            Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                        }
                        .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                        .padding(.horizontal, 14).frame(height: 34)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.fill))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            if p.id == .offline {
                HStack(spacing: 12) {
                    Text(L("Connects to a local Whisper server at 127.0.0.1:18421 without an API key."))
                        .font(.system(size: 13)).foregroundStyle(Palette.secondary)
                    Spacer()
                    SoftButton(ai.aiCheck.running ? L("Checking…") : L("Check connection"), dark: true) {
                        Task { await ai.check() }
                    }
                    .disabled(ai.aiCheck.running)
                }
                status
            } else {
                keyField(placeholder: L("Paste \(p.name) key"))
                status
            }
        }
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.line, lineWidth: 1))
    }

    // MARK: Not connected yet

    private var entry: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                number(1)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("Create a Google Gemini API key")).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(L("Sign in to Google AI Studio and click “Create API key”")).font(.system(size: 12)).foregroundStyle(Palette.tertiary)
                }
                Spacer()
                Button { NSWorkspace.shared.open(Self.platform) } label: {
                    HStack(spacing: 5) {
                        Text(L("Open Google AI Studio"))
                        Image(systemName: "arrow.up.right").font(.system(size: 10, weight: .semibold))
                    }
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                    .padding(.horizontal, 14).frame(height: 34)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Palette.fill))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 18)
            Divider()
            HStack(alignment: .top, spacing: 14) {
                number(2)
                VStack(alignment: .leading, spacing: 10) {
                    Text(L("Copy your API key and paste it here")).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                    keyField(placeholder: "AIza… / AQ.…")
                    status
                }
            }
            .padding(.top, 18)
        }
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.line, lineWidth: 1))
    }

    @ViewBuilder private var status: some View {
        if let hint = keyHint {
            HStack(spacing: 8) {
                line(Palette.error, hint.text, Palette.accentInk)
                Spacer()
                if let other = hint.service {
                    SoftButton(L("Switch to \(AIProvider.named(other.rawValue).name)"), dark: true) {
                        let k = hint.key
                        keyHint = nil
                        model.switchService(other, key: k)
                    }
                }
            }
        } else if ai.hasKey, ai.aiCheck.running || ai.aiCheck.failure != nil {
            // Where it broke and the one thing that fixes it, as in the settings.
            AICheckSteps(model: model, ai: ai) { draft = "" }
        } else {
            switch ai.keyState {
            case .checking, .unchecked:
                line(Palette.accent, L("Checking…"), Palette.secondary)
            default: idleStatus
            }
        }
    }

    @ViewBuilder private var idleStatus: some View {
        switch ai.keyState {
        case .invalid:
            line(Palette.error, L("This key doesn't work. Check it was copied in full, or create a new one"), Palette.accentInk)
        case .unreachable(let why):
            line(Palette.error, why, Palette.accentInk)
        default:
            if clipboardEmpty {
                line(Palette.error, L("No API key found on the clipboard. Copy one from \(settings.provider.name) first."), Palette.accentInk)
            } else {
                Label(L("Stored only on this Mac, sent only to \(settings.provider.name)"), systemImage: "lock")
                    .font(.system(size: 12)).foregroundStyle(Palette.tertiary)
            }
        }
    }

    // MARK: Connected

    private var connected: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.ok)
                    .frame(width: 24, height: 24).background(Circle().fill(Palette.okPale))
                Text(L("Connected")).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
                if case .ok(let s) = ai.keyState {
                    Text(L("\(settings.textModel) · responds in about \(String(format: "%.1f", s)) s"))
                        .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                }
                Spacer()
                if let key = ai.key, !key.isEmpty {
                    Text(AIKey.masked(key)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.secondary)
                }
            }
            Divider()
            Text(L("Ready to use")).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.secondary)
            HStack(spacing: 10) {
                if Recognition.cloudOnly {
                    benefit(L("Live translated subtitles"), L("Transcribed and translated in one step"))
                } else {
                    benefit(L("Sharper translation"), L("Names and terms stay consistent"))
                }
                benefit(L("Live notes"), L("Updated every 45 s during a meeting"))
                if ai.speaks { benefit(L("Natural voices"), L("Interpreting speaks in ~2 s")) }
            }
            Text(L("During a meeting, notes update right alongside subtitles.")).font(.system(size: 12)).foregroundStyle(Palette.secondary)
        }
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.line, lineWidth: 1))
    }

    // MARK: Skipping

    /// Honest about both sides, so skipping is a choice rather than a dead end.
    private var withoutKey: some View {
        VStack(alignment: .leading, spacing: 16) {
            if Recognition.cloudOnly {
                Text(L("Intel Macs need an AI service for speech recognition")).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
                HStack(alignment: .top, spacing: 10) {
                    column(L("Works now"), [L("Browse past meeting records")],
                           head: Palette.secondary, fill: Palette.ground, check: true)
                    column(L("Needs AI service"), [L("Live translated subtitles & bilingual transcripts"), L("Live notes and a summary after"), L("Interpreting")],
                           head: Palette.accentInk, fill: Palette.accentPale, check: false)
                }
                Text(L("You can enter the app now and add an API key in Settings › AI Service before your next meeting."))
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary)
            } else {
                Text(L("Skipping is fine — the basics still work")).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
                HStack(alignment: .top, spacing: 10) {
                    column(L("Works now"), [L("Live translated subtitles"), L("Bilingual transcript"), L("Interpreting (Mac voices)")],
                           head: Palette.secondary, fill: Palette.ground, check: true)
                    column(L("Needs AI service"), [L("Live notes and a summary after"), L("Names and terms stay consistent"), L("Natural voices in about 2 s")],
                           head: Palette.accentInk, fill: Palette.accentPale, check: false)
                }
                Text(L("You can connect an AI service anytime in the notes window or Settings, and generate notes for past meetings too."))
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary)
            }
        }
        .padding(22)
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.line, lineWidth: 1))
    }

    private func column(_ title: String, _ items: [String], head: Color, fill: Color, check: Bool) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(head)
            ForEach(items, id: \.self) { item in
                HStack(spacing: 6) {
                    if check { Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.ink) }
                    Text(item).font(.system(size: 14)).foregroundStyle(Palette.ink)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(fill))
    }

    private func keyField(placeholder: String) -> some View {
        HStack(spacing: 8) {
            SecureField(placeholder, text: $draft)
                .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                .padding(.horizontal, 12).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.ink.opacity(0.35), lineWidth: 1))
                .onSubmit { save(draft) }
            Button(action: pasteAndCheck) {
                HStack(spacing: 6) {
                    Image(systemName: "doc.on.clipboard").font(.system(size: 12))
                    Text(draft.isEmpty ? L("Paste and Check") : L("Save and check"))
                }
                .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 14).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10).fill(Palette.ink))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    // MARK: Pieces

    private func number(_ n: Int) -> some View {
        Text("\(n)").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.ink)
            .frame(width: 26, height: 26).background(Circle().fill(Palette.fill))
    }

    private func line(_ dot: Color, _ text: String, _ color: Color) -> some View {
        HStack(spacing: 8) {
            Circle().fill(dot).frame(width: 7, height: 7)
            Text(text).font(.system(size: 12)).foregroundStyle(color).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func benefit(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(detail).font(.system(size: 12)).foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.ground))
    }

    /// Reads the clipboard only when the button is clicked (a deliberate paste, so macOS's paste
    /// privacy prompt, if any, makes sense to the user); a typed key is checked as typed.
    private func pasteAndCheck() {
        if !draft.isEmpty { save(draft); return }
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { clipboardEmpty = true; return }
        save(text)
    }

    private func save(_ raw: String) {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        clipboardEmpty = false
        keyHint = nil
        // The prefix says whose key it is (AISettingsView.save does the same).
        if let owner = AICheck.owner(ofKey: k) {
            if owner.management {
                keyHint = (L("This is a ZenMux management key, which can't call models. Paste a key that starts with sk-payg."), nil, "")
                return
            }
            if owner.service != settings.provider.id {
                keyHint = (L("This key is for \(AIProvider.named(owner.service.rawValue).name)."), owner.service, k)
                return
            }
        }
        draft = ""
        Task { await ai.setKey(k) }
    }
}

/// Step 3's footer. Continue waits for a working key; "Skip for now" turns the card into what skipping leaves out,
/// and only "OK, skip for now" moves on without one.
struct OnboardingKeyFooter: View {
    @ObservedObject var ai: AIClient
    @Binding var skipping: Bool
    var next: () -> Void

    var body: some View {
        HStack(spacing: 16) {
            if case .ok = ai.keyState {
                primary(L("Continue"), arrow: true, action: next)
            } else if skipping {
                Button { skipping = false } label: {
                    Text(L("Go back and connect"))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
                        .padding(.horizontal, 20).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color(white: 0.84), lineWidth: 1))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                primary(L("OK, skip for now"), arrow: false) { skipping = false; next() }
            } else {
                Button(L("Skip for now")) { skipping = true }.buttonStyle(.plain).foregroundStyle(Palette.secondary)
                Text(L("Continue once connected"))
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 24).frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.87)))
            }
        }
    }

    private func primary(_ text: String, arrow: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(text)
                if arrow { Image(systemName: "arrow.right") }
            }
            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 28).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12).fill(Palette.ink))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }
}
