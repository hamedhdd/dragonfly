import AppKit
import AVFoundation
import SwiftUI

// MARK: - Brand mark (Dragonfly logo and menu bar glyph)

/// The logo in its 100-unit design space, y down (kept in sync with Sources/DragonflyIcon).
enum DragonflyLogo {
    static let orange = rgb(0xE8552B)
    static let ink = rgb(0x15171C)
    static let white = CGColor(gray: 1, alpha: 1)

    static func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
    static func gradient(_ stops: [(UInt32, CGFloat)], at locations: [CGFloat]) -> CGGradient {
        CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: stops.map { rgb($0.0, $0.1) } as CFArray,
                   locations: locations)!
    }
    static func circle(_ c: CGContext, _ x: CGFloat, _ y: CGFloat, _ r: CGFloat) {
        c.addEllipse(in: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r))
    }
    static func wings(_ c: CGContext) {
        c.move(to: CGPoint(x: 16, y: 36)); c.addQuadCurve(to: CGPoint(x: 47, y: 34), control: CGPoint(x: 24, y: 15))
        c.move(to: CGPoint(x: 84, y: 36)); c.addQuadCurve(to: CGPoint(x: 53, y: 34), control: CGPoint(x: 76, y: 15))
        c.move(to: CGPoint(x: 22, y: 51)); c.addQuadCurve(to: CGPoint(x: 46, y: 42), control: CGPoint(x: 29, y: 38))
        c.move(to: CGPoint(x: 78, y: 51)); c.addQuadCurve(to: CGPoint(x: 54, y: 42), control: CGPoint(x: 71, y: 38))
    }

    /// The whole icon, clipped to its squircle. `unit` is device pixels per design unit.
    static func drawIcon(_ c: CGContext, unit: CGFloat) {
        c.saveGState()
        c.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100), cornerWidth: 23, cornerHeight: 23, transform: nil))
        c.clip()
        c.drawLinearGradient(gradient([(0x0E1726, 1), (0x1B2B44, 1)], at: [0, 1]),
                             start: .zero, end: CGPoint(x: 100, y: 100), options: [])
        c.setLineCap(.round)
        c.setStrokeColor(rgb(0x38BDF8, 0.95)); c.setLineWidth(5.5); wings(c); c.strokePath()
        c.setStrokeColor(white); c.setLineWidth(5)
        c.move(to: CGPoint(x: 50, y: 24)); c.addLine(to: CGPoint(x: 50, y: 84)); c.strokePath()
        c.setFillColor(white); circle(c, 50, 22, 6); c.fillPath()
        c.restoreGState()
    }

    /// One colour for the menu bar: dragonfly wings and body in a crisp silhouette.
    static func drawTemplate(_ c: CGContext, color: CGColor) {
        c.setLineCap(.round)
        c.setStrokeColor(color); c.setLineWidth(7.5); wings(c); c.strokePath()
        c.setStrokeColor(color); c.setLineWidth(7)
        c.move(to: CGPoint(x: 50, y: 24)); c.addLine(to: CGPoint(x: 50, y: 86)); c.strokePath()
        c.setFillColor(color); circle(c, 50, 22, 7.5); c.fillPath()
    }
}

