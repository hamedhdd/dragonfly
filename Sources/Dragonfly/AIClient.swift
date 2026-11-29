import Foundation
import Security

// MARK: - API key (local file)

/// The user's AI keys, one file per service (`ai-key-<service>`) only this user
/// can read (0600, folder 0700) under Application Support, left out of backups. Never written to
/// UserDefaults, logs or exports.
///
/// Not the Keychain for now: ad-hoc builds change cdhash on every rebuild and would prompt for the
/// login password after every rebuild. Legacy Keychain items under `ir.silversky.dragonfly` are
/// migrated once if present.
enum AIKey {
    private static var cached: [String: String?] = [:]

    /// Tests only: keep the key in this folder instead, and leave the Keychain alone, so a test
    /// run never touches the user's real key.
    static var folderOverride: URL? { didSet { cached = [:] } }

    private static var folder: URL {
        folderOverride ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent(DevBuild.supportFolder)
    }
    private static func file(_ service: String) -> URL {
        folder.appendingPathComponent("ai-key-\(service)")
    }

    static func read(_ service: String = "gemini") -> String? {
        if let hit = cached[service] { return hit }
        var value = (try? String(contentsOf: file(service), encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if value?.isEmpty ?? true { value = nil }
        if value == nil, service == "gemini", folderOverride == nil, let old = LegacyKeychain.take(account: service) {
            value = old
            write(old, service)
        }
        cached[service] = .some(value)
        return value
    }

    @discardableResult
    static func save(_ key: String, _ service: String = "gemini") -> Bool {
        let ok = write(key, service)
        cached[service] = .some(ok ? key : nil)
        return ok
    }

    static func remove(_ service: String = "gemini") {
        try? FileManager.default.removeItem(at: file(service))
        if service == "gemini", folderOverride == nil { LegacyKeychain.delete(account: service) }
        cached[service] = .some(nil)
    }

    @discardableResult
    private static func write(_ key: String, _ service: String) -> Bool {
        let file = file(service)
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try fm.setAttributes([.posixPermissions: 0o700], ofItemAtPath: folder.path)
            // Create it 0600 before the key goes in, so it is never readable by others.
            if !fm.fileExists(atPath: file.path) {
                guard fm.createFile(atPath: file.path, contents: nil, attributes: [.posixPermissions: 0o600]) else {
                    debugLog("ai key: could not create the key file")
                    return false
                }
            }
            try fm.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path)
            #if os(iOS)
            // Readable after the first unlock: listening goes on on the lock screen, and a meeting
            // started from the Action Button while locked still needs the key for the notes.
            try Data(key.utf8).write(to: file, options: .completeFileProtectionUntilFirstUserAuthentication)
            #else
            try Data(key.utf8).write(to: file)
            #endif
            var url = file
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? url.setResourceValues(values)
            return true
        } catch {
            debugLog("ai key: save failed \(error.localizedDescription)")
            return false
        }
    }

    /// Optional Keychain migration under service `ir.silversky.dragonfly`.
    private enum LegacyKeychain {
        private static func query(account: String) -> [String: Any] {
            [kSecClass as String: kSecClassGenericPassword,
             kSecAttrService as String: "ir.silversky.dragonfly",
             kSecAttrAccount as String: account]
        }

        static func take(account: String) -> String? {
            var exists = query(account: account)
            exists[kSecReturnAttributes as String] = true
            guard SecItemCopyMatching(exists as CFDictionary, nil) == errSecSuccess else { return nil }
            var q = query(account: account)
            q[kSecReturnData as String] = true
            q[kSecMatchLimit as String] = kSecMatchLimitOne
            var out: AnyObject?
            guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
                  let key = (out as? Data).flatMap({ String(data: $0, encoding: .utf8) }), !key.isEmpty else { return nil }
            delete(account: account)
            debugLog("ai key: moved from the Keychain to the key file")
            return key
        }

        static func delete(account: String) { SecItemDelete(query(account: account) as CFDictionary) }
    }

    /// "AIz••••••••••••3f9a" for display.
    static func masked(_ key: String) -> String {
        guard key.count > 8 else { return "sk-…" }
        return String(key.prefix(3)) + String(repeating: "•", count: 12) + String(key.suffix(4))
    }
}

// MARK: - AI error

enum AIError: Error, Equatable {
    case noKey, invalidKey, apiDisabled, regionBlocked, rateLimited, hijacked, timeout, http(Int), network, parse
}

// MARK: - AI client

/// The one AI client for the whole app: Google Gemini (default, including Vertex AI Express `AQ.…`),
/// ParsPack AI Studio, local Offline Whisper, OpenRouter, ZenMux, or another OpenAI-compatible
/// service (`AIProvider`), whichever settings name. Request *starts* go through one gate in
/// priority order (speak-back, translation, notes), spaced for the service.
@MainActor
final class AIClient: ObservableObject {
    typealias Failure = AIError

    enum Priority: Int, Comparable {
        case speak = 0, translate = 1, notes = 2
        static func < (a: Priority, b: Priority) -> Bool { a.rawValue < b.rawValue }
    }

    enum KeyState: Equatable {
        case none
        case unchecked
        case checking
        case ok(seconds: Double)
        case invalid
        case unreachable(String)
    }

    static let models = AIProvider.gemini.textModels.map(\.id)

    #if DRAGONFLY_IOS
    static let userAgent = "Dragonfly-iOS/1.0"
    #else
    static let userAgent = "Dragonfly/1.0"
    #endif

    /// A chat reply whose text holds a JSON object (a fence or a sentence around it is fine).
    static func answersJSON(_ root: [String: Any]?) -> Bool {
        let message = ((root?["choices"] as? [[String: Any]])?.first?["message"]) as? [String: Any]
        guard let text = message?["content"] as? String,
              let a = text.firstIndex(of: "{"), let b = text.lastIndex(of: "}"), a < b,
              let data = String(text[a...b]).data(using: .utf8) else { return false }
        return (try? JSONSerialization.jsonObject(with: data)) is [String: Any]
    }

    private static let hijackPrefixes = [
        "As an AI language model",
        "I cannot provide",
        "\u{6839}\u{636e}\u{73b0}\u{6709}\u{68c0}\u{7d22}\u{8bc1}\u{636e}",
        "\u{6682}\u{672a}\u{627e}\u{5230}\u{8db3}\u{591f}\u{53ef}\u{9760}\u{7684}\u{4fe1}\u{606f}",
        "\u{6839}\u{636e}\u{68c0}\u{7d22}",
        "\u{4f5c}\u{4e3a}\u{4e00}\u{4e2a}\u{4eba}\u{5de5}\u{667a}\u{80fd}\u{8bed}\u{8a00}\u{6a21}\u{578b}",
    ]

