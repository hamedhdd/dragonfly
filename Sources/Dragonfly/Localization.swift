import Foundation

/// UI text: English is the native source key language; `Resources/{en,fa,fr}.lproj/Localizable.strings`
/// hold the translations (`en.lproj/Localizable.stringsdict` holds English plurals).
/// Interpolations become format keys ("Heard %lld lines"); `-emit-localized-strings` lists every key
/// (scripts/strings.py checks every translation against it).
func L(_ value: String.LocalizationValue) -> String { String(localized: value) }

/// The UI language code ("en", "fa", or "fr"; defaults to "en").
var uiLanguage: String {
    let raw = Bundle.main.preferredLocalizations.first ?? "en"
    let head = String(raw.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "en").lowercased()
    return ["en", "fa", "fr"].contains(head) ? head : "en"
}

/// The locale the UI is shown in (dates in titles and exports follow it, not the region setting).
var uiLocale: Locale {
    switch uiLanguage {
    case "fa": Locale(identifier: "fa-IR")
    case "fr": Locale(identifier: "fr-FR")
    default: Locale(identifier: "en-US")
    }
}

/// True when the active UI language is right-to-left (Persian).
var uiIsRTL: Bool { uiLanguage == "fa" }

/// A date in the UI language from a template ("MMMd" -> "Nov 1").
func dateText(_ date: Date, _ template: String) -> String {
    let f = DateFormatter()
    f.locale = uiLocale
    f.setLocalizedDateFormatFromTemplate(template)
    return f.string(from: date)
}

let appDisplayName = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? L("Dragonfly")
