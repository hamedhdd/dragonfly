import Foundation

// MARK: - Model

/// Meeting notes kept with the session (`session.json` > `notes`). Written by AI while the
/// meeting runs (draft) and rewritten once over the whole transcript when it ends (final).
struct MeetingNotes: Codable, Equatable {
    /// A short name for the meeting in the notes' language (absent in older notes).
    var title: String?
    var summary = ""
    var topics: [NoteTopic] = []
    var conclusions: [NoteItem] = []
    var todos: [NoteItem] = []
    var terms: [NoteTerm] = []
    /// How many transcript lines these notes cover.
    var covered = 0
    var updatedAt: Date?
    var final = false

    var isEmpty: Bool { summary.isEmpty && topics.isEmpty }
}

struct NoteTopic: Codable, Equatable, Identifiable {
    var start: Double
    var title: String
    var summary: String
    var points: [String]
    var fishbone: Fishbone?
    /// When each point was said (its first evidence line), parallel to `points`; older notes have none.
    var pointTimes: [Double?]?
    var id: String { "\(Int(start))-\(title)" }

    func pointTime(_ i: Int) -> Double? { pointTimes.flatMap { i < $0.count ? $0[i] : nil } }
}

/// A cause-and-effect diagram for a topic that discusses why something happened.
struct Fishbone: Codable, Equatable {
    var question: String
    var branches: [FishboneBranch]
}

struct FishboneBranch: Codable, Equatable, Identifiable {
    var label: String
    var detail: String
    var t: Double?
    /// How many transcript lines back this branch; 0 is shown as weak.
    var support: Int
    var id: String { label + detail }
}

struct NoteItem: Codable, Equatable, Identifiable {
    var text: String
    var owner: String?
    var support: Int
    /// When it was said (first evidence line).
    var t: Double?
    var id: String { text }

    /// The owner as stored ("You", "Them", "Speaker 2", a name, or legacy labels) in the UI language.
    var ownerShown: String? {
        guard let owner else { return nil }
        switch owner {
        case "You", "\u{4f60}": return L("You")
        case "Them", "\u{5bf9}\u{65b9}": return L("Them")
        case "Unidentified", "\u{672a}\u{8bc6}\u{522b}": return L("Unidentified")
        default: break
        }
        if owner.hasPrefix("Speaker"), let n = Int(owner.dropFirst("Speaker".count).trimmingCharacters(in: .whitespaces)) {
            return L("Speaker \(n)")
        }
        let legacySpeaker = "\u{8bf4}\u{8bdd}\u{4eba}"
        if owner.hasPrefix(legacySpeaker), let n = Int(owner.dropFirst(legacySpeaker.count).trimmingCharacters(in: .whitespaces)) {
            return L("Speaker \(n)")
        }
        return owner
    }

    /// The to-do with its owner after it: " (Them)".
    var withOwner: String { text + (ownerShown.map { L(" (\($0))") } ?? "") }
}

/// A name or term as the notes settled on it, and how speech recognition heard it.
struct NoteTerm: Codable, Equatable, Identifiable {
    var name: String
    var note: String
    var heard: [String]
    var id: String { name }

    /// Corrected spellings first: what a reader can't work out alone.
    static func ordered(_ terms: [NoteTerm]) -> [NoteTerm] {
        terms.filter { !$0.heard.isEmpty } + terms.filter { $0.heard.isEmpty }
    }

    /// The reply's terms in the order they were shown before, new ones after: the model often
    /// returns the same names reshuffled, which would make the chips jump on every update.
    static func keepingOrder(_ old: [NoteTerm], _ new: [NoteTerm]) -> [NoteTerm] {
        let rank = Dictionary(old.enumerated().map { ($1.name, $0) }, uniquingKeysWith: { a, _ in a })
        return new.enumerated().sorted { a, b in
            (rank[a.element.name] ?? old.count + a.offset, a.offset) < (rank[b.element.name] ?? old.count + b.offset, b.offset)
        }.map(\.element)
    }

    /// Roles that say a term is a person, for offering it as a speaker's name.
    private static let roles = [
        "\u{9996}\u{5e2d}", "\u{6267}\u{884c}\u{5b98}", "\u{4e3b}\u{5e2d}", "\u{603b}\u{88c1}",
        "\u{8463}\u{4e8b}", "\u{7ecf}\u{7406}", "\u{521b}\u{59cb}\u{4eba}", "\u{8bb0}\u{8005}",
        "\u{4e3b}\u{6301}", "\u{7814}\u{7a76}\u{5458}", "\u{5206}\u{6790}\u{5e08}", "\u{6559}\u{6388}",
        "\u{8001}\u{5e08}", "\u{6559}\u{5e08}", "\u{5b98}\u{5458}", "\u{90e8}\u{957f}",
        "\u{8bae}\u{5458}", "\u{5019}\u{9009}\u{4eba}", "\u{5609}\u{5bbe}", "\u{53d1}\u{8a00}\u{4eba}",
        "CEO", "CFO", "CTO", "COO", "VP", "director", "manager", "chair", "president", "executive",
        "host", "analyst", "reporter", "founder", "professor", "minister", "speaker", "guest",
        "مدیر", "بنیان‌گذار", "رئیس", "استاد", "خبرنگار", "مجری",
    ]

    /// Names of people the notes mention, by their note ("BGN Group COO").
    static func people(_ terms: [NoteTerm]) -> [String] {
        terms.filter { t in roles.contains { t.note.localizedCaseInsensitiveContains($0) } }.map(\.name)
    }
}

// MARK: - Engine

/// Keeps the live session's notes up to date: every ~45 s with new speech, one AI call sends
/// the current notes plus the new lines and gets the whole updated notes back as JSON. A failed or
/// odd reply never replaces good notes. UI-free; the notes window observes it.
@MainActor
final class NotesEngine: ObservableObject {
    enum State: Equatable {
        case idle
        case updating
        case noKey
        case invalidKey
        case rateLimited
        /// The notes' own request couldn't reach the service (network, proxy, timeout, region block).
        /// Another request failing, such as naming speakers, never sets this.
        case unreachable
        case failed
    }