    @Published private(set) var keyState: KeyState
    @Published private(set) var rateLimitedAt: Date?
    /// Step by step, where the service stands (`keyState` is its short form for older callers).
    @Published private(set) var aiCheck = AICheck()
    /// The last time the room voice spoke (or failed to) through this service.
    @Published private(set) var lastVoice: (ok: Bool, at: Date)?
    /// The service's text models from its `/models`, recommended first (empty until fetched).
    @Published private(set) var catalog: [String] = []
    /// The service's audio-capable models from its `/models`, recommended first.
    @Published private(set) var hearCatalog: [String] = []
    /// Every model id the service lists, to tell whether the chosen one still exists.
    private var listed: Set<String>?
    /// Reads this device's proxy settings to word the "can't reach" hint (never used to connect).
    var proxyHint: (() async -> AICheck.ProxyHint)?
    /// Whether the local network permission holds back a connection to this address (Mac only;
    /// asked only after a request to a local network server failed).
    var localNetworkProbe: ((URL) async -> Bool)?

    /// Debug control only: the next checks end this way (for screenshots of every state).
    var simulateCheck: AICheck.Reason?
    /// Debug control only: report this OpenRouter balance instead of the real one.
    var simulateBalance: Double?
    /// Debug control only: a server that can't be reached is held back by the local network permission.
    var simulateLocalNetwork = false
    /// The service in use, its address and models. Set by the app from settings.
    var config: () -> AIConfig = { .default }
    var provider: AIProvider { config().provider }

    /// Debug control only: make every chat call fail this way.
    var simulate: AIError?

    /// Debug control only: act as if there were no key, without touching the key file.
    var hideKey = false

    /// Tests swap in a session with a stub protocol.
    var session: URLSession = .shared

    var hasKey: Bool { key != nil }
    /// The key for the service in use. A service on this computer or the local network (offline or custom) needs none: "".
    var key: String? {
        if hideKey { return nil }
        let c = config()
        let saved = AIKey.read(c.provider.id.rawValue)
        if saved == nil, let base = c.base, AIProvider.isNearby(base.absoluteString) { return "" }
        return saved
    }
    /// The key notes are sent with: with "Another service", their own key file if there is one, else the
    /// translation key ("Empty: the key above").
    var notesKey: String? {
        let c = config()
        guard c.notesOwnService, !hideKey, let own = AIKey.read(Self.notesKeyName) else { return key }
        return own
    }
    /// Notes have a key file of their own ("Another service" only).
    var notesHasOwnKey: Bool { config().notesOwnService && AIKey.read(Self.notesKeyName) != nil }
    /// The key file of the custom service's notes server.
    static let notesKeyName = "custom-notes"

    /// The key is known to work (or at least not known to be bad): notes and translation.
    var usable: Bool { hasKey && keyState != .invalid }
    /// Voices in the room from this service (else the device's voice).
    var speaks: Bool { usable && config().hasVoices }
    /// Cloud audio understanding (Gemini, ParsPack, Offline, OpenRouter, ZenMux).
    var hearsAudio: Bool { usable && config().hearsAudio }
    /// The meeting recognized by the custom service's speech model (`/audio/transcriptions`) instead of on this Mac.
    var transcribes: Bool { usable && config().transcribes }
    /// Which servers refused `chat_template_kwargs` once (by host): leave it out there until settings change.
    private var noTemplateKwargs: Set<String> = []
    /// Notes' own server's text models from its `/models` (empty while notes share translation's address).
    @Published private(set) var notesCatalog: [String] = []

    init() {
        keyState = AIKey.read() == nil ? .none : .unchecked
    }

    /// True when using a Google Cloud Vertex AI Express Mode API key (`AQ.…`) with Google Gemini.
    nonisolated static func isVertexExpress(_ c: AIConfig, _ key: String) -> Bool {
        c.provider.id == .gemini && key.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("AQ.")
    }

    /// Settings switched service, address or model: forget the old state and check again.
    func reconfigure() {
        settingsGeneration += 1
        noTemplateKwargs = []
        recheck?.cancel()
        catalog = []
        hearCatalog = []
        listed = nil
        notesCatalog = []
        aiCheck = AICheck()
        lastVoice = nil
        keyState = hasKey ? .unchecked : .none
        // A custom service's check is two real requests (and a hear one): fields saved one after
        // another check once, not once each.
        if hasKey {
            let wait = config().provider.id == .custom ? 0.8 : 0
            recheck = Task { [weak self] in
                if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                guard !Task.isCancelled else { return }
                await self?.check()
            }
        }
    }
    private var recheck: Task<Void, Never>?
    /// Bumped when settings change: a request sent to the service before says nothing about the new one.
    private var settingsGeneration = 0

    // MARK: Key

    /// Saves the key and checks it with the cheapest possible request.
    func setKey(_ raw: String) async {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty else { return }
        if hideKey { debugLog("ai key: not saved while hidden (debug)"); keyState = .invalid; return }
        AIKey.save(k, provider.id.rawValue)
        await check()
    }

    /// Notes' own key ("Another service"): saved, then everything checked again.
    func setNotesKey(_ raw: String) async {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !k.isEmpty, !hideKey else { return }
        AIKey.save(k, Self.notesKeyName)
        await check()
    }

    /// Notes go back to the translation key.
    func removeNotesKey() {
        AIKey.remove(Self.notesKeyName)
        Task { await check() }
    }

    func removeKey() {
        AIKey.remove(provider.id.rawValue)
        catalog = []
        hearCatalog = []
        listed = nil
        aiCheck = AICheck()
        keyState = hasKey ? .unchecked : .none
    }

    /// The service's name for messages ("this service" for a custom address) and its host.
    var serviceName: String { provider.id == .custom ? L("this service") : provider.name }
    /// Who a status line names: a custom service by its address, which says more than "this service"
    /// and reads right in "The … key doesn't work".
    var serviceLabel: String { provider.id == .custom && !serviceHost.isEmpty ? serviceHost : serviceName }
    var serviceHost: String {
        if let k = key, Self.isVertexExpress(config(), k) { return "aiplatform.googleapis.com" }
        return config().base?.host ?? provider.base?.host ?? ""
    }

