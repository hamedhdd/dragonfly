import SwiftUI

/// Settings › : every language choice in one place — what the other side speaks, whether and
/// into what it is translated, what the notes are written in, and the speak-back pair — under a
/// line that reads the whole route.
struct LanguageSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            route
            group(L("Listening")) {
                SettingsRow(title: L("Language they speak"), detail: heardDetail) {
                    PillMenu(value: heardValue, options: [("auto", L("Auto-detect"))] + sourceLanguages.map { ($0.locale, $0.name) }) {
                        model.sourceSelection = $0
                    }
                }
                SettingsRow(title: L("Subtitles"), detail: L("Original: no translation, no AI quota")) {
                    Segments(options: subtitleOptions, value: settings.subtitles) { model.setSubtitles($0) }
                }
                SettingsRow(title: L("Translate to"), detail: targetDetail, divider: false) {
                    PillMenu(value: settings.target == "system" ? L("Follow system (\(targetName(model.listen.resolvedTarget)))")
                                                                : targetName(settings.target),
                             options: [("system", L("Follow system"))] + targetLanguages.map { ($0.code, $0.name) }) {
                        model.targetSelection = $0
                    }
                }
            }
            group(L("Notes")) {
                SettingsRow(title: L("Notes language"), detail: L("Live and full notes use the same language"), divider: false) {
                    Segments(options: [("mine", L("Mine · \(targetName(settings.myLanguage))")), ("source", sourceTitle)],
                             value: settings.notesLanguage) { model.setNotesLanguage($0) }
                }
            }
            group(L("Interpreting")) {
                SettingsRow(title: L("I speak"), detail: settings.speakEnabled ? nil : L("Interpreting is off")) {
                    PillMenu(value: settings.speakFromLang.name, options: sourceLanguages.map { ($0.locale, $0.name) }) {
                        settings.speakFrom = $0
                        model.speakFromChanged()
                    }
                }
                SettingsRow(title: L("They hear"), detail: L("Following them: translated into whatever language they speak"), divider: false) {
                    PillMenu(value: settings.speakTo == "room" ? L("Follow them (\(targetName(model.speak.targetCode)))") : targetName(settings.speakTo),
                             options: [("room", L("Follow them"))] + targetLanguages.map { ($0.code, $0.name) }) {
                        settings.speakTo = $0
                        model.objectWillChange.send()
                    }
                }
            }
        }
    }

    // MARK: The route

    /// Them English → · / → Them English
    private var route: some View {
        VStack(alignment: .leading, spacing: 10) {
            // English runs wider than the card: the notes get a line of their own.
            if uiIsChinese {
                HStack(spacing: 8) {
                    heardRoute
                    Text("·").foregroundStyle(Color(white: 0.55))
                    notesRoute
                }
            } else {
                HStack(spacing: 8) { heardRoute }
                HStack(spacing: 8) { label(""); notesRoute }
            }
            HStack(spacing: 8) {
                label(L("You say"))
                chip(settings.speakFromLang.name, accent: false)
                arrow
                Text("They hear").font(.system(size: 13)).foregroundStyle(.white)
                chip(targetName(model.speak.targetCode), accent: false)
                if !settings.speakEnabled {
                    Text("(interpreting off)").font(.system(size: 12)).foregroundStyle(Color(white: 0.62))
                }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.ink))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var heardRoute: some View {
        label(L("They say"))
        chip(heardNow, accent: false)
        arrow
        Text("Subtitles").font(.system(size: 13)).foregroundStyle(.white)
        chip(settings.subtitles == "original" ? L("Original") : targetName(model.listen.resolvedTarget), accent: true)
    }

    @ViewBuilder private var notesRoute: some View {
        Text("Notes").font(.system(size: 13)).foregroundStyle(.white)
        chip(notesNow, accent: true)
    }

    private func label(_ t: String) -> some View {
        Text(t).font(.system(size: 13)).foregroundStyle(Color(white: 0.72)).frame(width: uiIsChinese ? 46 : 64, alignment: .leading)
    }

    private func chip(_ t: String, accent: Bool) -> some View {
        Text(t).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 10).frame(height: 24)
            .background(Capsule().fill(accent ? Palette.accent : Color.white.opacity(0.14)))
    }

    private var arrow: some View {
        Image(systemName: "arrow.right").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.accent)
    }

    private func group<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.secondary).padding(.leading, 4)
            SettingsCard { content() }
        }
    }

    // MARK: Words

    private var heardValue: String {
        if case .fixed(let l) = settings.sourceMode { return l.name }
        return L("Auto-detect")
    }

    private var heardNow: String {
        if case .fixed(let l) = settings.sourceMode { return l.name }
        return model.listen.activeLang?.name ?? L("Auto-detect")
    }

    private var heardDetail: String {
        if case .fixed = settings.sourceMode { return L("Recognize only this language") }
        let fallback = Recognition.cloudOnly ? L("Detects the spoken language automatically as people speak") : L("Picks the most confident of the installed speech models")
        return model.listen.activeLang.map { L("Currently hearing \($0.name)") } ?? fallback
    }

    private var targetDetail: String {
        settings.target == "system" ? L("When they speak your system language, translates into your other system language") : L("Not translated when they already speak this language")
    }

    private var sourceTitle: String {
        model.listen.activeLang.map { L("Meeting's own · \($0.name)") } ?? L("Meeting's own")
    }

    private var notesNow: String {
        if settings.notesLanguage == "source" { return model.listen.activeLang?.name ?? L("Meeting's own") }
        return targetName(settings.myLanguage)
    }
}
