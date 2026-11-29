import Foundation

/// What the last look at the AI service found, step by step: can this Mac reach it, does it take
/// the key, does the text model answer. A failed step stops the ones after it, so the settings can
/// say exactly where it broke and offer the one thing that fixes it.
///
/// Most of the time the answer comes from real requests (notes, translation): every call reports
/// back here, so a meeting keeps the steps current without any extra request. An explicit check
/// runs only when the service, model or key changes, at launch, on "Check again", and when the network
/// comes back after the service was unreachable or region-blocked.
struct AICheck: Equatable {
    enum StepID: String, CaseIterable { case reach, key, text }

    enum Reason: String, CaseIterable {
        case unreachable, blocked, badAddress, invalidKey, apiDisabled, mgmtKey, noCredit, noModel, noJSON, busy, serverError
    }

    enum State: Equatable {
        case running
        /// `seconds` of the request that proved it; nil when it came with another step's request.
        case ok(seconds: Double?)
        /// 429: the service is busy but the key works. Counts as passed.
        case busy
        case fail(Reason, code: Int? = nil)
        case skipped
        /// Nothing has proven it yet (OpenRouter's key check never calls the text model).
        case untested
    }

    struct Step: Equatable {
        let id: StepID
        var state: State
    }

    /// Where the proxy stands when the service can't be reached: only read, to word the hint.
    enum ProxyHint: Equatable {
        /// A system proxy is on, and the service still can't be reached.
        case systemOn
        /// Nothing in the system settings, but a proxy app listens on this port.
        case appRunning(port: Int)
        case none
    }

    var steps: [Step] = StepID.allCases.map { Step(id: $0, state: .untested) }
    /// When the newest result came in.
    var at: Date?
    /// The newest result came from a real request in a meeting, not from a check.
    var passive = false
    var proxy: ProxyHint?
    /// The service is on the local network and macOS holds the connection back: the local network
    /// permission is off, so the fix is in System Settings, not the server.
    var localNetworkDenied = false
    /// OpenRouter only: dollars left (the smaller of the key's limit and the account's credits).
    var balance: Double?
    /// A custom service: how long one real sentence took, and whether the model thought first.
    var translate: Speed?
    /// A custom service that recognizes the meeting: whether its speech model took audio.
    var hear: Hearing?
    /// A custom service whose notes go to another model or server: how that one answered. nil
    /// while notes use the translation model (then `steps` say it all). A notes failure doesn't
    /// stop translation: `failure` and `passed` stay about translation.
    var notes: Notes?

    enum Notes: Equatable {
        case running
        case ok(seconds: Double)
        case fail(Reason, code: Int? = nil)
        var ok: Bool { if case .ok = self { true } else { false } }
        var reason: Reason? { if case .fail(let r, _) = self { r } else { nil } }
    }

    struct Speed: Equatable {
        let seconds: Double
        let thinks: Bool
        /// A sentence that takes this long often misses the 6 s a translation is given and falls
        /// back to Google.
        static let slowAfter = 3.0
        var slow: Bool { thinks || seconds >= Self.slowAfter }
    }

    enum Hearing: Equatable {
        case ok(seconds: Double)
        case unreachable
        /// Its server is on the local network and the local network permission is off.
        case localNetworkDenied
        case fail(code: Int?)
        var ok: Bool { if case .ok = self { true } else { false } }
    }

    /// Text works but every sentence is slow (a thinking model): translations will fall back.
    var slow: Bool { failure == nil && translate?.slow == true }

    static let lowBalance = 0.5

    subscript(_ id: StepID) -> State {
        get { steps.first { $0.id == id }?.state ?? .untested }
        set { if let i = steps.firstIndex(where: { $0.id == id }) { steps[i].state = newValue } }
    }

    /// The first step that failed, and why.
    var failure: (step: StepID, reason: Reason, code: Int?)? {
        for s in steps { if case .fail(let r, let code) = s.state { return (s.id, r, code) } }
        return nil
    }

