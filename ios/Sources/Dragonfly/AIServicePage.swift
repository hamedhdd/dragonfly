import SwiftUI

/// Settings › AI Service, matching Mac and Android: Google Gemini (default/recommended), ParsPack AI Studio,
/// Offline mode, OpenRouter, ZenMux, or a Custom OpenAI-compatible service.
enum AIPrefs {
    static let provider = "aiProvider"
    static let models = "aiModels"
    static let voiceModels = "aiVoiceModels"
    static let customBase = "aiCustomBase"
    /// Send audio and text only to your service: with Custom, Google Translate is never asked.
    static let customOnly = "aiCustomOnly"

    /// Whether the translator leaves Google out: only with Custom and the switch on.
    static var googleOff: Bool { current.id == .custom && d.bool(forKey: customOnly) }

    private static var d: UserDefaults { .standard }
    static var current: AIProvider { AIProvider.named(d.string(forKey: provider) ?? "gemini") }
    static var modelMap: [String: String] { d.dictionary(forKey: models) as? [String: String] ?? [:] }
    static var voiceMap: [String: String] { d.dictionary(forKey: voiceModels) as? [String: String] ?? [:] }

    /// What `AIClient` calls with, matching Mac's `AppSettings.aiConfig`.
    static var config: AIConfig {
        let p = current
        switch p.id {
        case .custom:
            let base = AIProvider.customBase(d.string(forKey: customBase) ?? "")
            let voice = (voiceMap["custom"] ?? "").trimmingCharacters(in: .whitespaces)
            return AIConfig(provider: p, base: base, textModel: modelMap["custom"] ?? "",
                            voiceModel: voice.isEmpty ? nil : voice, voiceBase: base)
        default:
            return AIConfig(provider: p, base: p.base, textModel: modelMap[p.id.rawValue] ?? p.textModels.first?.id ?? "",
                            voiceModel: p.hasVoices ? voiceMap[p.id.rawValue] ?? p.voiceModels.first?.id : nil, voiceBase: p.base)
        }
    }

    /// In-person voices follow the service's cloud speech model when available.
    static func applyVoices() {
        let c = config
        VoiceCatalog.service = c.hasVoices ? .cloud(label: c.provider.id == .custom ? L("Custom service") : c.provider.name,
                                                    voices: c.provider.voices) : .none
    }

    static func setModel(_ id: String, for p: AIProvider) {
        var m = modelMap
        m[p.id.rawValue] = id
        d.set(m, forKey: models)
    }

    static func setVoiceModel(_ id: String, for p: AIProvider) {
        var m = voiceMap
        m[p.id.rawValue] = id
        d.set(m, forKey: voiceModels)
    }
}

