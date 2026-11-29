import AppKit
import SwiftUI

// MARK: - View (settings › )

struct DiagnosticsView: View {
    @ObservedObject var diagnostics: Diagnostics
    /// The service in settings: names the group, and the empty page before any request.
    var service: AIConfig
    @State private var copied = false
    @State private var tick = Date()
    private let timer = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(subtitle).font(.system(size: 12)).foregroundStyle(Palette.secondary).padding(.top, -8)
            if empty {
                // Nothing measured yet: four dashes, a grey bar and zeros read as broken. Show
                // what each stage is and the shape a sentence will take instead.
                pipeline
                emptyChannels
                emptyRecent
            } else {
                // What people feel; each step's time is in the list below.
                HStack(spacing: 8) {
                    tile(L("They finish → you see subtitles"), diagnostics.endToEnd, dark: true)
                    tile(L("You finish → they hear you"), diagnostics.toRoom)
                }
                uses
                totals
                recent
            }
            HStack(spacing: 8) {
                SoftButton(copied ? L("Copied") : L("Copy Diagnostics"), dark: !empty) { copy() }
                    .disabled(empty)
                // The meeting folder holds metrics.jsonl; the log only exists in dev builds or with `debug` on.
                SoftButton(diagnostics.folder() == nil ? L("Open Log") : L("Open Meeting Data")) {
                    NSWorkspace.shared.open(diagnostics.folder() ?? URL(fileURLWithPath: DevBuild.logPath))
                }
                Spacer()
                Text("Only timings and counts are recorded, never the words").font(.system(size: 11)).foregroundStyle(Palette.tertiary)
            }
        }
        .onReceive(timer) { tick = $0 }
    }

    private var empty: Bool { diagnostics.sentences.isEmpty && diagnostics.calls.isEmpty }

    private var subtitle: String {
        guard let s = diagnostics.startedAt else { return L("Once listening starts, the timing of every sentence shows here") }
        if empty { return L("Each sentence's timing shows here once someone speaks") }
        let m = Int((diagnostics.endedAt ?? tick).timeIntervalSince(s) / 60)
        return L("This meeting · \(m) min · sentences: \(diagnostics.heard.count) · interpreted: \(diagnostics.said.count)")
    }

    private func tile(_ title: String, _ s: Diagnostics.Stat?, dark: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 11)).foregroundStyle(dark ? Color.white.opacity(0.75) : Palette.secondary)
            Text(s.map { String(format: "%.1fs", $0.p50) } ?? "—").font(.system(size: 20, weight: .bold).monospacedDigit())
                .foregroundStyle(dark ? Color.white : Palette.ink)
            Text(s.map { String(format: "p95 %.1fs · %d", $0.p95, $0.n) } ?? L("No data yet"))
                .font(.system(size: 11).monospacedDigit()).foregroundStyle(dark ? Color.white.opacity(0.75) : Palette.tertiary)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(dark ? Palette.ink : Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(dark ? .clear : Palette.line, lineWidth: 1))
    }

    // MARK: Before any sentence

    private var pipeline: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("A sentence's path").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
                Spacer()
                Text("No sentences yet").font(.system(size: 12)).foregroundStyle(Palette.tertiary)
            }
            TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Palette.fill).frame(height: 4)
                        Circle().fill(Palette.accent).frame(width: 10, height: 10)
                            .offset(x: phase(ctx.date, period: 2.4) * (g.size.width - 10))
                    }
                    .frame(maxHeight: .infinity)
                }
            }
            .frame(height: 10).padding(.horizontal, 14).accessibilityHidden(true)
            HStack(alignment: .top, spacing: 8) {
                stage(L("Final transcript"), L("Hearing it"))
                stage(L("Translation"), L("Translating it"))
                stage(L("Speech end → on screen"), L("The delay you feel"))
                stage(L("Notes round"), L("One notes update"))
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
    }

    private func stage(_ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Palette.ink).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text(detail).font(.system(size: 11)).foregroundStyle(Palette.tertiary).lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
            Text("– s").font(.system(size: 18, weight: .bold).monospacedDigit()).foregroundStyle(Palette.placeholder)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 4)
    }

    private var emptyChannels: some View {
        SettingsCard {
            SettingsRow(title: L("AI Service")) {
                Text("\(service.provider.name) · \(Self.short(service.textModel))").font(.system(size: 12))
                    .foregroundStyle(Palette.secondary).lineLimit(1)
            }
            SettingsRow(title: L("This meeting's usage"), divider: false) {
                Text("No calls yet in this meeting").font(.system(size: 12)).foregroundStyle(Palette.tertiary)
            }
        }
    }

    private var emptyRecent: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Recent sentences").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink)
            HStack(spacing: 10) {
                Text("Sample · Them").font(.system(size: 12)).foregroundStyle(Palette.tertiary).frame(width: 150, alignment: .leading)
                HStack(spacing: 1) {
                    RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.42, green: 0.44, blue: 0.50)).frame(width: 70)
                    RoundedRectangle(cornerRadius: 2).fill(Color(red: 0.96, green: 0.78, blue: 0.71)).frame(width: 18)
                    RoundedRectangle(cornerRadius: 2).fill(Palette.ink).frame(width: 46)
                }
                .frame(height: 10)
                Spacer(minLength: 0)
                Text("2.4s").font(.system(size: 12, weight: .semibold).monospacedDigit())
            }
            .opacity(0.5)
            HStack(spacing: 14) {
                legend(Color(red: 0.42, green: 0.44, blue: 0.50), L("Recognize"))
                legend(Color(red: 0.96, green: 0.78, blue: 0.71), L("Queue"))
                legend(Palette.ink, L("Translation"))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
    }

    private func legend(_ color: Color, _ title: String) -> some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
            Text(title).font(.system(size: 11)).foregroundStyle(Palette.tertiary)
        }
    }

    /// The service's own ids (gemini, zenmux…), as recorded in `via` and the fallbacks.
    private static func serviceName(_ id: String) -> String? { AIProvider.all.first { $0.id.rawValue == id }?.name }

    private static func color(_ via: String) -> Color {
        switch via {
        case "google": Palette.accent
        default: serviceName(via) != nil ? Palette.ink : Color(red: 0.72, green: 0.74, blue: 0.78)
        }
    }

    private static func name(_ via: String) -> String {
        switch via {
        case "google": "Google"
        case "apple": L("On-device")
        default: serviceName(via) ?? L("Not translated")
        }
    }

    private static func reason(_ key: String) -> String {
        let parts = key.split(separator: ":").map(String.init)
        let who = parts.count < 2 ? "" : parts.first.map { $0 == "google" ? "Google" : $0 == "notes" ? L("Notes") : serviceName($0) ?? L("On-device") } ?? ""
        let why: String
        switch parts.last ?? "" {
        case "hijacked": why = L("Search hijack")
        case "rateLimited", "429": why = L("Rate limited")
        case "timeout": why = L("Timeout")
        case "down": why = L("Unreachable, paused 1 min")
        case "unparsed": why = L("Bad reply format")
        case "network": why = L("Network error")
        case "unavailable": why = L("Language not installed")
        default: why = parts.last ?? ""
        }
        return who.isEmpty ? why : "\(who) \(why)"
    }

    /// "google/gemini-3.5-flash-lite" → "gemini-3.5-flash-lite": the vendor is in the group name already.
    static func short(_ model: String) -> String { model.split(separator: "/").last.map(String.init) ?? model }

    private static func seconds(_ x: Double) -> String { String(format: "%.1fs", x) }

    private static func count(_ n: Int) -> String { n >= 1000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n)" }

    private static func title(_ role: String) -> String {
        switch role {
        case "translate": L("Sentence translation")
        case "heard-me": L("Hearing you")
        case "voice": L("Interpreting voice")
        case "notes": L("Live notes")
        case "speakers": L("Naming speakers")
        default: role
        }
    }

    /// 1A: one row per use, a single big number (p50) with p95 under it. Uses that follow the AI
    /// service come first; the ones fixed on this Mac or Google come after, so switching service
    /// visibly changes only the first group.
    private var uses: some View {
        let uses = diagnostics.uses
        let retreats = diagnostics.retreats
        let current = service.provider.id.rawValue
        return VStack(alignment: .leading, spacing: 0) {
            group(L("Depends on the AI service · \(service.provider.name)"))
            if uses.isEmpty {
                Text("No calls yet in this meeting").font(.system(size: 12)).foregroundStyle(Palette.tertiary).padding(.vertical, 9)
            }
            ForEach(Array(uses.enumerated()), id: \.element.id) { i, u in
                let model = (u.provider == current ? "" : (Self.serviceName(u.provider) ?? u.provider) + " · ") + Self.short(u.model)
                var foot = [L("requests: \(u.n)")]
                if u.tokens > 0 { foot.append("\(Self.count(u.tokens)) token") }
                if u.chars > 0 { foot.append(L("characters: \(u.chars)")) }
                var pill: String?
                let why = u.reasons.prefix(2).map { "\(Self.reason($0.0)) \($0.1)" }.joined(separator: "、")
                if u.role == "translate", let top = retreats.first {
                    let n = retreats.reduce(0) { $0 + $1.1 }
                    pill = L("\(n) fell back to \(Self.name(top.0))") + (why.isEmpty ? "" : " · " + why)
                } else if u.failed > 0 {
                    pill = L("failed: \(u.failed)") + (why.isEmpty ? "" : " · " + why)
                } else {
                    foot.append(L("no failures"))
                }
                return useRow(Self.title(u.role), u.role == "voice" ? model + " · " + L("to first sound") : model,
                              u.latency, foot: foot, pill: pill, divider: i > 0)
            }
            let fixed = fixedRows
            if !fixed.isEmpty {
                group(L("Same with any service")).padding(.top, 12)
                ForEach(Array(fixed.enumerated()), id: \.offset) { i, r in
                    useRow(r.title, r.detail, r.stat, foot: r.foot, dim: true, divider: i > 0)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
    }

    private var fixedRows: [(title: String, detail: String, stat: Diagnostics.Stat?, foot: [String])] {
        var rows: [(title: String, detail: String, stat: Diagnostics.Stat?, foot: [String])] = []
        if let r = diagnostics.recognize { rows.append((L("Recognizing them"), L("On this Mac"), r, [L("\(r.n) lines")])) }
        if let r = diagnostics.recognizeMine { rows.append((L("Recognizing you"), L("On this Mac"), r, [L("\(r.n) lines")])) }
        let d = diagnostics.drafts
        if d.n > 0 {
            rows.append((L("Partial translation"), "Google", diagnostics.draftStat,
                         [L("requests: \(d.n)"), d.failed > 0 ? L("failed: \(d.failed)") : L("no failures")]))
        }
        return rows
    }

    private func group(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.tertiary).padding(.bottom, 2)
    }

    private func useRow(_ title: String, _ detail: String, _ s: Diagnostics.Stat?, foot: [String] = [], pill: String? = nil,
                        dim: Bool = false, divider: Bool) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 13, weight: dim ? .medium : .semibold)).foregroundStyle(Palette.ink)
                    Text(detail).font(.system(size: 11)).foregroundStyle(Palette.secondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 1) {
                    Text(s.map { Self.seconds($0.p50) } ?? "—")
                        .font(.system(size: dim ? 15 : 18, weight: .bold).monospacedDigit()).foregroundStyle(Palette.ink)
                    if let s { Text("p95 " + Self.seconds(s.p95)).font(.system(size: 10).monospacedDigit()).foregroundStyle(Palette.tertiary) }
                }
            }
            if pill != nil || !foot.isEmpty {
                HStack(spacing: 6) {
                    if let pill {
                        Text(pill).font(.system(size: 10.5, weight: .semibold)).foregroundStyle(Palette.accentInk).lineLimit(1)
                            .padding(.horizontal, 7).padding(.vertical, 1.5)
                            .background(Capsule().fill(Palette.accentPale))
                    }
                    Text(foot.joined(separator: " · ")).font(.system(size: 11).monospacedDigit()).foregroundStyle(Palette.tertiary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .top) { if divider { Rectangle().fill(Palette.line).frame(height: 1) } }
    }

    private var totals: some View {
        let _ = tick
        let t = diagnostics.tokens
        let n = diagnostics.calls.count
        let chars = diagnostics.voiceChars
        return SettingsCard {
            SettingsRow(title: L("Request rate")) {
                Text(String(format: "%.1f / s", diagnostics.aiRate)).font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Palette.secondary)
            }
            SettingsRow(title: L("Longest queue"), detail: L("When requests pile up, notes let translation go first")) {
                Text(String(format: "%.1fs", diagnostics.maxQueue)).font(.system(size: 12).monospacedDigit()).foregroundStyle(Palette.secondary)
            }
            SettingsRow(title: L("This meeting's usage"), detail: L("As reported by the service; its bill is final"), divider: false) {
                Text(chars > 0 ? L("requests: \(n) · tokens: \(t.0 + t.1) · voice characters: \(chars)") : L("requests: \(n) · tokens: \(t.0 + t.1)"))
                    .font(.system(size: 12).monospacedDigit()).foregroundStyle(Palette.secondary)
            }
        }
    }

    /// The last few sentences as stacked bars: recognise · queue · translate (· voice).
    private var recent: some View {
        let rows = Array(diagnostics.sentences.suffix(6).reversed())
        return VStack(alignment: .leading, spacing: 0) {
            Text("Recent sentences").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.ink).padding(.bottom, 8)
            if rows.isEmpty {
                Text("None yet").font(.system(size: 12)).foregroundStyle(Palette.tertiary)
            }
            ForEach(rows) { s in
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(Self.clock.string(from: s.at)) \(s.side == "me" ? L("You") : L("Them"))").font(.system(size: 12).monospacedDigit())
                        Text(s.fallbacks.isEmpty ? L("\(Self.name(s.via)) · chars: \(s.chars)") : s.fallbacks.map(Self.reason).joined(separator: "、") + " → " + Self.name(s.via))
                            .font(.system(size: 10)).foregroundStyle(s.fallbacks.isEmpty ? Palette.tertiary : Palette.accentInk).lineLimit(1)
                    }
                    .frame(width: 150, alignment: .leading)
                    bar(s)
                    Spacer(minLength: 0)
                    Text(String(format: "%.1fs", s.total + (s.firstAudio ?? s.voice ?? 0))).font(.system(size: 12, weight: .semibold).monospacedDigit())
                }
                .frame(height: 34)
            }
        }
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color.white))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Palette.line, lineWidth: 1))
    }

    private func bar(_ s: SentenceTiming) -> some View {
        let scale: CGFloat = 50   // points per second; 4 s ≈ 200 pt
        let fallback = s.failed
        return HStack(spacing: 1) {
            if let r = s.recognize { seg(r, Color(red: 0.42, green: 0.44, blue: 0.50), scale) }
            if s.queue > 0.05 { seg(s.queue, Color(red: 0.96, green: 0.78, blue: 0.71), scale) }
            if fallback > 0.05 { seg(fallback, Palette.accent, scale) }
            seg(max(0.02, s.translate - s.queue - fallback), Palette.ink, scale)
            // Speak-back counts to the first sound, not the whole clip: that's what the other side waits for.
            if let v = s.firstAudio ?? s.voice { seg(v, Color(red: 0.60, green: 0.63, blue: 0.67), scale) }
        }
        .frame(width: 200, alignment: .leading).clipped()
    }

    private func seg(_ seconds: Double, _ color: Color, _ scale: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: 2).fill(color).frame(width: max(2, CGFloat(seconds) * scale), height: 10)
    }

    private static let clock: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "HH:mm:ss"
        return f
    }()

    private func copy() {
        let text = diagnostics.report(version: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "",
                                      service: service)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
    }
}
