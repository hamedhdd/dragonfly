import AVFoundation
import SwiftUI

/// Settings › Interpreting, third step "They hear": the voice for the room's current language as one chip,
/// opening into a list (any language, cloud voices and the Mac's voices). Each language remembers its
/// own choice (`speakVoices`).
struct VoiceSection: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var ai: AIClient

    @State private var tab: String?

    private var roomKey: String { VoiceCatalog.key(for: model.speak.targetCode) }
    private var current: String { tab ?? roomKey }
    private var language: String { current == "zh" ? "zh-CN" : current }
    private var chosen: String? { model.voiceID(for: language) }
    private var roomLanguage: String { roomKey == "zh" ? "zh-CN" : roomKey }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text(L("Voice")).font(.system(size: 13)).foregroundStyle(Palette.ink)
                Spacer(minLength: 8)
                chip
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(minHeight: 46)
            if !ai.usable { keyNudge }
            if model.voicePickerOpen { picker.padding(.horizontal, 16).padding(.bottom, 14) }
        }
    }

    // MARK: Chip

    private var roomOption: VoiceOption? {
        let id = model.voiceID(for: roomLanguage)
        return VoiceCatalog.options(for: roomLanguage).first { $0.id == id }
    }

    private var chip: some View {
        let v = roomOption
        return HStack(spacing: 8) {
            playButton(v?.id ?? "", highlighted: true, enabled: v != nil) {
                if let v { model.previewVoice(v.id, language: roomLanguage) }
            }
            Button { withAnimation(.easeOut(duration: 0.15)) { model.voicePickerOpen.toggle(); tab = nil } } label: {
                HStack(spacing: 6) {
                    Text(v?.name ?? L("System voice")).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                        .lineLimit(1)
                    if let v { Text(summary(v)).font(.system(size: 11)).foregroundStyle(Palette.secondary).lineLimit(1) }
                    Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).foregroundStyle(Palette.tertiary)
                        .rotationEffect(.degrees(model.voicePickerOpen ? 180 : 0))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Choose the voice they hear"))
        }
        .padding(.leading, 4).padding(.trailing, 10).frame(height: 36)
        .background(Capsule().fill(Color.white))
        .overlay(Capsule().stroke(model.voicePickerOpen ? Palette.accent : Palette.line, lineWidth: 1))
        .fixedSize()
    }

    /// "Female · Gemini" / "Male · On-device": who it is and where it comes from.
    private func summary(_ v: VoiceOption) -> String {
        switch v.kind {
        case .cloud: return v.tags.joined(separator: " · ")
        case .system: return [v.tags.first, L("On-device")].compactMap { $0 }.joined(separator: " · ")
        }
    }

    private var keyNudge: some View {
        HStack(spacing: 10) {
            Text(L("Add an AI Service key for a more natural voice"))
                .font(.system(size: 12)).foregroundStyle(Palette.secondary)
            Spacer(minLength: 6)
            Button(L("Add Key")) { model.settingsSection = .ai }.buttonStyle(.plain)
                .font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.ink)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.raised))
        .padding(.horizontal, 16).padding(.bottom, 12)
    }

    // MARK: Picker

    private var picker: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(current == roomKey ? L("Each language remembers its voice") : L("Used when they speak \(title(current))")).font(.system(size: 12))
                    .foregroundStyle(Palette.tertiary)
                Spacer()
                PillMenu(value: title(current) + (current == roomKey ? L(" (now)") : ""),
                         options: VoiceCatalog.languages.map { ($0.key, $0.title + ($0.key == roomKey ? L(" (now)") : "")) }) {
                    tab = $0 == roomKey ? nil : $0
                }
            }
            VStack(spacing: 0) {
                let opts = VoiceCatalog.options(for: language)
                ForEach(Array(opts.enumerated()), id: \.element.id) { i, v in
                    if i > 0 { Divider() }
                    row(v)
                }
            }
            .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
            .clipShape(RoundedRectangle(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(Palette.line, lineWidth: 1))
            Text(footnote).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
        }
        .padding(.leading, 34)
    }

    private func title(_ key: String) -> String {
        VoiceCatalog.languages.first { $0.key == key }?.title ?? targetName(key)
    }

    private func row(_ v: VoiceOption) -> some View {
        let selected = chosen == v.id
        let usable = !v.needsKey || ai.speaks
        return Button { if usable { model.setVoice(v.id, for: language) } } label: {
            HStack(spacing: 10) {
                playButton(v.id, highlighted: selected, enabled: usable) { model.previewVoice(v.id, language: language) }
                Text(v.name).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(1)
                    .frame(width: 88, alignment: .leading)
                Text(usable ? v.tags.prefix(2).joined(separator: " · ") : L("Needs key"))
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary).lineLimit(1)
                Spacer(minLength: 6)
                Text(v.needsKey ? L("~1 s slower") : L("Fastest")).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                Radio(on: selected)
            }
            .padding(.horizontal, 10).padding(.vertical, 7)
            .background(selected ? Palette.accentWash : Color.clear)
            .opacity(usable ? 1 : 0.5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func playButton(_ id: String, highlighted: Bool, enabled: Bool, action: @escaping () -> Void) -> some View {
        let playing = model.previewing == id
        return Button(action: action) {
            ZStack {
                Circle().fill(highlighted ? Palette.accent : Palette.fill)
                if playing {
                    Spinner(size: 11, track: highlighted ? Color.white.opacity(0.4) : Palette.accentPale)
                } else {
                    Image(systemName: "play.fill").font(.system(size: 9))
                        .foregroundStyle(highlighted ? Color.white : Palette.ink)
                }
            }
            .frame(width: 28, height: 28)
        }
        .buttonStyle(.plain)
        .disabled(!enabled || playing)
        .help(L("Preview"))
        .accessibilityLabel(L("Preview"))
    }

    private var footnote: String {
        ai.speaks ? L("Falls back to on-device voice if \(ai.provider.name) is unavailable")
            : L("This service has no voice; using on-device voice")
    }
}

/// A radio dot for list rows.
struct Radio: View {
    let on: Bool
    var body: some View {
        ZStack {
            Circle().stroke(on ? Palette.accent : Palette.placeholder, lineWidth: 1.5)
            if on { Circle().fill(Palette.accent).frame(width: 8, height: 8) }
        }
        .frame(width: 16, height: 16)
    }
}
