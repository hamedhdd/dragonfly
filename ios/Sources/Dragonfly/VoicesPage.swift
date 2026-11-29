import AVFoundation
import SwiftUI

/// Per-language voice preference: Mac's `speakVoices` (`languageKey -> voiceID`), used by In-person.
enum SpeakVoices {
    static let key = "speakVoices"

    static var all: [String: String] { UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:] }

    /// The voice picked for a language while usable, else the catalog's default.
    static func chosenID(for language: String, hasKey: Bool, mine: Bool = false) -> String? {
        if let id = all[VoiceCatalog.key(for: language)] {
            if id.hasPrefix("system:") { return id }
            if hasKey, VoiceCatalog.remote(for: language).contains(where: { $0.id == id }) {
                return id
            }
        }
        return VoiceCatalog.defaultID(for: language, hasKey: hasKey)
    }

    static func set(_ id: String, for language: String) {
        var d = all
        d[VoiceCatalog.key(for: language)] = id
        UserDefaults.standard.set(d, forKey: key)
    }
}

/// Settings > Voice they hear: per-language voice choices using the active AI service's cloud
/// voices (e.g. Gemini TTS) or on-device voices; the play button previews a sample sentence.
struct VoicesPage: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var ai: AIClient
    @ObservedObject var face: FaceToFace
    @State private var chosen = SpeakVoices.all
    @State private var trying: String?
    private let voice = FaceVoice()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(L("Each language remembers its voice")).font(.footnote.weight(.semibold)).foregroundStyle(Ink.secondary)
                    .padding(.horizontal, 4).padding(.top, 12)
                ForEach(languages, id: \.self) { lang in
                    section(lang)
                }
                Text(ai.speaks ? L("Falls back to the phone's voice if \(ai.provider.name) is unavailable")
                               : L("This service has no voice; using the phone's voice"))
                    .font(.footnote).foregroundStyle(Ink.secondary).padding(.horizontal, 4).padding(.top, 10)
            }
            .padding(.horizontal, 16).padding(.top, 8).padding(.bottom, 120)
            .frame(maxWidth: 640).frame(maxWidth: .infinity)
        }
        .background(Ink.ground)
        .navigationTitle(Text(L("Voice they hear")))
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { voice.stop() }
    }

    /// Theirs first: what In-person reads to them; then mine, what it reads to me.
    private var languages: [String] {
        let both = [face.theirs.code, face.mine.code]
        return both.enumerated().filter { i, c in both.prefix(i).allSatisfy { VoiceCatalog.key(for: $0) != VoiceCatalog.key(for: c) } }.map(\.1)
    }

    private func section(_ lang: String) -> some View {
        let rows = VoiceCatalog.options(for: lang)
        let mine = VoiceCatalog.key(for: lang) == VoiceCatalog.key(for: face.mine.code) && lang != face.theirs.code
        let current = SpeakVoices.chosenID(for: lang, hasKey: ai.speaks, mine: mine)
        return VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: name(lang) + " · " + (mine ? L("Used when they speak \(Pref.name(of: face.theirs))") : L("They'll hear this")))
                .font(.footnote).foregroundStyle(Ink.secondary).padding(.horizontal, 4).padding(.top, 14)
            Card {
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, o in
                        if i > 0 { Hairline() }
                        row(o, lang: lang, on: o.id == current)
                    }
                }
            }
        }
    }

    private func name(_ code: String) -> String {
        targetLanguages.first { $0.code == code }?.name ?? sourceLanguages.first { $0.code == code }.map { Pref.name(of: $0) } ?? code
    }

    private func row(_ o: VoiceOption, lang: String, on: Bool) -> some View {
        let usable = !o.needsKey || ai.speaks
        return HStack(spacing: 12) {
            Button {
                guard usable else { return }
                SpeakVoices.set(o.id, for: lang)
                chosen = SpeakVoices.all
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(verbatim: o.name).font(.body).foregroundStyle(usable ? Ink.ink : Ink.tertiary)
                        if !o.tags.isEmpty {
                            Text(verbatim: o.tags.joined(separator: " · ")).font(.caption).foregroundStyle(Ink.secondary)
                        }
                    }
                    Spacer(minLength: 8)
                    if on { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(Ink.accentText) }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(on ? .isSelected : [])
            Button { tryVoice(o.id, lang) } label: {
                Image(systemName: trying == o.id ? "stop.fill" : "play.fill").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Ink.ink).frame(width: 36, height: 36).background(Ink.ground, in: Circle())
            }
            .buttonStyle(.plain)
            .frame(width: 44, height: 44)
            .disabled(!usable)
            .accessibilityLabel(Text(L("Preview")))
        }
        .padding(.horizontal, 16).frame(minHeight: 56)
    }

    private func tryVoice(_ id: String, _ lang: String) {
        if trying == id { voice.stop(); trying = nil; return }
        trying = id
        Task {
            await voice.speak(VoiceCatalog.sample(for: lang), language: lang, ai: ai.speaks ? ai : nil, voiceID: id)
            if trying == id { trying = nil }
        }
    }
}