    @Published private(set) var notes = MeetingNotes()
    @Published private(set) var state: State = .idle
    /// Points and topics that appeared in the last update ("New").
    @Published private(set) var fresh: Set<String> = []
    @Published private(set) var summaryChangedAt: Date?
    /// A finished meeting whose full notes are being written (main window "Generate notes").
    @Published private(set) var generatingID: String?

    let ai: AIClient
    let store: SessionStore
    /// The language a meeting's notes are written in (English name), set by the app from the
    /// Notes language choice.
    var language: (_ sessionID: String) -> String = { _ in "English" }

    private var sessionID: String?
    /// The session whose notes `notes` shows (stays set after the meeting ends).
    private(set) var shownID: String?
    private var timer: Timer?
    private var inFlight = false
    /// Final passes asked for while another call was running, in order; each runs after it.
    /// Several can wait: an imported file can finish while the meeting's own pass is queued.
    private var pendingFinals: [String] = []
    /// A final pass is over, whether it wrote notes or not (Save to folder waits for it).
    var finalDone: ((String) -> Void)?
    /// The final pass for this meeting is running or waiting its turn.
    func settling(_ id: String) -> Bool { generatingID == id || pendingFinals.contains(id) }
    /// A language change that arrived while another update was running: rewrite after it.
    private var pendingRewrite: String?
    private var lastAttempt = Date.distantPast
    private var failures = 0
    private var freshGeneration = 0
    static let interval: TimeInterval = 45
    /// The most topics the final notes have (the prompt says so too; the model doesn't always listen).
    static let maxTopics = 8
    /// The most topics live notes have. Past this, the two shortest neighbouring settled topics
    /// are joined instead, so the newest can start.
    static let liveMaxTopics = 12
    /// A topic title longer than this is truncated at a join boundary (or with "…").
    nonisolated static let topicTitleLimit = 48
    /// A topic summary longer than this is a log the model kept appending to, not one sentence.
    nonisolated static let topicSummaryLimit = 160
    /// How many of the last topics a live update may rewrite; earlier ones stay as they are.
    static let editableTopics = 2
    /// Maximum new transcript lines sent per live update so catching up stays bounded.
    static let liveBatch = 60

    static func retryAfter(_ failures: Int) -> TimeInterval { interval * Double(1 << min(max(failures - 1, 0), 3)) }

    static func liveEnd(covered: Int, count: Int) -> Int { min(count, min(covered, count) + liveBatch) }

    init(ai: AIClient, store: SessionStore) {
        self.ai = ai
        self.store = store
    }

    /// Names for the translation glossary: "Morpho (DeFi protocol; misheard as Mora)".
    var glossary: [String] {
        notes.terms.prefix(30).map { t in
            t.heard.isEmpty ? "\(t.name) (\(t.note))" : "\(t.name) (\(t.note); misheard as \(t.heard.joined(separator: ", ")))"
        }
    }

