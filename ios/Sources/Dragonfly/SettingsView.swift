import SwiftUI

/// , as the design's: grey section labels over white cards: the AI key and model , the
/// language meetings are translated into, Speaker , In person's own language, and .
struct SettingsView: View {
    /// iPad shows it as a sheet, with .
    var sheet = false
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var ai: AIClient
    @Environment(\.dismiss) private var dismiss
    @State private var copiedDiagnostics = false
    @AppStorage(Pref.model) private var aiModel = AIClient.models[0]
    @AppStorage(Pref.target) private var target = "system"
    @AppStorage(Pref.voices) private var voices = true
    @AppStorage(Pref.recordAudio) private var recordAudio = true
    @AppStorage(Pref.silenceEnd) private var silenceEnd = "prompt"
    @AppStorage(Pref.silenceMinutes) private var silenceMinutes = 10.0
    @AppStorage(Pref.notesLanguage) private var notesLanguage = "mine"

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if !sheet {
                        Text("Settings").font(.largeTitle.bold()).foregroundStyle(Ink.ink)
                            .padding(.horizontal, 4).padding(.top, 6)
                    }
                    SectionLabel(text: L("AI Service"))
                    Card {
                        NavigationLink { AIServicePage() } label: {
                            row(Text(verbatim: ai.provider.id == .custom ? L("Custom service") : ai.provider.name)) {
                                KeyStatus(state: ai.keyState)
                                Chevron()
                            }
                        }
                        .buttonStyle(RowPress())
                        Hairline()
                        NavigationLink { WordListPage(vocabulary: model.vocabulary) } label: {
                            row(Text("Word list")) {
                                if !model.vocabulary.terms.isEmpty {
                                    Text(verbatim: "\(model.vocabulary.terms.count)").foregroundStyle(Ink.secondary).monospacedDigit()
                                }
                                Chevron()
                            }
                        }
                        .buttonStyle(RowPress())
                    }
                    SectionLabel(text: L("Listening"))
                    Card {
                        row(Text("Translate to")) {
                            Picker(selection: $target) {
                                Text("Follow system").tag("system")
                                ForEach(targetLanguages, id: \.code) { Text(verbatim: $0.name).tag($0.code) }
                            } label: { Text("Translate to") }
                            .pickerStyle(.menu)
                            .tint(Ink.secondary)
                        }
                        Hairline()
                        row(Text("Speaker recognition")) {
                            Toggle(isOn: $voices) { Text("Speaker recognition") }
                                .labelsHidden()
                                .tint(Ink.ok)
                        }
                        Hairline()
                        NavigationLink { PeoplePage() } label: {
                            row(Text("Speaker library")) {
                                if !model.speakerProfiles.isEmpty {
                                    Text(verbatim: "\(model.speakerProfiles.count)").foregroundStyle(Ink.secondary).monospacedDigit()
                                }
                                Chevron()
                            }
                        }
                        .buttonStyle(RowPress())
                        Hairline()
                        helped(row(Text("Save audio recordings")) {
                            Toggle(isOn: $recordAudio) { Text("Save audio recordings") }
                                .labelsHidden()
                                .tint(Ink.ok)
                        }, L("Kept on this phone only. Play it back in the record."))
                    }
                    // As on the Mac and Android, minus : iOS can't see another app's microphone.
                    SectionLabel(text: L("End Meeting"))
                    Card {
                        helped(row(Text("When quiet")) {
                            Picker(selection: $silenceEnd) {
                                Text("Ask, then end").tag("prompt")
                                Text("End").tag("end")
                                Text("Keep going").tag("off")
                            } label: { Text("When quiet") }
                            .pickerStyle(.menu)
                            .tint(Ink.secondary)
                        }, L("Counts recognized words, not background music"))
                        if silenceEnd != "off" {
                            Hairline()
                            row(Text("Quiet threshold")) {
                                Picker(selection: $silenceMinutes) {
                                    ForEach([5.0, 10, 15, 30], id: \.self) { Text(L("\(Int($0)) min")).tag($0) }
                                } label: { Text("Quiet threshold") }
                                .pickerStyle(.menu)
                                .tint(Ink.secondary)
                            }
                        }
                    }
                    SectionLabel(text: L("Notes"))
                    Card {
                        row(Text("Notes language")) {
                            // The menu names the language; the row only the choice, so it fits on one line in English.
                            Menu {
                                Picker(selection: $notesLanguage) {
                                    Text(L("Mine · \(targetName(Pref.targetCode))")).tag("mine")
                                    Text("Meeting's own").tag("source")
                                } label: { Text("Notes language") }
                            } label: {
                                HStack(spacing: 4) {
                                    Text(notesLanguage == "source" ? L("Meeting's own") : L("Mine")).lineLimit(1)
                                    Image(systemName: "chevron.up.chevron.down").font(.caption2.weight(.semibold))
                                }
                                .foregroundStyle(Ink.secondary)
                            }
                        }
                    }
                    SectionLabel(text: L("In person"))
                    Card {
                        row(Text("I speak")) {
                            Picker(selection: Binding(get: { model.face.mine.locale }, set: { l in
                                guard let m = FaceToFace.lang(l) else { return }
                                model.face.setLanguages(mine: m, theirs: m == model.face.theirs ? model.face.mine : model.face.theirs)
                                model.objectWillChange.send()
                            })) {
                                ForEach(sourceLanguages, id: \.locale) { Text(verbatim: $0.name).tag($0.locale) }
                            } label: { Text("I speak") }
                            .pickerStyle(.menu)
                            .tint(Ink.secondary)
                        }
                        Hairline()
                        NavigationLink { VoicesPage(face: model.face) } label: {
                            row(Text("Voice for the Other Person")) {
                                Text(verbatim: voiceSummary).foregroundStyle(Ink.secondary).lineLimit(1)
                                Chevron()
                            }
                        }
                        .buttonStyle(RowPress())
                    }
                    SectionLabel(text: L("After the meeting"))
                    Card {
                        NavigationLink { FolderPage(exporter: model.folderExport) } label: {
                            row(Text("Save to folder")) {
                                Text(verbatim: model.folderExport.on ? model.folderExport.folder.map(FolderExporter.shortPath) ?? "" : L("Close"))
                                    .foregroundStyle(Ink.secondary).lineLimit(1)
                                Chevron()
                            }
                        }
                        .buttonStyle(RowPress())
                    }
                    SectionLabel(text: L("Quick Start"))
                    Card {
                        NavigationLink { QuickStartPage() } label: {
                            row(Text("Action Button, Control Center and Siri")) { Chevron() }
                        }
                        .buttonStyle(RowPress())
                    }
                    Text(L("Version \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")"))
                        .font(.footnote).foregroundStyle(Ink.tertiary)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 28)
                    // For a bug report: numbers only (timings, counts, the service and model), never what was said.
                    Button {
                        UIPasteboard.general.string = model.diagnosticsReport
                        copiedDiagnostics = true
                    } label: {
                        Text(copiedDiagnostics ? L("Copied") : L("Copy Diagnostics")).font(.footnote.weight(.semibold))
                            .foregroundStyle(Ink.secondary).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .frame(maxWidth: .infinity)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 120)
                // On iPad a readable column, not the whole width.
                .frame(maxWidth: 640)
                .frame(maxWidth: .infinity)
            }
            .background(Ink.ground)
            .navigationDestination(isPresented: $model.showWordList) { WordListPage(vocabulary: model.vocabulary) }
            .navigationDestination(isPresented: $model.showQuickStart) { QuickStartPage() }
            .navigationDestination(isPresented: $model.showVoices) { VoicesPage(face: model.face) }
            .navigationDestination(isPresented: $model.showAIService) { AIServicePage() }
            .navigationDestination(isPresented: $model.showFolder) { FolderPage(exporter: model.folderExport) }
            .navigationDestination(isPresented: $model.showPeople) { PeoplePage() }
            .toolbar(sheet ? .visible : .hidden, for: .navigationBar)
            .navigationTitle(sheet ? Text("Settings") : Text(""))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if sheet {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                }
            }
        }
        .onChange(of: voices) { TranscriptExport.voices = voices; model.objectWillChange.send() }
        .tint(Ink.ink)
    }

    /// A row with its one grey helper line under it.
    private func helped<R: View>(_ row: R, _ help: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            row
            Text(verbatim: help).font(.footnote).foregroundStyle(Ink.secondary)
                .padding(.horizontal, 16).padding(.top, -6).padding(.bottom, 10)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    /// Voice they hear at a glance: the voice the other person hears.
    private var voiceSummary: String {
        let lang = model.face.theirs.code
        let id = SpeakVoices.chosenID(for: lang, hasKey: ai.speaks)
        return VoiceCatalog.options(for: lang).first { $0.id == id }?.name ?? L("Built-in")
    }

    private func row<V: View>(_ title: Text, @ViewBuilder value: () -> V) -> some View {
        HStack(spacing: 8) {
            title.foregroundStyle(Ink.ink)
            Spacer()
            value()
        }
        .font(.body)
        .padding(.horizontal, 16)
        .frame(minHeight: 50)
        .contentShape(Rectangle())
    }
}

