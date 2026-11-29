import AppKit
import SwiftUI

/// Settings > AI Service: the service and its key, what works with it, and (folded away) its models.
/// Google Gemini is the default; ParsPack AI Studio, Offline mode, OpenRouter, ZenMux and Custom
/// are available as alternatives with recommended models pre-selected.
struct AISettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var ai: AIClient
    @ObservedObject var settings: AppSettings
    @State private var draft = ""
    @State private var editing = false
    @State private var baseDraft = ""
    @State private var textDraft = ""
    @State private var notesKeyDraft = ""
    @State private var editingNotesKey = false
    /// A pasted key that belongs elsewhere: what it is, and (for another service's key) where it fits.
    @State private var keyHint: (text: String, service: AIProvider.Kind?, key: String)?

    private var provider: AIProvider { settings.provider }
    private var name: String { provider.name }

    @State private var open: Set<String> = []

    var body: some View {
        if provider.id == .custom { customPage } else { servicePage }
    }

    private var servicePage: some View {
        VStack(alignment: .leading, spacing: 14) {
            if provider.id == .offline { offlineCard } else { keyCard }
            if model.translationHealth.googleDown { translationCard }
            Text(L("Available now")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.secondary)
                .padding(.top, 4)
            SettingsCard { usage }
            Button { withAnimation(.easeOut(duration: 0.15)) { model.aiModelsOpen.toggle() } } label: {
                HStack(spacing: 4) {
                    Text(L("Choose models yourself"))
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        .rotationEffect(.degrees(model.aiModelsOpen ? 90 : 0))
                }
                .font(.system(size: 13)).foregroundStyle(Palette.secondary).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if model.aiModelsOpen { SettingsCard { models } }
            Text(footnote).font(.system(size: 12)).foregroundStyle(Palette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear { syncDrafts() }
        .onChange(of: settings.aiProvider) { _, _ in syncDrafts(); editing = false; draft = ""; keyHint = nil }
    }

    // MARK: Offline mode

    private var offlineCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                Text(statusTitle).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
                if let detail = statusDetail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Palette.tertiary).lineLimit(1)
                }
                Spacer()
                SoftButton(ai.aiCheck.running ? L("Checking…") : L("Check again")) { Task { await ai.check() } }
                    .disabled(ai.aiCheck.running)
            }
            Text(L("Runs locally via Whisper at 127.0.0.1:18421. No API key or internet connection required."))
                .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if showSteps {
                AICheckSteps(model: model, ai: ai, recheckInStep: false) {}
                    .padding(.horizontal, 12).padding(.vertical, 2)
                    .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.line, lineWidth: 1))
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Palette.raised))
    }

    // MARK: Own service

    /// Other (OpenAI-compatible): one row per use, each at its own address if need be (a text model, a
    /// speech model and a recognition model often run as separate servers), each saying whether it
    /// works and how fast. Recognition stays on this Mac unless the user picks their service.
    private var customPage: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Each role can point to a different server; http is allowed on this Mac or your local network."))
                .font(.system(size: 12)).foregroundStyle(Palette.tertiary).fixedSize(horizontal: false, vertical: true)
            SettingsCard {
                textSection
                Divider()
                voiceSection
                Divider()
                hearSection
            }
            SettingsCard { onlyRow }
            HStack(spacing: 6) {
                Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                Text(lockLine).font(.system(size: 11)).foregroundStyle(Palette.tertiary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let key = ai.key, !key.isEmpty {
                    Button(L("Remove key")) { ai.removeKey() }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                }
            }
            Text(footnote).font(.system(size: 12)).foregroundStyle(Palette.tertiary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .onAppear {
            syncDrafts()
            // A service that isn't set up yet, or doesn't work, opens where it needs filling in.
            if open.isEmpty, !ai.aiCheck.passed || ai.aiCheck.slow { open = ["text"] }
        }
        .onChange(of: settings.aiProvider) { _, _ in syncDrafts(); editing = false; draft = ""; keyHint = nil }
    }

    /// A row that opens to its fields: a state dot, the use, what it runs on, and how it's doing.
    private func sectionHeader(_ id: String, title: String, detail: String, dot: Color, trailing: String?,
                               trailingColor: Color = Palette.tertiary) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) { if open.contains(id) { open.remove(id) } else { open.insert(id) } }
        } label: {
            HStack(spacing: 10) {
                Circle().fill(dot).frame(width: 8, height: 8)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13)).foregroundStyle(Palette.ink)
                    Text(detail).font(.system(size: 11)).foregroundStyle(Palette.tertiary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing).font(.system(size: 12).monospacedDigit()).foregroundStyle(trailingColor).lineLimit(1).fixedSize()
                }
                Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.secondary)
                    .rotationEffect(.degrees(open.contains(id) ? 90 : 0))
            }
            .padding(.horizontal, 16).frame(minHeight: 52).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Under an address on the local network (not this Mac): macOS asks once before the first
    /// connection, and a "Don't Allow" there reads like a dead server.
    @ViewBuilder private func localNetworkNote(_ address: String) -> some View {
        // Once it said no, macOS won't ask again: the check's own line says what to do then.
        if !ai.aiCheck.needsLocalNetwork, let host = AIProvider.customBase(address)?.host,
           AIProvider.isNearby(host), !AIProvider.isLocal(host) {
            Text(L("Local network server: macOS will ask once for local network access — click Allow."))
                .font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, 42)
        }
    }

    /// Send audio and text only to your service: Google is never asked. The grey line says what it costs,
    /// and while the service can't be reached, what stands in (this Mac's translation, or the original only).
    private var onlyRow: some View {
        let on = settings.aiCustomOnly
        let failure = ai.aiCheck.failure
        let down = on && ai.hasKey && !ai.aiCheck.running && failure != nil && failure?.reason != .busy
        let detail = !down ? L("No Google Translate; translation appears after each sentence ends")
            : Recognition.hasOnDeviceTranslation ? L("Unreachable: full sentences translate on-device; partial lines show the original")
            : L("Unreachable: new subtitles show the original only for now")
        return SettingsRow(title: L("Send audio and text only to your service"), detail: detail, divider: false) {
            Toggle(L("Send audio and text only to your service"), isOn: Binding(get: { settings.aiCustomOnly }, set: {
                settings.aiCustomOnly = $0
                model.applyAIService()
            }))
            .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
        }
    }

    /// Where the custom service's audio and text go: one host when every use shares it.
    private var customHosts: String {
        let c = settings.aiConfig
        var hosts = [c.base?.host]
        if c.notesApart { hosts.append(c.forNotes.base?.host) }
        if c.hasVoices { hosts.append(c.voiceBase?.host) }
        if c.transcribes { hosts.append(c.hearBase?.host) }
        var seen: [String] = []
        for h in hosts.compactMap({ $0 }) where !seen.contains(h) { seen.append(h) }
        if seen.count == 2 { return L("\(seen[0]) and \(seen[1])") }
        return seen.count == 1 ? seen[0] : L("the URL you entered")
    }

    private var textHost: String { AIProvider.customBase(baseDraft)?.host ?? settings.aiConfig.base?.host ?? "" }

    /// "192.168.1.20 · qwen-mt-turbo", then the notes' model, or their own server after a bar.
    private var textDetail: String {
        let c = settings.aiConfig
        let model = settings.aiModels["custom"] ?? ""
        if textHost.isEmpty || model.isEmpty { return L("Add an address and a model") }
        let line = "\(textHost) · \(model)"
        guard c.notesApart else { return line }
        let n = c.forNotes
        if let host = n.base?.host, n.base != c.base { return line + " | \(host) · \(n.textModel)" }
        return n.textModel == model ? line : line + " · \(n.textModel)"
    }

    @ViewBuilder private var textSection: some View {
        let check = ai.aiCheck
        let notesDown = check.failure == nil && check.notesFailed
        let trailing: String? = check.running ? L("Checking…") : check.failure != nil && ai.hasKey ? statusTitle
            : notesDown ? L("Can't write notes")
            : check.translate.map { L("\(String(format: "%.1f", $0.seconds)) s a sentence") }
        sectionHeader("text", title: L("Translation and notes"), detail: textDetail, dot: customTextDot, trailing: trailing,
                      trailingColor: check.failure != nil || notesDown ? Palette.error : check.slow ? Palette.warn : Palette.tertiary)
        if open.contains("text") {
            VStack(alignment: .leading, spacing: 8) {
                groupTitle(L("Translation"))
                field(L("URL"), "http://192.168.1.20:8000/v1", $baseDraft)
                if !baseDraft.isEmpty, AIProvider.customBase(baseDraft) == nil {
                    Text(L("URL must use https; http is allowed on this Mac or your local network.")).font(.system(size: 11)).foregroundStyle(Palette.error)
                        .padding(.leading, 42)
                } else {
                    localNetworkNote(baseDraft)
                }
                HStack(spacing: 8) {
                    fieldLabel(L("Key"))
                    if let key = ai.key, !key.isEmpty, !editing {
                        maskedKey(key)
                        SoftButton(L("Change")) { draft = ""; editing = true }
                    } else {
                        SecureField(keyPlaceholder, text: $draft)
                            .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white))
                            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.line, lineWidth: 1))
                            .onSubmit(save)
                    }
                }
                if let hint = keyHint {
                    Text(hint.text).font(.system(size: 12)).foregroundStyle(Palette.error).fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    fieldLabel(L("Model"))
                    // The models the service lists; a name it doesn't list can be typed. Picking saves and checks.
                    ModelPicker(value: textDraft, placeholder: L("e.g. qwen3:14b"), catalog: ai.catalog, host: textHost,
                                refetch: { Task { await ai.fetchCatalog() } }) {
                        textDraft = $0
                        save()
                    }
                }
                Divider().padding(.vertical, 4)
                notesGroup
                HStack {
                    Spacer()
                    SoftButton(check.running ? L("Checking…") : L("Save and check"), dark: true, action: save)
                        .disabled(check.running)
                }
                if let slow = check.slowLine(googleOff: settings.aiCustomOnly) {
                    Text(slow).font(.system(size: 12)).foregroundStyle(Palette.warn).fixedSize(horizontal: false, vertical: true)
                }
                if showSteps {
                    AICheckSteps(model: model_, ai: ai, recheckInStep: false) { draft = ""; editing = true }
                        .padding(.horizontal, 12).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.line, lineWidth: 1))
                } else if check.passed, settings.aiConfig.notesApart, let t = check.translate {
                    checkRows(t)
                } else if check.passed {
                    Text(textFacts).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                }
            }
            .padding(.leading, 34).padding(.trailing, 16).padding(.bottom, 14)
        }
    }

    /// Notes: the same service as translation (another model at most), or another one with its own
    /// address and key. Switching back keeps what was typed.
    @ViewBuilder private var notesGroup: some View {
        let c = settings.aiConfig
        let own = settings.aiCustomNotesOwn
        let notesHost = c.forNotes.base?.host ?? textHost
        // "Give it its own" only where a key of its own can be given (Another service).
        let shared = own && !ai.notesHasOwnKey
        HStack {
            groupTitle(L("Notes"))
            Spacer()
            Segments(options: [("same", L("Same service")), ("own", L("Another service"))], value: own ? "own" : "same") {
                settings.aiCustomNotesOwn = $0 == "own"
                model.applyAIService()
            }
        }
        if own {
            CommitField(label: L("URL"), placeholder: L("Same as above"), value: settings.aiCustomNotesBase) {
                settings.aiCustomNotesBase = $0
                model.applyAIService()
            }
            if c.notesBadAddress {
                Text(L("URL must use https; http is allowed on this Mac or your local network.")).font(.system(size: 11)).foregroundStyle(Palette.error)
                    .padding(.leading, 42)
            } else {
                localNetworkNote(settings.aiCustomNotesBase)
            }
            HStack(spacing: 8) {
                fieldLabel(L("Key"))
                if let key = ai.notesKey, ai.notesHasOwnKey, !key.isEmpty, !editingNotesKey {
                    maskedKey(key)
                    SoftButton(L("Change")) { notesKeyDraft = ""; editingNotesKey = true }
                    SoftButton(L("Remove")) { ai.removeNotesKey() }
                } else {
                    SecureField(L("Empty: the key above"), text: $notesKeyDraft)
                        .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                        .padding(.horizontal, 12).frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 9).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(
                            ai.aiCheck.notes?.reason == .invalidKey ? Palette.error : Palette.line, lineWidth: 1))
                        .onSubmit(save)
                }
            }
        }
        HStack(spacing: 8) {
            fieldLabel(L("Model"))
            ModelPicker(value: settings.aiModels["custom.notes"] ?? "", placeholder: L("Same as translation"),
                        sameLabel: L("Same as translation"),
                        catalog: c.forNotes.base != c.base ? ai.notesCatalog : ai.catalog, host: notesHost,
                        refetch: { Task { c.forNotes.base != c.base ? await ai.fetchNotesCatalog() : await ai.fetchCatalog() } }) {
                settings.aiModels["custom.notes"] = $0
                model.applyAIService()
            }
        }
        if let line = ai.aiCheck.notesLine(host: notesHost, model: c.forNotes.textModel, sharedKey: shared) {
            Text(line).font(.system(size: 12)).foregroundStyle(Palette.error)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, 42)
        } else {
            Text(L("Used for live notes and identifying speakers; defaults to the translation model")).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                .fixedSize(horizontal: false, vertical: true).padding(.leading, 42)
        }
    }

    /// After a check with notes apart: one row each, what it runs and how it did.
    private func checkRows(_ t: AICheck.Speed) -> some View {
        let c = settings.aiConfig
        let notes = ai.aiCheck.notes
        let notesText: String = switch notes {
        case .ok(let s)?: L("Writes notes · \(String(format: "%.1f", s)) s")
        case .fail(.invalidKey, _)?, .fail(.mgmtKey, _)?, .fail(.apiDisabled, _)?: L("Wrong key")
        case .fail(.noJSON, _)?: L("Can't write notes")
        case .fail?: L("Can't write notes")
        case .running?: L("Checking…")
        case nil: ""
        }
        return VStack(spacing: 0) {
            checkRow(L("Translation"), c.textModel, ok: true,
                     L("\(String(format: "%.1f", t.seconds)) s a sentence") + " · " + (t.thinks ? L("Thinks first") : L("Doesn't think")))
            Divider()
            checkRow(L("Notes"), c.forNotes.textModel, ok: notes?.reason == nil, notesText)
        }
        .padding(.horizontal, 12)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.line, lineWidth: 1))
    }

    private func checkRow(_ use: String, _ model: String, ok: Bool, _ result: String) -> some View {
        HStack(spacing: 10) {
            Circle().fill(ok ? Palette.ok : Palette.error).frame(width: 6, height: 6)
            Text(use).font(.system(size: 12)).foregroundStyle(Palette.ink).frame(minWidth: 34, alignment: .leading).fixedSize()
            Text(model).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 8)
            Text(result).font(.system(size: 12).monospacedDigit()).foregroundStyle(ok ? Palette.ok : Palette.error).lineLimit(1).fixedSize()
        }
        .frame(minHeight: 36)
    }

    private func groupTitle(_ text: String) -> some View {
        Text(text).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.ink).frame(height: 22)
    }

    private func fieldLabel(_ text: String) -> some View {
        Text(text).font(.system(size: 12)).foregroundStyle(Palette.secondary).frame(minWidth: 34, alignment: .leading).fixedSize()
    }

    private func maskedKey(_ key: String) -> some View {
        Text(AIKey.masked(key)).font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.ink)
            .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 9).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.line, lineWidth: 1))
    }

    private var model_: AppModel { model }

    /// "Can write notes · Doesn't think": what the check proved beyond the speed.
    private var textFacts: String {
        var parts = [ai.aiCheck.failure == nil ? L("Can write notes") : L("Can't write notes")]
        if let t = ai.aiCheck.translate { parts.append(t.thinks ? L("Thinks first") : L("Doesn't think")) }
        return parts.joined(separator: " · ")
    }

    private var customTextDot: Color {
        let check = ai.aiCheck
        if !ai.hasKey { return Color(white: 0.75) }
        if check.running { return Palette.accent }
        if check.failure != nil { return Palette.error }
        if check.slow || check.busy || check.notesFailed { return Palette.warn }
        return check.passed ? Palette.ok : Color(white: 0.75)
    }

    @ViewBuilder private var voiceSection: some View {
        let c = settings.aiConfig
        let voiceModel = settings.aiVoiceModels["custom"] ?? ""
        let host = c.voiceBase?.host ?? textHost
        let detail = voiceModel.isEmpty ? L("Not set: the Mac's voice")
            : [host, voiceModel, settings.aiCustomVoice].filter { !$0.isEmpty }.joined(separator: " · ")
        let last = ai.lastVoice
        sectionHeader("voice", title: L("Interpreting voice"), detail: detail,
                      dot: voiceModel.isEmpty ? Color(white: 0.75) : last.map { $0.ok ? Palette.ok : Palette.error } ?? Color(white: 0.75),
                      trailing: voiceModel.isEmpty ? L("On-device") : last.map { $0.ok ? L("Worked last time") : L("Silent last time") },
                      trailingColor: last?.ok == false ? Palette.error : Palette.tertiary)
        if open.contains("voice") {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Requires /audio/speech support; leave empty to use the Mac's voice.")).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                CommitField(label: L("Model"), placeholder: L("e.g. qwen3-tts"), value: voiceModel) {
                    settings.aiVoiceModels["custom"] = $0
                    model.applyAIService()
                }
                CommitField(label: L("Voice"), placeholder: L("e.g. vivian"), value: settings.aiCustomVoice) {
                    settings.aiCustomVoice = $0
                    model.applyAIService()
                }
                CommitField(label: L("URL"), placeholder: L("Same as above"), value: settings.aiCustomVoiceBase) {
                    settings.aiCustomVoiceBase = $0
                    model.applyAIService()
                }
                localNetworkNote(settings.aiCustomVoiceBase)
            }
            .padding(.leading, 34).padding(.trailing, 16).padding(.bottom, 14)
        }
    }

    @ViewBuilder private var hearSection: some View {
        let c = settings.aiConfig
        let own = settings.aiCustomRecognize
        let hearModel = settings.aiCustomHearModel
        let host = (settings.aiCustomHearBase.isEmpty ? c.base : AIProvider.customBase(settings.aiCustomHearBase))?.host ?? textHost
        let hear = ai.aiCheck.hear
        HStack(spacing: 10) {
            Circle().fill(!own ? Palette.ok : hear?.ok == true ? Palette.ok : hear == nil ? Color(white: 0.75) : Palette.error)
                .frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 2) {
                Text(L("Speech recognition")).font(.system(size: 13)).foregroundStyle(Palette.ink)
                Text(own ? L("Meeting audio goes to \(host); this Mac takes over if it can't be reached") : L("Faster, free, and audio never leaves this Mac"))
                    .font(.system(size: 11)).foregroundStyle(Palette.tertiary).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Segments(options: [("mac", L("On-device")), ("own", L("Your service"))], value: own ? "own" : "mac") {
                settings.aiCustomRecognize = $0 == "own"
                if $0 == "own" { open.insert("hear") }
                model.applyAIService()
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 52)
        if own {
            VStack(alignment: .leading, spacing: 8) {
                Text(L("Requires /audio/transcriptions support, e.g. Qwen3-ASR or Whisper. Takes effect from the next meeting."))
                    .font(.system(size: 11)).foregroundStyle(Palette.tertiary).fixedSize(horizontal: false, vertical: true)
                CommitField(label: L("Model"), placeholder: L("e.g. qwen3-asr"), value: hearModel) {
                    settings.aiCustomHearModel = $0
                    model.applyAIService()
                }
                CommitField(label: L("URL"), placeholder: L("Same as above"), value: settings.aiCustomHearBase) {
                    settings.aiCustomHearBase = $0
                    model.applyAIService()
                }
                localNetworkNote(settings.aiCustomHearBase)
                if hearModel.isEmpty {
                    Text(L("Enter a model name to use it for recognition.")).font(.system(size: 12)).foregroundStyle(Palette.warn)
                } else if let line = ai.aiCheck.hearLine(host: host, model: hearModel) {
                    Text(line).font(.system(size: 12)).foregroundStyle(Palette.error).fixedSize(horizontal: false, vertical: true)
                    if hear == .localNetworkDenied {
                        HStack(spacing: 8) {
                            SoftButton(L("Open System Settings"), dark: true) { model.openLocalNetworkSettings() }
                            SoftButton(L("Check again")) { Task { await ai.check() } }
                        }
                    }
                } else if case .ok(let s)? = hear {
                    Text(L("One second of audio in \(String(format: "%.1f", s)) s")).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                }
            }
            .padding(.leading, 34).padding(.trailing, 16).padding(.bottom, 14)
        }
    }

    // MARK: Translation

    /// Shown only while the translation behind live subtitles can't be reached. No provider names:
    /// with a key it costs only the half-sentence preview, without one the subtitles themselves.
    private var translationCard: some View {
        let health = model.translationHealth
        return SettingsCard {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Circle().fill(Palette.error).frame(width: 8, height: 8)
                    Text(L("Translation unreachable")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
                    Spacer()
                }
                Text(health.sentencesUntranslated ? L("New subtitles show the original only for now; translation resumes once connected.")
                                                  : L("Subtitles are translated once each sentence ends, not while it's spoken."))
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = Self.proxyLine(health.proxy) {
                    Text(line).font(.system(size: 12)).foregroundStyle(Palette.body)
                        .padding(.horizontal, 10).padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.fill))
                        .fixedSize(horizontal: false, vertical: true)
                }
                HStack(spacing: 8) {
                    SoftButton(L("How to set up a proxy"), dark: true) { NSWorkspace.shared.open(ProxyProbe.helpURL) }
                }
                .padding(.top, 2)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    static func proxyLine(_ proxy: AICheck.ProxyHint?) -> String? {
        guard let proxy else { return nil }
        return switch proxy {
        case .systemOn: L("Still unreachable with the proxy on: switch servers, or let the proxy app route translate.googleapis.com.")
        // As text: a number would be grouped ("7,890").
        case .appRunning(let port): L("A proxy app is running (port \(String(port))), but the system proxy is off. Turn on “System Proxy” in the proxy app.")
        case .none: L("No proxy is enabled on this Mac. A VPN or system proxy may be required for translation.")
        }
    }

    // MARK: Key

    private var keyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Circle().fill(statusColor).frame(width: 8, height: 8)
                Text(statusTitle).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
                if let detail = statusDetail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(Palette.tertiary).lineLimit(1)
                }
                Spacer()
            }
            if let key = ai.key, !key.isEmpty, !editing {
                HStack(spacing: 8) {
                    Text(AIKey.masked(key)).font(.system(size: 13, design: .monospaced)).foregroundStyle(Palette.ink)
                        .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.line, lineWidth: 1))
                    SoftButton(L("Change")) { draft = ""; editing = true }
                    SoftButton(ai.aiCheck.running ? L("Checking…") : L("Check again")) { Task { await ai.check() } }
                        .disabled(ai.aiCheck.running)
                }
                if showSteps {
                    AICheckSteps(model: model, ai: ai, recheckInStep: false) { draft = ""; editing = true }
                        .padding(.horizontal, 12).padding(.vertical, 2)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.line, lineWidth: 1))
                }
                if let low = ai.aiCheck.balanceLine(service: name) {
                    HStack(spacing: 8) {
                        Text(low).font(.system(size: 12)).foregroundStyle(Palette.warn)
                        Spacer()
                        SoftButton(L("Add credits")) { NSWorkspace.shared.open(AICheckSteps.topUp(provider)) }
                    }
                    .padding(10).background(RoundedRectangle(cornerRadius: 10).fill(Palette.warnPale))
                }
            } else {
                if ai.key == nil, provider.id != .custom {
                    Text(L("Create a key on \(name), then copy and paste it here."))
                        .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                }
                HStack(spacing: 8) {
                    SecureField(keyPlaceholder, text: $draft)
                        .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                        .padding(.horizontal, 12).frame(height: 36)
                        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.ink.opacity(0.6), lineWidth: 1))
                        .onSubmit(save)
                    SoftButton(L("Save and check"), dark: true, action: save)
                    if editing { SoftButton(L("Cancel")) { editing = false; keyHint = nil } }
                }
                if let hint = keyHint {
                    HStack(spacing: 8) {
                        Text(hint.text).font(.system(size: 12)).foregroundStyle(Palette.error)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        if let other = hint.service {
                            SoftButton(L("Switch to \(AIProvider.named(other.rawValue).name)"), dark: true) {
                                let k = hint.key
                                keyHint = nil
                                editing = false
                                model.switchService(other, key: k)
                            }
                        }
                    }
                }
                if let site = provider.site, ai.key == nil {
                    Button(L("Open \(name) ↗")) { NSWorkspace.shared.open(site) }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "lock").font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                Text(lockLine).font(.system(size: 11)).foregroundStyle(Palette.tertiary).fixedSize(horizontal: false, vertical: true)
                Spacer()
                if let key = ai.key, !key.isEmpty, !editing {
                    Button(L("Remove")) { ai.removeKey() }
                        .buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.secondary)
                }
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Palette.raised))
    }

    private func field(_ label: String, _ placeholder: String, _ text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).foregroundStyle(Palette.secondary).frame(minWidth: 34, alignment: .leading).fixedSize()
            TextField(placeholder, text: text)
                .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                .padding(.horizontal, 12).frame(height: 32)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.line, lineWidth: 1))
                .onSubmit(save)
        }
    }

    private var keyPlaceholder: String {
        switch provider.id {
        case .gemini: "AIza… / AQ.…"
        case .openrouter: "sk-or-…"
        case .custom: AIProvider.isNearby(baseDraft) ? L("Optional on this Mac or your local network") : "sk-…"
        default: "sk-…"
        }
    }

    private var lockLine: String {
        let host = provider.id == .custom ? keyHosts : (provider.base?.host ?? "")
        return provider.id == .custom ? L("The key is stored only on this Mac (readable only by your account) and sent only to \(host)")
            : L("Stored only on this Mac (readable only by your account) and sent only to \(name) (\(host))")
    }

    /// Where the custom service's key is sent: every use's address, the notes' only while they share it.
    private var keyHosts: String {
        let c = settings.aiConfig
        var hosts = [c.base?.host]
        if c.notesApart, !ai.notesHasOwnKey { hosts.append(c.forNotes.base?.host) }
        if c.hasVoices { hosts.append(c.voiceBase?.host) }
        if c.transcribes { hosts.append(c.hearBase?.host) }
        var seen: [String] = []
        for h in hosts.compactMap({ $0 }) where !seen.contains(h) { seen.append(h) }
        if seen.count == 2 { return L("\(seen[0]) and \(seen[1])") }
        return seen.count == 1 ? seen[0] : L("the URL you entered")
    }

    /// Saves what was typed (a custom service's address and model too), then checks.
    private func save() {
        if provider.id == .custom {
            settings.aiCustomBase = baseDraft.trimmingCharacters(in: .whitespaces)
            settings.aiModels["custom"] = textDraft.trimmingCharacters(in: .whitespaces)
            model.applyAIService()
            // Notes' own key (Another service): saved here too; it goes only to the notes' address.
            let nk = notesKeyDraft.trimmingCharacters(in: .whitespacesAndNewlines)
            if !nk.isEmpty, settings.aiCustomNotesOwn {
                notesKeyDraft = ""
                editingNotesKey = false
                Task { await ai.setNotesKey(nk) }
            }
        }
        let k = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        keyHint = nil
        // The prefix says whose key it is: a management key can't call models, and another
        // service's key goes there with one click (never a silent switch).
        if let owner = AICheck.owner(ofKey: k) {
            if owner.management {
                keyHint = (L("This is a ZenMux management key, which can't call models. Paste a key that starts with sk-payg."), nil, "")
                return
            }
            if owner.service != provider.id {
                keyHint = (L("This key is for \(AIProvider.named(owner.service.rawValue).name)."), owner.service, k)
                return
            }
        }
        draft = ""
        editing = false
        if k.isEmpty {
            if ai.hasKey { Task { await ai.check() } }
        } else {
            Task { await ai.setKey(k) }
        }
    }

    private func syncDrafts() {
        baseDraft = settings.aiCustomBase
        textDraft = settings.aiModels["custom"] ?? ""
    }

    /// The steps show while something is wrong or being checked; all passed folds into the title line.
    private var showSteps: Bool {
        let c = ai.aiCheck
        return c.running || c.failure != nil || c.busy || (c.at != nil && !c.passed)
    }

    private var statusColor: Color {
        if ai.aiCheck.busy, ai.aiCheck.failure == nil { return Palette.warn }
        return switch ai.keyState {
        case .ok: Palette.ok
        case .invalid, .unreachable: Palette.error
        case .checking, .unchecked: Palette.accent
        case .none: Color(white: 0.75)
        }
    }

    private var statusTitle: String {
        // Named after the step that failed: a missing model is not a connection problem.
        if let f = ai.aiCheck.failure, f.reason != .busy, !ai.aiCheck.running {
            switch f.step {
            case .reach:
                if ai.aiCheck.localNetworkDenied { return L("Local network not allowed") }
                return f.reason == .blocked ? L("Blocked from this network") : L("Can't connect right now")
            case .key:
                return f.reason == .apiDisabled ? L("Vertex AI API is disabled") : L("This key doesn't work")
            case .text: return L("The model doesn't work")
            }
        }
        return switch ai.keyState {
        case .none: provider.id == .custom ? L("Incomplete") : L("No API key yet")
        case .unchecked, .checking: L("Checking…")
        case .ok: L("Connected")
        case .invalid: L("This key doesn't work")
        case .unreachable: L("Can't connect right now")
        }
    }

    private var statusDetail: String? {
        switch ai.keyState {
        case .ok(let s): ai.aiCheck.busy ? L("\(name) is busy right now") : AICheckSummary.text(ai.aiCheck).map { "\(settings.textModel) · \($0)" }
            ?? L("\(settings.textModel) · responds in about \(String(format: "%.1f", s)) s")
        case .invalid, .unreachable: nil
        case .none: Recognition.cloudOnly ? L("Subtitles and notes need an AI key") : L("Subtitles and translation work without a key")
        default: nil
        }
    }

    // MARK: What works

    /// Only what the last result supports: when the service can't be reached (or the key fails)
    /// nothing says "Uses ZenMux" in green.
    @ViewBuilder private var usage: some View {
        let reason = ai.aiCheck.failure?.reason
        let down = ai.hasKey && [.unreachable, .blocked, .badAddress, .invalidKey, .apiDisabled, .mgmtKey, .noCredit].contains(reason)
        let on = ai.usable && !down
        let textOn = on && reason != .noModel
        let notesOn = textOn && reason != .noJSON
        let uses = L("Uses \(name)")
        let later = down ? (reason == .unreachable || reason == .blocked ? L("Available once \(name) is reachable") : L("Available with a working key")) : L("Available once a key is set")
        if notesOn, ai.aiCheck.busy {
            usageRow(L("Live notes"), tag: L("Busy"), style: .warn, note: L("Retries automatically; notes may be a little late"))
        } else {
            usageRow(L("Live notes"), tag: notesOn ? uses : ai.hasKey ? L("Unavailable") : L("Needs key"), style: notesOn ? .ok : .off,
                     note: notesOn ? L("Updated every 45 s during a meeting") : reason == .noJSON ? L("This service doesn't support JSON") : reason == .noModel ? L("Available with another model") : later)
        }
        if Recognition.cloudOnly {
            usageRow(L("Translation"), tag: textOn ? uses : ai.hasKey ? L("Unavailable") : L("Needs key"), style: textOn ? .ok : .off,
                     note: textOn ? L("Translated together with transcription; falls back to Google") : later)
        } else if !textOn, model.translationHealth.googleDown {
            usageRow(L("Translation"), tag: L("Unreachable"), style: .warn, note: L("Enter a key to translate with \(name)"))
        } else {
            usageRow(L("Translation"), tag: textOn ? uses : "Google", style: textOn ? .ok : .off,
                     note: textOn ? (Recognition.hasOnDeviceTranslation ? L("Used for full sentences; falls back to Google, then on-device") : L("Used for full sentences; falls back to Google"))
                                  : ai.hasKey ? L("Google Translate for now") : L("Works without a key"))
        }
        if !Recognition.cloudOnly {
            let fixOn = textOn && settings.fixMisheard
            usageRow(L("Fix misheard words"), tag: fixOn ? uses : textOn ? L("Off") : ai.hasKey ? L("Unavailable") : L("Needs key"),
                     style: fixOn ? .ok : .off,
                     note: fixOn ? L("Sent with the translation, barely any extra cost") : textOn ? L("Turn on in Word list") : later)
        }
        let speaks = ai.speaks && !down
        usageRow(L("Interpreting voice"), tag: speaks ? uses : L("On-device"), style: speaks ? .ok : .off, note: voiceNote(down: down))
        if Recognition.cloudOnly {
            if provider.hearsAudio {
                usageRow(L("Speech recognition"), tag: on ? uses : ai.hasKey ? L("Unavailable") : L("Needs key"), style: on ? .ok : .off,
                         note: on ? L("Transcribed and translated in one step") : later, divider: false)
            } else {
                usageRow(L("Speech recognition"), tag: L("Unavailable"), style: .off,
                         note: L("Switch to Google Gemini, ParsPack AI Studio, or Offline mode"), divider: false)
            }
        } else {
            usageRow(L("Speech recognition"), tag: L("On-device"), style: .off, note: L("Faster, and free"), divider: false)
        }
    }

    private func voiceNote(down: Bool) -> String {
        if down { return L("Using this Mac's voice for now") }
        if ai.speaks {
            if let last = ai.lastVoice { return last.ok ? L("Worked last time it interpreted") : L("Silent last time; this Mac's voice spoke instead") }
            return settings.aiConfig.voiceModel ?? name
        }
        if !ai.usable { return L("Uses the Mac's voice without a key") }
        return provider.id == .custom ? L("No voice model set; using on-device voice") : L("\(name) doesn't support voice yet; using on-device voice")
    }

    private enum TagStyle { case ok, off, warn }

    private func usageRow(_ title: String, tag: String, style: TagStyle, note: String, divider: Bool = true) -> some View {
        SettingsRow(title: title, detail: note, divider: divider) {
            Text(tag).font(.system(size: 11, weight: .semibold))
                .foregroundStyle(style == .ok ? Palette.ok : style == .warn ? Palette.warn : Palette.secondary)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(RoundedRectangle(cornerRadius: 6).fill(style == .ok ? Palette.okPale
                                                                    : style == .warn ? Palette.warnPale : Palette.fill))
                .lineLimit(1).fixedSize()
        }
    }

    // MARK: Models

    @ViewBuilder private var models: some View {
        let hasHear = !provider.hearModels.isEmpty
        let hasVoice = provider.hasVoices
        if provider.id != .offline {
            SettingsRow(title: L("Text model"), detail: L("Notes and sentence translation"), divider: hasHear || hasVoice) {
                ModelMenu(value: settings.textModel, recommended: provider.textModels, catalog: ai.catalog) {
                    settings.aiModels[provider.id.rawValue] = $0
                    model.applyAIService()
                }
            }
        }
        if hasHear {
            SettingsRow(title: L("Audio model"), detail: L("Cloud speech recognition and interpreting"), divider: hasVoice) {
                ModelMenu(value: settings.aiConfig.hearModel ?? "", recommended: provider.hearModels, catalog: ai.hearCatalog) {
                    settings.aiHearModels[provider.id.rawValue] = $0
                    model.applyAIService()
                }
            }
        }
        if hasVoice {
            SettingsRow(title: L("Voice model"), detail: L("Speaks to the room when interpreting"), divider: false) {
                ModelMenu(value: settings.aiConfig.voiceModel ?? "", recommended: provider.voiceModels, catalog: []) {
                    settings.aiVoiceModels[provider.id.rawValue] = $0
                    model.applyAIService()
                }
            }
        }
    }

    private var footnote: String {
        switch provider.id {
        case .gemini:
            return L("Google Gemini supports AI Studio keys (AIza…) and Vertex AI Express keys (AQ.…). Only text is sent; speech recognition stays on this Mac unless cloud recognition is active.")
        case .parspack:
            return L("ParsPack AI Studio provides OpenAI-compatible access to Gemini and GPT models. Only text is sent; speech recognition stays on this Mac unless cloud recognition is active.")
        case .offline:
            return L("Runs on your own machine using local Whisper, with no API key or cloud usage charges.")
        case .custom:
            let nearby = settings.aiConfig.base.map { AIProvider.isNearby($0.absoluteString) } ?? false
            let cost = nearby ? L("Runs on your own machine, with no usage charges. ") : L("Charges are set by this service. ")
            if settings.aiCustomOnly { return cost + L("Meeting audio and text go only to \(customHosts), never through Google or other outside services.") }
            return cost + (settings.aiConfig.transcribes ? L("Meeting audio is sent to your service for recognition.") : L("Only text is sent; speech recognition stays on this Mac."))
        default:
            return L("Billed by chosen model. Only text is sent; speech recognition stays on-device.")
        }
    }
}