    /// The cheapest requests that prove each step: OpenRouter's key info (plus its credits, for
    /// the balance); else one short reply from the chosen model. A custom service must also return
    /// JSON (the notes need it). The model list then tells whether the chosen text model still exists.
    func check() async {
        // Counted before anything else: a slower check still running (a custom service that thinks
        // for seconds) must not land on top of what this one finds, even "no key".
        checkGeneration += 1
        let generation = checkGeneration
        guard let key else { keyState = .none; aiCheck = AICheck(); return }
        keyState = .checking
        let c = config()
        var r = AICheck()
        r[.reach] = .running
        aiCheck = r
        let started = Date()
        if let reason = simulateCheck {
            await finishCheck(Self.simulated(reason), c, generation)
            return
        }
        if c.provider.id == .custom, c.base == nil {
            r.fail(.reach, .badAddress, reached: false)
            await finishCheck(r, c, generation)
            return
        }
        if AICheck.owner(ofKey: key)?.management == true {
            r.fail(.key, .mgmtKey, reached: false)
            await finishCheck(r, c, generation)
            return
        }
        do {
            switch c.provider.id {
            case .openrouter:
                let info = try await get("key", key: key)
                r.pass(upTo: .key, seconds: Date().timeIntervalSince(started))
                let credits = try? await get("credits", key: key)
                r.balance = AICheck.balance(key: info, credits: credits)
            case .gemini, .parspack, .offline, .zenmux:
                var body: [String: Any] = ["model": c.textModel, "messages": [
                    ["role": "system", "content": "Reply with OK."],
                    ["role": "user", "content": "Reply."],
                ], "stream": false]
                c.shape(&body, maxTokens: 5)
                _ = try await postChat(body, base: c.base, key: key, timeout: 20)
                r.pass(upTo: .text, seconds: Date().timeIntervalSince(started))
            case .custom:
                // A real sentence, the way a meeting translates: one token says nothing about a
                // model that thinks for six seconds before every answer.
                var body: [String: Any] = ["model": c.textModel, "messages": [
                    ["role": "system", "content": "Translate the text into French. Reply with the translation only.\n\nWe will ship the new version on Friday after the design review."],
                    ["role": "user", "content": "Translate."],
                ], "stream": false]
                c.shape(&body, maxTokens: 120, templateKwargs: !noTemplateKwargs.contains(Self.server(c.base)))
                let asked = Date()
                let root = try await postChat(body, base: c.base, key: key, timeout: 30)
                let seconds = Date().timeIntervalSince(asked)
                r.pass(upTo: .text, seconds: Date().timeIntervalSince(started))
                r.translate = AICheck.Speed(seconds: seconds, thinks: AIConfig.thought(root))
                if c.notesApart {
                    // Notes at their own model or server: their failure is theirs, translation goes on.
                    r.notes = .running
                    if generation == checkGeneration { aiCheck = r }
                    r.notes = await checkNotes(c)
                } else if let code = try await jsonRefused(c, key: key) {
                    r.fail(.text, .noJSON, code: code)
                }
                if r.failure == nil, c.transcribes {
                    r.hear = await checkHearing(c, key: key)
                    if r.hear == .unreachable, await localNetworkDenied(c.hearBase) { r.hear = .localNetworkDenied }
                }
            }
        } catch let failure as AIError {
            if let (step, reason, code) = AICheck.classify(failure, at: AICheck.firstStep(c.provider.id)) {
                if reason == .busy { r.pass(upTo: step, seconds: nil); r[step] = .busy } else { r.fail(step, reason, code: code) }
            }
        } catch {
            r.fail(.reach, .unreachable)
        }
        if r.failure == nil {
            await fetchCatalog()
            // A model the service no longer lists fails here, before a meeting finds out. On Gemini,
            // ParsPack, or a custom service, a model that just answered exists whatever the list says.
            let proven = (c.provider.id == .custom && r.translate != nil)
                || ((c.provider.id == .gemini || c.provider.id == .parspack) && AICheck.isOK(r[.text]))
            if let listed, !c.textModel.isEmpty, !proven, r[.text] == .untested {
                if !listed.contains(c.textModel) { r.fail(.text, .noModel) } else { r[.text] = .ok(seconds: nil) }
            }
        }
        await finishCheck(r, c, generation)
    }

    /// A JSON request the way notes ask; the HTTP code when the model can't answer one, else nil.
    private func jsonRefused(_ c: AIConfig, key: String) async throws -> Int? {
        let host = Self.server(c.base)
        var json: [String: Any] = ["model": c.textModel, "response_format": ["type": "json_object"],
                                   "messages": [["role": "system", "content": "Reply with the JSON object {\"ok\": true}."],
                                                ["role": "user", "content": "Reply."]], "stream": false]
        c.shape(&json, maxTokens: 20, templateKwargs: !noTemplateKwargs.contains(host))
        do { _ = try await postChat(json, base: c.base, key: key, timeout: 30) } catch AIError.http(let code) {
            // JSON mode refused (some hosts of a model do): meetings then ask without it, so
            // what counts is whether the model still answers with a JSON object.
            json["response_format"] = nil
            let plain = try? await postChat(json, base: c.base, key: key, timeout: 30)
            if !Self.answersJSON(plain) { return code }
        }
        return nil
    }

    /// Notes' own model or server: one JSON request the way a meeting's notes ask, then (another
    /// address) its model list for the menu.
    private func checkNotes(_ config: AIConfig) async -> AICheck.Notes {
        if config.notesBadAddress { return .fail(.badAddress) }
        let c = config.forNotes
        guard let key = notesKey, let base = c.base else { return .fail(.invalidKey) }
        let host = Self.server(base)
        var json: [String: Any] = ["model": c.textModel, "response_format": ["type": "json_object"],
                                   "messages": [["role": "system", "content": "Reply with the JSON object {\"ok\": true}."],
                                                ["role": "user", "content": "Reply."]], "stream": false]
        c.shape(&json, maxTokens: 20, templateKwargs: !noTemplateKwargs.contains(host))
        let asked = Date()
        let result: AICheck.Notes
        do {
            _ = try await postChat(json, base: base, key: key, timeout: 60, notes: true)
            result = .ok(seconds: Date().timeIntervalSince(asked))
        } catch AIError.http(let code) where code == 400 || code == 422 {
            json["response_format"] = nil
            let plain = try? await postChat(json, base: base, key: key, timeout: 60, notes: true)
            result = Self.answersJSON(plain) ? .ok(seconds: Date().timeIntervalSince(asked)) : .fail(.noJSON, code: code)
        } catch let failure as AIError {
            // A reply that isn't a chat completion (parse, a search-style answer): no notes from it.
            let (_, reason, code) = AICheck.classify(failure, at: .text) ?? (.text, .noJSON, nil)
            result = .fail(reason, code: code)
        } catch {
            result = .fail(.unreachable)
        }
        if c.base != config.base { await fetchNotesCatalog() }
        return result
    }

    /// Bumped by every check: a slower, older check (a model changed twice quickly) must not
    /// land after the newer one and overwrite it.
    private var checkGeneration = 0

    private func finishCheck(_ result: AICheck, _ c: AIConfig, _ generation: Int) async {
        var r = result
        if r.failure?.reason == .unreachable, !r.localNetworkDenied { r.localNetworkDenied = await localNetworkDenied(c.base) }
        if (r.failure?.reason == .unreachable || r.failure?.reason == .blocked), r.proxy == nil, !r.localNetworkDenied {
            r.proxy = await proxyHint?()
        }
        guard generation == checkGeneration else {
            debugLog("ai \(c.provider.id.rawValue): an older check finished late, dropped")
            return
        }
        guard !Task.isCancelled else {
            debugLog("ai \(c.provider.id.rawValue): a cancelled check dropped")
            return
        }
        if let simulateBalance { r.balance = simulateBalance }
        r.at = Date()
        aiCheck = r
        syncKeyState()
        debugLog("ai \(c.provider.id.rawValue): check -> \(r.summary)")
    }

