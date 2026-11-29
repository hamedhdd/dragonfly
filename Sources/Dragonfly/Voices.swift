import AVFoundation
import Foundation

// MARK: - Catalog

/// A voice the room can hear: one of the active AI service's cloud voices (e.g. Gemini TTS)
/// or a voice installed on this device.
struct VoiceOption: Identifiable, Equatable {
    enum Kind: Equatable {
        case cloud(String)
        case system(String)
    }
    /// Stored in settings: "cloud:Kore", "system:<AVSpeechSynthesisVoice identifier>".
    let id: String
    let name: String
    let tags: [String]
    let kind: Kind

    var needsKey: Bool { if case .system = kind { return false } else { return true } }
}

/// Which voices to offer for each language the room may hear: cloud speech model voices (when the
/// configured service supports speech) followed by the device's own best female and male voices,
/// so there is always something without a key.
enum VoiceCatalog {
    /// The cloud voices of the AI service in use. Set by the app when the service changes.
    enum Service: Equatable {
        /// `label`: where they come from, shown next to each ("Gemini").
        case cloud(label: String, voices: [CloudVoice])
        case none
    }
    nonisolated(unsafe) static var service: Service = .cloud(label: "Gemini", voices: AIProvider.geminiVoices)

    /// Tabs in settings: (key, title). The key is the translation code without region ("zh" for zh-CN / zh-TW).
    static let languages: [(key: String, title: String)] = [
        ("en", "English"), ("fa", "فارسی"), ("fr", "Français"),
        ("zh", "Chinese"), ("ja", "Japanese"), ("ko", "Korean"),
        ("es", "Español"), ("de", "Deutsch"), ("pt", "Português"),
    ]

    static func key(for code: String) -> String {
        let base = String(code.prefix(while: { $0 != "-" }))
        return base.isEmpty ? "en" : base
    }

    /// The device's best installed female and male voice for the language (no novelty voices).
    static func system(for language: String) -> [VoiceOption] {
        let k = key(for: language)
        let prefix = language.hasPrefix("zh-TW") ? "zh-TW" : k == "zh" ? "zh-CN" : k
        let all = AVSpeechSynthesisVoice.speechVoices().filter {
            $0.language.hasPrefix(prefix) && !$0.voiceTraits.contains(.isNoveltyVoice)
                && !$0.voiceTraits.contains(.isPersonalVoice)
        }
        var out: [VoiceOption] = []
        for gender in [AVSpeechSynthesisVoiceGender.female, .male] {
            guard let best = all.filter({ $0.gender == gender }).max(by: { $0.quality.rawValue < $1.quality.rawValue }) else { continue }
            let quality = best.quality == .premium ? L("Premium") : best.quality == .enhanced ? L("Enhanced") : L("Standard")
            out.append(VoiceOption(id: "system:\(best.identifier)", name: best.name,
                                   tags: [gender == .female ? L("Female") : L("Male"), L("On-device"), quality], kind: .system(best.identifier)))
        }
        return out
    }

    /// The service's voices for a language: a speech model's (the same in every language), or none.
    static func remote(for language: String) -> [VoiceOption] {
        switch service {
        case .cloud(let label, let voices):
            return voices.map { VoiceOption(id: "cloud:\($0.id)", name: $0.id, tags: [$0.gender, label].filter { !$0.isEmpty },
                                            kind: .cloud($0.id)) }
        case .none: return []
        }
    }

    static func options(for language: String) -> [VoiceOption] { remote(for: language) + system(for: language) }

    /// What a language uses until the user picks: the service's first voice with a key, else the device's.
    static func defaultID(for language: String, hasKey: Bool) -> String? {
        (hasKey ? remote(for: language).first : nil)?.id ?? system(for: language).first?.id
    }

    /// A short line to try a voice with, in the language it will speak.
    static func sample(for language: String) -> String {
        switch key(for: language) {
        case "fa": "سلام به همه. بیایید برنامه انتشار را بررسی کنیم و مسئول تست میکروفون را مشخص کنیم."
        case "fr": "Merci à tous. Regardons ensemble le calendrier de lancement."
        case "zh": "\u{8c22}\u{8c22}\u{5927}\u{5bb6}\u{3002}\u{6211}\u{4eec}\u{6765}\u{770b}\u{4e00}\u{4e0b}\u{4e0a}\u{7ebf}\u{65f6}\u{95f4}\u{8868}\u{3002}"
        case "ja": "\u{7686}\u{3055}\u{3093}\u{3001}\u{3042}\u{308a}\u{304c}\u{3068}\u{3046}\u{3054}\u{3056}\u{3044}\u{307e}\u{3059}\u{3002}"
        case "ko": "감사합니다. 출시 일정을 함께 확인해 보겠습니다."
        case "es": "Gracias a todos. Revisemos el calendario de lanzamiento."
        case "de": "Danke an alle. Schauen wir uns den Zeitplan für den Start an."
        case "pt": "Obrigado a todos. Vamos ver o cronograma de lançamento."
        default: "Thanks everyone. Let's look at the launch timeline and decide who owns the microphone tests."
        }
    }
}