/// The service, in the page header: Google Gemini first, then alternatives.
struct AIServiceMenu: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    static func title(_ p: AIProvider) -> String { p.id == .custom ? L("Other (OpenAI-compatible)") : p.name }

    var body: some View {
        PillMenu(value: Self.title(settings.provider),
                 options: AIProvider.all.map { ($0.id.rawValue, $0.id == .gemini ? $0.name + L(" (Recommended)") : Self.title($0)) }) {
            guard $0 != settings.aiProvider else { return }
            settings.aiProvider = $0
            model.applyAIService()
        }
    }
}

/// A model menu: the recommended ones (with why) first, then everything the service lists, by
/// maker, then a name typed by hand.
struct ModelMenu: View {
    let value: String
    let recommended: [AIProvider.Model]
    let catalog: [String]
    let onPick: (String) -> Void
    @State private var typing = false
    @State private var typed = ""

    var body: some View {
        if typing {
            HStack(spacing: 6) {
                TextField(L("Model name"), text: $typed)
                    .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                    .padding(.horizontal, 8).frame(width: 220, height: 28)
                    .background(RoundedRectangle(cornerRadius: 7).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 7).stroke(Palette.line, lineWidth: 1))
                    .onSubmit(commit)
                SoftButton(L("OK"), dark: true, action: commit)
                SoftButton(L("Cancel")) { typing = false }
            }
        } else {
            Menu {
                if !recommended.isEmpty {
                    Section(L("Recommended")) {
                        ForEach(recommended, id: \.id) { m in
                            Button(m.note.isEmpty ? m.id : "\(m.id)  ·  \(m.note)") { onPick(m.id) }
                        }
                    }
                }
                let rest = catalog.filter { id in !recommended.contains { $0.id == id } }
                if !rest.isEmpty {
                    Section(L("All \(rest.count)")) {
                        ForEach(groups(rest), id: \.0) { maker, ids in
                            Menu(maker) { ForEach(ids, id: \.self) { id in Button(id) { onPick(id) } } }
                        }
                    }
                }
                Divider()
                Button(L("Enter another model name…")) { typed = value; typing = true }
            } label: {
                HStack(spacing: 6) {
                    Text(value.isEmpty ? L("Choose one") : value).font(.system(size: 13)).foregroundStyle(Palette.ink).lineLimit(1)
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

    private func commit() {
        let t = typed.trimmingCharacters(in: .whitespaces)
        typing = false
        if !t.isEmpty { onPick(t) }
    }

    /// "openai/gpt-5-mini" -> under "openai"; names without a maker go under "Other".
    private func groups(_ ids: [String]) -> [(String, [String])] {
        let other = L("Other")
        let by = Dictionary(grouping: ids) { $0.contains("/") ? String($0.prefix { $0 != "/" }) : other }
        return by.keys.sorted().map { ($0, by[$0]!.sorted()) }
    }
}

/// A custom service's model: the names its `/models` lists, searchable, and any name typed that it
/// doesn't list (an alias, a model it hides). Without a list it is a plain field.
struct ModelPicker: View {
    let value: String
    let placeholder: String
    /// A first choice that clears the value ("Same as translation"); nil: none.
    var sameLabel: String? = nil
    let catalog: [String]
    /// The address the list came from, for the line under it.
    let host: String
    let refetch: () -> Void
    let onPick: (String) -> Void
    @State private var open = false
    @State private var query = ""
    @State private var typed = ""
    @FocusState private var focused: Bool

    var body: some View {
        if catalog.isEmpty {
            HStack(spacing: 8) {
                TextField(sameLabel ?? placeholder, text: $typed)
                    .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                    .padding(.horizontal, 12).frame(height: 32)
                    .background(RoundedRectangle(cornerRadius: 9).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.line, lineWidth: 1))
                    .focused($focused)
                    .onSubmit(commitTyped)
                    .onChange(of: focused) { _, now in if !now { commitTyped() } }
                    .help(L("This address lists no models. Type the name."))
                if !host.isEmpty { SoftButton(L("Refresh"), action: refetch) }
            }
            .onAppear { typed = value }
            .onChange(of: value) { _, v in typed = v }
        } else {
            Button { query = ""; open = true } label: {
                HStack(spacing: 6) {
                    Text(value.isEmpty ? (sameLabel ?? L("Choose one")) : value)
                        .font(value.isEmpty ? .system(size: 13) : .system(size: 13, design: .monospaced))
                        .foregroundStyle(value.isEmpty ? Palette.secondary : Palette.ink).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 6)
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.secondary)
                }
                .padding(.horizontal, 12).frame(maxWidth: .infinity, minHeight: 32)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(open ? Palette.ink : Palette.line, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .popover(isPresented: $open, arrowEdge: .bottom) { list }
        }
    }

    private var matches: [String] {
        let q = query.trimmingCharacters(in: .whitespaces)
        return q.isEmpty ? catalog : catalog.filter { $0.localizedCaseInsensitiveContains(q) }
    }

    private var list: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                TextField(L("Search or type a model"), text: $query)
                    .textFieldStyle(.plain).font(.system(size: 12, design: .monospaced))
                    .onSubmit {
                        // Return: the only match, else exactly what was typed.
                        let m = matches
                        if m.count == 1 { pick(m[0]) } else if !q.isEmpty { pick(q) }
                    }
            }
            .padding(.horizontal, 10).frame(height: 32)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !q.isEmpty, !catalog.contains(q) {
                        row(L("Use \(q) (not listed)"), selected: false, mono: false) { pick(q) }
                        Divider().padding(.vertical, 4)
                    }
                    if let sameLabel, q.isEmpty {
                        row(sameLabel, selected: value.isEmpty, mono: false) { pick("") }
                        Divider().padding(.vertical, 4)
                    }
                    ForEach(matches, id: \.self) { id in row(id, selected: id == value, mono: true) { pick(id) } }
                }
                .padding(4)
            }
            .frame(maxHeight: 280)
            Divider()
            HStack {
                Text(L("\(host) lists \(catalog.count) models")).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                Spacer()
                Button(L("Refresh"), action: refetch).buttonStyle(.plain).font(.system(size: 11)).foregroundStyle(Palette.link)
            }
            .padding(.horizontal, 10).frame(height: 28)
        }
        .frame(width: 320)
    }

    private func row(_ text: String, selected: Bool, mono: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .semibold)).opacity(selected ? 1 : 0)
                Text(text).font(mono ? .system(size: 12, design: .monospaced) : .system(size: 12)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 8).frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Palette.fill : Color.clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func pick(_ id: String) {
        open = false
        if id != value { onPick(id) }
    }

    private func commitTyped() {
        let t = typed.trimmingCharacters(in: .whitespaces)
        if t != value { onPick(t) }
    }
}

/// A labelled text field that saves on return or when it loses focus.
private struct CommitField: View {
    let label: String
    let placeholder: String
    let value: String
    let onCommit: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Text(label).font(.system(size: 12)).foregroundStyle(Palette.secondary).frame(minWidth: 34, alignment: .leading).fixedSize()
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain).font(.system(size: 13, design: .monospaced))
                .padding(.horizontal, 12).frame(height: 30)
                .background(RoundedRectangle(cornerRadius: 9).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.line, lineWidth: 1))
                .focused($focused)
                .onSubmit { commit() }
                .onChange(of: focused) { _, now in if !now { commit() } }
        }
        .onAppear { text = value }
    }

    private func commit() {
        let t = text.trimmingCharacters(in: .whitespaces)
        if t != value { onCommit(t) }
    }
}