    /// A made-up result for `reason` (debug screenshots of every state).
    private static func simulated(_ reason: AICheck.Reason) -> AICheck {
        var r = AICheck()
        switch reason {
        case .busy:
            r.pass(upTo: .text, seconds: 1.2)
            r[.text] = .busy
        case .unreachable, .badAddress: r.fail(.reach, reason, reached: false)
        case .blocked: r.fail(.reach, reason, code: 403, reached: false)
        case .invalidKey, .noCredit: r.fail(.key, reason, code: reason == .noCredit ? 402 : nil)
        case .apiDisabled: r.fail(.key, reason, code: 403)
        case .mgmtKey: r.fail(.key, reason, reached: false)
        case .noModel, .noJSON: r.fail(.text, reason, code: 404)
        case .serverError: r.fail(.text, reason, code: 503)
        }
        return r
    }

    /// The short form older callers read: invalid stops every request, another failure says why.
    private func syncKeyState() {
        guard hasKey else { keyState = .none; return }
        let c = aiCheck
        if let f = c.failure, f.reason != .busy {
            keyState = (f.reason == .invalidKey || f.reason == .apiDisabled || f.reason == .mgmtKey) ? .invalid
                : .unreachable(c.message(service: serviceLabel, host: serviceHost, model: config().textModel) ?? "")
        } else if c.passed {
            var seconds = 0.0
            for s in c.steps { if case .ok(let sec?) = s.state { seconds = sec } }
            keyState = .ok(seconds: seconds)
        }
    }

    /// A real request (notes, translation) came back: keep the steps current without a check.
    /// One server error in a meeting isn't worth repainting the settings for.
    private func observe(_ failure: AIError?, seconds: Double = 0, audio: Bool = false, notes: Bool = false, generation: Int) {
        // Sent before the service, address or model changed (a meeting's last notes, say): not this one's.
        guard hasKey, !aiCheck.running, simulateCheck == nil, generation == settingsGeneration else { return }
        if notes {
            let now: AICheck.Notes
            if let failure {
                guard let (_, reason, code) = AICheck.classify(failure, at: .text), reason != .serverError else { return }
                now = .fail(reason, code: code)
            } else {
                now = .ok(seconds: seconds)
            }
            if aiCheck.notes?.ok == true, now.ok { return }
            aiCheck.notes = now
            debugLog("ai: notes from a real request -> \(now)")
            return
        }
        var r = aiCheck
        if let failure {
            guard let (step, reason, code) = AICheck.classify(failure, at: .text), reason != .serverError else { return }
            if audio, step == .text { return }
            if reason == .busy { r.pass(upTo: .key, seconds: nil); r[step] = .busy } else { r.fail(step, reason, code: code) }
        } else {
            r.pass(upTo: audio ? .key : .text, seconds: seconds)
        }
        let wasBlocked = aiCheck.failure?.reason == .unreachable || aiCheck.failure?.reason == .blocked
        r.at = Date()
        r.passive = true
        let isBlocked = r.failure?.reason == .unreachable || r.failure?.reason == .blocked
        if !isBlocked { r.proxy = nil; r.localNetworkDenied = false }
        if r.steps == aiCheck.steps, aiCheck.passive { aiCheck.at = r.at; return }
        aiCheck = r
        syncKeyState()
        debugLog("ai: from a real request -> \(r.summary)")
        if isBlocked, !wasBlocked {
            let base = config().base
            let isUnreachable = r.failure?.reason == .unreachable
            Task {
                let denied = isUnreachable ? await localNetworkDenied(base) : false
                let hint = denied ? nil : await proxyHint?()
                guard aiCheck.failure?.reason == .unreachable || aiCheck.failure?.reason == .blocked else { return }
                aiCheck.localNetworkDenied = denied
                aiCheck.proxy = hint
                syncKeyState()
            }
        }
    }

    /// A server on the local network (not this Mac) that failed: is it the permission?
    private func localNetworkDenied(_ url: URL?) async -> Bool {
        if simulateLocalNetwork { return true }
        guard let url, let host = url.host, AIProvider.isNearby(host), !AIProvider.isLocal(host),
              let localNetworkProbe else { return false }
        return await localNetworkProbe(url)
    }

    /// Back from System Settings (or from the permission prompt): look again if the local network
    /// permission was what stopped it; turning it on doesn't change the network path.
    func recheckLocalNetwork() {
        guard hasKey, aiCheck.needsLocalNetwork, !aiCheck.running else { return }
        debugLog("ai: back while the local network was denied, checking again")
        Task { await check() }
    }

    /// The network came back (or changed) while the service was unreachable or blocked: look again.
    func networkChanged() {
        let why = aiCheck.failure?.reason
        guard hasKey, why == .unreachable || why == .blocked, !aiCheck.running else { return }
        debugLog("ai: network changed while unreachable/blocked, checking again")
        Task { await check() }
    }

    /// Notes' own address's text models, for its menu. Quietly empty when it has no `/models`.
    func fetchNotesCatalog() async {
        let c = config()
        let base = c.forNotes.base
        guard c.notesApart, base != c.base, let key = notesKey,
              let data = try? await getData("models", base: base, key: key, notes: true) else { return }
        notesCatalog = AIConfig.textModels(fromCatalog: data, recommended: [])
        debugLog("ai notes: \(notesCatalog.count) models")
    }

    /// The service's models, for the model menus. Quietly skipped when the service has no `/models`
    /// (e.g. Offline mode or Vertex AI Express Mode `AQ.…` keys).
    func fetchCatalog() async {
        let c = config()
        guard let key, c.provider.id != .offline, !Self.isVertexExpress(c, key),
              let data = try? await getData("models", base: c.base, key: key) else { return }
        catalog = AIConfig.catalog(from: data, recommended: c.provider.textModels.map(\.id), hears: false)
        hearCatalog = AIConfig.catalog(from: data, recommended: c.provider.hearModels.map(\.id), hears: true)
        listed = AICheck.listedModels(data)
        debugLog("ai \(c.provider.id.rawValue): \(catalog.count) models, \(hearCatalog.count) hear")
    }

    // MARK: Chat

