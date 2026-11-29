import AppKit
import SwiftUI

/// Settings › › : run one sentence through the real chain, play back what the room
/// received, show where it broke and how long each stage took.
struct SpeakTestView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var tester: SpeakTester
    let close: () -> Void
    @State private var holding = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header
            switch tester.phase {
            case .idle: intro
            case .done: if let r = tester.result { resultView(r) }
            default: progress
            }
            footer
        }
        .padding(24)
        .frame(width: 560, alignment: .leading)
        .foregroundStyle(Palette.ink)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            if let r = tester.result, tester.phase == .done {
                Circle().fill(r.passed ? Palette.ok : Palette.accent).frame(width: 10, height: 10).padding(.top, 8)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 18, weight: .bold))
                Text(subtitle).font(.system(size: 12)).foregroundStyle(Palette.secondary)
            }
        }
    }

    private var title: String {
        guard tester.phase == .done, let r = tester.result else { return L("Try it") }
        if r.passed { return L("They can hear it, and understand it") }
        if r.broken == .room { return L("They can't hear it") }
        if r.broken != nil { return L("This sentence wasn't sent") }
        return L("They can hear it, but may not catch it")
    }

    private var subtitle: String {
        if tester.phase == .done, let r = tester.result {
            return r.problem ?? L("Below is exactly what their side received")
        }
        return L("Runs the real chain, records what they'll hear, and plays it back to you")
    }

    // MARK: Before

    private var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            Segments(options: [("voice", L("I'll say it")), ("sample", L("Use a sample"))], value: tester.mode.rawValue) {
                tester.mode = SpeakTester.Mode(rawValue: $0) ?? .voice
            }
            Text(tester.mode == .voice ? (!talkKeyWorks ? L("After Start, hold the button, say a sentence, then let go")
                 : model.settings.talkKey.isRightOption ? L("After Start, hold the button or the right ⌥, say a sentence, then let go")
                 : L("After Start, hold the button or the talk shortcut, say a sentence, then let go"))
                 : L("The Mac reads a \(model.settings.speakFromLang.name) sentence: “\(SpeakTester.sampleSentence(for: model.settings.speakFromLang.code))”"))
                .font(.system(size: 12)).foregroundStyle(Palette.tertiary).fixedSize(horizontal: false, vertical: true)
            Text("The test really goes into the virtual microphone: in a meeting, they'll hear it too.")
                .font(.system(size: 12)).foregroundStyle(Palette.tertiary)
        }
    }

    // MARK: Running

    private var progress: some View {
        VStack(alignment: .leading, spacing: 12) {
            if tester.phase == .ready || tester.phase == .talking { talkButton }
            stageList(result: nil)
        }
    }

    private var talkButton: some View {
        let talking = tester.phase == .talking
        return HStack(spacing: 12) {
            HStack(spacing: 8) {
                if talking { LiveDot() } else { Image(systemName: "mic.fill").font(.system(size: 13)) }
                Text(talking ? L("Let go to send") : L("Hold to talk")).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(talking ? Palette.accentInk : Color.white)
            .padding(.horizontal, 18).frame(height: 40)
            .background(RoundedRectangle(cornerRadius: 10).fill(talking ? Palette.accentPale : Palette.ink))
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in if !holding { holding = true; tester.beginTalking() } }
                .onEnded { _ in holding = false; tester.endTalking() })
            .accessibilityAddTraits(.isButton)
            .accessibilityLabel(L("Hold to talk"))
            if talkKeyWorks {
                Text(model.settings.talkKey.isRightOption ? L("or hold the right ⌥") : L("or hold the talk shortcut"))
                    .font(.system(size: 12)).foregroundStyle(Palette.tertiary)
            }
        }
    }

    private struct StageRow: Identifiable {
        let id: SpeakTestResult.Stage
        let name: String
        let detail: String
        let time: Double?
        let state: Int // 0 waiting, 1 running, 2 done, 3 broken
        var playable: URL?
    }

    private func stages(_ r: SpeakTestResult?) -> [StageRow] {
        let reached = tester.reached
        let running = tester.phase != .done
        func state(_ s: SpeakTestResult.Stage) -> Int {
            if let r {
                if r.broken == s { return 3 }
                if let b = r.broken, b.rawValue < s.rawValue { return 0 }
                return 2
            }
            guard tester.phase == .working || tester.phase == .scoring else { return s == .mic && tester.phase == .talking ? 1 : 0 }
            let at = reached?.rawValue ?? -1
            if s.rawValue <= at { return 2 }
            return s.rawValue == at + 1 && running ? 1 : 0
        }
        return [
            StageRow(id: .mic, name: L("Your words"),
                     detail: r.map { $0.sample ? L("Sample sentence") : $0.micPeakDB.map { L("Microphone peak \(Int($0)) dB") } ?? "" } ?? "",
                     time: nil, state: state(.mic), playable: r?.micURL),
            StageRow(id: .recognize, name: L("Recognize"),
                     detail: r.map { $0.source } ?? (Recognition.cloudOnly ? L("Cloud transcription") : L("Final transcript on this Mac")), time: r?.recognize, state: state(.recognize)),
            StageRow(id: .translate, name: L("Translation"),
                     detail: r.map { $0.translation ?? L("No translation") } ?? "", time: r?.translate, state: state(.translate)),
            StageRow(id: .voice, name: L("Voice"), detail: r.map { voiceName($0) } ?? "", time: r?.synth, state: state(.voice)),
            StageRow(id: .room, name: L("Virtual microphone"),
                     detail: r.map { $0.broken == .room ? L("Only silence recorded") : L("Recorded \(String(format: "%.1f", $0.heardSeconds)) s of audio") }
                        ?? (tester.phase == .scoring ? L("Transcribing what they received…") : L("Recording their side at the same time")),
                     time: r?.arrive.map { max(0, $0) }, state: tester.phase == .scoring && r == nil ? 1 : state(.room), playable: r?.heardURL),
        ]
    }

    private func voiceName(_ r: SpeakTestResult) -> String {
        // "gemini" / "zenmux", or "system (zenmux failed)" when the stream fell back to the Mac's voice.
        let who = r.voice.contains("(") ? String(r.voice.drop { $0 != "(" }.dropFirst().prefix { $0 != " " }) : r.voice
        let cloud = AIProvider.named(who).name
        let v = r.voice.contains("failed") ? L("On-device (\(cloud) failed)") : r.voice.hasPrefix("system") ? L("Mac voice") : cloud
        return "\(v) → \(r.outputName)"
    }

    private func stageList(result r: SpeakTestResult?) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(stages(r).enumerated()), id: \.element.id) { i, s in
                HStack(spacing: 12) {
                    ZStack {
                        Circle().fill(s.state == 3 ? Palette.accent : s.state == 2 ? Palette.ink : s.state == 1 ? Palette.accentPale : Palette.fill)
                        switch s.state {
                        case 3: Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        case 2: Image(systemName: "checkmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                        case 1: ProgressView().controlSize(.mini)
                        default: Text("\(i + 1)").font(.system(size: 10, weight: .bold)).foregroundStyle(Palette.tertiary)
                        }
                    }
                    .frame(width: 20, height: 20)
                    Text(s.name).font(.system(size: 13, weight: s.state == 0 ? .regular : .semibold))
                        .foregroundStyle(s.state == 3 ? Palette.accentInk : s.state == 0 ? Palette.tertiary : Palette.ink)
                        .lineLimit(1).fixedSize().frame(minWidth: 92, alignment: .leading)
                    Text(s.detail).font(.system(size: 12)).foregroundStyle(s.state == 3 ? Palette.accentInk : Palette.secondary)
                        .lineLimit(1).truncationMode(.tail).frame(maxWidth: .infinity, alignment: .leading)
                    if let url = s.playable, s.id == .mic {
                        Button(tester.playing == url ? L("Stop") : L("Play")) { tester.play(url) }
                            .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                    }
                    if let t = s.time {
                        Text(seconds(t)).font(.system(size: 12, weight: .semibold).monospacedDigit())
                    }
                }
                .padding(.vertical, 9)
                if i < 4 { Divider() }
            }
        }
        .padding(.horizontal, 14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
    }

    // MARK: Result

    @ViewBuilder
    private func resultView(_ r: SpeakTestResult) -> some View {
        if r.broken == nil {
            VStack(alignment: .leading, spacing: 12) {
                heardCard(r)
                checks(r)
                latency(r)
            }
        } else {
            VStack(alignment: .leading, spacing: 12) {
                stageList(result: r)
                fix(r)
            }
        }
    }

    private func heardCard(_ r: SpeakTestResult) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Button { tester.play(r.heardURL) } label: {
                    ZStack {
                        Circle().fill(Palette.accent)
                        Image(systemName: tester.playing == r.heardURL ? "stop.fill" : "play.fill")
                            .font(.system(size: 13)).foregroundStyle(.white)
                    }
                    .frame(width: 40, height: 40)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L("Play what they heard"))
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hear what they heard").font(.system(size: 13, weight: .semibold))
                    Text("Recorded as-is from the virtual mic · \(String(format: "%.1f", r.heardSeconds)) s")
                        .font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                }
                Spacer()
                if let url = r.micURL {
                    Button(tester.playing == url ? L("Stop") : L("Play my original")) { tester.play(url) }
                        .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                }
            }
            HStack(alignment: .center, spacing: 2) {
                ForEach(Array(r.bars.enumerated()), id: \.offset) { _, v in
                    Capsule().fill(Palette.accent.opacity(0.75)).frame(maxWidth: .infinity).frame(height: max(3, 30 * CGFloat(v)))
                }
            }
            .frame(height: 30)
            .accessibilityHidden(true)
            Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 6) {
                textRow(L("You say"), r.source)
                textRow(L("Translation sent"), r.translation ?? "")
                textRow(L("Transcribed on their side"), r.heard.isEmpty ? L("(nothing transcribed)") : r.heard)
                if case .back(let back) = r.meaning { textRow(L("Translated back"), back) }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
    }

    private func textRow(_ label: String, _ text: String) -> some View {
        GridRow {
            Text(label).font(.system(size: 12)).foregroundStyle(Palette.secondary).gridColumnAlignment(.leading)
            Text(text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        }
    }

    private func checks(_ r: SpeakTestResult) -> some View {
        HStack(spacing: 8) {
            tile(L("Audible"), r.clipped > 200 ? L("Clipping") : L("Level OK"), ok: r.clipped <= 200,
                 detail: "\(Int(r.heardPeakDB.rounded())) dB")
            tile(L("Clear"), r.intelligibility.map { L("\(Int(($0 * 100).rounded()))% of words match") } ?? L("Not checked"),
                 ok: (r.intelligibility ?? 1) >= 0.6, detail: Recognition.cloudOnly ? L("Re-transcribed") : L("Re-transcribed here"))
            switch r.meaning {
            case .score(let s, _): tile(L("Meaning"), s >= 60 ? L("Match \(s)") : L("Off \(s)"), ok: s >= 60, detail: L("Checked by AI"))
            case .back: tile(L("Meaning"), L("See above"), ok: true, detail: L("Translated back into your language"))
            case .unchecked: tile(L("Meaning"), L("Not checked"), ok: true, detail: L("Needs AI key"))
            }
        }
    }

    private func tile(_ title: String, _ value: String, ok: Bool, detail: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.system(size: 11)).foregroundStyle(Palette.secondary)
            HStack(spacing: 4) {
                Image(systemName: ok ? "checkmark" : "exclamationmark.triangle.fill").font(.system(size: 11, weight: .bold))
                    .foregroundStyle(ok ? Palette.ok : Palette.accent)
                Text(value).font(.system(size: 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
            }
            Text(detail).font(.system(size: 11)).foregroundStyle(Palette.tertiary).lineLimit(1)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
    }

    private func latency(_ r: SpeakTestResult) -> some View {
        let parts: [(String, Double, Color)] = [
            (L("Recognize"), r.recognize ?? 0, Palette.ink),
            (L("Translation"), r.translate ?? 0, Palette.secondary),
            (L("First audio"), r.synth ?? 0, Palette.accent),
            (L("Into the virtual mic"), max(0, r.arrive ?? 0), Palette.placeholder),
        ].filter { $0.1 > 0.005 }
        let total = max(0.01, parts.reduce(0) { $0 + $1.1 })
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("After release").font(.system(size: 13, weight: .semibold))
                Text(r.firstHeard.map(seconds) ?? "-").font(.system(size: 22, weight: .bold).monospacedDigit())
                Text("until they hear the first word").font(.system(size: 13)).foregroundStyle(Palette.secondary)
            }
            GeometryReader { geo in
                HStack(spacing: 2) {
                    ForEach(parts, id: \.0) { p in
                        Rectangle().fill(p.2).frame(width: max(2, (geo.size.width - 6) * p.1 / total))
                    }
                }
            }
            .frame(height: 10).clipShape(Capsule())
            HStack(spacing: 14) {
                ForEach(parts, id: \.0) { p in
                    HStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 2).fill(p.2).frame(width: 8, height: 8)
                        Text("\(p.0) \(seconds(p.1))").font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.secondary)
                    }
                }
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
    }

    @ViewBuilder
    private func fix(_ r: SpeakTestResult) -> some View {
        if r.broken == .room {
            HStack(spacing: 10) {
                if !r.outputIsVirtualMic {
                    SoftButton(L("Switch back to the virtual mic and retry"), dark: true) {
                        model.settings.speakOutput = ""
                        model.speak.resetOutput()
                        tester.start(tester.mode)
                    }
                } else if AudioDevices.virtualMic != nil {
                    SoftButton(L("Load it"), dark: true) { model.installer.reload() }
                }
                // Tells "the voice itself is broken" from "it never reached the room".
                if let text = r.translation, let id = model.voiceID(for: r.to) {
                    SoftButton(model.previewing == id ? L("Playing…") : L("Play the translation on my speakers")) {
                        model.previewVoice(id, language: r.to, text: text)
                    }
                    .disabled(model.previewing != nil)
                }
            }
        } else if r.broken == .voice {
            SoftButton(L("Choose another voice"), dark: true) {
                model.voicePickerOpen = true
                close()
            }
        } else if r.broken == .translate && !model.ai.usable {
            Text("Without an AI key, Google Translate is used and requires Google access.").font(.system(size: 12)).foregroundStyle(Palette.tertiary)
        }
    }

    // MARK: Footer

    private var footer: some View {
        HStack(spacing: 10) {
            switch tester.phase {
            case .idle:
                SoftButton(L("Cancel")) { close() }
                Spacer()
                SoftButton(L("Start"), dark: true) { tester.start(tester.mode) }
            case .done:
                SoftButton(L("Try again")) { tester.start(tester.mode) }
                Button(copied ? L("Copied") : L("Copy report")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(tester.result?.report ?? "", forType: .string)
                    copied = true
                }
                .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                Spacer()
                SoftButton(L("Done"), dark: true) { close() }
            default:
                Spacer()
                SoftButton(L("Cancel")) { tester.cancel(); close() }
            }
        }
    }

    /// The talk key only listens while speak-back is on (and, for the right ⌥, with Input Monitoring).
    private var talkKeyWorks: Bool { model.settings.speakEnabled && !model.talkNeedsPermission }

    private func seconds(_ v: Double) -> String { L("\(String(format: "%.1f", v)) s") }
}
