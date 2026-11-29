import BackgroundTasks
import CoreTransferable
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// : the Mac's FileImporter, fed from Files, Photos or another app's share sheet. Each
// file is copied into the app first (a picked file's access ends with the picker, and Photos hands
// over a temporary copy), and the copy is the record's source. While files are turning into
// records the system keeps the app running behind other apps (BGContinuedProcessingTask) and shows
// its progress.

/// Them and as the iOS app has them: an import is in the language the user listens to
/// ( : FileImporter hears it).
@MainActor
final class ImportPrefs: ImportSettings {
    var importLanguage: String { Pref.sourceAuto ? "auto" : Pref.sourceLang.locale }
    var speakerVoices: Bool { UserDefaults.standard.bool(forKey: Pref.voices) }
    func resolvedTarget(source: String?) -> String { Pref.target(for: source ?? Pref.sourceLang.code) }
}

enum ImportFiles {
    /// The app's own copies of imported files.
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(DevBuild.supportFolder).appendingPathComponent("Imports")
    }

    /// A copy under `folder`, keeping the file's name (it becomes the record's title).
    static func copy(_ url: URL) -> URL? {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let dir = folder.appendingPathComponent(UUID().uuidString)
        let out = dir.appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: url, to: out)
            return out
        } catch {
            debugLog("import: can't copy the file: \(error)")
            return nil
        }
    }

    /// The copy goes with its record.
    static func remove(_ path: String?) {
        guard let path, path.hasPrefix(folder.path) else { return }
        try? FileManager.default.removeItem(at: URL(fileURLWithPath: path).deletingLastPathComponent())
    }
}

/// A video from Photos, as a file.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { SentTransferredFile($0.url) } importing: { received in
            // The received file is gone after this returns: our own copy is what is imported.
            guard let copy = ImportFiles.copy(received.file) else { throw CocoaError(.fileWriteUnknown) }
            return PickedMovie(url: copy)
        }
    }
}

/// The system's progress for imports running behind other apps (iOS 26).
@MainActor
enum ImportBackground {
    static var identifier: String { (Bundle.main.bundleIdentifier ?? "ir.silversky.dragonfly") + ".import" }
    private static var task: BGContinuedProcessingTask?
    private static var ticker: Timer?
    static weak var importer: FileImporter?

    /// Before the app finishes launching, as BGTaskScheduler requires.
    static func register() {
        let ok = BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { t in
            MainActor.assumeIsolated { run(t) }
        }
        debugLog("import: background task registered=\(ok)")
    }

    static func begin(_ title: String) {
        guard task == nil else { return }
        let request = BGContinuedProcessingTaskRequest(identifier: identifier, title: L("Importing"), subtitle: title)
        request.strategy = .queue
        do {
            try BGTaskScheduler.shared.submit(request)
        } catch {
            debugLog("import: background task not submitted: \(error)")
        }
    }

    private static func run(_ t: BGTask) {
        guard let t = t as? BGContinuedProcessingTask else { t.setTaskCompleted(success: false); return }
        task = t
        t.progress.totalUnitCount = 1000
        t.expirationHandler = {
            // The system wants the time back: what was transcribed stays, the record offers Re-transcribe.
            MainActor.assumeIsolated {
                debugLog("import: background time expired")
                importer?.cancelAll()
                finish(success: false)
            }
        }
        ticker = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { _ in
            MainActor.assumeIsolated {
                guard let importer, let task else { return }
                if !importer.busy { finish(success: true); return }
                task.progress.completedUnitCount = Int64(importer.progress * 1000)
                if let id = importer.current?.id, let s = importer.store.session(id) {
                    task.updateTitle(L("Importing"), subtitle: s.displayTitle)
                }
            }
        }
        debugLog("import: running in the background")
    }

    private static func finish(success: Bool) {
        ticker?.invalidate()
        ticker = nil
        task?.setTaskCompleted(success: success)
        task = nil
    }
}