    /// One chat completion. `content` goes in the system message, `instruction` is the fixed user
    /// message. Notes and heard audio retry 429s with backoff (`retryWaits`); the rest fail fast so
    /// the caller can fall back to another translator. A 429 holds every request start for a while
    /// (`rateLimited`), and a retry keeps its place in the queue, so lines stay in order. `audio` (a
    /// WAV) goes in the user message before the instruction.
    func chat(content: String, instruction: String, priority: Priority, json: Bool = false,
              maxTokens: Int = 1024, timeout: TimeInterval = 30, model: String? = nil, audio: Data? = nil,
              role: String? = nil, patient: Bool = false, onQueued: ((Double) -> Void)? = nil) async throws -> String {
        let all = config()
        // Notes (Live notes, speakers, a file's corrections) go to their own model or server when set.
        let notesSide = priority == .notes && all.notesApart
        if notesSide && all.notesBadAddress { throw AIError.noKey }
        let c = notesSide ? all.forNotes : all
        guard let key = notesSide ? notesKey : key else { throw AIError.noKey }
        // A key known to be refused isn't sent again: the notes' own, or translation's when they share it.
        let refused = notesSide
            ? (aiCheck.notes?.reason == .invalidKey || aiCheck.notes?.reason == .apiDisabled || (!notesHasOwnKey && keyState == .invalid))
            : keyState == .invalid
        guard !refused else { throw AIError.invalidKey }
        if let simulate {
            if simulate == .rateLimited { rateLimitedAt = Date() }
            throw simulate
        }
        let targetBase = audio == nil ? c.base : (c.hearBase ?? c.base)
        let host = Self.server(targetBase)
        let gate = gate(targetBase)
        let generation = settingsGeneration
        let call = CallLabel(provider: c.provider.id.rawValue, model: model ?? c.textModel,
                             role: role ?? (priority == .notes ? "notes" : "translate"))
        let userContent: Any = audio.map { wav -> Any in
            [c.audioPart(wav: wav, model: call.model), ["type": "text", "text": instruction]]
        } ?? instruction
        var body: [String: Any] = [
            "model": call.model,
            "messages": [
                ["role": "system", "content": content],
                ["role": "user", "content": userContent],
            ],
            "stream": false,
        ]
        c.shape(&body, maxTokens: maxTokens, templateKwargs: !noTemplateKwargs.contains(host))
        if json { body["response_format"] = ["type": "json_object"] }
        let waits = Self.retryWaits(priority, audio: audio != nil, patient: patient)
        var ticket: Int?
        for attempt in 1...(waits.count + 1) {
            if waits.isEmpty && gate.pausedUntil > Date() { throw AIError.rateLimited }
            let asked = Date()
            ticket = await acquire(priority, ticket: ticket, gate: gate)
            let queued = Date().timeIntervalSince(asked)
            onQueued?(queued)
            let started = Date()
            do {
                let root: [String: Any]
                do {
                    root = try await postChat(body, base: targetBase, key: key, timeout: timeout, notes: notesSide)
                } catch AIError.http(400) where body["response_format"] != nil {
                    debugLog("ai: \(priority) JSON mode refused (400), asking again without it")
                    body["response_format"] = nil
                    root = try await postChat(body, base: targetBase, key: key, timeout: timeout, notes: notesSide)
                }
                guard let choice = (root["choices"] as? [[String: Any]])?.first,
                      let message = choice["message"] as? [String: Any],
                      let text = message["content"] as? String else { throw AIError.parse }
                let finish = choice["finish_reason"] as? String
                let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
                if Self.hijackPrefixes.contains(where: { trimmed.hasPrefix($0) }) {
                    debugLog("ai: \(priority) search-style reply dropped (finish=\(finish ?? "nil"))")
                    throw AIError.hijacked
                }
                let ms = Int(Date().timeIntervalSince(started) * 1000)
                let usage = root["usage"] as? [String: Any]
                debugLog("ai \(c.provider.id.rawValue): \(priority) ok \(ms) ms tokens=\(usage?["prompt_tokens"] ?? "?")/\(usage?["completion_tokens"] ?? "?")\(finish == "length" ? " cut at max_tokens" : "")")
                report(call, priority, at: started, queued: queued, outcome: "ok",
                       tokens: (usage?["prompt_tokens"] as? Int ?? 0, usage?["completion_tokens"] as? Int ?? 0))
                if rateLimitedAt != nil { rateLimitedAt = nil }
                observe(nil, seconds: Double(ms) / 1000, audio: audio != nil, notes: notesSide, generation: generation)
                return trimmed
            } catch let failure as AIError {
                report(call, priority, at: started, queued: queued, outcome: Self.name(failure))
                observe(failure, audio: audio != nil, notes: notesSide, generation: generation)
                guard failure == .rateLimited else { throw failure }
                let wait = rateLimited(waits.isEmpty ? 1 : waits[min(attempt, waits.count) - 1], retryAfter: lastRetryAfter, gate: gate)
                guard attempt <= waits.count, let wait else {
                    rateLimitedAt = Date()
                    throw failure
                }
                debugLog("ai: \(priority) 429, retry in \(String(format: "%.1f", wait)) s")
            }
        }
        throw AIError.rateLimited
    }

    /// Seconds to wait before each retry of a 429. Notes and heard audio retry with backoff; quick
    /// text translations fail fast so the caller can fall back. `patient` (the final notes) keeps
    /// retrying for about a minute so meeting summaries complete cleanly.
    nonisolated static func retryWaits(_ priority: Priority, audio: Bool = false, patient: Bool = false) -> [Double] {
        switch priority {
        case .notes: return patient ? [1, 2, 4, 8, 16, 30] : [1, 2, 4]
        case .translate: return audio ? [1, 2, 4, 8] : []
        case .speak: return audio ? [1] : []
        }
    }

    /// Longest Retry-After worth waiting for; longer is an outage, not a busy moment.
    nonisolated static let maxPause: Double = 30

    /// A Retry-After header in seconds: a number, or an HTTP date. nil when absent or unreadable.
    nonisolated static func retryAfterSeconds(_ value: String?, now: Date = Date()) -> Double? {
        guard let value = value?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        if let seconds = Double(value) { return max(0, seconds) }
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        return f.date(from: value).map { max(0, $0.timeIntervalSince(now)) }
    }

    /// After a 429: no request starts for `backoff` seconds, or as long as the service asked
    /// (Retry-After), plus a little jitter. The queue waits at the gate instead of each request
    /// spending its retries on the same limit. nil when longer than `maxPause`.
    private func rateLimited(_ backoff: Double, retryAfter: Double?, gate: StartGate) -> Double? {
        let wait = max(backoff, retryAfter ?? 0) + Double.random(in: 0...0.5)
        gate.pausedUntil = max(gate.pausedUntil, Date().addingTimeInterval(min(wait, Self.maxPause)))
        return wait <= Self.maxPause ? wait : nil
    }

    /// Every request, for diagnostics (timings and token counts only).
    var onCall: ((AICall) -> Void)?

    /// Which service, model and use a request is for: the diagnostics page groups by these.
    struct CallLabel { let provider, model, role: String }

    private func report(_ call: CallLabel, _ priority: Priority, at started: Date, queued: Double, outcome: String,
                        tokens: (Int, Int) = (0, 0), chars: Int = 0, firstAudio: Double? = nil) {
        onCall?(AICall(at: started, provider: call.provider, model: call.model, role: call.role, priority: "\(priority)",
                       queue: queued, seconds: Date().timeIntervalSince(started), outcome: outcome,
                       promptTokens: tokens.0, completionTokens: tokens.1, chars: chars, firstAudio: firstAudio))
    }

    static func name(_ failure: AIError) -> String {
        switch failure {
        case .http(let code): "http\(code)"
        default: "\(failure)"
        }
    }

    // MARK: Speech