    func begin(_ id: String) {
        sessionID = id
        shownID = id
        notes = store.session(id)?.notes ?? MeetingNotes()
        fresh = []
        state = ai.hasKey ? .idle : .noKey
        lastAttempt = Date()
        failures = 0
        timer?.invalidate()
        let t = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    /// The meeting ended: one last pass over the whole transcript.
    func finish() {
        timer?.invalidate()
        timer = nil
        guard let id = sessionID else { return }
        sessionID = nil
        Task { await update(id, final: true) }
    }

    /// The notes language changed during the meeting: rewrite the whole notes in it now.
    func rewrite() {
        guard let id = sessionID else { return }
        Task { await update(id, final: false, fresh: true) }
    }

    func updateNow() {
        guard let id = sessionID else { return }
        Task { await update(id, final: false) }
    }

    /// A hand edit in the notes window: keep the editor's text, not the next AI pass's copy.
    func applyEdited(_ edited: MeetingNotes, id: String) {
        guard shownID == id else { return }
        notes = edited
        objectWillChange.send()
    }

    /// Show a stored meeting's notes (the window shows the live meeting when there is one).
    func show(_ id: String) {
        shownID = id
        notes = store.session(id)?.notes ?? MeetingNotes()
        fresh = []
        // A round that failed belongs to the meeting it ran for, not to the record opened now.
        if sessionID == nil, [.failed, .unreachable, .rateLimited].contains(state) { state = .idle }
    }

    /// Notes for a finished meeting that has none (e.g. recorded before a key was set).
    func generate(for id: String) {
        Task { await update(id, final: true) }
    }

    /// Debug control: rebuild a stored meeting's notes the way a live meeting would, a few lines
    /// at a time, then the final pass.
    func replay(_ id: String, step: Int = 4) async {
        guard let count = store.session(id)?.lines.count else { return }
        shownID = id
        notes = MeetingNotes()
        for upto in stride(from: min(step, count), through: count, by: step) {
            await update(id, final: false, upto: upto)
        }
        if count % step != 0 { await update(id, final: false, upto: count) }
        await update(id, final: true)
    }

    private func tick() {
        // A key was added or replaced since the last failure.
        if (state == .noKey || state == .invalidKey), ai.usable, ai.keyState != .checking { state = .idle }
        if state == .idle, !ai.hasKey { state = .noKey }
        // A key that was just checked and refused says so, rather than asking for a key again.
        if state == .noKey || state == .idle, ai.hasKey, ai.keyState == .invalid { state = .invalidKey }
        // The service answers again (the check after a network change, or any other request): the
        // banner goes now, not after the next round, which runs on its usual 45 s.
        if state == .unreachable, ai.aiCheck.failure?.reason != .unreachable, ai.aiCheck.failure?.reason != .blocked { state = .idle }
        guard let id = sessionID, !inFlight else { return }
        guard let s = store.session(id), s.lines.count > notes.covered else { return }
        // First notes as soon as there is something to say, then every 45 s (backing off on failures).
        let since = Date().timeIntervalSince(lastAttempt)
        let due = failures > 0 ? since >= Self.retryAfter(failures)
                : notes.isEmpty ? (s.lines.count >= 3 || since > 20) : since >= Self.interval
        if due { Task { await update(id, final: false) } }
    }

    /// `fresh`: start from nothing (a new notes language); the final pass always does.
    private func update(_ id: String, final: Bool, upto: Int? = nil, fresh: Bool = false) async {
        if inFlight {
            // Never drop the end-of-meeting pass or a "Generate notes" request: queue it.
            if final {
                if !pendingFinals.contains(id) { pendingFinals.append(id) }
                if generatingID == nil { generatingID = id }
            }
            if fresh { pendingRewrite = id }
            return
        }
        guard let session = store.session(id), !session.lines.isEmpty else { if final { finalDone?(id) }; return }
        guard ai.hasKey else { state = .noKey; if final { finalDone?(id) }; return }
        inFlight = true
        lastAttempt = Date()
        state = .updating
        if final { generatingID = id }
        defer {
            inFlight = false
            if final, generatingID == id { generatingID = nil }
            if final { finalDone?(id) }
            if !pendingFinals.isEmpty {
                let next = pendingFinals.removeFirst()
                if pendingRewrite == next { pendingRewrite = nil } // the final pass starts from nothing anyway
                Task { await update(next, final: true) }
            } else if let next = pendingRewrite {
                pendingRewrite = nil
                Task { await update(next, final: false, fresh: true) }
            }
        }

        let base = final || fresh ? MeetingNotes() : (id == shownID ? notes : session.notes ?? MeetingNotes())
        let end = upto ?? (final || fresh ? session.lines.count : Self.liveEnd(covered: base.covered, count: session.lines.count))
        let lines = Array(session.lines.prefix(end))
        let from = final ? 0 : min(base.covered, lines.count)
        let lang = language(id)
        let names = TranscriptExport.voices ? SpeakerLabels.names(session) : [:]
        let known = SpeakerLabels.knownVoices(session)
        // A live update returns only the last topics: when it rewrote them all, its reply grew with
        // the meeting until, about an hour in, it was cut off at max_tokens or fell into a loop and
        // the notes stopped updating. The final pass still rewrites everything once.
        let frozen = final || fresh ? 0 : max(0, base.topics.count - Self.editableTopics)
        let prompt = Self.prompt(notes: base, lines: lines, from: from, language: lang, final: final, names: names, frozen: frozen, known: known)
        let started = Date()
        do {
            // The final pass sends only the transcript, with no notes in the reader's language to
            // follow: given a long foreign-language meeting the model can drift. Say the language
            // again where it is read last, and try once more if the reply still isn't in it.
            var next = final ? await longFinal(lines, names: names, known: known, language: lang, startedAt: session.lines.first?.t ?? 0) : nil
            for attempt in 1...(final || fresh ? 2 : 1) where next == nil {
                let raw = try await ai.chat(content: prompt, instruction: "Update the notes. Write them in \(lang).",
                                            priority: .notes, json: true, maxTokens: 6000, timeout: 90, patient: final)
                guard let parsed = Self.parse(raw, times: lines.map(\.t), startedAt: session.lines.first?.t ?? 0) else { break }
                if Self.written(parsed, in: lang) { next = parsed; break }
                debugLog("notes: \(final ? "final" : "live") reply not in \(lang) (attempt \(attempt)), dropped")
            }
            guard var next else {
                if !final { failures += 1 }
                debugLog("notes: no usable reply, kept the previous notes, next try in \(Int(Self.retryAfter(failures))) s")
                state = .failed
                return
            }
            // The notes language changed while this was running: the queued rewrite replaces it.
            guard language(id) == lang else {
                debugLog("notes: language changed during the update, reply dropped")
                state = .idle
                return
            }
            if !final, !fresh { next.topics = Self.merge(base.topics, frozen: frozen, returned: next.topics) }
            if !fresh { next.terms = NoteTerm.keepingOrder((id == shownID ? notes : session.notes)?.terms ?? [], next.terms) }
            next.terms = Self.heardAsSaid(next.terms, lines: lines)
            Self.carryTimes(from: base, into: &next)
            // A reply without a name keeps the last one (not after a language change).
            if next.title == nil, !fresh { next.title = (id == shownID ? notes : session.notes)?.title }
            next.covered = lines.count
            next.updatedAt = Date()
            if !final { failures = 0 }
            next.final = final
            if id == shownID {
                markFresh(old: notes, new: next, final: final)
                if next.summary != notes.summary { summaryChangedAt = Date() }
                notes = next
            }
            store.setNotes(id, next)
            state = .idle
            debugLog("notes: \(final ? "final" : "live") update \(lines.count - from) new lines → \(next.topics.count) topics, \(next.terms.count) terms in \(Int(Date().timeIntervalSince(started))) s")
        } catch AIError.invalidKey, AIError.apiDisabled {
            state = .invalidKey
        } catch AIError.rateLimited {
            state = .rateLimited
        } catch AIError.noKey {
            state = .noKey
        } catch AIError.network, AIError.timeout, AIError.regionBlocked {
            debugLog("notes: update can't reach the service")
            state = .unreachable
        } catch {
            if !final { failures += 1 }
            debugLog("notes: update failed \(error)")
            state = .failed
        }
    }

    /// A long meeting's final pass: each part noted on its own, all at once, then merged into one.
    /// nil when a step fails: the caller then makes one pass over the whole transcript, as before.
    private func longFinal(_ lines: [TranscriptLine], names: [Int: String], known: Set<Int>, language lang: String,
                           startedAt: Double) async -> MeetingNotes? {
        let parts = Self.parts(lines)
        guard parts.count > 1 else { return nil }
        let started = Date()
        let times = lines.map(\.t)
        var replies = [String?](repeating: nil, count: parts.count)
        await withTaskGroup(of: (Int, String?).self) { group in
            for (i, range) in parts.enumerated() {
                let prompt = Self.prompt(notes: MeetingNotes(), lines: Array(lines.prefix(range.upperBound)), from: range.lowerBound,
                                         language: lang, final: true, names: names, part: (i + 1, parts.count), known: known)
                group.addTask { [ai] in
                    let raw = try? await ai.chat(content: prompt, instruction: "Write the notes for this part. Write them in \(lang).",
                                                 priority: .notes, json: true, maxTokens: 6000, timeout: 90)
                    return (i, raw)
                }
            }
            for await (i, raw) in group { replies[i] = raw }
        }
        var notes: [String] = [], topics: [NoteTopic] = []
        for (i, raw) in replies.enumerated() {
            guard let raw, let parsed = Self.parse(raw, times: times, startedAt: startedAt), !parsed.topics.isEmpty,
                  let a = raw.firstIndex(of: "{"), let b = raw.lastIndex(of: "}") else {
                debugLog("notes: final part \(i + 1)/\(parts.count) failed, one pass instead")
                return nil
            }
            // Without its topics: given them, the merge wrote them all back out and was cut off.
            guard var part = try? JSONSerialization.jsonObject(with: Data(raw[a...b].utf8)) as? [String: Any] else { return nil }
            part["topics"] = nil
            guard let data = try? JSONSerialization.data(withJSONObject: part), let text = String(data: data, encoding: .utf8) else { return nil }
            notes.append(text)
            topics += Self.thinned(parsed.topics, to: Self.partTopics(parts.count), end: lines[parts[i].upperBound - 1].t)
        }
        let voices = TranscriptExport.voices && !SpeakerLabels.numbers(lines).isEmpty
        let prompt = Self.mergePrompt(parts: notes, lines: lines, language: lang, voices: voices)
        for attempt in 1...2 {
            guard let raw = try? await ai.chat(content: prompt, instruction: "Merge the notes. Write them in \(lang).",
                                               priority: .notes, json: true, maxTokens: 6000, timeout: 90),
                  var merged = Self.parse(raw, times: times, startedAt: startedAt) else { break }
            merged.topics = topics
            if Self.written(merged, in: lang) {
                debugLog("notes: final in \(parts.count) parts → \(merged.topics.count) topics in \(Int(Date().timeIntervalSince(started))) s")
                return merged
            }
            debugLog("notes: merged reply not in \(lang) (attempt \(attempt)), dropped")
        }
        debugLog("notes: merging \(parts.count) parts failed, one pass instead")
        return nil
    }

    /// "New" marks what the last live update added, for a minute. The final pass rewrites
    /// everything, so it marks nothing.
    private func markFresh(old: MeetingNotes, new: MeetingNotes, final: Bool) {
        freshGeneration += 1
        guard !old.isEmpty, !final else { fresh = []; return }
        let before = Set(old.topics.flatMap { [$0.title] + $0.points })
        fresh = Set(new.topics.flatMap { [$0.title] + $0.points }).subtracting(before)
        let generation = freshGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 60) { [weak self] in
            MainActor.assumeIsolated {
                if self?.freshGeneration == generation { self?.fresh = [] }
            }
        }
    }