struct BrandMark: View {
    var size: CGFloat = 36
    var body: some View {
        Image(nsImage: BrandImage.mark)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

enum BrandImage {
    /// The in-app mark: uses the bundled AppIcon artwork when available, falling back to the vector mark.
    static let mark: NSImage = {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let img = NSImage(contentsOf: url) {
            return img
        }
        return NSImage(size: NSSize(width: 100, height: 100), flipped: true) { rect in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            c.scaleBy(x: rect.width / 100, y: rect.height / 100)
            DragonflyLogo.drawIcon(c, unit: abs(c.ctm.a))
            return true
        }
    }()

    /// Menu bar template glyph: the logo in one colour. Paused draws it at 40%.
    /// What the dot on the menu bar glyph says: something to fix (orange, the colour that asks
    /// for a look) wins over a new version (grey, it can wait).
    enum Badge { case none, update, problem }

    static func menuBar(live: Bool, badge: Badge = .none) -> NSImage {
        let img = NSImage(size: NSSize(width: 18, height: 16), flipped: true) { _ in
            guard let c = NSGraphicsContext.current?.cgContext else { return false }
            // Design units 8...92 across and 12...90 down fill the 16 pt height.
            c.translateBy(x: 1, y: 0.4); c.scaleBy(x: 0.19, y: 0.19); c.translateBy(x: -8, y: -12)
            DragonflyLogo.drawTemplate(c, color: CGColor(gray: 0, alpha: live ? 1 : 0.4))
            return true
        }
        img.isTemplate = true
        img.accessibilityDescription = appDisplayName
        return badge == .none ? img : withBadge(img, badge)
    }

    /// The glyph with a dot top right. A coloured dot
    /// can't be part of a template image, so the glyph is filled with the label colour instead.
    /// The dot is cut out of the glyph with a clear ring, so it reads as a badge, not part of the logo.
    private static func withBadge(_ glyph: NSImage, _ badge: Badge) -> NSImage {
        let image = NSImage(size: glyph.size, flipped: false) { rect in
            glyph.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
            NSColor.labelColor.setFill()
            rect.fill(using: .sourceIn)
            let dot = NSRect(x: rect.maxX - 7.5, y: rect.maxY - 7.5, width: 7.5, height: 7.5)
            NSGraphicsContext.current?.compositingOperation = .clear
            NSBezierPath(ovalIn: dot.insetBy(dx: -1.5, dy: -1.5)).fill()
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            (badge == .problem ? NSColor(red: 0xE8 / 255, green: 0x55 / 255, blue: 0x2B / 255, alpha: 1)
                               : NSColor.secondaryLabelColor).setFill()
            NSBezierPath(ovalIn: dot).fill()
            return true
        }
        image.accessibilityDescription = badge == .problem ? L("\(appDisplayName) (needs attention)") : L("\(appDisplayName) (update available)")
        return image
    }
}

// MARK: - Sample clip

/// Plays the bundled sample (`scripts/make-sample.sh`) through a separate `afplay` process,
/// because the app leaves its own audio out of what it listens to.
/// The onboarding card draws the call itself and lights whoever is talking.
@MainActor
final class SamplePlayer: ObservableObject {
    static let duration = 8.8
    /// Who talks when in sample.m4a (0 Emma, 1 George), in seconds; re-measure after regenerating.
    static let turns: [(speaker: Int, start: Double, end: Double)] = [(0, 0.25, 2.34), (1, 2.56, 6.97), (0, 7.17, 8.45)]

    @Published private(set) var playing = false
    /// Played since the card appeared: its subtitles stay up after the clip ends, as the last
    /// translation lands a moment later.
    @Published private(set) var played = false
    @Published private(set) var elapsed = 0.0
    private var audio: Process?
    private var timer: Timer?
    private var started = Date()

    var progress: Double { min(1, elapsed / Self.duration) }
    var speaker: Int? {
        guard playing else { return nil }
        return Self.turns.first { elapsed >= $0.start && elapsed < $0.end }?.speaker
    }

    func play() {
        guard !playing, let audioURL = Bundle.main.url(forResource: "sample", withExtension: "m4a") else { return }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/afplay")
        p.arguments = [audioURL.path]
        try? p.run()
        audio = p
        playing = true
        played = true
        started = Date()
        elapsed = 0
        timer?.invalidate()
        let t = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    private func tick() {
        elapsed = Date().timeIntervalSince(started)
        if elapsed >= Self.duration { stop() }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        if audio?.isRunning == true { audio?.terminate() }
        audio = nil
        playing = false
    }

    /// Back to the untouched card, when the guide leaves the step.
    func reset() {
        stop()
        played = false
        elapsed = 0
    }
}

/// Step 2's card: a two-person call drawn in place of a video. The call sits in the top part and
/// the bottom strip is kept for the subtitles, so they never cover a face; before the first play
/// the play button holds that strip, where the eye should land.
struct SampleCallCard: View {
    @ObservedObject var sample: SamplePlayer
    let liveSource: String
    let liveTranslation: String
    let play: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(verbatim: "LIVE").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Palette.accent))
                Text(verbatim: "Launch sync").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                Spacer()
                if sample.played && !sample.playing {
                    Button(action: play) {
                        Label(L("Replay"), systemImage: "arrow.counterclockwise").font(.system(size: 11))
                            .foregroundStyle(.white.opacity(0.85))
                            .padding(.horizontal, 8).padding(.vertical, 2)
                            .background(RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.12)))
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(height: 18)
            HStack(spacing: 12) {
                tile(0, "Emma", Color(red: 0.36, green: 0.39, blue: 0.47))
                tile(1, "George", Color(red: 0.42, green: 0.36, blue: 0.31))
            }
            .padding(.top, 8)
            Spacer(minLength: 0)
            Group {
                if sample.played { subtitle } else { playButton }
            }
            .frame(height: 58)
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(maxWidth: .infinity)
        .frame(height: 210)
        .background(Color(red: 0.1, green: 0.11, blue: 0.13))
        .overlay(alignment: .topLeading) {
            if sample.playing {
                GeometryReader { g in
                    Rectangle().fill(Palette.accent).frame(width: g.size.width * sample.progress, height: 3)
                }
                .frame(height: 3)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18))
        .animation(.easeOut(duration: 0.15), value: sample.speaker)
    }

