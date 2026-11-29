import AppKit
import SwiftUI

/// The local people library: voices remembered by voiceprint, plus what the user knows about the
/// person. Voiceprints are biometric data: every row can be
/// removed here, and nothing is uploaded.
struct SpeakerLibraryView: View {
    @ObservedObject var model: AppModel
    @State private var editing: UUID?
    @State private var draft = ""
    @State private var detail: SpeakerProfile?
    @Environment(\.dismiss) private var dismiss

    private var profiles: [SpeakerProfile] { model.speakerProfiles }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("People")).font(.system(size: 20, weight: .bold)).foregroundStyle(Palette.ink)
                    Text(L("Voiceprints stay only on this Mac. Add notes or delete them here."))
                        .font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                }
                Spacer()
                Button(L("Done")) { dismiss() }.buttonStyle(.plain)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.accentInk)
            }

            if profiles.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "person.2.badge.key").font(.system(size: 26)).foregroundStyle(Palette.tertiary)
                    Text(L("No voices saved yet")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(L("In a meeting, open a speaker and choose Remember this voice; next time they will be recognized."))
                        .font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                        .multilineTextAlignment(.center)
                }
                .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(profiles) { p in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 12) {
                                    Circle().fill(Palette.accentPale).frame(width: 28, height: 28)
                                        .overlay(Text(String(p.name.prefix(1))).font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(Palette.accentInk))
                                    VStack(alignment: .leading, spacing: 2) {
                                        if editing == p.id {
                                            TextField(L("Name"), text: $draft)
                                                .textFieldStyle(.roundedBorder)
                                                .onSubmit { save(p) }
                                        } else {
                                            Text(p.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                                        }
                                        Text(L("\(p.sampleCount) samples · last seen \(seen(p.lastSeenAt))"))
                                            .font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                                    }
                                    Spacer()
                                    if editing == p.id {
                                        SoftButton(L("Save"), dark: true) { save(p) }
                                        Button(L("Cancel")) { editing = nil }.buttonStyle(.plain)
                                            .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                                    } else {
                                        Button(L("Details")) { detail = p }.buttonStyle(.plain)
                                            .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                                        Button(L("Rename")) { editing = p.id; draft = p.name }.buttonStyle(.plain)
                                            .font(.system(size: 12)).foregroundStyle(Palette.secondary)
                                        Button(L("Delete")) { delete(p) }.buttonStyle(.plain)
                                            .font(.system(size: 12)).foregroundStyle(Palette.accentInk)
                                    }
                                }
                                if let notes = p.notes, !notes.isEmpty {
                                    Text(notes).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                                        .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                                        .padding(.leading, 40)
                                }
                            }
                            .padding(.horizontal, 12).padding(.vertical, 8).frame(minHeight: 54)
                            Divider().padding(.leading, 52)
                        }
                    }
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
                    .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
                }
                HStack {
                    Text(L("\(profiles.count) saved")).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                    Spacer()
                    Button(L("Delete all")) { deleteAll() }.buttonStyle(.plain)
                        .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.accentInk)
                }
            }
        }
        .padding(24)
        .frame(width: 640, height: 520)
        .background(Color(red: 0.965, green: 0.969, blue: 0.976))
        .sheet(item: $detail) { p in SpeakerProfileEditor(model: model, profile: p) }
    }

    private func save(_ p: SpeakerProfile) {
        model.renameSpeakerProfile(id: p.id, to: draft)
        editing = nil
    }

    private func delete(_ p: SpeakerProfile) {
        let a = NSAlert()
        a.messageText = L("Delete the voiceprint for “\(p.name)”?")
        a.informativeText = L("Future meetings won't recognize this person automatically. Existing records stay unchanged.")
        a.addButton(withTitle: L("Delete"))
        a.addButton(withTitle: L("Cancel"))
        if a.runModal() == .alertFirstButtonReturn { model.deleteSpeakerProfile(id: p.id) }
    }

    private func deleteAll() {
        let a = NSAlert()
        a.messageText = L("Delete all voiceprints?")
        a.informativeText = L("All future meetings will stop recognizing people automatically. Existing records stay unchanged.")
        a.addButton(withTitle: L("Delete all"))
        a.addButton(withTitle: L("Cancel"))
        if a.runModal() == .alertFirstButtonReturn { model.deleteAllSpeakerProfiles() }
    }

    private func seen(_ date: Date?) -> String {
        guard let date else { return L("Not seen in a new meeting yet") }
        let f = RelativeDateTimeFormatter()
        f.locale = uiLocale
        f.unitsStyle = .short
        return f.localizedString(for: date, relativeTo: Date())
    }
}

/// Edit the human part of a person's profile; the voiceprint itself stays untouched.
struct SpeakerProfileEditor: View {
    @ObservedObject var model: AppModel
    let profile: SpeakerProfile
    @State private var name: String
    @State private var notes: String
    @Environment(\.dismiss) private var dismiss

    init(model: AppModel, profile: SpeakerProfile) {
        self.model = model
        self.profile = profile
        _name = State(initialValue: profile.name)
        _notes = State(initialValue: profile.notes ?? "")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Person")).font(.system(size: 18, weight: .bold))
            TextField(L("Name"), text: $name).textFieldStyle(.roundedBorder)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Notes (company, role, what to remember)"))
                    .font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.secondary)
                TextEditor(text: $notes)
                    .font(.system(size: 13))
                    .padding(7)
                    .frame(minHeight: 140)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.raised))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.line, lineWidth: 1))
            }
            Spacer()
            HStack {
                Spacer()
                Button(L("Cancel")) { dismiss() }.buttonStyle(.plain)
                SoftButton(L("Save"), dark: true) {
                    let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !clean.isEmpty { model.renameSpeakerProfile(id: profile.id, to: clean) }
                    model.saveSpeakerProfileNotes(id: profile.id, notes: notes)
                    dismiss()
                }
            }
        }
        .padding(20)
        .frame(width: 460, height: 430)
        .background(Color.white)
    }
}