/// ● and the other key states, as on the Mac's AI page.
struct KeyStatus: View {
    let state: AIClient.KeyState

    var body: some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(title).foregroundStyle(Ink.secondary)
        }
    }

    private var color: Color {
        switch state {
        case .ok: Ink.ok
        case .invalid, .unreachable: Color(red: 0.80, green: 0.20, blue: 0.16)
        case .checking, .unchecked: Ink.accent
        case .none: Color(white: 0.75)
        }
    }

    var title: String {
        switch state {
        case .none: L("No API key yet")
        case .unchecked, .checking: L("Checking…")
        case .ok: L("Connected")
        case .invalid: L("This key doesn't work")
        case .unreachable: L("Can't connect right now")
        }
    }
}

/// Paste or type the key; it is checked with one tiny request and kept only in the app's file.
struct KeyPage: View {
    @EnvironmentObject var ai: AIClient
    @AppStorage(Pref.model) private var aiModel = AIProvider.gemini.textModels[0].id
    @State private var draft = ""
    @State private var editing = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Card {
                    VStack(alignment: .leading, spacing: 6) {
                        KeyStatus(state: ai.keyState).font(.body.weight(.semibold))
                        if let detail { Text(detail).font(.footnote).foregroundStyle(Ink.secondary) }
                    }
                    .padding(16)
                    Hairline()
                    if let key = ai.key, !editing {
                        HStack {
                            Text(verbatim: AIKey.masked(key)).font(.body.monospaced()).foregroundStyle(Ink.ink)
                            Spacer()
                            Button(L("Change")) { draft = ""; editing = true }
                        }
                        .padding(.horizontal, 16).frame(minHeight: 50)
                    } else {
                        SecureField(text: $draft) { Text(verbatim: "AIza… / AQ.…") }
                            .font(.body.monospaced())
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .submitLabel(.done)
                            .onSubmit(save)
                            .padding(.horizontal, 16).frame(minHeight: 50)
                    }
                }
                .padding(.top, 12)