    var running: Bool { steps.contains { $0.state == .running } || notes == .running }
    /// Translation works but the notes' own model or server doesn't (a busy one fixes itself).
    var notesFailed: Bool { notes?.reason.map { $0 != .busy } ?? false }
    var busy: Bool { steps.contains { $0.state == .busy } }
    /// Every step passed (busy counts; a step nothing has tested yet does not block).
    var passed: Bool { at != nil && failure == nil && !running }
    var lowBalance: Bool { (balance ?? .infinity) < Self.lowBalance }

    /// Something only the user can fix (a busy service fixes itself).
    var needsUser: Bool {
        guard let f = failure else { return lowBalance }
        return f.reason != .busy && f.reason != .serverError
    }

    /// `step` failed and the ones after it were never reached. `reached`: a reply came back, so
    /// the steps before it passed (false when nothing was sent, like a management key).
    mutating func fail(_ step: StepID, _ reason: Reason, code: Int? = nil, reached: Bool = true) {
        var after = false
        for i in steps.indices {
            if steps[i].id == step { steps[i].state = .fail(reason, code: code); after = true }
            else if after { steps[i].state = .skipped }
            else if reached, !Self.isOK(steps[i].state) { steps[i].state = .ok(seconds: nil) }
        }
        if reason != .unreachable && reason != .blocked { proxy = nil; localNetworkDenied = false }
    }

    /// One request proved every step up to `step` (a chat proves the address, the key and the
    /// model). Clears what failed before; steps after it that were skipped are open again.
    mutating func pass(upTo step: StepID, seconds: Double?) {
        var after = false
        for i in steps.indices {
            if after {
                if steps[i].state == .skipped { steps[i].state = .untested }
            } else if steps[i].id == step {
                steps[i].state = .ok(seconds: seconds)
                after = true
            } else if !Self.isOK(steps[i].state) {
                steps[i].state = .ok(seconds: nil)
            }
        }
        proxy = nil
        localNetworkDenied = false
    }

    /// Something only System Settings › Privacy & Security › Local Network fixes.
    var needsLocalNetwork: Bool {
        (failure?.reason == .unreachable && localNetworkDenied) || hear == .localNetworkDenied
    }

    static func isOK(_ s: State) -> Bool { if case .ok = s { true } else { false } }

    /// The step a check's first request was proving: OpenRouter reads key info, the
    /// others ask the text model directly.
    static func firstStep(_ provider: AIProvider.Kind) -> StepID {
        provider == .openrouter ? .key : .text
    }

    /// Which step a failed request stops at, and why. `step` is the step the request was proving
    /// (the key for a key-info request, the text model for a chat).
    static func classify(_ failure: AIError, at step: StepID) -> (StepID, Reason, Int?)? {
        switch failure {
        case .network, .timeout: return (.reach, .unreachable, nil)
        case .regionBlocked: return (.reach, .blocked, 403)
        case .apiDisabled: return (.key, .apiDisabled, 403)
        case .invalidKey: return (.key, .invalidKey, nil)
        case .rateLimited: return (step, .busy, nil)
        case .http(402): return (.key, .noCredit, 402)
        case .http(let code) where code == 400 || code == 404: return (step == .key ? .key : .text, step == .key ? .serverError : .noModel, code)
        case .http(let code) where code >= 500: return (step, .serverError, code)
        case .http(let code): return (step, .serverError, code)
        case .noKey, .hijacked, .parse: return nil
        }
    }

    /// The prefix of a key says whose it is: `AIza` or `AQ.` Google Gemini, `sk-or-` OpenRouter,
    /// `sk-payg` ZenMux, `sk-mgmt` ZenMux's management key (it can't call models). nil: nothing to tell.
    static func owner(ofKey key: String) -> (service: AIProvider.Kind, management: Bool)? {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if k.hasPrefix("AIza") || k.hasPrefix("AQ.") { return (.gemini, false) }
        if k.hasPrefix("sk-or-") { return (.openrouter, false) }
        if k.hasPrefix("sk-payg") { return (.zenmux, false) }
        if k.hasPrefix("sk-mgmt") { return (.zenmux, true) }
        return nil
    }