    /// A live reply's topics after the `frozen` ones it was told to leave alone: with some frozen, at
    /// most the editable ones plus one new, from the end (the model sometimes echoes the whole list),
    /// never a copy of a frozen one, each summary kept to one sentence; and no more than
    /// `liveMaxTopics` in all (past that, settled neighbours are joined). A reply with no topics of
    /// its own keeps the ones it had.
    static func merge(_ old: [NoteTopic], frozen: Int, returned: [NoteTopic]) -> [NoteTopic] {
        var kept = Array(old.prefix(frozen))
        let fixed = Set(kept.map(\.title))
        let own = returned.filter { !fixed.contains($0.title) }
        var tail = kept.isEmpty ? own : Array(own.suffix(old.count - kept.count + 1))
        guard !tail.isEmpty else { return old }
        var floor = kept.last?.start ?? 0
        for i in tail.indices {
            tail[i].title = shortenedTitle(tail[i].title)
            tail[i].summary = shortened(tail[i].summary)
            if tail[i].start < floor { tail[i].start = floor }
            if let times = tail[i].pointTimes {
                let valid = times.map { t -> Double? in guard let t, t >= floor else { return nil }; return t }
                tail[i].pointTimes = valid.contains { $0 != nil } ? valid : nil
            }
            floor = tail[i].start
        }
        tail = capped(tail, to: liveMaxTopics - min(kept.count, 1))
        while kept.count + tail.count > liveMaxTopics, kept.count >= 2 {
            // The pair spanning the least time, its end being the next topic's start.
            let ends = kept.dropFirst().map(\.start) + [tail[0].start]
            let i = (0..<kept.count - 1).min { max(0, ends[$0 + 1] - kept[$0].start) < max(0, ends[$1 + 1] - kept[$1].start) }!
            kept[i] = joined(kept[i], kept[i + 1])
            kept.remove(at: i + 1)
        }
        return capped(kept + tail, to: liveMaxTopics)
    }

    /// Two neighbouring topics as one: both titles and summaries, and up to the 4 points the prompt
    /// allows, taken evenly from each.
    static func joined(_ a: NoteTopic, _ b: NoteTopic) -> NoteTopic {
        let fromA = min(a.points.count, max(2, 4 - b.points.count))
        let fromB = min(b.points.count, 4 - fromA)
        let times = (0..<fromA).map(a.pointTime) + (0..<fromB).map(b.pointTime)
        return NoteTopic(start: a.start, title: shortenedTitle("\(a.title) / \(b.title)"),
                         summary: joinedSummary(a.summary, b.summary),
                         points: Array(a.points.prefix(fromA) + b.points.prefix(fromB)), fishbone: a.fishbone ?? b.fishbone,
                         pointTimes: times.contains { $0 != nil } ? times : nil)
    }