                if ai.key == nil || editing {
                    HStack(spacing: 10) {
                        Button { draft = UIPasteboard.general.string ?? ""; save() } label: {
                            Text(L("Paste and Check")).font(.headline).foregroundStyle(.white)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Ink.ink, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        if !draft.isEmpty {
                            Button(L("Save and Check"), action: save).font(.headline)
                        }
                    }
                    .padding(.top, 16)
                    if let site = ai.provider.site {
                        Link(L("Get \(ai.provider.name) key ↗"), destination: site)
                            .font(.footnote.weight(.semibold))
                            .padding(.horizontal, 4).padding(.top, 8)
                    }
                }
                if ai.key != nil && !editing {
                    HStack {
                        // Any state: a key fixed on the service's side (its model list, its credit) is checked again here.
                        Button(L("Check again")) { Task { await ai.check() } }
                            .disabled(ai.keyState == .checking)
                        Spacer()
                        Button(L("Remove"), role: .destructive) { ai.removeKey() }
                    }
                    .font(.subheadline)
                    .padding(.horizontal, 4).padding(.top, 14)
                }
            }
            .padding(.horizontal, 16)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Ink.ground)
        .navigationTitle(Text(verbatim: ai.provider.id == .custom ? "Key" : "\(ai.provider.name) key"))
        .onAppear { ai.recheckIfFailed() }
        .navigationBarTitleDisplayMode(.inline)
    }

    private var detail: String? {
        switch ai.keyState {
        case .ok(let s): L("\(ai.config().textModel) · responds in about \(String(format: "%.1f", s)) s")
        case .invalid: L("This key doesn't work")
        case .unreachable(let why): why
        case .none: L("Subtitles and translation work without a key")
        default: nil
        }
    }

    private func save() {
        let k = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        draft = ""
        editing = false
        Task { await ai.setKey(k) }
    }
}