    private func tile(_ index: Int, _ name: String, _ avatar: Color) -> some View {
        let speaking = sample.speaker == index
        return ZStack {
            RoundedRectangle(cornerRadius: 12).fill(Color(red: 0.15, green: 0.16, blue: 0.19))
            RoundedRectangle(cornerRadius: 12)
                .strokeBorder(speaking ? Palette.accent : Color(red: 0.18, green: 0.19, blue: 0.22), lineWidth: 2)
            Circle().fill(avatar).frame(width: 42, height: 42)
                .overlay(Text(verbatim: String(name.prefix(1))).font(.system(size: 18, weight: .bold)).foregroundStyle(.white))
            Text(verbatim: name).font(.system(size: 11)).foregroundStyle(.white.opacity(0.9))
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
                .padding(.horizontal, 9).padding(.vertical, 6)
            if speaking {
                HStack(alignment: .bottom, spacing: 2) {
                    ForEach([6.0, 11, 8], id: \.self) { h in
                        RoundedRectangle(cornerRadius: 1.5).fill(Palette.accent).frame(width: 3, height: h)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
                .padding(8)
            }
        }
        .frame(width: 168, height: 88)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: name))
    }

    private var playButton: some View {
        Button(action: play) {
            HStack(spacing: 8) {
                Image(systemName: "play.fill").font(.system(size: 12))
                Text(L("Play sample · 0:09")).font(.system(size: 14, weight: .semibold))
            }
            .foregroundStyle(Palette.ink)
            .padding(.horizontal, 22).frame(height: 44)
            .background(Capsule().fill(Color.white))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private var subtitle: some View {
        VStack(spacing: 3) {
            Text(liveSource.isEmpty ? L("Listening…") : liveSource)
                .font(.system(size: 12)).foregroundStyle(.white.opacity(0.65)).lineLimit(1).truncationMode(.head)
            Text(liveTranslation)
                .font(.system(size: 17, weight: .semibold)).foregroundStyle(.white).lineLimit(1).truncationMode(.head)
        }
        .multilineTextAlignment(.center)
        .padding(.horizontal, 18)
        .frame(maxWidth: 600, maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.03, opacity: 0.92)))
    }
}

// MARK: - Onboarding