    /// Model ids in a `/models` reply, as listed (nil when the reply can't be read).
    /// Also strips Google's leading `models/` prefix so `gemini-3.5-flash-lite` matches `models/gemini-3.5-flash-lite`.
    static func listedModels(_ data: Data) -> Set<String>? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else { return nil }
        var ids: Set<String> = []
        for m in list {
            guard let id = m["id"] as? String, !id.isEmpty else { continue }
            ids.insert(id)
            if id.hasPrefix("models/") { ids.insert(String(id.dropFirst("models/".count))) }
        }
        return ids.isEmpty ? nil : ids
    }

    /// OpenRouter: dollars left from `/key` (`limit_remaining`, null without a key limit) and
    /// `/credits` (bought minus used); the smaller one is what the next meeting can spend.
    static func balance(key: [String: Any]?, credits: [String: Any]?) -> Double? {
        let k = (key?["data"] as? [String: Any])?["limit_remaining"] as? Double
        var c: Double?
        if let d = credits?["data"] as? [String: Any], let total = d["total_credits"] as? Double,
           let used = d["total_usage"] as? Double { c = total - used }
        switch (k, c) {
        case let (a?, b?): return min(a, b)
        case let (a?, nil): return a
        case let (nil, b?): return b
        default: return nil
        }
    }

    // MARK: Words

    static func title(_ id: StepID, host: String) -> String {
        switch id {
        case .reach: L("Reach \(host)")
        case .key: L("Key works")
        case .text: L("Notes and translation")
        }
    }

    /// Why the failed step failed, in one sentence. `model`: the text model in use.
    func message(service: String, host: String, model: String) -> String? {
        guard let f = failure else { return busy ? L("\(service) is busy right now; the key is fine. Meetings retry automatically.") : nil }
        switch f.reason {
        case .unreachable where localNetworkDenied: return L("Dragonfly isn't allowed on the local network, so it can't reach \(host).")
        case .unreachable: return L("This Mac can't reach \(host).")
        case .blocked: return L("\(service) blocked access from this network (HTTP 403). Enable a VPN or system proxy, or switch to ParsPack AI Studio or Offline mode.")
        case .badAddress: return L("The address must use https; services on this Mac or your local network can use http.")
        case .invalidKey: return L("\(service) says this key is invalid. It may be incomplete or deleted.")
        case .apiDisabled: return L("\(service) recognized this key, but Vertex AI API is disabled on its Google Cloud project. Enable Vertex AI API in Google Cloud Console, or use an AI Studio key or ParsPack AI Studio.")
        case .mgmtKey: return L("This is a ZenMux management key, which can't call models. Paste a key that starts with sk-payg.")
        case .noCredit: return L("Your \(service) balance has run out.")
        case .noModel: return L("\(service) doesn't have the model \(model).")
        case .noJSON: return L("This service doesn't support JSON, so notes can't be written. Translation still works.")
        case .busy: return L("\(service) is busy right now; the key is fine. Meetings retry automatically.")
        case .serverError: return L("\(service) has a temporary error (HTTP \(f.code ?? 0)). Try again shortly.")
        }
    }

    /// Why translations are slow, and what to do (a custom service). `googleOff`: "Send audio and text
    /// only to your service" is on, so a sentence that takes too long isn't handed to Google.
    func slowLine(googleOff: Bool = false) -> String? {
        guard slow, let t = translate else { return nil }
        let secs = String(format: "%.1f", t.seconds)
        if googleOff {
            return t.thinks ? L("This model thinks before answering: one sentence takes \(secs) s, and anything over 6 s isn't waited for. Turn thinking off on the server, or pick a model that doesn't think.")
                : L("One sentence takes \(secs) s, and anything over 6 s isn't waited for. A smaller model will be faster.")
        }
        return t.thinks ? L("This model thinks before answering: one sentence takes \(secs) s, and anything over 6 s falls back to Google. Turn thinking off on the server, or pick a model that doesn't think.")
            : L("One sentence takes \(secs) s, and anything over 6 s falls back to Google. A smaller model will be faster.")
    }

    /// The notes' own model or server's problem, in one sentence. `sharedKey`: notes use the
    /// translation key, so a refused key wants one of their own.
    func notesLine(host: String, model: String, sharedKey: Bool) -> String? {
        guard let reason = notes?.reason else { return nil }
        switch reason {
        case .invalidKey, .apiDisabled, .mgmtKey:
            return sharedKey ? L("\(host) doesn't accept the key above. Give it its own.") : L("\(host) says this key is invalid. It may be incomplete or deleted.")
        case .unreachable: return L("This Mac can't reach \(host).")
        case .blocked: return L("\(host) blocked access from this network (HTTP 403). Enable a VPN or system proxy, or switch to ParsPack AI Studio or Offline mode.")
        case .badAddress: return L("The address must use https; services on this Mac or your local network can use http.")
        case .noCredit: return L("Your \(host) balance has run out.")
        case .noModel: return L("\(host) doesn't have the model \(model).")
        case .noJSON: return L("This model didn't return JSON, so it can't write notes. Try a general-purpose model.")
        case .busy: return nil
        case .serverError:
            if case .fail(_, let code) = notes { return L("\(host) has a temporary error (HTTP \(code ?? 0)). Try again shortly.") }
            return nil
        }
    }

    /// The speech model's problem, in one sentence.
    func hearLine(host: String, model: String) -> String? {
        switch hear {
        case .unreachable?: return L("This Mac can't reach \(host); meetings use on-device recognition for now.")
        case .localNetworkDenied?: return L("Dragonfly isn't allowed on the local network, so it can't reach \(host). Meetings use this Mac's recognition for now.")
        case .fail(let code)?: return L("\(model) didn't accept the audio (HTTP \(code ?? 0)); meetings use on-device recognition for now.")
        default: return nil
        }
    }

    /// The proxy line under "can't reach": what this Mac's proxy looks like, and what to do.
    func proxyLine(service: String, host: String) -> String? {
        // A server on this Mac or the local network: a proxy has nothing to do with it.
        guard failure?.reason == .unreachable || failure?.reason == .blocked,
              let proxy, !AIProvider.isNearby(host) else { return nil }
        switch proxy {
        case .systemOn: return L("A proxy is on but it still can't connect. Try another server, or check that your proxy app routes \(host).")
        // As text: a number would be grouped ("7,890").
        case .appRunning(let port): return L("A proxy app is running (port \(String(port))), but the system proxy is off. Turn on “System Proxy” in the proxy app.")
        case .none: return L("No proxy is enabled on this Mac. A VPN or system proxy may be required to reach \(service).")
        }
    }

    /// "OpenRouter balance is almost used up ($0.40 left)" when it is.
    func balanceLine(service: String) -> String? {
        guard lowBalance, let balance else { return nil }
        let left = String(format: "%.2f", max(0, balance))
        return L("\(service) balance is almost used up ($\(left) left)")
    }

    /// Debug and logs: "reach=ok key=fail(invalidKey) text=skipped".
    var summary: String {
        steps.map { s -> String in
            let v: String = switch s.state {
            case .running: "running"
            case .ok(let sec): sec.map { "ok(\(String(format: "%.1f", $0))s)" } ?? "ok"
            case .busy: "busy"
            case .fail(let r, let code): "fail(\(r.rawValue)\(code.map { " \($0)" } ?? ""))"
            case .skipped: "skipped"
            case .untested: "untested"
            }
            return "\(s.id.rawValue)=\(v)"
        }.joined(separator: " ") + (proxy.map { " proxy=\($0)" } ?? "") + (localNetworkDenied ? " localNetwork=denied" : "") + (balance.map { " balance=\(String(format: "%.2f", $0))" } ?? "")
            + (passive ? " passive" : "")
            + (translate.map { " translate=\(String(format: "%.1f", $0.seconds))s\($0.thinks ? " thinks" : "")" } ?? "")
            + (hear.map { " hear=\($0)" } ?? "")
            + (notes.map { " notes=\($0)" } ?? "")
    }
}