/// › : where can be put. iOS lets only the user choose them, in the system's own
/// settings; this page says where.
struct QuickStartPage: View {
    /// What Siri and the Action button list the app as.
    private let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String ?? appDisplayName

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("Start listening without opening the app; press again to end").font(.subheadline).foregroundStyle(Ink.secondary)
                    .padding(.horizontal, 16).padding(.top, 12)
                SectionLabel(text: L("Action Button"))
                Card {
                    HStack(spacing: 16) {
                        RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Ink.ink, lineWidth: 2)
                            .frame(width: 56, height: 86)
                            .overlay(alignment: .topLeading) {
                                Capsule().fill(Ink.accent).frame(width: 4, height: 16).offset(x: -6, y: 16)
                            }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Press Once to Listen").font(.headline).foregroundStyle(Ink.ink)
                            Text(L("iPhone Settings › Action Button › Shortcut › \(name) “Start Listening”")).font(.footnote).foregroundStyle(Ink.secondary)
                            Button("Open iPhone Settings") {
                                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                            }
                            .font(.subheadline.weight(.semibold)).tint(Ink.accentText)
                            .frame(minHeight: 32)
                        }
                    }
                    .padding(16)
                }
                SectionLabel(text: L("Control Center and Lock Screen"))
                Card {
                    HStack(spacing: 16) {
                        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(hex: 0x2A2D35))
                            .frame(width: 60, height: 60)
                            .overlay { Image(systemName: "mic.fill").foregroundStyle(.white).frame(width: 34, height: 34).background(Ink.accent, in: Circle()) }
                            .accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("“Start Listening” Button").font(.headline).foregroundStyle(Ink.ink)
                            Text("Pull down Control Center and tap + at the top left to add it").font(.footnote).foregroundStyle(Ink.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(16)
                }
                SectionLabel(text: "Siri")
                Card {
                    Text(L("“Hey Siri, start listening with \(name)”")).padding(.horizontal, 16).frame(minHeight: 50)
                    Hairline()
                    Text(L("“Hey Siri, stop \(name)”")).padding(.horizontal, 16).frame(minHeight: 50)
                }
                Text("Each uses the last languages you listened in").font(.footnote).foregroundStyle(Ink.tertiary)
                    .padding(.horizontal, 16).padding(.top, 10)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 40)
            .frame(maxWidth: 640)
            .frame(maxWidth: .infinity)
        }
        .background(Ink.ground)
        .navigationTitle(Text("Quick Start"))
        .navigationBarTitleDisplayMode(.inline)
    }
}
