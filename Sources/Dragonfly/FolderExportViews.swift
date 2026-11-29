import AppKit
import SwiftUI

/// Settings > General › .
struct FolderExportSettings: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var exporter: FolderExporter
    @State private var choosing = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SettingsCard {
                SettingsRow(title: L("Save to folder"), detail: L("Notes and transcript as Markdown; wherever the folder syncs, they go too"),
                            divider: exporter.on) {
                    Toggle("Save to folder", isOn: Binding(get: { exporter.on }, set: { on in
                        if !on { exporter.turnOff() }
                        else if let folder = exporter.folder { exporter.choose(folder) }
                        else { choosing = true }
                    }))
                    .toggleStyle(.switch).labelsHidden().controlSize(.small).tint(Palette.ink)
                }
                if exporter.on, let folder = exporter.folder {
                    if exporter.checking {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text("Checking Dragonfly can write to \(FolderExporter.shortPath(folder))…").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                        }
                        .padding(.horizontal, 16).frame(minHeight: 40)
                        Divider().padding(.leading, 16)
                    } else if let problem = exporter.problem {
                        problemRow(problem, folder).padding(.horizontal, 10).padding(.vertical, 8)
                        Divider().padding(.leading, 16)
                    }
                    SettingsRow(title: L("Location"), detail: FolderExporter.shortPath(folder),
                                divider: !exporter.unwritten.isEmpty,
                                mark: nil) {
                        HStack(spacing: 8) {
                            if FolderExporter.vault(of: folder) != nil { Tag(L("Obsidian vault")) }
                            SoftButton(L("Open")) { NSWorkspace.shared.open(folder) }
                            SoftButton(L("Change…")) { choosing = true }
                        }
                    }
                    let left = exporter.unwritten.count
                    if left > 0 {
                        SettingsRow(title: L("Earlier meetings"), detail: L("\(left) not saved yet"), divider: false) {
                            SoftButton(L("Save them too")) { exporter.writeAll() }
                        }
                    }
                }
            }
            if exporter.on, let name = exporter.index.lastFile, let at = exporter.index.lastAt {
                Text("Last saved \(dateText(at, "MMMdHHmm")) · \(name)")
                    .font(.system(size: 12)).foregroundStyle(Palette.tertiary).lineLimit(1).truncationMode(.middle)
                    .padding(.leading, 4)
            }
        }
        .sheet(isPresented: $choosing) {
            FolderChoice(current: exporter.folder) { url in
                choosing = false
                if let url { exporter.choose(url) }
            }
        }
    }

    @ViewBuilder private func problemRow(_ problem: FolderExporter.Problem, _ folder: URL) -> some View {
        let waiting = exporter.index.pending.count
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                switch problem {
                case .denied:
                    Text("Not allowed to write to \(FolderExporter.shortPath(folder))").font(.system(size: 13, weight: .semibold))
                    Text(waiting > 0 ? L("\(waiting) meetings not saved; they save once allowed") : L("Allow Dragonfly in System Settings, or pick another folder"))
                        .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                case .missing:
                    Text("Can't find \(FolderExporter.shortPath(folder))").font(.system(size: 13, weight: .semibold))
                    Text("Saves once it's back, or pick another folder").font(.system(size: 12)).foregroundStyle(Palette.secondary)
                case .failed(let message):
                    Text("Not saved").font(.system(size: 13, weight: .semibold))
                    Text(message).font(.system(size: 12)).foregroundStyle(Palette.secondary).lineLimit(2)
                }
            }
            .foregroundStyle(Palette.ink)
            Spacer(minLength: 8)
            if problem == .denied { SoftButton(L("Open System Settings"), dark: true) { FolderExporter.openPrivacySettings() } }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 9).fill(problem == .denied ? Palette.accentPale : Palette.ground))
    }
}

/// Where to save: an Obsidian vault first (a new Dragonfly folder in it), then › Dragonfly, or any folder.
struct FolderChoice: View {
    let current: URL?
    let done: (URL?) -> Void
    @State private var pick = 0
    private let options: [(title: String, detail: String?, url: URL?)]

    init(current: URL?, done: @escaping (URL?) -> Void) {
        self.current = current
        self.done = done
        var options: [(String, String?, URL?)] = FolderExportFormat.obsidianVaults.prefix(3).map {
            (L("Obsidian vault “\($0.lastPathComponent)”"), L("A new Dragonfly folder inside it"), $0.appendingPathComponent("Dragonfly", isDirectory: true))
        }
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        options.append((FileManager.default.displayName(atPath: documents.path) + " › Dragonfly", nil, documents.appendingPathComponent("Dragonfly", isDirectory: true)))
        options.append((L("Another folder…"), nil, nil))
        self.options = options
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Where to save").font(.system(size: 15, weight: .bold)).foregroundStyle(Palette.ink)
            VStack(spacing: 8) {
                ForEach(Array(options.enumerated()), id: \.offset) { i, o in
                    Button { pick = i } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: pick == i ? "largecircle.fill.circle" : "circle")
                                .font(.system(size: 13)).foregroundStyle(pick == i ? Palette.ink : Palette.tertiary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(o.title).font(.system(size: 13, weight: pick == i ? .semibold : .regular)).foregroundStyle(Palette.ink)
                                if let d = o.detail { Text(d).font(.system(size: 12)).foregroundStyle(Palette.secondary) }
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 10)
                        .background(RoundedRectangle(cornerRadius: 9).stroke(pick == i ? Palette.ink : Palette.line, lineWidth: pick == i ? 1.5 : 1))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            Text("macOS may ask once whether Dragonfly can use this location").font(.system(size: 12)).foregroundStyle(Palette.tertiary)
            HStack(spacing: 8) {
                Spacer()
                SoftButton(L("Cancel")) { done(nil) }.keyboardShortcut(.cancelAction)
                SoftButton(L("Save here"), dark: true) { confirm() }.keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
        .background(Color.white)
    }

    private func confirm() {
        if let url = options[pick].url { done(url); return }
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = L("Save here")
        panel.message = L("After each meeting, notes and transcript are saved here as Markdown")
        panel.directoryURL = current ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        done(panel.runModal() == .OK ? panel.url : nil)
    }
}

/// The record's line under its title: where its file is, or why it isn't there yet.
struct FolderExportLine: View {
    @ObservedObject var exporter: FolderExporter
    @ObservedObject var model: AppModel
    let session: Session

    var body: some View {
        if exporter.on, let folder = exporter.folder, exporter.ready(session) {
            let short = FolderExporter.shortPath(folder)
            HStack(spacing: 4) {
                if let file = exporter.file(for: session.id), !exporter.isPending(session.id) {
                    Image(systemName: "folder").font(.system(size: 11))
                    Text("Saved to \(short) ·")
                    Button(L("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([file]) }
                        .buttonStyle(.plain).foregroundStyle(Palette.link)
                } else if exporter.isPending(session.id), exporter.problem != nil {
                    Text("Not saved to the folder ·")
                    Button(L("Settings")) { model.openSettings(.records) }
                        .buttonStyle(.plain).foregroundStyle(Palette.link)
                } else if exporter.isPending(session.id) {
                    Image(systemName: "folder").font(.system(size: 11))
                    Text("Saves to \(short) once the notes are ready")
                }
            }
            .font(.system(size: 12)).foregroundStyle(Palette.tertiary).lineLimit(1)
        }
    }
}