struct OnboardingView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var settings: AppSettings
    @ObservedObject var installer: VirtualMicInstaller
    @ObservedObject var sample: SamplePlayer
    private var step: Int {
        get { model.onboardingStep }
        nonmutating set { model.onboardingStep = newValue }
    }
    var onFinish: () -> Void
    /// System audio, sample meeting, AI key, speaking; then a closing page (step 5) outside the count.
    /// The sample comes before the key so people see the subtitles before being sent to sign up anywhere.
    static let steps = 4
    static let done = 5

    private var stepNames: [String] {
        Recognition.cloudOnly
            ? [L("Audio"), L("AI"), L("Try it"), L("Interpreting")]
            : [L("Audio"), L("Try it"), L("AI"), L("Interpreting")]
    }
    private var keyStep: Int { Recognition.cloudOnly ? 2 : 3 }
    private var tryStep: Int { Recognition.cloudOnly ? 3 : 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.top, 34)
            Group {
                switch step {
                case 1: permissions
                case tryStep: tryIt
                case keyStep: OnboardingKeyStep(model: model, ai: model.ai, settings: settings, skipping: $model.onboardingKeySkip)
                case 4: speaking
                default: closing
                }
            }
            .padding(.top, step == Self.done ? 28 : 24)
            Spacer(minLength: 0)
            footer
        }
        .padding(.horizontal, 64)
        .padding(.bottom, 36)
        .frame(width: 860, height: 640)
        .background(Color(red: 0.965, green: 0.969, blue: 0.976))
        .onChange(of: step) { _, _ in sample.reset() }
        // Only the moment it turns on moves on by itself: when it was already on (the guide
        // reopened from Settings), step 1 stays put with a plain Continue.
        .onChange(of: model.listenReady) { was, now in
            guard !was, now, step == 1 else { return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                MainActor.assumeIsolated { if step == 1 { step = 2 } }
            }
        }
    }

    // MARK: Header / footer

    @ViewBuilder private var header: some View {
        if step == Self.done {
            BrandMark(size: 34)
        } else {
            HStack(alignment: .top, spacing: 14) {
                BrandMark(size: 34)
                HStack(alignment: .top, spacing: 6) {
                    ForEach(1...Self.steps, id: \.self) { i in
                        VStack(alignment: .leading, spacing: 7) {
                            Capsule().fill(i <= step ? Palette.ink : Color(white: 0.87)).frame(height: 4)
                            Text(stepNames[i - 1])
                                .font(.system(size: 11, weight: i == step ? .semibold : .regular))
                                .foregroundStyle(i == step ? Palette.ink : Palette.tertiary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(.top, 8)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(L("Step \(step) of \(Self.steps): \(stepNames[step - 1])"))
            }
        }
    }

    @ViewBuilder private var footer: some View {
        HStack(spacing: 16) {
            // In the checklist, "Not now" replaces Back, but only when speaking was turned on right here:
            // someone re-running the guide with it already on shouldn't have it switched off.
            if step > 1 && !(step == 4 && model.onboardingSpeakSetup == .checklist) {
                Button(L("Back")) {
                    model.onboardingKeySkip = false
                    step -= 1
                }
                .buttonStyle(.plain).foregroundStyle(Palette.secondary)
            }
            Spacer()
            switch step {
            case 1 where !model.listenReady:
                Text(L("Continues automatically once on"))
                    .font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.secondary)
                    .padding(.horizontal, 24).frame(height: 44)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color(white: 0.87)))
            case keyStep:
                OnboardingKeyFooter(ai: model.ai, skipping: $model.onboardingKeySkip, next: { step = keyStep + 1 })
            case 4 where !speakSetupShown:
                // The two cards above are the choice; nothing to confirm here.
                EmptyView()
            case 4:
                if model.onboardingSpeakSetup == .checklist {
                    Button(L("Not now")) {
                        model.onboardingSpeakSetup = .ask
                        model.enableSpeaking(false)
                    }
                    .buttonStyle(.plain).foregroundStyle(Palette.secondary)
                }
                primaryButton(L("Done"), arrow: false) { step = Self.done }
            case Self.done:
                primaryButton(L("Get Started"), arrow: false) { onFinish() }
            default:
                primaryButton(L("Continue"), arrow: true) { step += 1 }
            }
        }
        .frame(height: 44)
        .font(.system(size: 13))
    }

    private func primaryButton(_ text: String, arrow: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Text(text)
                if arrow { Image(systemName: "arrow.right") }
            }
            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 28).frame(height: 44)
            .background(RoundedRectangle(cornerRadius: 12).fill(Palette.ink))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.defaultAction)
    }

    private func title(_ text: String, _ sub: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(text).font(.system(size: 26, weight: .bold)).foregroundStyle(Palette.ink)
            Text(sub).font(.system(size: 14)).foregroundStyle(Palette.secondary)
        }
    }

    private func row<Trailing: View>(icon: String, title: String, detail: String,
                                     @ViewBuilder trailing: () -> Trailing) -> some View {
        HStack(spacing: 16) {
            RoundedRectangle(cornerRadius: 12).fill(Palette.ground).frame(width: 44, height: 44)
                .overlay(Image(systemName: icon).font(.system(size: 18)).foregroundStyle(Palette.ink))
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(detail).font(.system(size: 13)).foregroundStyle(Palette.secondary)
            }
            Spacer()
            trailing()
        }
        .padding(.horizontal, 22).padding(.vertical, 20)
    }

    private func done(_ text: String) -> some View {
        Label(text, systemImage: "checkmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
    }

    private func primary(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 16).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10).fill(Palette.ink))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func secondary(_ text: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(text).font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                .padding(.horizontal, 16).frame(height: 36)
                .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(white: 0.84), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func whiteCard<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .background(RoundedRectangle(cornerRadius: 18).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 18).stroke(Palette.line, lineWidth: 1))
    }

    // MARK: Step 1: system audio only (the microphone is asked for in step 4, if at all)

    private var permissions: some View {
        VStack(alignment: .leading, spacing: 24) {
            title(L("Let Dragonfly hear your Mac"), L("Subtitles and notes come from it. Turn it on in System Settings; Dragonfly notices when you're back."))
            whiteCard { VStack(spacing: 0) {
                row(icon: "speaker.wave.2", title: L("Hear this Mac's audio"),
                    detail: model.systemAudioRefused ? L("After turning it on in System Settings, reopen Dragonfly") : L("Sound only, never the screen")) {
                    if model.systemAudioOK {
                        done(L("On"))
                    } else if model.systemAudioRefused {
                        HStack(spacing: 8) {
                            secondary(L("Reopen")) { model.relaunch() }
                            primary(L("Turn On")) { model.requestSystemAudio() }
                        }
                    } else {
                        primary(L("Turn On")) { model.requestSystemAudio() }
                    }
                }
                // macOS 14/15: the older recognizer needs Dictation on and its own permission.
                if Recognition.legacy {
                    Divider().padding(.horizontal, 22)
                    row(icon: "waveform", title: L("Recognize speech"), detail: L("Turn on Dictation and allow Speech Recognition")) {
                        if model.speechOK { done(L("On")) } else { primary(L("Turn On")) { model.requestSpeech() } }
                    }
                }
            } }
            Label(Recognition.cloudOnly ? L("Meeting recordings and transcripts stay on this Mac") : L("Audio is recognized only on this Mac"), systemImage: "lock")
                .font(.system(size: 12)).foregroundStyle(Palette.secondary)
        }
    }

    // MARK: Step 2: the sample meeting

    private var tryIt: some View {
        VStack(alignment: .leading, spacing: 18) {
            title(L("Try a meeting"), L("A 9-second meeting in English. Subtitles appear as they talk."))
            SampleCallCard(sample: sample, liveSource: model.liveSource, liveTranslation: model.liveTranslation) {
                model.ensureListening()
                sample.play()
            }

            HStack(spacing: 12) {
                ChoiceRow(label: L("Hearing"), value: heardName, badge: nil, options: sourceOptions) { model.sourceSelection = $0 }
                ChoiceRow(label: L("Translate to"), value: targetName(model.listen.resolvedTarget),
                          badge: settings.target == "system" ? L("Follow system") : nil, options: targetOptions) { model.targetSelection = $0 }
            }
            OnboardingNotesTeaser(ai: model.ai)
        }
    }

    private var heardName: String {
        if case .fixed(let l) = settings.sourceMode { return l.name }
        return model.listen.activeLang.map { L("Auto · \($0.name)") } ?? L("Auto-detect")
    }
    private var sourceOptions: [(id: String, title: String)] {
        [("auto", L("Auto-detect"))] + sourceLanguages.map { ($0.locale, $0.name) }
    }
    private var targetOptions: [(id: String, title: String)] {
        [("system", L("Follow system"))] + targetLanguages.map { ($0.code, $0.name) }
    }

    // MARK: Step 4: speaking, only for those who want it

    /// The checklist shows once speaking is on (or was already on); before that, a yes/no.
    private var speakSetupShown: Bool {
        switch model.onboardingSpeakSetup {
        case .followSetting: settings.speakEnabled
        case .ask: false
        case .checklist: true
        }
    }

    private var speaking: some View {
        VStack(alignment: .leading, spacing: 22) {
            HStack(alignment: .top, spacing: 24) {
                title(L("Speaking another language in online meetings?"), L("Hold a key and speak \(settings.speakFromLang.name); people online hear it translated."))
                Spacer()
                if speakSetupShown { talkKeyHint }
            }
            if speakSetupShown { speakChecklist } else { speakChoice }
        }
    }

    private var speakChoice: some View {
        HStack(spacing: 14) {
            choiceCard(L("Yes, set it up"), L("About 2 minutes; installs a virtual mic")) {
                model.onboardingSpeakSetup = .checklist
                model.enableSpeaking(true)
            }
            choiceCard(L("Not now"), L("Turn it on later in Settings › Interpreting")) { step = Self.done }
        }
        .padding(.top, 6)
    }

    private func choiceCard(_ title: String, _ detail: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Palette.ink)
                Text(detail).font(.system(size: 13)).foregroundStyle(Palette.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(22)
            .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.line, lineWidth: 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var speakChecklist: some View {
        VStack(alignment: .leading, spacing: 14) {
            whiteCard {
                VStack(spacing: 0) {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(L("Microphone")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
                            Text(L("Only records while you hold the talk key")).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
                        }
                        Spacer()
                        switch model.micStatus {
                        case .authorized: done(L("Allowed"))
                        case .notDetermined: primary(L("Allow")) { model.requestMicrophone() }
                        default: primary(L("Open Settings")) { model.openMicrophoneSettings() }
                        }
                    }
                    .padding(.horizontal, 22).padding(.vertical, 14)
                    Divider().padding(.horizontal, 22)
                    MicSetupCard(installer: installer, deviceName: model.virtualMic?.name)
                        .padding(.horizontal, 6).padding(.vertical, 4)
                    if settings.speakEnabled && model.talkNeedsPermission {
                        Divider().padding(.horizontal, 22)
                        TalkKeyPermissionRow(model: model).padding(.horizontal, 6).padding(.vertical, 4)
                    }
                }
            }
            meetingAppStatus
        }
    }

    private var talkKeyHint: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(alignment: .bottom, spacing: 6) {
                if settings.talkKey.isRightOption {
                    key("⌥", L("Right option"), width: 96)
                } else {
                    ForEach(Array(settings.talkKey.keys.enumerated()), id: \.offset) {
                        key($0.element, "", width: $0.element.count > 2 ? 96 : 52)
                    }
                }
            }
            Text(L("Can be changed in Settings")).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
        }
    }

    // Turns green by itself once a meeting app reads the virtual mic.
    @ViewBuilder private var meetingAppStatus: some View {
        if model.virtualMic != nil && installer.passed {
            if let user = model.micUsers.first(where: { $0.state == .virtualMic }) {
                statusLine(ok: true, Text(L("\(user.name) is on the virtual mic; they hear the translation")))
            } else if case .switched = model.systemMicState {
                // Apps on the default mic already hear it; only ones set to a specific mic need a change.
                statusLine(ok: true, Text(L("System mic is now \(model.virtualMic?.name ?? "BlackHole 2ch"); meeting apps on the default mic need no change")))
            } else {
                HStack(spacing: 10) {
                    (Text(L("Last step: in your meeting app, set the microphone to ")) + Text(model.virtualMic?.name ?? "BlackHole 2ch").bold())
                        .font(.system(size: 13)).foregroundStyle(Palette.ink)
                    Spacer(minLength: 8)
                    Text(L("Waiting…")).font(.system(size: 12)).foregroundStyle(Palette.tertiary)
                }
                .padding(.horizontal, 16).padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12).fill(Palette.accentPale))
            }
        }
    }

    private func statusLine(ok: Bool, _ text: Text) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.ok)
            text.font(.system(size: 13)).foregroundStyle(Palette.ok)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Palette.okPale))
    }

    private func key(_ top: String, _ bottom: String, width: CGFloat) -> some View {
        VStack(alignment: .leading) {
            Text(top).frame(maxWidth: .infinity, alignment: .trailing)
            Spacer(minLength: 0)
            Text(bottom)
        }
        .font(.system(size: 11)).foregroundStyle(Palette.secondary)
        .padding(.horizontal, 8).padding(.vertical, 6)
        .frame(width: width, height: 52)
        .background(RoundedRectangle(cornerRadius: 10).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(white: 0.84), lineWidth: 1))
        .overlay(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 10).fill(Color(white: 0.84)).frame(height: 3).padding(.horizontal, 1)
        }
    }

    // MARK: Closing: where the app lives from now on

    private var closing: some View {
        VStack(alignment: .leading, spacing: 24) {
            title(L("All set. Dragonfly lives in the menu bar"), L("Your meetings window opens next; after that, find it by the icon at the top right."))
            menuBarSketch
            HStack(alignment: .top, spacing: 12) {
                tip(L("Click it in a meeting"), L("Starts listening: subtitles and notes"))
                if settings.speakEnabled {
                    tip(settings.talkKey.isRightOption ? L("Hold right ⌥ to speak") : L("Hold \(settings.talkKey.display) to speak"),
                        L("They hear it translated"))
                }
                tip(L("Review afterwards"), L("Every meeting is kept in Meetings"))
            }
        }
    }

    /// A slice of the menu bar with the app's icon ringed: where to look once this window is gone.
    private var menuBarSketch: some View {
        VStack(spacing: 0) {
            HStack(spacing: 18) {
                Spacer()
                ForEach(["magnifyingglass", "wifi"], id: \.self) {
                    Image(systemName: $0).font(.system(size: 12)).foregroundStyle(Palette.tertiary)
                }
                BrandMark(size: 20)
                    .padding(3)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.accentPale))
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Palette.accent, lineWidth: 1.5))
                    // Hangs below the bar, centred under the icon.
                    .overlay(alignment: .top) {
                        VStack(spacing: 4) {
                            Image(systemName: "arrow.up").font(.system(size: 14, weight: .semibold))
                            Text(L("Right here")).font(.system(size: 13, weight: .semibold))
                        }
                        .foregroundStyle(Palette.accentInk)
                        .fixedSize()
                        .offset(y: 42)
                    }
                Image(systemName: "battery.75percent").font(.system(size: 13)).foregroundStyle(Palette.tertiary)
                Text(Date.now, format: .dateTime.weekday().hour().minute())
                    .font(.system(size: 12)).foregroundStyle(Palette.secondary)
            }
            .padding(.horizontal, 18).frame(height: 36)
            .background(Color(white: 0.93))
            .zIndex(1)
            Color.white.frame(height: 64)
        }
        .clipShape(RoundedRectangle(cornerRadius: 16))
        .background(RoundedRectangle(cornerRadius: 16).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 16).stroke(Palette.line, lineWidth: 1))
        .accessibilityHidden(true)
    }

    private func tip(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
            Text(detail).font(.system(size: 12)).foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
    }
}

/// Under the sample meeting: without a key, a hint that the same words become notes (the next step);
/// with one, where the subtitle bar can go.
struct OnboardingNotesTeaser: View {
    @ObservedObject var ai: AIClient

    var body: some View {
        if ai.hasKey {
            Text(L("Drag the subtitle bar anywhere, and resize it from the bottom-right corner.")).font(.system(size: 12)).foregroundStyle(Palette.secondary)
        } else if Recognition.cloudOnly {
            Text(L("Connect an AI key in the previous step so the sample meeting can transcribe live subtitles.")).font(.system(size: 12)).foregroundStyle(Palette.accentInk)
        } else {
            HStack(spacing: 16) {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach([1.0, 0.8, 0.9], id: \.self) { w in
                        Capsule().fill(Color(white: 0.87)).frame(width: 110 * w, height: 6)
                    }
                }
                .frame(width: 110, alignment: .leading)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(L("During a meeting, these subtitles also become live notes")).font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.ink)
                    Text(L("Connect an AI service in the next step to enable them")).font(.system(size: 12)).foregroundStyle(Palette.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Palette.line, lineWidth: 1))
        }
    }
}
