import AppKit

/// The menus in the top-left of the screen. They show while the main, settings or onboarding
/// window is in front (the app is a regular app then; the notes window never activates it).
/// The Edit menu also makes ⌘C / ⌘V / ⌘A work in text fields.
@MainActor
final class AppMenu: NSObject, NSMenuItemValidation {
    private weak var model: AppModel?
    var showMainWindow: () -> Void = {}
    var showOnboarding: () -> Void = {}

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    func install() {
        let name = appDisplayName
        let main = NSMenu()

        let app = NSMenu(title: name)
        app.addItem(item(L("About \(name)"), #selector(about)))
        app.addItem(item(L("Check for Updates…"), #selector(checkUpdates)))
        app.addItem(.separator())
        app.addItem(item(L("Settings…"), #selector(openSettings), ","))
        app.addItem(item(L("AI Service…"), #selector(openAI)))
        app.addItem(.separator())
        app.addItem(item(L("Hide \(name)"), #selector(NSApplication.hide(_:)), "h", target: NSApp))
        app.addItem(item(L("Hide Others"), #selector(NSApplication.hideOtherApplications(_:)), "h", [.command, .option], target: NSApp))
        app.addItem(item(L("Show All"), #selector(NSApplication.unhideAllApplications(_:)), target: NSApp))
        app.addItem(.separator())
        app.addItem(item(L("Quit \(name)"), #selector(NSApplication.terminate(_:)), "q", target: NSApp))
        add(app, to: main)

        let file = NSMenu(title: L("File"))
        file.addItem(item(L("Import Recording or Video…"), #selector(importFiles), "o"))
        file.addItem(item(L("Stop Transcribing"), #selector(stopImport)))
        file.addItem(.separator())
        file.addItem(item(L("Meetings"), #selector(openRecords)))
        add(file, to: main)

        let notes = NSMenu(title: L("Notes"))
        notes.addItem(item(L("Stop Recording"), #selector(toggleRecording), "r"))
        notes.addItem(item(L("Update Notes Now"), #selector(updateNotes), "u"))
        notes.addItem(item(L("New Since Collapsed"), #selector(catchUp), "j"))
        notes.addItem(.separator())
        notes.addItem(item(L("Copy Notes"), #selector(copyNotes), "c", [.command, .shift]))
        let export = NSMenu(title: L("Export"))
        export.addItem(item("Markdown…", #selector(exportNotes(_:)), "e", tag: 0))
        export.addItem(item("Word…", #selector(exportNotes(_:)), tag: 1))
        export.addItem(item(L("SRT Subtitles…"), #selector(exportNotes(_:)), tag: 2))
        let exportItem = NSMenuItem(title: L("Export"), action: nil, keyEquivalent: "")
        exportItem.submenu = export
        notes.addItem(exportItem)
        notes.addItem(.separator())
        notes.addItem(item(L("Meetings"), #selector(openRecords), "0"))
        add(notes, to: main)

        let display = NSMenu(title: L("Display"))
        display.addItem(item(L("Live notes"), #selector(setDisplay(_:)), tag: 0))
        display.addItem(item(L("Subtitle bar"), #selector(setDisplay(_:)), tag: 1))
        display.addItem(item(L("None"), #selector(setDisplay(_:)), tag: 2))
        display.addItem(.separator())
        display.addItem(item(L("Card"), #selector(setSize(_:)), "1", tag: 0))
        display.addItem(item(L("Sidebar"), #selector(setSize(_:)), "2", tag: 1))
        display.addItem(item(L("Notes and Transcript Side by Side"), #selector(setSize(_:)), "3", tag: 2))
        display.addItem(.separator())
        display.addItem(item(L("Always on Top"), #selector(toggleOnTop)))
        display.addItem(item(L("Visible When Sharing Screen"), #selector(toggleCapturable)))
        add(display, to: main)

        // Standard actions with no target go down the responder chain (text fields, selectable text).
        let edit = NSMenu(title: L("Edit"))
        edit.addItem(item(L("Undo"), Selector(("undo:")), "z", chain: true))
        edit.addItem(item(L("Redo"), Selector(("redo:")), "z", [.command, .shift], chain: true))
        edit.addItem(.separator())
        edit.addItem(item(L("Cut"), #selector(NSText.cut(_:)), "x", chain: true))
        edit.addItem(item(L("Copy"), #selector(NSText.copy(_:)), "c", chain: true))
        edit.addItem(item(L("Paste"), #selector(NSText.paste(_:)), "v", chain: true))
        edit.addItem(item(L("Select All"), #selector(NSText.selectAll(_:)), "a", chain: true))
        edit.addItem(.separator())
        edit.addItem(item(L("Search Transcript"), #selector(search), "f"))
        add(edit, to: main)

        let window = NSMenu(title: L("Window"))
        window.addItem(item(L("Minimize"), #selector(NSWindow.performMiniaturize(_:)), "m", chain: true))
        window.addItem(item(L("Close"), #selector(NSWindow.performClose(_:)), "w", chain: true))
        window.addItem(.separator())
        window.addItem(item(L("Live notes"), #selector(openNotes)))
        window.addItem(item(L("Meetings"), #selector(openRecords)))
        add(window, to: main)

        let help = NSMenu(title: L("Help"))
        help.addItem(item(L("Getting Started"), #selector(onboarding)))
        help.addItem(.separator())
        help.addItem(item(L("\(name) Website"), #selector(openWebsite)))
        help.addItem(item(L("Report an Issue…"), #selector(reportIssue)))
        add(help, to: main)

        NSApp.mainMenu = main
        NSApp.windowsMenu = window
        NSApp.helpMenu = help
    }

    private func item(_ title: String, _ action: Selector, _ key: String = "",
                      _ mods: NSEvent.ModifierFlags = .command, tag: Int = 0,
                      target: AnyObject? = nil, chain: Bool = false) -> NSMenuItem {
        let i = NSMenuItem(title: title, action: action, keyEquivalent: key)
        i.keyEquivalentModifierMask = mods
        i.tag = tag
        i.target = chain ? nil : (target ?? self)
        return i
    }

    private func add(_ menu: NSMenu, to main: NSMenu) {
        let top = NSMenuItem(title: menu.title, action: nil, keyEquivalent: "")
        top.submenu = menu
        main.addItem(top)
    }

    /// Right-click on the Dock icon: the four things reached for most. Titles follow the meeting
    /// through `validateMenuItem`, as in the menu bar.
    func dockMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(item(L("Stop Recording"), #selector(toggleRecording)))
        m.addItem(item(L("Live notes"), #selector(openNotes)))
        m.addItem(item(L("Meetings"), #selector(openRecords)))
        m.addItem(item(L("Settings…"), #selector(openSettings)))
        return m
    }

    // MARK: State

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        guard let model else { return false }
        let notesWindow = model.notesWindow
        let session = model.store.session(model.store.liveID ?? model.notes.shownID)
        switch item.action {
        case #selector(stopImport):
            return model.importer.busy
        case #selector(toggleRecording):
            item.title = model.running ? L("Stop Recording") : L("Start Recording")
            return true
        case #selector(updateNotes):
            return model.store.liveID != nil && model.ai.hasKey && model.notes.state != .updating
        case #selector(catchUp):
            return notesWindow.isVisible && !model.notes.notes.isEmpty
        case #selector(copyNotes):
            return !model.notes.notes.isEmpty
        case #selector(exportNotes(_:)):
            return session.map { !$0.lines.isEmpty } ?? false
        case #selector(setDisplay(_:)):
            item.state = ["notes", "bar", "none"][item.tag] == model.settings.displayMode ? .on : .off
            return true
        case #selector(setSize(_:)):
            item.state = notesWindow.isVisible && notesWindow.layout == NotesWindowController.Layout.allCases[item.tag] ? .on : .off
            return true
        case #selector(toggleOnTop):
            item.state = notesWindow.onTop ? .on : .off
            return true
        case #selector(toggleCapturable):
            item.state = model.settings.notesCapturable ? .on : .off
            return true
        case #selector(search):
            return notesWindow.isVisible
        case #selector(checkUpdates):
            // Becomes the update itself once one is found; greyed while downloading.
            if let u = model.updates.update {
                item.title = L("Install \(u.version) and Reopen")
                return model.updates.progress == nil
            }
            item.title = L("Check for Updates…")
            return model.updates.check != .checking
        default:
            return true
        }
    }

    // MARK: Actions

    @objc private func about() { AboutPanel.show() }

    @objc private func checkUpdates() {
        guard let model else { return }
        if model.updates.update != nil { model.updates.install(model: model); return }
        // The answer shows on the panel's version line, as for a check made there (no alert).
        model.updates.checkNow()
        model.openPanel?()
    }

    @objc private func openWebsite() { NSWorkspace.shared.open(AboutPanel.website) }
    @objc private func reportIssue() { NSWorkspace.shared.open(AboutPanel.issues) }

    @objc private func openSettings() { model?.openSettings() }
    @objc private func openAI() { model?.openSettings(.ai) }
    @objc private func openRecords() { showMainWindow() }
    @objc private func onboarding() { showOnboarding() }
    @objc private func importFiles() { model?.chooseImportFiles() }
    @objc private func stopImport() { model?.importer.cancelAll() }
    @objc private func openNotes() { model?.openNotesWindow() }

    @objc private func toggleRecording() {
        guard let model else { return }
        model.setRunning(!model.running)
    }

    @objc private func updateNotes() { model?.notes.updateNow() }

    @objc private func catchUp() { model?.notesWindow.send(.catchUp) }

    @objc private func copyNotes() {
        guard let model else { return }
        RichCopy.notes(model.notes.notes, title: model.notes.notes.title)
    }

    @objc private func exportNotes(_ sender: NSMenuItem) {
        guard let model, let s = model.store.session(model.store.liveID ?? model.notes.shownID) else { return }
        model.export(s, kind: ["md", "word", "srt"][sender.tag])
    }

    @objc private func setDisplay(_ sender: NSMenuItem) { model?.setDisplayMode(["notes", "bar", "none"][sender.tag]) }

    @objc private func setSize(_ sender: NSMenuItem) {
        guard let model else { return }
        model.openNotesWindow()
        model.notesWindow.send(.layout(NotesWindowController.Layout.allCases[sender.tag]))
    }

    @objc private func toggleOnTop() {
        guard let w = model?.notesWindow else { return }
        w.onTop.toggle()
    }

    @objc private func toggleCapturable() {
        guard let model else { return }
        model.setNotesCapturable(!model.settings.notesCapturable)
    }

    @objc private func search() { model?.notesWindow.send(.search) }
}
