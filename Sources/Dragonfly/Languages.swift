// Pure Foundation: the iOS app shares this file (ios/shared-sources.txt).
import Foundation

// MARK: - Languages

struct Lang: Equatable {
    let name: String
    /// Locale used by SpeechTranscriber.
    let locale: String
    /// Language code used by the translation endpoint.
    let code: String
}

let sourceLanguages: [Lang] = [
    .init(name: "English", locale: "en-US", code: "en"),
    .init(name: "فارسی", locale: "fa-IR", code: "fa"),
    .init(name: "Français", locale: "fr-FR", code: "fr"),
    .init(name: "Japanese", locale: "ja-JP", code: "ja"),
    .init(name: "Chinese", locale: "zh-CN", code: "zh-CN"),
    .init(name: "Korean", locale: "ko-KR", code: "ko"),
    .init(name: "Español", locale: "es-ES", code: "es"),
    .init(name: "Deutsch", locale: "de-DE", code: "de"),
    .init(name: "Português", locale: "pt-BR", code: "pt"),
]

let targetLanguages: [Lang] = [
    .init(name: "English", locale: "en", code: "en"),
    .init(name: "فارسی", locale: "fa", code: "fa"),
    .init(name: "Français", locale: "fr", code: "fr"),
    .init(name: "Chinese (Simplified)", locale: "zh-Hans", code: "zh-CN"),
    .init(name: "Chinese (Traditional)", locale: "zh-Hant", code: "zh-TW"),
    .init(name: "Japanese", locale: "ja", code: "ja"),
    .init(name: "Korean", locale: "ko", code: "ko"),
    .init(name: "Español", locale: "es", code: "es"),
    .init(name: "Deutsch", locale: "de", code: "de"),
    .init(name: "Português", locale: "pt", code: "pt"),
]

/// Maps a system language identifier ("en-CA", "fa-IR", "fr-FR", "zh-Hans-CA", "zh-TW") to a translation code.
func translationCode(forSystemLanguage id: String) -> String {
    let locale = Locale(identifier: id)
    let lang = locale.language.languageCode?.identifier ?? "en"
    guard lang == "zh" else { return lang }
    let script = locale.language.script?.identifier
    let region = locale.region?.identifier
    if script == "Hant" { return "zh-TW" }
    if script == nil, let region, ["TW", "HK", "MO"].contains(region) { return "zh-TW" }
    return "zh-CN"
}

/// The reader's own language under "follow system": the first preferred system language (English if empty).
/// Subtitles, notes and speak-back all start from this one answer, so they never disagree.
func myLanguage(systemLanguages prefs: [String]) -> String {
    translationCode(forSystemLanguage: prefs.first ?? "en")
}

/// What "follow system" translates into: my language, unless that is what they speak; then the
/// next system language, or between English and Persian when the system has only one.
func followSystemTarget(source: String?, systemLanguages prefs: [String]) -> String {
    let mine = myLanguage(systemLanguages: prefs)
    guard let source, source == mine else { return mine }
    return prefs.map(translationCode(forSystemLanguage:)).first { $0 != mine }
        ?? (mine == "en" ? "fa" : "en")
}

/// The languages "auto" most likely hears, most likely first: the last one detected, the Mac's
/// own languages, then English. Detection compares two or more models, so a Mac with fewer
/// fetches the first ones of these it lacks; and they are what the language prompt offers.
func likelySourceLanguages(last: String?, systemLanguages prefs: [String]) -> [Lang] {
    var out: [Lang] = []
    func add(_ lang: Lang?) { if let lang, !out.contains(lang) { out.append(lang) } }
    add(sourceLanguages.first { $0.locale == last })
    for id in prefs {
        let code = translationCode(forSystemLanguage: id)
        // The only Chinese model listed is Mandarin (zh-CN); it hears Taiwanese Mandarin as well.
        add(sourceLanguages.first { $0.code == (code.hasPrefix("zh") ? "zh-CN" : code) })
    }
    add(sourceLanguages.first { $0.code == "en" })
    return out
}

/// The model auto starts with: the room's own language, else the last meeting's, else the
/// Mac's language before the remaining installed models. `candidates` is in `sourceLanguages`
/// order (English first), so taking `candidates.first` would start every fresh Mac in English.
func initialSourceLanguage(candidates: [Lang], last: String?, systemLanguages prefs: [String],
                           mine: Lang? = nil) -> Lang {
    if let mine { return mine }
    if let last, let lang = candidates.first(where: { $0.locale == last }) { return lang }
    let likely = likelySourceLanguages(last: last, systemLanguages: prefs)
    return likely.first(where: { candidates.contains($0) })
        ?? likely.first
        ?? candidates.first
        ?? sourceLanguages[0]
}

/// The speech locale to listen for when I speak my language (English when it isn't one we recognize).
func speakLocale(forLanguage code: String) -> String {
    if code.hasPrefix("zh") { return "zh-CN" }
    return sourceLanguages.first { $0.code == code }?.locale ?? "en-US"
}

func targetName(_ code: String) -> String {
    targetLanguages.first(where: { $0.code == code })?.name
        ?? Locale.current.localizedString(forIdentifier: code) ?? code
}

/// True for right-to-left language codes (Persian, Arabic, Hebrew, Urdu).
func isRTLLanguage(_ code: String?) -> Bool {
    guard let code, !code.isEmpty else { return false }
    let head = String(code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "").lowercased()
    return ["fa", "ar", "he", "iw", "ur"].contains(head)
}

/// True when `scalar` belongs to an Arabic/Persian/Hebrew RTL script block.
func isRTLScalar(_ scalar: Unicode.Scalar) -> Bool {
    switch scalar.value {
    case 0x0590...0x06FF, 0x0750...0x077F, 0x08A0...0x08FF, 0xFB50...0xFDFF, 0xFE70...0xFEFF: true
    default: false
    }
}

/// True when `text` should render right-to-left (Persian/Arabic/Hebrew script leads or dominates).
func isRTLText(_ text: String) -> Bool {
    var letters = 0, rtl = 0
    var firstRTL: Bool?
    for scalar in text.unicodeScalars where scalar.properties.isAlphabetic {
        letters += 1
        let isR = isRTLScalar(scalar)
        if firstRTL == nil { firstRTL = isR }
        if isR { rtl += 1 }
    }
    return rtl > 0 && (firstRTL == true || rtl * 2 >= letters)
}

/// CJK text is joined without spaces.
func joiner(for code: String) -> String {
    (code.hasPrefix("zh") || code == "ja") ? "" : " "
}