extension AppModel {
    /// Files from the picker, Photos or the share sheet: copied, then queued as records.
    func importFiles(_ urls: [URL], copied: Bool = false) {
        let files = urls.filter(FileImporter.importable).compactMap { copied ? $0 : ImportFiles.copy($0) }
        guard !files.isEmpty else {
            if !urls.isEmpty { importProblem = L("Only recordings or videos with sound can be imported") }
            return
        }
        Task {
            let ids = await importer.add(files)
            debugLog("import: added \(ids.count) files")
            ImportBackground.begin(files[0].deletingPathExtension().lastPathComponent)
        }
    }

    /// A file shared to the app ( Dragonfly ): it arrives in the app's Inbox, already a copy.
    func openedFile(_ url: URL) -> Bool {
        guard url.isFileURL else { return false }
        importFiles([url])
        try? FileManager.default.removeItem(at: url)
        return true
    }
}

/// The import button's two sources.
struct ImportMenu<Label: View>: View {
    @EnvironmentObject var model: AppModel
    @State private var files = false
    @State private var photo: PhotosPickerItem?
    @State private var photos = false
    @ViewBuilder var label: Label

    var body: some View {
        Menu {
            Button { files = true } label: { SwiftUI.Label("Import from Files", systemImage: "folder") }
            Button { photos = true } label: { SwiftUI.Label("Import Video from Photos", systemImage: "photo.on.rectangle") }
        } label: { label }
        .accessibilityLabel(Text("Import a Recording or Video"))
        .fileImporter(isPresented: $files, allowedContentTypes: [.audio, .movie, .audiovisualContent], allowsMultipleSelection: true) { result in
            if case .success(let urls) = result { model.importFiles(urls) }
        }
        .photosPicker(isPresented: $photos, selection: $photo, matching: .videos)
        .onChange(of: photo) {
            guard let item = photo else { return }
            photo = nil
            Task {
                do {
                    if let movie = try await item.loadTransferable(type: PickedMovie.self) { model.importFiles([movie.url], copied: true) }
                } catch {
                    debugLog("import: Photos video failed: \(error)")
                    model.importProblem = L("This video can't be read")
                }
            }
        }
    }
}

/// , at the top of the records while files are turning into records: the file, how far
/// it has got, and .
struct ImportCard: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var importer: FileImporter

    var body: some View {
        if let job = importer.current {
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel(text: L("Importing"))
                Card {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 10) {
                            Image(systemName: job.url.pathExtension.lowercased().isVideo ? "film" : "waveform")
                                .font(.system(size: 18)).foregroundStyle(Ink.ink).frame(width: 24)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(verbatim: job.url.lastPathComponent).font(.body.weight(.semibold)).foregroundStyle(Ink.ink).lineLimit(1)
                                Text(phase).font(.footnote).foregroundStyle(Ink.secondary).lineLimit(1).monospacedDigit()
                            }
                            Spacer(minLength: 8)
                            Button { importer.cancel(job.id) } label: {
                                Text("Stop").font(.subheadline).foregroundStyle(Ink.ink)
                                    .padding(.horizontal, 12).frame(minHeight: 32)
                                    .background(Ink.ground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .frame(minHeight: 44)
                        }
                        ProgressView(value: importer.progress).tint(Ink.ink)
                        Text(importer.queue.isEmpty ? L("Keeps going in other apps") : L("\(importer.queue.count) more files waiting"))
                            .font(.footnote).foregroundStyle(Ink.tertiary)
                    }
                    .padding(16)
                }
            }
        }
    }

    private var phase: String {
        switch importer.phase {
        case .preparing: L("Reading the file…")
        case .detecting: L("Working out the language…")
        case .downloading(let name): L("Downloading the \(name) speech model…")
        case .transcribing: L("Transcribed to \(TranscriptExport.clock(importer.heard)) of \(TranscriptExport.clock(importer.duration))")
        case .translating:
            model.translationDown ? L("Can't reach translation · \(importer.untranslated) lines wait for the connection") : L("\(importer.untranslated) lines still translating")
        }
    }
}

private extension String {
    var isVideo: Bool { UTType(filenameExtension: self)?.conforms(to: .movie) ?? false }
}

