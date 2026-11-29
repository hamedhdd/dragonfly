import Foundation

/// How meetings are listed in the records window (Mac) and the records tab (iOS).
enum RecordList {
    /// / / / then one group per month, newest first.
    static func groups(_ sessions: [Session]) -> [(title: String, sessions: [Session])] {
        let cal = Calendar.current
        var out: [(title: String, sessions: [Session])] = []
        for s in sessions {
            let d = s.startedAt
            let title: String
            if cal.isDateInToday(d) { title = L("Today") }
            else if cal.isDateInYesterday(d) { title = L("Yesterday") }
            else if cal.isDate(d, equalTo: Date(), toGranularity: .weekOfYear) { title = L("This Week") }
            else if cal.isDate(d, equalTo: Date(), toGranularity: .year) { title = dateText(d, "MMMM") }
            else { title = dateText(d, "yMMMM") }
            if out.last?.title == title { out[out.count - 1].sessions.append(s) } else { out.append((title, [s])) }
        }
        return out
    }
    static func when(_ s: Session) -> String {
        let cal = Calendar.current
        return dateText(s.startedAt, cal.isDateInToday(s.startedAt) || cal.isDateInYesterday(s.startedAt) ? "HHmm"
            : cal.isDate(s.startedAt, equalTo: Date(), toGranularity: .weekOfYear) ? "EEE" : "MMMd")
    }
    /// Notes titles often start with the day ( 11 2 ); under a heading that only
    /// pushes the real title out of the row.
    static func listTitle(_ s: Session) -> String {
        let title = s.displayTitle
        for prefix in [dateText(s.startedAt, "MMMd"), dateText(s.startedAt, "MMMMd")] where title.hasPrefix(prefix) {
            let rest = title.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces)
            if !rest.isEmpty { return rest }
        }
        return title
    }
    /// In person: the room mic and the Mac's audio both brought in the other side's lines, so each
    /// one says where it was heard. Derived from the lines (`via`), not stored: a meeting that only
    /// heard one side reads as before.
    static func heardBoth(_ lines: [TranscriptLine]) -> Bool {
        var room = false, mac = false
        for l in lines where l.speaker == "them" {
            if l.via == "room" { room = true } else { mac = true }
            if room && mac { return true }
        }
        return false
    }
    /// Lines of the other side's where the place changes from the line before: their label shows again.
    static func placeStarts(_ lines: [TranscriptLine]) -> Set<String> {
        var out: Set<String> = [], last: String??
        for l in lines {
            let key: String? = l.speaker == "me" ? "me" : l.via
            if l.speaker != "me", key != last { out.insert(l.id) }
            last = key
        }
        return out
    }
    /// Where a line of the other side's was heard, in a meeting that heard both.
    static func place(_ l: TranscriptLine) -> String { l.via == "room" ? L("In room") : L("Online") }

    /// Still on the stored default title: not renamed, and no notes title to show.
    static func untitled(_ s: Session) -> Bool {
        !(s.renamed ?? !Session.isDefaultTitle(s.title)) && (s.notes?.title ?? "").isEmpty && s.sourceFile == nil
    }

    static func length(_ s: Session) -> String {
        let mins = Int(s.duration / 60)
        if mins < 1 { return L("Under 1 min") }
        return mins < 60 ? L("\(mins) min") : mins % 60 == 0 ? L("\(mins / 60) h") : L("\(mins / 60) h \(mins % 60) min")
    }

    /// → (short) or → , from the most common pair among the lines.
    static func pair(_ s: Session, short: Bool) -> String? {
        let pairs = Dictionary(grouping: s.lines.filter { $0.speaker != "me" }, by: { "\(lang($0.srcLang))|\(lang($0.dstLang))" })
        guard let top = pairs.max(by: { $0.value.count < $1.value.count })?.key else { return nil }
        let p = top.split(separator: "|").map(String.init)
        guard p.count == 2, p[0] != p[1] else { return nil }
        func name(_ c: String) -> String {
            let names = ["en": L("English"), "ja": L("Japanese"), "zh-CN": L("Chinese"), "zh-TW": L("Trad. Chinese"), "ko": L("Korean"),
                         "es": L("Spanish"), "fr": L("French"), "de": L("German"), "pt": L("Portuguese")]
            guard let n = names[c] else { return c.uppercased() }
            guard short else { return n }
            return uiIsChinese ? String(n.prefix(1)) : c == "zh-TW" ? "ZH-TW" : String(c.prefix(2)).uppercased()
        }
        return "\(name(p[0])) → \(name(p[1]))"
    }

    private static func lang(_ code: String) -> String {
        let base = String(code.split(whereSeparator: { $0 == "-" || $0 == "_" }).first ?? "")
        return base == "zh" ? (code.contains("Hant") || code.hasSuffix("TW") || code.hasSuffix("HK") ? "zh-TW" : "zh-CN") : base
    }
}