    /// Streams the voice for `text` as raw 24 kHz mono 16-bit PCM chunks.
    /// Replies come three ways and all are read: SSE with base64 chunks (ZenMux), raw PCM
    /// bytes (OpenRouter), or JSON audio (Gemini native TTS or OpenAI-compatible JSON).
    func speech(_ text: String, voice: String? = nil) -> AsyncThrowingStream<Data, Error> {
        AsyncThrowingStream { cont in
            let task = Task { @MainActor [weak self] in
                guard let self, let key = self.key else { cont.finish(throwing: AIError.noKey); return }
                let c = self.config()
                guard let base = c.voiceBase, let voiceModel = c.voiceModel else { cont.finish(throwing: AIError.noKey); return }
                let asked = Date()
                let generation = self.settingsGeneration
                await self.acquire(.speak, gate: self.gate(base))
                let queued = Date().timeIntervalSince(asked)
                let started = Date()
                var firstAudio: Double?
                let call = CallLabel(provider: c.provider.id.rawValue, model: voiceModel, role: "voice")
                func yield(_ pcm: Data) {
                    if firstAudio == nil { firstAudio = Date().timeIntervalSince(started) }
                    cont.yield(pcm)
                }
                let isGemini = c.provider.id == .gemini
                let url: URL
                let body: [String: Any]
                if isGemini {
                    let encoded = voiceModel.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? voiceModel
                    url = Self.isVertexExpress(c, key)
                        ? URL(string: "https://aiplatform.googleapis.com/v1/publishers/google/models/\(encoded):generateContent")!
                        : URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(encoded):generateContent")!
                    body = Self.geminiSpeechBody(c, text: text, voice: voice)
                } else {
                    url = base.appendingPathComponent("audio/speech")
                    body = Self.speechBody(c, text: text, voice: voice)
                }
                var req = URLRequest(url: url)
                req.httpMethod = "POST"
                req.timeoutInterval = 20
                req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
                if !key.isEmpty {
                    if isGemini { req.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
                    else { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
                }
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
                req.httpBody = try? JSONSerialization.data(withJSONObject: body)
                do {
                    let (bytes, response) = try await self.session.bytes(for: req)
                    let http = response as? HTTPURLResponse
                    let status = http?.statusCode ?? 0
                    switch status {
                    case 200: break
                    case 401:
                        self.keyState = .invalid
                        self.observe(.invalidKey, generation: generation)
                        throw AIError.invalidKey
                    case 403:
                        var errData = Data()
                        for try await b in bytes { errData.append(b) }
                        let err = Self.classifyForbidden(contentType: http?.value(forHTTPHeaderField: "Content-Type") ?? "", data: errData)
                        if err == .invalidKey || err == .apiDisabled { self.keyState = .invalid }
                        self.observe(err, generation: generation)
                        throw err
                    case 429: throw AIError.rateLimited
                    case let code: throw AIError.http(code)
                    }
                    let type = http?.value(forHTTPHeaderField: "Content-Type") ?? ""
                    if type.contains("event-stream") {
                        for try await line in bytes.lines {
                            guard line.hasPrefix("data:"),
                                  let obj = try? JSONSerialization.jsonObject(with: Data(line.dropFirst(5).utf8)) as? [String: Any]
                            else { continue }
                            if obj["type"] as? String == "speech.audio.done" { break }
                            if let b64 = obj["audio"] as? String, let pcm = Data(base64Encoded: b64) { yield(pcm) }
                        }
                    } else if type.contains("json") {
                        var data = Data()
                        for try await b in bytes { data.append(b) }
                        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AIError.parse }
                        let b64: String?
                        if isGemini {
                            let candidates = obj["candidates"] as? [[String: Any]]
                            let parts = (candidates?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]
                            b64 = parts?.compactMap { ($0["inlineData"] as? [String: Any])?["data"] as? String }.first { !$0.isEmpty }
                        } else {
                            b64 = obj["audio"] as? String
                        }
                        guard let b64, let wav = Data(base64Encoded: b64) else { throw AIError.parse }
                        yield(Self.pcm(fromWAV: wav))
                    } else {
                        // Raw PCM: hand it on in 0.1 s pieces (4800 bytes at 24 kHz 16-bit) so playback starts early.
                        var chunk = Data()
                        chunk.reserveCapacity(4800)
                        for try await b in bytes {
                            chunk.append(b)
                            if chunk.count >= 4800 {
                                let even = chunk.count & ~1
                                yield(chunk.prefix(even))
                                chunk.removeFirst(even)
                            }
                        }
                        let even = chunk.count & ~1
                        if even > 0 { yield(chunk.prefix(even)) }
                    }
                    self.report(call, .speak, at: started, queued: queued, outcome: "ok", chars: text.count, firstAudio: firstAudio)
                    self.lastVoice = (true, Date())
                    cont.finish()
                } catch {
                    let outcome = Task.isCancelled ? "cancelled" : (error as? AIError).map(Self.name) ?? "network"
                    self.report(call, .speak, at: started, queued: queued, outcome: outcome, chars: text.count, firstAudio: firstAudio)
                    if !Task.isCancelled { self.lastVoice = (false, Date()) }
                    cont.finish(throwing: error)
                }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    /// Native Gemini REST TTS body (`generateContent` with `responseModalities: ["AUDIO"]`),
    /// returning 24 kHz 16-bit mono PCM in `candidates[0].content.parts[0].inlineData.data`.
    nonisolated static func geminiSpeechBody(_ c: AIConfig, text: String, voice: String?) -> [String: Any] {
        let ids = c.voices.map(\.id)
        let picked = (voice.flatMap { ids.contains($0) ? $0 : nil }) ?? ids.first ?? "Kore"
        return [
            "contents": [["parts": [["text": text]]]],
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": [
                    "voiceConfig": [
                        "prebuiltVoiceConfig": ["voiceName": picked],
                    ],
                ],
            ],
        ]
    }

    /// The `/audio/speech` request body for OpenAI-compatible speech models.
    nonisolated static func speechBody(_ c: AIConfig, text: String, voice: String?) -> [String: Any] {
        var body: [String: Any] = ["model": c.voiceModel ?? "", "input": text, "response_format": "pcm"]
        // OpenRouter documents no `stream` (it streams the bytes anyway); ZenMux needs it.
        if c.provider.id != .openrouter { body["stream"] = true }
        let ids = c.voices.map(\.id)
        body["voice"] = (voice.flatMap { ids.contains($0) ? $0 : nil }) ?? ids.first ?? c.customVoice ?? "Kore"
        return body
    }

    /// The samples of a WAV (its `data` chunk); the bytes as they are when there is no header.
    nonisolated static func pcm(fromWAV wav: Data) -> Data {
        guard wav.count > 12, wav.prefix(4) == Data("RIFF".utf8) else { return wav }
        var i = 12
        while i + 8 <= wav.count {
            let id = wav.subdata(in: i..<i + 4)
            let size = wav.subdata(in: i + 4..<i + 8).withUnsafeBytes { Int($0.loadUnaligned(as: UInt32.self).littleEndian) }
            if id == Data("data".utf8) { return wav.subdata(in: i + 8..<min(wav.count, i + 8 + size)) }
            i += 8 + size + (size & 1)
        }
        return wav
    }

    // MARK: Recognition

    /// What the custom service's speech model heard in `wav` (a 16 kHz mono WAV): standard
    /// `/audio/transcriptions` (Qwen3-ASR, Whisper servers, Fun-ASR). `language` (a BCP-47 code) is
    /// the hint, for servers that take one. Throws like a chat call, so listening can tell a
    /// service that is down from a quiet meeting.
    func transcribe(_ wav: Data, language: String?, timeout: TimeInterval = 12) async throws -> (text: String, language: String?) {
        guard let key else { throw AIError.noKey }
        let c = config()
        guard let base = c.hearBase, let model = c.hearModel else { throw AIError.noKey }
        let asked = Date()
        await acquire(.translate, gate: gate(base))
        let queued = Date().timeIntervalSince(asked)
        let started = Date()
        let call = CallLabel(provider: c.provider.id.rawValue, model: model, role: "heard-them")
        var req = URLRequest(url: base.appendingPathComponent("audio/transcriptions"))
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        let boundary = "dragonfly-" + UUID().uuidString
        req.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        var fields = [("model", model), ("temperature", "0")]
        if let language { fields.append(("language", String(language.prefix { $0 != "-" }))) }
        req.httpBody = Self.multipart(fields: fields, file: wav, boundary: boundary)
        do {
            let data = try await send(req, key: key, contentType: nil)
            guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let text = root["text"] as? String else { throw AIError.parse }
            report(call, .translate, at: started, queued: queued, outcome: "ok", chars: text.count)
            return (text.trimmingCharacters(in: .whitespacesAndNewlines), root["language"] as? String)
        } catch let failure as AIError {
            report(call, .translate, at: started, queued: queued, outcome: Self.name(failure))
            if failure == .rateLimited { _ = rateLimited(1, retryAfter: lastRetryAfter, gate: gate(base)) }
            throw failure
        } catch {
            report(call, .translate, at: started, queued: queued, outcome: "parse")
            throw AIError.parse
        }
    }

    /// One second of silence through the speech model: does the address answer, and does the
    /// model take audio. The time is the request's.
    private func checkHearing(_ c: AIConfig, key: String) async -> AICheck.Hearing {
        let started = Date()
        do {
            _ = try await transcribe(CloudHearing.wav(Array(repeating: 0, count: 16000)), language: nil, timeout: 20)
            return .ok(seconds: Date().timeIntervalSince(started))
        } catch let failure as AIError {
            if case .http(let code) = failure { return .fail(code: code) }
            return failure == .network || failure == .timeout ? .unreachable : .fail(code: nil)
        } catch {
            return .fail(code: nil)
        }
    }

    nonisolated static func multipart(fields: [(String, String)], file: Data, boundary: String) -> Data {
        var d = Data()
        for (name, value) in fields {
            d.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        d.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"audio.wav\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        d.append(file)
        d.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return d
    }

    // MARK: Gemini Native (Vertex AI Express Mode `AQ.…`)

    /// Translates an OpenAI-style chat payload (including `input_audio` WAV parts and JSON mode)
    /// into Google's native Gemini `generateContent` JSON body for Vertex AI Express Mode (`AQ.…` keys).
    nonisolated static func geminiNativeBody(_ body: [String: Any]) -> [String: Any] {
        var native: [String: Any] = [:]
        var contents: [[String: Any]] = []
        if let messages = body["messages"] as? [[String: Any]] {
            for msg in messages {
                let role = (msg["role"] as? String) ?? "user"
                var parts: [[String: Any]] = []
                if let text = msg["content"] as? String {
                    parts.append(["text": text])
                } else if let arr = msg["content"] as? [[String: Any]] {
                    for item in arr {
                        let type = item["type"] as? String
                        if type == "text", let t = item["text"] as? String {
                            parts.append(["text": t])
                        } else if type == "input_audio",
                                  let audio = item["input_audio"] as? [String: Any],
                                  let data = audio["data"] as? String, !data.isEmpty {
                            let b64: String
                            if data.lowercased().hasPrefix("data:"), let comma = data.firstIndex(of: ",") {
                                b64 = String(data[data.index(after: comma)...])
                            } else {
                                b64 = data
                            }
                            let fmt = (audio["format"] as? String) ?? "wav"
                            parts.append(["inlineData": ["mimeType": "audio/\(fmt)", "data": b64]])
                        }
                    }
                }
                guard !parts.isEmpty else { continue }
                if role == "system" {
                    native["systemInstruction"] = ["parts": parts]
                } else {
                    contents.append(["role": role == "assistant" ? "model" : "user", "parts": parts])
                }
            }
        }
        native["contents"] = contents
        var gen: [String: Any] = [:]
        if let maxOut = body["max_tokens"] as? Int { gen["maxOutputTokens"] = maxOut }
        if let temp = body["temperature"] as? Double { gen["temperature"] = temp }
        if let rf = body["response_format"] as? [String: Any], rf["type"] as? String == "json_object" {
            gen["responseMimeType"] = "application/json"
        }
        if !gen.isEmpty { native["generationConfig"] = gen }
        return native
    }

    /// Converts a native Gemini `generateContent` JSON reply into OpenAI-shaped chat completion JSON.
    nonisolated static func fromGeminiNative(_ root: [String: Any]) -> [String: Any] {
        let candidates = root["candidates"] as? [[String: Any]]
        let parts = (candidates?.first?["content"] as? [String: Any])?["parts"] as? [[String: Any]]
        let text: String? = parts.map { list in
            list.filter { ($0["thought"] as? Bool) != true }
                .compactMap { $0["text"] as? String }
                .joined()
        }
        var message: [String: Any] = ["role": "assistant"]
        if let text { message["content"] = text }
        var res: [String: Any] = ["choices": [["message": message]]]
        if let u = root["usageMetadata"] as? [String: Any] {
            var usage: [String: Any] = [:]
            if let p = u["promptTokenCount"] as? Int { usage["prompt_tokens"] = p }
            if let c = u["candidatesTokenCount"] as? Int { usage["completion_tokens"] = c }
            if !usage.isEmpty { res["usage"] = usage }
        }
        return res
    }

    /// Classifies an HTTP 403 reply so regional/network blocks (HTML 403, "User location is not supported")
    /// and disabled Google Cloud project APIs (`SERVICE_DISABLED`) are never misreported as invalid keys.
    nonisolated static func classifyForbidden(contentType: String, data: Data) -> AIError {
        let body = String(data: data, encoding: .utf8) ?? ""
        let lower = body.lowercased()
        if !contentType.lowercased().contains("json")
            || lower.contains("user location is not supported")
            || lower.contains("not available in your country")
            || lower.contains("your client does not have permission to get url") {
            return .regionBlocked
        }
        if lower.contains("service_disabled")
            || lower.contains("has not been used in project")
            || lower.contains("api has not been used")
            || lower.contains("is disabled") {
            return .apiDisabled
        }
        return .invalidKey
    }

    // MARK: Transport

    /// A chat completion. Vertex AI Express Mode (`AQ.…` keys under Google Gemini) is routed to the
    /// native `aiplatform.googleapis.com/v1/publishers/google/models/{model}:generateContent` endpoint
    /// with `x-goog-api-key`. A custom server that refuses `chat_template_kwargs` (a strict gateway
    /// answers 400 or 422 to fields it doesn't know) is asked again without it, and isn't sent it
    /// again until settings change.
    private func postChat(_ body: [String: Any], base: URL? = nil, key: String, timeout: TimeInterval,
                          notes: Bool = false) async throws -> [String: Any] {
        let c = config()
        let resolvedBase = base ?? c.base
        if Self.isVertexExpress(c, key), resolvedBase?.host?.lowercased() == "generativelanguage.googleapis.com" {
            let model = (body["model"] as? String) ?? c.textModel
            let encoded = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            let vertexURL = URL(string: "https://aiplatform.googleapis.com/v1/publishers/google/models/\(encoded):generateContent")!
            let native = Self.geminiNativeBody(body)
            let root = try await post(url: vertexURL, body: native, key: key, timeout: timeout, notes: notes, useGoogleAPIKeyHeader: true)
            return Self.fromGeminiNative(root)
        }
        do {
            return try await post("chat/completions", body: body, base: resolvedBase, key: key, timeout: timeout, notes: notes)
        } catch AIError.http(let code) where (code == 400 || code == 422) && body["chat_template_kwargs"] != nil {
            var plain = body
            plain["chat_template_kwargs"] = nil
            do {
                let root = try await post("chat/completions", body: plain, base: resolvedBase, key: key, timeout: timeout, notes: notes)
                debugLog("ai custom: chat_template_kwargs refused (HTTP \(code)), sent without it from now on")
                noTemplateKwargs.insert(Self.server(resolvedBase))
                return root
            } catch {
                throw AIError.http(code)
            }
        }
    }

    /// `base`: another address than the service's (notes' own server); `notes`: a refused key is
    /// the notes', not translation's.
    private func post(_ path: String, body: [String: Any], base: URL? = nil, key: String, timeout: TimeInterval,
                      notes: Bool = false) async throws -> [String: Any] {
        guard let base = base ?? config().base else { throw AIError.noKey }
        return try await post(url: base.appendingPathComponent(path), body: body, key: key, timeout: timeout, notes: notes)
    }

    private func post(url: URL, body: [String: Any], key: String, timeout: TimeInterval,
                      notes: Bool = false, useGoogleAPIKeyHeader: Bool = false) async throws -> [String: Any] {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = timeout
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data = try await send(req, key: key, notes: notes, useGoogleAPIKeyHeader: useGoogleAPIKeyHeader)
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else { throw AIError.parse }
        return root
    }

    private func get(_ path: String, key: String) async throws -> [String: Any] {
        let data = try await getData(path, key: key)
        return (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
    }

    private func getData(_ path: String, base: URL? = nil, key: String, notes: Bool = false) async throws -> Data {
        guard let base = base ?? config().base else { throw AIError.noKey }
        var req = URLRequest(url: base.appendingPathComponent(path))
        req.timeoutInterval = 15
        return try await send(req, key: key, notes: notes)
    }

    private func send(_ request: URLRequest, key: String, contentType: String? = "application/json",
                      notes: Bool = false, useGoogleAPIKeyHeader: Bool = false) async throws -> Data {
        var req = request
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if !key.isEmpty {
            if useGoogleAPIKeyHeader { req.setValue(key, forHTTPHeaderField: "x-goog-api-key") }
            else { req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization") }
        }
        if let contentType { req.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch let e as URLError where e.code == .timedOut {
            throw AIError.timeout
        } catch {
            debugLog("ai: network error \(error.localizedDescription)")
            throw AIError.network
        }
        let http = response as? HTTPURLResponse
        let code = http?.statusCode ?? 0
        switch code {
        case 200: return data
        case 401:
            if !notes, keyState != .invalid { keyState = .invalid }
            throw AIError.invalidKey
        case 403:
            let err = Self.classifyForbidden(contentType: http?.value(forHTTPHeaderField: "Content-Type") ?? "", data: data)
            debugLog("ai: HTTP 403 -> \(err)")
            if !notes, (err == .invalidKey || err == .apiDisabled), keyState != .invalid { keyState = .invalid }
            throw err
        case 429:
            lastRetryAfter = Self.retryAfterSeconds(http?.value(forHTTPHeaderField: "Retry-After"))
            throw AIError.rateLimited
        default:
            debugLog("ai: HTTP \(code)")
            throw AIError.http(code)
        }
    }

    // MARK: Start gate

    /// One per server (by host): notes on another server don't wait behind translation, and its
    /// 429 doesn't hold translation back.
    private final class StartGate {
        var lastStart = Date.distantPast
        var waiting: [(priority: Priority, seq: Int, resume: CheckedContinuation<Void, Never>)] = []
        var pumping = false
        /// After a 429 no request starts here before this (`rateLimited`).
        var pausedUntil = Date.distantPast
    }
    private var gates: [String: StartGate] = [:]
    private var seq = 0
    /// The last 429's Retry-After in seconds, nil when it sent none.
    private var lastRetryAfter: Double?

    /// A server's identity for gates and refusals: host and port (two local servers differ by port).
    private static func server(_ base: URL?) -> String {
        guard let base, let host = base.host else { return "" }
        return base.port.map { "\(host):\($0)" } ?? host
    }

    /// The gate of the server at `base` (nil: the service's own).
    private func gate(_ base: URL? = nil) -> StartGate {
        let host = Self.server(base ?? config().base)
        if let g = gates[host] { return g }
        let g = StartGate()
        gates[host] = g
        return g
    }

    /// Waits for this request's turn to start. `ticket` is a retry's first one, which keeps its
    /// place ahead of requests queued after it. Returns the ticket.
    @discardableResult
    private func acquire(_ priority: Priority, ticket: Int? = nil, gate g: StartGate? = nil) async -> Int {
        let gate = g ?? self.gate()
        let n: Int
        if let ticket { n = ticket } else { seq += 1; n = seq }
        if gate.waiting.isEmpty && Date().timeIntervalSince(gate.lastStart) >= provider.spacing && gate.pausedUntil <= Date() {
            gate.lastStart = Date()
            return n
        }
        await withCheckedContinuation { cont in
            gate.waiting.append((priority, n, cont))
            pump(gate)
        }
        return n
    }

    private func pump(_ gate: StartGate) {
        guard !gate.pumping, !gate.waiting.isEmpty else { return }
        gate.pumping = true
        let now = Date()
        let wait = max(0, provider.spacing - now.timeIntervalSince(gate.lastStart), gate.pausedUntil.timeIntervalSince(now))
        DispatchQueue.main.asyncAfter(deadline: .now() + wait) { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                gate.pumping = false
                // A 429 came in while this one waited: wait out the pause first.
                if gate.pausedUntil > Date() { self.pump(gate); return }
                guard let i = gate.waiting.indices.min(by: {
                    (gate.waiting[$0].priority, gate.waiting[$0].seq) < (gate.waiting[$1].priority, gate.waiting[$1].seq)
                }) else { return }
                let next = gate.waiting.remove(at: i)
                gate.lastStart = Date()
                next.resume.resume()
                self.pump(gate)
            }
        }
    }
}