struct AIServicePage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var ai: AIClient
    @AppStorage(AIPrefs.provider) private var provider = "gemini"
    @AppStorage(AIPrefs.customBase) private var base = ""
    @AppStorage(AIPrefs.customOnly) private var customOnly = false
    @State private var customModel = AIPrefs.modelMap["custom"] ?? ""
    @State private var customVoice = AIPrefs.voiceMap["custom"] ?? ""
    @State private var tick = 0

    private var p: AIProvider { AIProvider.named(provider) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Card {
                    ForEach(Array(AIProvider.all.enumerated()), id: \.element.id) { i, s in
                        if i > 0 { Hairline() }
                        Button { pick(s) } label: { serviceRow(s) }.buttonStyle(RowPress())
                            .accessibilityAddTraits(s.id == p.id ? .isSelected : [])
                    }
                }
                .padding(.top, 12)

                if p.id == .custom {
                    SectionLabel(text: L("URL"))
                    Card {
                        TextField(text: $base) { Text(verbatim: "https://…/v1 · 192.168.1.20:8000/v1") }
                            .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                            .padding(.horizontal, 16).frame(minHeight: 50)
                            .onSubmit { model.aiChanged() }
                    }
                    if !base.isEmpty, AIProvider.customBase(base) == nil {
                        Text("The address must use https; services on this phone or your local network can use http.")
                            .font(.footnote).foregroundStyle(Ink.accentText).padding(.horizontal, 4).padding(.top, 8)
                    }
                }

                SectionLabel(text: p.id == .custom ? L("Key (optional for a service on your local network)") : L("\(p.name) key"))
                Card {
                    NavigationLink { KeyPage() } label: {
                        HStack(spacing: 8) {
                            // No key: the status beside it says so; this shows what a key looks like.
                            Text(verbatim: ai.key.map { $0.isEmpty ? L("No key needed") : AIKey.masked($0) } ?? "sk-…")
                                .font(.body.monospaced()).foregroundStyle(ai.key == nil ? Ink.secondary : Ink.ink).lineLimit(1)
                            Spacer()
                            KeyStatus(state: ai.keyState)
                            Chevron()
                        }
                        .padding(.horizontal, 16).frame(minHeight: 50).contentShape(Rectangle())
                    }
                    .buttonStyle(RowPress())
                }

                SectionLabel(text: L("Model"))
                Card {
                    if p.id == .custom {
                        field(L("Translation and notes"), $customModel) { AIPrefs.setModel(customModel.trimmingCharacters(in: .whitespaces), for: p) }
                        Hairline()
                        field(L("Voice model"), $customVoice) { AIPrefs.setVoiceModel(customVoice.trimmingCharacters(in: .whitespaces), for: p) }
                    } else {
                        menu(L("Translation and notes"), options: p.textModels.map(\.id), current: AIPrefs.config.textModel) {
                            AIPrefs.setModel($0, for: p)
                        }
                        if p.hasVoices, let v = AIPrefs.config.voiceModel {
                            Hairline()
                            menu(L("Voice"), options: p.voiceModels.map(\.id), current: v) { AIPrefs.setVoiceModel($0, for: p) }
                        }
                    }
                }
                if p.hasVoices {
                    Text(L("Select interpreting voices in Settings › Voice they hear."))
                        .font(.footnote).foregroundStyle(Ink.secondary).padding(.horizontal, 4).padding(.top, 10)
                }
                if p.id == .custom {
                    Card { onlyRow }.padding(.top, 24)
                    Text(onlyDetail).font(.footnote).foregroundStyle(Ink.secondary).padding(.horizontal, 4).padding(.top, 8)
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 120)
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
            .id(tick)
        }
        .background(Ink.ground)
        .navigationTitle(Text("AI Service"))
        .onAppear { ai.recheckIfFailed() }
        .refreshable { await ai.check() }
        .navigationBarTitleDisplayMode(.inline)
    }

    /// Send audio and text only to your service, as on the Mac: Google is never asked.
    private var onlyRow: some View {
        Toggle(isOn: Binding(get: { customOnly }, set: { customOnly = $0; model.aiChanged() })) {
            Text("Send audio and text only to your service").foregroundStyle(Ink.ink)
        }
        .tint(Ink.ink)
        .padding(.horizontal, 16).frame(minHeight: 50)
    }

    /// What the switch costs, and while the service can't be reached, what stands in.
    private var onlyDetail: String {
        let down: Bool
        switch ai.keyState {
        case .invalid, .unreachable: down = customOnly
        default: down = false
        }
        return !down ? L("No Google Translate; translation appears after each sentence ends")
            : Recognition.hasOnDeviceTranslation ? L("Unreachable: full sentences translate on-device; partial lines show the original")
            : L("Unreachable: new subtitles show the original only for now")
    }

    private func serviceRow(_ s: AIProvider) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: s.name).foregroundStyle(Ink.ink)
            if s.id == .gemini {
                Text(L("Recommended")).font(.caption2.weight(.semibold)).foregroundStyle(Ink.accentText)
                    .padding(.horizontal, 7).padding(.vertical, 2).background(Ink.accentWash, in: Capsule())
            }
            Spacer()
            if s.id == p.id { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Ink.accentText) }
        }
        .padding(.horizontal, 16).frame(minHeight: 50).contentShape(Rectangle())
    }

    private func menu(_ title: String, options: [String], current: String, set: @escaping (String) -> Void) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: title).foregroundStyle(Ink.ink)
            Spacer(minLength: 8)
            Menu {
                ForEach(options, id: \.self) { o in
                    Button { set(o); model.aiChanged(); tick += 1 } label: {
                        if o == current { Label(o, systemImage: "checkmark") } else { Text(verbatim: o) }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(verbatim: current).lineLimit(1).truncationMode(.head)
                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                }
                .foregroundStyle(Ink.secondary)
            }
        }
        .padding(.horizontal, 16).frame(minHeight: 50)
    }

    private func field(_ title: String, _ text: Binding<String>, commit: @escaping () -> Void) -> some View {
        HStack(spacing: 8) {
            Text(verbatim: title).foregroundStyle(Ink.ink)
            TextField(text: text) { Text("Model name") }
                .multilineTextAlignment(.trailing).foregroundStyle(Ink.secondary)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { commit(); model.aiChanged() }
        }
        .padding(.horizontal, 16).frame(minHeight: 50)
    }

    private func pick(_ s: AIProvider) {
        guard s.id != p.id else { return }
        provider = s.id.rawValue
        model.aiChanged()
        tick += 1
    }
}

extension AIClient {
    /// Opening AI Service after a failed check asks again: what was wrong may have been fixed on the
    /// service's side (a key's model list, its credit) without anything changing here.
    func recheckIfFailed() {
        switch keyState {
        case .invalid, .unreachable, .unchecked: Task { await check() }
        default: break
        }
    }
}

extension AppModel {
    /// The service, its address or a model changed: AIClient checks again and In-person takes the
    /// service's voices.
    func aiChanged() {
        AIPrefs.applyVoices()
        translator.googleOff = AIPrefs.googleOff
        ai.reconfigure()
        debugLog("ai: service \(AIPrefs.config.provider.id.rawValue) model \(AIPrefs.config.textModel) voice \(AIPrefs.config.voiceModel ?? "-") googleOff=\(translator.googleOff)")
        objectWillChange.send()
    }
}