extension AppModel {
    /// Re-transcribe: a record that stopped halfway (the system took the background time back, or ),
    /// or one heard badly, transcribed again from its file or recording; the old transcript is backed up.
    func retranscribe(_ id: String, lang: Lang? = nil) {
        importer.retry(id, lang: lang)
        guard importer.current?.id == id || importer.queue.contains(where: { $0.id == id }) else { return }
        ImportBackground.begin(store.session(id)?.displayTitle ?? "")
    }

    /// Whether Re-transcribe has something to hear: the imported file's copy, or the meeting's recording.
    func canRetranscribe(_ s: Session) -> Bool {
        if let path = s.sourcePath, FileManager.default.fileExists(atPath: path) { return true }
        return [store.systemAudioURL(s.id), store.micAudioURL(s.id), store.roomAudioURL(s.id)]
            .contains { FileManager.default.fileExists(atPath: $0.path) }
    }
}

/// Re-transcribe by language, for a record's menus: not while it is live or being transcribed.
struct RetranscribeMenu: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var importer: FileImporter
    let session: Session

    var body: some View {
        if session.id != model.store.liveID, importer.status(of: session) == nil || importer.status(of: session) == .unfinished,
           model.canRetranscribe(session) {
            Menu {
                ForEach(sourceLanguages, id: \.locale) { lang in
                    Button(lang.name) { model.retranscribe(session.id, lang: lang) }
                }
            } label: { Label("Transcribe Again", systemImage: "waveform.badge.magnifyingglass") }
        }
    }
}

/// Under an imported record's title, as on the Mac: queued, how far transcribing got, or that it
/// stopped, with Re-transcribe.
struct ImportStatusStrip: View {
    @EnvironmentObject var model: AppModel
    @ObservedObject var importer: FileImporter
    let session: Session

    var body: some View {
        if let status = importer.status(of: session) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    Text(title(status)).font(.subheadline).foregroundStyle(Ink.ink)
                    Spacer(minLength: 8)
                    if status == .running, importer.phase == .transcribing || importer.phase == .translating {
                        Text(verbatim: "\(Int(importer.progress * 100))%").font(.subheadline.monospacedDigit()).foregroundStyle(Ink.secondary)
                    } else if status == .unfinished, model.canRetranscribe(session) {
                        Button { model.retranscribe(session.id) } label: {
                            Text("Transcribe Again").font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                .padding(.horizontal, 14).frame(minHeight: 32)
                                .background(Ink.ink, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                    }
                }
                if status == .running {
                    ProgressView(value: importer.phase == .transcribing || importer.phase == .translating ? importer.progress : 0).tint(Ink.ink)
                }
            }
            .padding(.horizontal, 14).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Ink.ground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func title(_ status: FileImporter.Status) -> String {
        switch status {
        case .queued(let ahead): ahead > 0 ? L("Queued, \(ahead) files ahead") : L("Queued")
        case .unfinished: model.canRetranscribe(session) ? L("Unfinished") : L("Unfinished; the original file has moved")
        case .running:
            switch importer.phase {
            case .preparing: L("Reading the file…")
            case .detecting: L("Working out the language…")
            case .downloading(let name): L("Downloading the \(name) speech model…")
            case .transcribing: L("Transcribed to \(TranscriptExport.clock(importer.heard)) of \(TranscriptExport.clock(importer.duration))")
            case .translating: L("\(importer.untranslated) lines still translating")
            }
        }
    }
}

/// The list row's word for a record still being worked on, as on the Mac.
struct ImportRowTag: View {
    @ObservedObject var importer: FileImporter
    let session: Session

    var body: some View {
        if let status = importer.status(of: session) {
            Text(tag(status)).font(.footnote.weight(.semibold))
                .foregroundStyle(status == .unfinished ? Ink.accentText : Ink.secondary).lineLimit(1)
        }
    }

    private func tag(_ status: FileImporter.Status) -> String {
        switch status {
        case .queued: L("Queued")
        case .unfinished: L("Unfinished")
        case .running:
            switch importer.phase {
            case .transcribing: L("\(Int(importer.progress * 100))%")
            case .translating: L("Translating")
            default: L("Preparing")
            }
        }
    }
}