    nonisolated static func shortenedTitle(_ title: String) -> String {
        let limit = topicTitleLimit
        let parts = title.components(separatedBy: " / ")
            .map { $0.trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "…")) }
            .filter { !$0.isEmpty }
        guard !parts.isEmpty else { return title }
        if parts.count == 1 {
            let one = parts[0]
            return one.count <= limit ? one : String(one.prefix(limit)).trimmingCharacters(in: .whitespaces) + "…"
        }
        var kept: [String] = []
        var length = 0
        for p in parts {
            let next = kept.isEmpty ? p.count : length + 3 + p.count
            if !kept.isEmpty && next > limit { break }
            kept.append(p)
            length = next
        }
        let joined = kept.joined(separator: " / ")
        if kept.count < parts.count {
            let base = joined.count > limit ? String(joined.prefix(limit)).trimmingCharacters(in: .whitespaces) : joined
            return base + "…"
        }
        return joined
    }

    static func joinedSummary(_ a: String, _ b: String) -> String {
        let limit = topicSummaryLimit
        if a.isEmpty { return shortened(b) }
        if b.isEmpty { return shortened(a) }
        let gap = a.last.map { "\u{3002}\u{ff01}\u{ff1f}\u{ff1b}".contains($0) } ?? true ? "" : " "
        let combined = a + gap + b
        guard combined.count > limit else { return combined }
        let head = combined.prefix(limit)
        if let end = head.lastIndex(where: { "\u{3002}\u{ff01}\u{ff1f}\u{ff1b}.!?;".contains($0) }),
           head.distance(from: head.startIndex, to: end) >= 10 {
            return String(head[...end])
        }
        return shortened(combined)
    }

    /// Terms keep only the heard forms the recognizer really wrote (`src`). The notes read lines
    /// with fixes in, so a wrong fix came back as a heard form and went to the translator again.
    static func heardAsSaid(_ terms: [NoteTerm], lines: [TranscriptLine]) -> [NoteTerm] {
        terms.map { t in
            var t = t
            t.heard = t.heard.filter { h in lines.contains { $0.src.localizedCaseInsensitiveContains(h) } }
            return t
        }
    }

    /// A runaway topic summary cut back to its first sentence (or to the limit, with "...").
    nonisolated static func shortened(_ summary: String) -> String {
        guard summary.count > topicSummaryLimit else { return summary }
        let head = summary.prefix(topicSummaryLimit)
        if let end = head.dropFirst(10).firstIndex(where: { "\u{3002}\u{ff01}\u{ff1f}\u{ff1b}.!?;".contains($0) }) { return String(head[...end]) }
        return head.trimmingCharacters(in: .whitespaces) + "…"
    }

    /// At most `count` topics (at least one): the points of any after that go into the last kept.
    static func capped(_ topics: [NoteTopic], to count: Int) -> [NoteTopic] {
        var topics = topics
        while topics.count > max(1, count) {
            let extra = topics.removeLast()
            var last = topics.removeLast()
            let times = (0..<last.points.count).map(last.pointTime) + (0..<extra.points.count).map(extra.pointTime)
            last.points += extra.points
            last.pointTimes = times.contains { $0 != nil } ? times : nil
            topics.append(last)
        }
        return topics
    }

    /// The model echoes points it already had without evidence: keep the times they had.
    static func carryTimes(from old: MeetingNotes, into new: inout MeetingNotes) {
        var known: [String: Double] = [:]
        for t in old.topics { for (i, p) in t.points.enumerated() { if let x = t.pointTime(i) { known[p] = x } } }
        for (ti, t) in new.topics.enumerated() {
            let floor = ti > 0 ? new.topics[ti - 1].start : 0
            if new.topics[ti].start < floor { new.topics[ti].start = floor }
            // A point keeps the time it was first heard: a later mention never moves it later.
            let times = t.points.enumerated().map { i, p -> Double? in
                [t.pointTime(i), known[p]].compactMap { $0 }.filter { $0 >= floor }.min()
            }
            new.topics[ti].pointTimes = times.contains { $0 != nil } ? times : nil
            // The reply dates a topic from the lines it cites now, often only the latest: it starts no
            // later than its first point, or its range runs minutes past what was said in it.
            if let first = times.compactMap({ $0 }).min(), first < new.topics[ti].start { new.topics[ti].start = max(floor, first) }
        }
        let items = Dictionary((old.conclusions + old.todos).compactMap { i -> (String, (Double?, Int))? in
            guard i.t != nil || i.support > 0 else { return nil }
            return (i.text, (i.t, i.support))
        }, uniquingKeysWith: { a, _ in a })
        func earliest(_ a: Double?, _ b: Double?) -> Double? { [a, b].compactMap { $0 }.min() }
        for i in new.conclusions.indices {
            if let prev = items[new.conclusions[i].text] {
                new.conclusions[i].t = earliest(new.conclusions[i].t, prev.0)
                if new.conclusions[i].support == 0 { new.conclusions[i].support = prev.1 }
            }
        }
        for i in new.todos.indices {
            if let prev = items[new.todos[i].text] {
                new.todos[i].t = earliest(new.todos[i].t, prev.0)
                if new.todos[i].support == 0 { new.todos[i].support = prev.1 }
            }
        }
        let branches = Dictionary(old.topics.compactMap(\.fishbone).flatMap(\.branches).compactMap { b -> (String, (Double?, Int))? in
            guard b.t != nil || b.support > 0 else { return nil }
            return ("\(b.label)\u{1F}\(b.detail)", (b.t, b.support))
        }, uniquingKeysWith: { a, _ in a })
        for ti in new.topics.indices where new.topics[ti].fishbone != nil {
            for bi in new.topics[ti].fishbone!.branches.indices {
                let b = new.topics[ti].fishbone!.branches[bi]
                if let prev = branches["\(b.label)\u{1F}\(b.detail)"] {
                    new.topics[ti].fishbone!.branches[bi].t = earliest(b.t, prev.0)
                    if b.support == 0 { new.topics[ti].fishbone!.branches[bi].support = prev.1 }
                }
            }
        }
    }

    // MARK: Prompt

    static func clock(_ t: Double) -> String { TranscriptExport.clock(t) }

    /// `part`: in a long meeting's final pass, which part `from..<lines.count` is (1-based, of `of`).
    static func prompt(notes: MeetingNotes, lines: [TranscriptLine], from: Int, language: String, final: Bool,
                       names: [Int: String] = [:], frozen: Int = 0, part: (index: Int, of: Int)? = nil,
                       known: Set<Int> = []) -> String {
        let numbers = TranscriptExport.voices ? SpeakerLabels.numbers(lines, known: known) : [:]
        func line(_ i: Int) -> String {
            let l = lines[i]
            // A named voice goes as its name: notes then say "George" rather than "Speaker 2".
            let who = l.speaker == "me" ? "You" : numbers[l.id].map { names[$0] ?? "Speaker \($0)" } ?? (numbers.isEmpty ? "Them" : "Unidentified")
            return "[L\(i + 1) \(clock(l.t)) \(who)] \(l.shown)"
        }
        var current = "{}"
        if !notes.isEmpty, let data = try? JSONEncoder().encode(Compact(notes, from: frozen)), let s = String(data: data, encoding: .utf8) {
            current = s
        }
        let context = max(0, from - 2)
        let task = part.map { "that has just ended. It was long, so it is noted in parts: write the notes for part \($0.index) of \($0.of) only, from the lines below" }
            ?? (final ? "that has just ended. Rewrite them from the whole transcript" : "that is still going on. Update them with the new lines")
        var p = """
        You keep notes for a meeting \(task).
        Write the notes in \(language). Return JSON only.

        """
        if !final {
            if frozen > 0 {
                p += "Earlier topics (settled: kept as they are, do not return them):\n"
                    + notes.topics.prefix(frozen).map { "- \(clock($0.start)) \($0.title): \($0.summary)" }.joined(separator: "\n") + "\n\n"
            }
            p += "Current notes (JSON\(frozen > 0 ? ", latest topics only" : "")):\n\(current)\n\n"
        }
        if context < from {
            p += "Already covered (context only):\n" + (context..<from).map(line).joined(separator: "\n") + "\n\n"
        }
        p += "\(final ? "Transcript" : "New lines") (exact line id as shown in brackets\(from > 0 ? ", starting at L\(from + 1)" : ""), mm:ss, speaker Them=the other side / You=me / a name or Speaker N=one person on the other side, told apart by voice and possibly wrong when several people share a mic / Unidentified=someone on the other side not identified, text). Speech recognition makes mistakes, often in names: correct them from context, and write a public figure's name as the news spells it. Distinguish greetings (\"Hi everyone, hi Sarah, I'm Tom\" means the speaker is Tom, not Sarah), and if a new person introduces themselves under an existing Speaker N, attribute their remarks to their own name.\n"
        p += (from..<lines.count).map(line).joined(separator: "\n")
        // The model splits too eagerly when only told how long a topic should be: say plainly
        // whether this update may start one.
        if final, from < lines.count, let last = lines.last?.t {
            let first = lines[from].t
            let most = max(1, min(part.map { partTopics($0.of) } ?? maxTopics, Int((last - first) / 180) + 1))
            p += "\n\nThis \(part == nil ? "meeting" : "part") ran \(clock(last - first)): use at most \(most) topic\(most == 1 ? "" : "s")."
        } else if !final, let current = notes.topics.last, let newest = lines.last?.t, newest - current.start < 120 {
            p += "\n\nThe current topic \"\(current.title)\" started at \(clock(current.start)), under 2 minutes ago: do not start a new topic in this update; add the new lines to it."
        } else if !final, notes.topics.isEmpty {
            p += "\n\nThese are the first lines: make one topic."
        }
        p += "\n\n" + format(language: language, voices: !numbers.isEmpty, final: final, frozen: frozen)
        return p
    }

    /// The reply's JSON shape and the rules for its contents.
    private static func format(language: String, voices: Bool, final: Bool, frozen: Int) -> String {
        """
        Return the full notes as one JSON object with exactly these keys:
        {"title": "the meeting's name: what it is about, a few words",
         "summary": "2-3 sentences on the whole meeting so far",
         "topics": [{"start": seconds, "title": "short title", "summary": "one sentence on the whole topic", "points": [{"text": "key point", "evidence": ["L4"]}], "evidence": ["L3"],
                     "fishbone": null or {"question": "the problem or question", "branches": [{"label": "2-6 words", "detail": "one short line", "t": seconds, "evidence": ["L5"]}]}}],
         "conclusions": [{"text": "...", "evidence": ["L7", "L8"]}],
         "todos": [{"text": "...", "owner": \(!voices ? "\"Them\" or \"You\" or null" : "the person's label from the transcript (a name like \"George\", or \"Speaker 2\"), \"You\", or null when unclear"), "evidence": ["L9"]}],
         "terms": [{"name": "correct spelling", "note": "who or what, a few words", "heard": ["how it was misrecognised"]}]}
        Rules (be brief: these notes are read at a glance during the meeting):
        - title: a name for the whole meeting, like a calendar entry (at most 6 words or 12 CJK characters; no date, no quotes, not "Meeting" alone). Keep the current title unless the meeting's subject has clearly changed.
        - summary: at most 3 short sentences.
        - Topics in time order, \(frozen > 0 ? "returning only the topics in the current notes and at most one new one after them" : "at most \(maxTopics) in total"). A topic is a stretch of the meeting, usually 3-10 minutes, not a single remark: start a new one only when the subject clearly changes and the current topic started at least 2 minutes before the newest line\(final ? "" : "; add at most one new topic per update"). Otherwise add to the current one, and merge small neighbouring topics. Keep earlier topics as they are unless new lines correct them. The last topic is the one being discussed now.
        - A topic's summary is one sentence on the whole topic, at most 25 words or 40 CJK characters: as the topic grows, rewrite it; never append to it or narrate what came next ("then", "later", "also").
        - At most 4 points per topic, each one short phrase. Merge rather than repeat.
        - At most 5 conclusions across the whole meeting (keep important earlier takeaways rather than replacing them with minor remarks from the last lines) and only real to-dos (often none).
        - Add a fishbone (with a clear non-empty question and 3-5 branches) only to a topic that genuinely analyses multiple causes, reasons or factors of a problem; leave it null on introductions, narratives and most topics.
        - Every topic, point, branch, conclusion and to-do needs evidence: the exact bracketed ids (e.g. L12) of the lines that say it. Never state anything the transcript does not say. Never write raw labels like "Unidentified" in the notes.
        - terms: at most 10 in total, replacing less useful ones rather than adding: first names the transcript misspells (heard), then the people, places and jargon a reader would not know. Leave out what everyone knows (a famous company, index or politician) unless it was misheard. name is the correct spelling in the transcript's language (no translation in brackets); heard lists only the wrong forms the transcript used, and only of that same thing: a name said again and again in one spelling that context doesn't tie to a known one is a thing of its own, its own term with that spelling, not a mishearing of a similar name; note is a few words.
        - Write the meeting title and every summary, title, point, branch, conclusion and to-do in \(language), even when the transcript is in another language. Only term names keep the transcript's spelling.
        - Write about what was said, never about the transcript or recognition quality.
        - Use empty arrays when there is nothing. No markdown, no text outside the JSON.
        """
    }

    // MARK: Long meetings

    /// How a long meeting's final pass is split: over `splitMinutes`, into equal parts by time of at
    /// most `partMinutes`. One pass covered a 91-minute meeting but only the first hour of a 4-hour one.
    static let splitMinutes = 100.0
    static let partMinutes = 60.0
    static func parts(_ lines: [TranscriptLine]) -> [Range<Int>] {
        guard let first = lines.first?.t, let last = lines.last?.t else { return [] }
        let minutes = (last - first) / 60
        guard minutes > splitMinutes else { return [0..<lines.count] }
        let count = Int((minutes / partMinutes).rounded(.up))
        let length = (last - first) / Double(count)
        var bounds = [0]
        for k in 1..<count {
            let at = first + length * Double(k)
            if let i = lines.firstIndex(where: { $0.t >= at }), i > bounds.last! { bounds.append(i) }
        }
        bounds.append(lines.count)
        return zip(bounds, bounds.dropFirst()).map { $0..<$1 }
    }

    /// Each part's share of the topics: the merge keeps them as they are, so every part has some.
    static func partTopics(_ parts: Int) -> Int { max(2, maxTopics / max(1, parts)) }

    /// At most `count` of a part's `topics`, neighbours joined: a part's reply often has more topics
    /// than asked. Keeping the first ones lost the end of the part, and keeping some spread from first
    /// to last kept a topic's "(cont.)" stub at the part's end and dropped the topic itself. The same
    /// subject twice is joined first, under the first one's title; then the pair spanning the least
    /// time (to the next topic's start, or `end` for the last), as live notes do.
    static func thinned(_ topics: [NoteTopic], to count: Int, end: Double) -> [NoteTopic] {
        var topics = topics
        while topics.count > max(1, count) {
            let pairs = 0..<topics.count - 1
            func span(_ i: Int) -> Double { (i + 2 < topics.count ? topics[i + 2].start : end) - topics[i].start }
            let same = pairs.first { subject(topics[$0].title) == subject(topics[$0 + 1].title) }
            let i = same ?? pairs.min { span($0) < span($1) }!
            var one = joined(topics[i], topics[i + 1])
            if same != nil { (one.title, one.summary) = (topics[i].title, topics[i].summary) }
            topics[i] = one
            topics.remove(at: i + 1)
        }
        return topics
    }

    /// A topic title without a trailing bracket ("Budget (cont.)"): what it is about.
    static func subject(_ title: String) -> String {
        let t = title.trimmingCharacters(in: .whitespaces)
        guard let close = t.last, "\u{ff09})".contains(close), let open = t.lastIndex(where: { "\u{ff08}(".contains($0) }),
              open > t.startIndex else { return t }
        return t[..<open].trimmingCharacters(in: .whitespaces)
    }

    /// The whole meeting's title, summary, conclusions, to-dos and terms from its parts' notes (the
    /// replies as they came, with their evidence line ids). Asked to merge topics too, the model
    /// kept the first parts' and dropped the rest, so topics are joined in code.
    static func mergePrompt(parts: [String], lines: [TranscriptLine], language: String, voices: Bool) -> String {
        var p = """
        You keep notes for a meeting that has just ended. It was long, so each part was noted on its own; below are those notes, in time order (JSON; evidence ids are transcript lines, L1 the first). Merge them into the notes for the whole meeting.
        Write the notes in \(language). Return JSON only.


        """
        for (i, part) in parts.enumerated() { p += "Part \(i + 1) of \(parts.count):\n\(part)\n\n" }
        if let first = lines.first?.t, let last = lines.last?.t {
            p += "This meeting ran \(clock(last - first)). Return \"topics\": []: the parts' topics are kept as they are. Name and summarise the whole meeting, every part of it; keep each conclusion, to-do and term once, with the evidence ids it had (joined when you merge two).\n\n"
        }
        return p + format(language: language, voices: voices, final: true, frozen: 0)
    }

    /// Whether the notes' own words (summary, titles) are in `language`: Chinese, Japanese and
    /// Korean need a fair share of CJK, Persian needs Arabic/Persian script, other languages must not be mostly CJK.
    static func written(_ notes: MeetingNotes, in language: String) -> Bool {
        let text = ([notes.summary] + notes.topics.map(\.title)).joined()
        let letters = text.unicodeScalars.filter { $0.properties.isAlphabetic }
        guard !letters.isEmpty else { return true }
        let cjk = letters.filter { (0x3040...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }.count
        let wantsCJK = ["Chinese", "Japanese", "Korean"].contains { language.contains($0) }
        if wantsCJK { return cjk * 5 >= letters.count }
        if language.contains("Persian") || language.contains("Arabic") {
            let rtl = letters.filter(isRTLScalar).count
            return rtl * 5 >= letters.count
        }
        return cjk * 2 < letters.count
    }

    /// The current notes as sent back to the model (no bookkeeping fields).
    private struct Compact: Encodable {
        let title: String?
        let summary: String
        let topics: [Topic]
        let conclusions: [String]
        let todos: [String]
        let terms: [NoteTerm]
        struct Topic: Encodable {
            let start: Double
            let title: String
            let summary: String
            let points: [String]
            let fishbone: Fishbone?
        }
        /// `from`: the first topic sent (earlier ones go as a list of titles).
        init(_ n: MeetingNotes, from: Int = 0) {
            title = n.title
            summary = n.summary
            topics = n.topics.dropFirst(from).map { Topic(start: $0.start, title: $0.title, summary: $0.summary, points: $0.points, fishbone: $0.fishbone) }
            conclusions = n.conclusions.map(\.text)
            todos = n.todos.map(\.text)
            terms = n.terms
        }
    }

    // MARK: Parse

    /// Lenient: missing keys become empty, evidence ids are checked against the transcript.
    static func parse(_ raw: String, times: [Double], startedAt: Double) -> MeetingNotes? {
        let lineCount = times.count
        var text = raw
        if let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}") { text = String(text[a...b]) }
        guard let data = text.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func str(_ v: Any?) -> String { (v as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "" }
        func num(_ v: Any?) -> Double? { (v as? NSNumber)?.doubleValue ?? (v as? String).flatMap(Double.init) }
        func lineNumbers(_ v: Any?) -> Set<Int> {
            let ids = (v as? [Any])?.compactMap { $0 as? String } ?? []
            return Set(ids.compactMap { id -> Int? in
                guard let n = Int(id.drop(while: { !$0.isNumber })), n >= 1, n <= lineCount else { return nil }
                return n
            })
        }
        func support(_ v: Any?) -> Int { lineNumbers(v).count }
        /// When it was first said: the earliest evidence line.
        func time(_ v: Any?) -> Double? { lineNumbers(v).min().map { times[$0 - 1] } }
        var n = MeetingNotes()
        n.summary = str(root["summary"])
        let title = str(root["title"]).trimmingCharacters(in: CharacterSet(charactersIn: "\"“”「」《》"))
        n.title = title.isEmpty ? nil : title
        n.topics = (root["topics"] as? [[String: Any]] ?? []).compactMap { t in
            let title = str(t["title"])
            guard !title.isEmpty else { return nil }
            var fish: Fishbone?
            if let f = t["fishbone"] as? [String: Any] {
                let branches = Array((f["branches"] as? [[String: Any]] ?? []).compactMap { b -> FishboneBranch? in
                    let label = str(b["label"])
                    let ev = support(b["evidence"])
                    let prev = (b["support"] as? Int) ?? (b["support"] as? NSNumber)?.intValue ?? 0
                    let bt = time(b["evidence"]) ?? num(b["t"])
                    // From its lines, as a point's: the model's own "t" came back past the meeting's end.
                    return label.isEmpty ? nil : FishboneBranch(label: label, detail: str(b["detail"]), t: bt,
                                                                support: ev > 0 ? ev : (bt != nil ? max(0, prev) : 0))
                }.prefix(5))
                let question = str(f["question"])
                if branches.count >= 2, !question.isEmpty || branches.contains(where: { $0.support > 0 }) {
                    fish = Fishbone(question: question, branches: branches)
                }
            }
            // Points come as {"text", "evidence"} (or plain strings from older replies).
            var points: [String] = [], pointTimes: [Double?] = []
            for p in t["points"] as? [Any] ?? [] {
                let text = (p as? [String: Any]).map { str($0["text"]) } ?? str(p)
                guard !text.isEmpty else { continue }
                points.append(text)
                pointTimes.append((p as? [String: Any]).flatMap { time($0["evidence"]) })
            }
            // When it was first said, from its lines: the model's own `start` drifts by tens of
            // minutes in a long meeting (a topic said at 51-85 min came back as starting at 23).
            let said = ([time(t["evidence"])] + pointTimes).compactMap { $0 }.min()
            return NoteTopic(start: said ?? num(t["start"]) ?? startedAt, title: title, summary: str(t["summary"]),
                             points: points, fishbone: fish,
                             pointTimes: pointTimes.contains { $0 != nil } ? pointTimes : nil)
        }
        func items(_ key: String) -> [NoteItem] {
            (root[key] as? [[String: Any]] ?? []).compactMap { i in
                let text = str(i["text"])
                let owner = str(i["owner"])
                return text.isEmpty ? nil : NoteItem(text: text, owner: owner.isEmpty ? nil : owner, support: support(i["evidence"]),
                                                     t: time(i["evidence"]))
            }
        }
        n.conclusions = items("conclusions")
        n.todos = items("todos")
        n.terms = (root["terms"] as? [[String: Any]] ?? []).compactMap { t in
            let name = str(t["name"])
            let heard = (t["heard"] as? [Any] ?? []).map(str).filter { !$0.isEmpty && $0 != name }
            return name.isEmpty ? nil : NoteTerm(name: name, note: str(t["note"]), heard: heard)
        }
        // The model keeps every term it ever had: bound the glossary, keeping the misheard ones.
        if n.terms.count > 20 { n.terms = Array(NoteTerm.ordered(n.terms).prefix(20)) }
        return n.isEmpty ? nil : n
    }
}
