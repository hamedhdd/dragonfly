import Foundation

/// The AI services Dragonfly can use. Google Gemini is the default; ParsPack AI Studio, Offline
/// mode (local Whisper), OpenRouter, ZenMux, and any OpenAI-compatible custom endpoint are also
/// supported. Recommended models come first in every menu and are the defaults.
struct AIProvider: Identifiable, Equatable {
    enum Kind: String, CaseIterable, Identifiable {
        case gemini, parspack, offline, openrouter, zenmux, custom
        var id: String { rawValue }
    }

    struct Model: Equatable {
        let id: String
        /// Why it is recommended, a short UI line.
        let note: String
    }

    let id: Kind
    let name: String
    /// nil for `custom`: the user's address.
    let base: URL?
    /// Where to create a key.
    let site: URL?
    let textModels: [Model]
    let hearModels: [Model]
    /// Empty: this service has no voices here, the room hears the device's voice.
    let voiceModels: [Model]
    /// Voices of `voiceModels` (Gemini TTS voices: the same names in every language).
    let voices: [CloudVoice]
    let spacing: TimeInterval

    var hasVoices: Bool { !voiceModels.isEmpty }
    var hearsAudio: Bool { !hearModels.isEmpty }

    static let geminiVoices: [CloudVoice] = [
        CloudVoice(id: "Kore", gender: L("Female")),
        CloudVoice(id: "Aoede", gender: L("Female")),
        CloudVoice(id: "Charon", gender: L("Male")),
        CloudVoice(id: "Puck", gender: L("Male")),
    ]

    /// Google Gemini direct API (AI Studio `AIza...` OpenAI-compatible + Vertex AI Express `AQ....` native + Gemini TTS).
    static let gemini = AIProvider(
        id: .gemini, name: "Google Gemini",
        base: URL(string: "https://generativelanguage.googleapis.com/v1beta/openai/"),
        site: URL(string: "https://aistudio.google.com/apikey"),
        textModels: [
            Model(id: "gemini-3.5-flash-lite", note: L("Faster, lower cost")),
            Model(id: "gemini-3.8-flash", note: L("More accurate")),
            Model(id: "gemini-3.1-flash-lite", note: L("Fastest")),
        ],
        hearModels: [
            Model(id: "gemini-3.5-flash-lite", note: L("Stays quiet during silence")),
            Model(id: "gemini-3.8-flash", note: L("More accurate")),
            Model(id: "gemini-3.1-flash-lite", note: L("Fastest")),
        ],
        voiceModels: [
            Model(id: "gemini-3.8-flash-tts", note: L("Best value")),
            Model(id: "gemini-3.8-flash-lite-tts", note: L("Lower cost")),
        ],
        voices: geminiVoices, spacing: 0.2)

    /// ParsPack AI Studio (OpenAI-compatible gateway, https://docs.parspack.com/ai-studio/api-keys/).
    static let parspack = AIProvider(
        id: .parspack, name: "ParsPack AI Studio",
        base: URL(string: "https://ai.parspack.com/v1/"),
        site: URL(string: "https://docs.parspack.com/ai-studio/api-keys/"),
        textModels: [
            Model(id: "gemini-2.5-flash", note: L("Faster, lower cost")),
            Model(id: "gpt-4o-mini", note: L("Fast fallback")),
            Model(id: "gemini-2.5-pro", note: L("More accurate")),
        ],
        hearModels: [
            Model(id: "gemini-2.5-flash", note: L("Audio & text")),
            Model(id: "gpt-4o-audio-preview", note: L("Audio input")),
        ],
        voiceModels: [], voices: [], spacing: 0.15)

    /// Zero-API-key local mode backed by faster-whisper + local translation.
    static let offline = AIProvider(
        id: .offline, name: L("Offline mode (local Whisper)"),
        base: URL(string: "http://127.0.0.1:18421/v1/"),
        site: nil,
        textModels: [Model(id: "offline-local", note: L("Local"))],
        hearModels: [
            Model(id: "whisper-small", note: L("Balanced")),
            Model(id: "whisper-base", note: L("Fastest")),
            Model(id: "whisper-medium", note: L("More accurate")),
            Model(id: "tinyasr-en-fa", note: L("TinyASR Persian + English (fast, 36 MB)")),
            Model(id: "tinyasr-fa", note: L("TinyASR Persian (fast, 34 MB)")),
        ],
        voiceModels: [], voices: [], spacing: 0.05)

    static let openrouter = AIProvider(
        id: .openrouter, name: "OpenRouter",
        base: URL(string: "https://openrouter.ai/api/v1/"),
        site: URL(string: "https://openrouter.ai/settings/keys"),
        textModels: [
            Model(id: "google/gemini-3.5-flash-lite", note: L("Faster, lower cost")),
            Model(id: "qwen/qwen3.8-flash", note: L("Strong multilingual")),
        ],
        hearModels: [
            Model(id: "qwen/qwen3.8-omni-flash", note: L("Stays quiet during silence")),
            Model(id: "google/gemini-3.1-flash-lite", note: L("Fastest, occasionally transcribes noise")),
        ],
        voiceModels: [
            Model(id: "google/gemini-3.8-flash-tts", note: L("Best value")),
            Model(id: "google/gemini-3.8-flash-lite-tts", note: L("Lower cost")),
        ],
        voices: geminiVoices, spacing: 0.1)

    static let zenmux = AIProvider(
        id: .zenmux, name: "ZenMux",
        base: URL(string: "https://zenmux.ai/api/v1/"),
        site: URL(string: "https://zenmux.ai/settings/keys"),
        textModels: [
            Model(id: "google/gemini-3.5-flash-lite", note: L("Faster, lower cost")),
            Model(id: "qwen/qwen3.8-flash", note: L("Strong multilingual")),
        ],
        hearModels: [
            Model(id: "qwen/qwen3.8-omni-flash", note: L("Stays quiet during silence")),
            Model(id: "bytedance/doubao-seed-2.0-mini", note: L("Faster")),
            Model(id: "google/gemini-3.1-flash-lite", note: L("Fastest, occasionally transcribes noise")),
        ],
        voiceModels: [
            Model(id: "google/gemini-3.8-flash-tts", note: L("Best value")),
            Model(id: "google/gemini-3.8-flash-lite-tts", note: L("Lower cost")),
        ],
        voices: geminiVoices, spacing: 0.1)

    /// Any OpenAI-compatible address (a company gateway, Ollama, LM Studio…). Voices only when the
    /// user names a speech model.
    static let custom = AIProvider(
        id: .custom, name: L("Other (OpenAI-compatible)"), base: nil, site: nil,
        textModels: [], hearModels: [], voiceModels: [], voices: [], spacing: 0.1)

    static let all: [AIProvider] = [.gemini, .parspack, .offline, .openrouter, .zenmux, .custom]

    /// Unknown, unset, or legacy provider ids default to Google Gemini.
    static func named(_ raw: String) -> AIProvider { all.first { $0.id.rawValue == raw } ?? .gemini }

    /// Transparently migrates saved legacy Gemini 2.5 defaults to Gemini 3.5 Flash-Lite.
    static func migrateGeminiModel(_ id: String) -> String {
        switch id {
        case "gemini-2.5-flash", "gemini-2.5-flash-lite": "gemini-3.5-flash-lite"
        default: id
        }
    }

    /// http only on this Mac or the local network (Ollama, LM Studio, a GPU box at home or work, a
    /// Tailscale address); anything else must be https.
    static func customBase(_ raw: String) -> URL? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }
        if !s.contains("://") { s = (isNearby(s) ? "http://" : "https://") + s }
        if !s.hasSuffix("/") { s += "/" }
        guard let url = URL(string: s), let host = url.host, !host.isEmpty else { return nil }
        if url.scheme == "https" { return url }
        return url.scheme == "http" && isNearby(host) ? url : nil
    }

    /// This computer: a key isn't needed.
    static func isLocal(_ hostOrURL: String) -> Bool {
        ["localhost", "127.0.0.1", "::1"].contains(host(of: hostOrURL))
    }

    /// This computer or the local network: plain http is allowed and a key isn't needed. Private IPv4
    /// (10/8, 172.16/12, 192.168/16), link-local, Tailscale's 100.64/10, IPv6 unique and link-local
    /// addresses, and `.local` names.
    static func isNearby(_ hostOrURL: String) -> Bool {
        let h = host(of: hostOrURL).lowercased()
        if isLocal(h) || h.hasSuffix(".local") { return true }
        let parts = h.split(separator: ".").compactMap { Int($0) }
        if parts.count == 4, h.split(separator: ".").count == 4, parts.allSatisfy({ (0...255).contains($0) }) {
            switch (parts[0], parts[1]) {
            case (10, _), (192, 168), (169, 254): return true
            case (172, 16...31), (100, 64...127): return true
            default: return false
            }
        }
        if h.contains(":") { return h.hasPrefix("fc") || h.hasPrefix("fd") || h.hasPrefix("fe80") }
        return false
    }

    private static func host(of hostOrURL: String) -> String {
        let s = hostOrURL.trimmingCharacters(in: .whitespaces)
        let url = URL(string: s.contains("://") ? s : "http://" + s)
        return (url?.host ?? s).trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
    }
}

/// A built-in voice of a cloud speech model.
struct CloudVoice: Equatable {
    let id: String
    /// "Female" / "Male", localized.
    let gender: String
}

/// What one call needs to know about the service in use, resolved from settings each time.
struct AIConfig: Equatable {
    var provider: AIProvider
    /// nil: a custom service without a valid address yet.
    var base: URL?
    var textModel: String
    /// nil: no voices with this service (the device's voice speaks).
    var voiceModel: String? = nil
    var voiceBase: URL? = nil
    /// The voice a custom speech model speaks with (others pick per language).
    var customVoice: String? = nil
    /// Audio model for hearing (`hearModels` on built-in services, or `/audio/transcriptions` on custom).
    var hearModel: String? = nil
    var hearBase: URL? = nil
    /// A custom service's notes (Live notes, speakers, files' corrections): another model, and with
    /// "Another service" another server with its own key. nil: the same as translation.
    var notesModel: String? = nil
    var notesBase: URL? = nil
    /// "Another service" is picked: notes use their own key file when there is one.
    var notesOwnService = false
    /// "Another service" with an address that can't be used (http to the internet): notes fail the check.
    var notesBadAddress = false

    static var `default`: AIConfig {
        let p = AIProvider.gemini
        return AIConfig(provider: p, base: p.base, textModel: p.textModels[0].id,
                        voiceModel: p.voiceModels.first?.id, voiceBase: p.base,
                        hearModel: p.hearModels.first?.id, hearBase: p.base)
    }

    var hasVoices: Bool { voiceModel != nil && voiceBase != nil }
    /// The meeting is recognized by the custom service's `/audio/transcriptions` endpoint.
    var transcribes: Bool { provider.id == .custom && hearModel != nil && hearBase != nil }
    /// Cloud audio understanding via chat completions (`input_audio`).
    var hearsAudio: Bool { provider.id != .custom && !(hearModel ?? "").isEmpty }

    /// Notes go somewhere translation doesn't: they get their own check, result and start gate.
    var notesApart: Bool { provider.id == .custom && (notesModel != nil || notesBase != nil || notesOwnService) }

    /// What a notes call is sent with: notes' model at notes' address, the rest as translation.
    var forNotes: AIConfig {
        guard notesApart else { return self }
        var c = self
        if let notesModel { c.textModel = notesModel }
        if let notesBase { c.base = notesBase }
        return c
    }

    /// The voices the room can pick from with this service.
    var voices: [CloudVoice] {
        guard hasVoices else { return [] }
        if provider.id == .custom { return customVoice.map { [CloudVoice(id: $0, gender: "")] } ?? [] }
        return provider.voices
    }

    /// Each service configures thinking its own way. A custom service gets `chat_template_kwargs`
    /// (vLLM, SGLang and llama.cpp pass it to the chat template, which is how Qwen3 turns thinking off);
    /// `templateKwargs` false leaves it out for a server that refused it.
    func shape(_ body: inout [String: Any], maxTokens: Int, templateKwargs: Bool = true) {
        body["max_tokens"] = maxTokens
        body["temperature"] = 0.2
        switch provider.id {
        case .gemini:
            let model = (body["model"] as? String) ?? textModel
            if model.contains("2.5") {
                body["reasoning_effort"] = "none"
            } else {
                // Gemini 3 rejects "none": flash-lite supports "minimal", full Flash/Pro uses "low".
                body["reasoning_effort"] = model.lowercased().contains("flash-lite") ? "minimal" : "low"
                // Thinking tokens count toward max_tokens on Gemini 3; ensure short check probes have headroom.
                if maxTokens < 256 { body["max_tokens"] = 256 }
            }
        case .openrouter, .zenmux:
            body["reasoning"] = ["enabled": false]
        case .custom:
            if templateKwargs { body["chat_template_kwargs"] = ["enable_thinking": false] }
        case .parspack, .offline:
            break
        }
    }

    /// One WAV in a user message: standard `input_audio`, except Qwen omni models want a data URL inside it.
    func audioPart(wav: Data, model: String) -> [String: Any] {
        var b64 = wav.base64EncodedString()
        let tail = model.split(separator: "/").last.map(String.init) ?? model
        if tail.lowercased().hasPrefix("qwen") { b64 = "data:audio/wav;base64," + b64 }
        return ["type": "input_audio", "input_audio": ["data": b64, "format": "wav"]]
    }

    /// The model thought before answering, which makes every translation slow: a `reasoning_content`
    /// (or `reasoning`) field, reasoning tokens in the usage, or a `<think>` block in the answer.
    static func thought(_ root: [String: Any]) -> Bool {
        let message = ((root["choices"] as? [[String: Any]])?.first?["message"]) as? [String: Any]
        for k in ["reasoning_content", "reasoning"] {
            if let r = message?[k] as? String, !r.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return true }
        }
        let details = (root["usage"] as? [String: Any])?["completion_tokens_details"] as? [String: Any]
        if let n = details?["reasoning_tokens"] as? Int, n > 0 { return true }
        return (message?["content"] as? String)?.contains("<think>") ?? false
    }

    private static let notChatPattern = #"(embed|whisper|tts|asr|transcribe|dall-e|image|moderation|realtime|sora|search|video|seedance|wan\d)"#

    /// Model ids from a `/models` reply, recommended ones first: those that answer in text, and for
    /// `hears` only those that take audio in. ZenMux lists modalities at the top level, OpenRouter
    /// under `architecture`; a service that omits modalities (e.g. ParsPack AI Studio, Ollama) keeps
    /// all non-excluded chat models so the user can choose from live catalog IDs.
    static func catalog(from data: Data, recommended: [String], hears: Bool = false) -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let list = root["data"] as? [[String: Any]] else { return recommended }
        let hasModalities = list.contains { m in
            let arch = m["architecture"] as? [String: Any]
            let ins = (m["input_modalities"] ?? arch?["input_modalities"]) as? [String]
            return !(ins ?? []).isEmpty
        }
        var ids: [String] = []
        for m in list {
            guard let rawID = m["id"] as? String, !rawID.isEmpty, !rawID.hasSuffix(":batch") else { continue }
            let id = rawID.hasPrefix("models/") ? String(rawID.dropFirst("models/".count)) : rawID
            let arch = m["architecture"] as? [String: Any]
            let ins = (m["input_modalities"] ?? arch?["input_modalities"]) as? [String] ?? []
            let outs = (m["output_modalities"] ?? arch?["output_modalities"]) as? [String] ?? []
            if !outs.isEmpty, !outs.contains("text") { continue }
            if ins == ["audio"] { continue } // speech-to-text only: no prompt, no translation
            if hears && hasModalities && !ins.contains("audio") { continue }
            if outs.isEmpty, id.range(of: notChatPattern, options: .regularExpression) != nil { continue }
            ids.append(id)
        }
        let recSet = Set(recommended)
        var seen: Set<String> = []
        let uniqueRest = ids.filter { !recSet.contains($0) && seen.insert($0).inserted }
        if hears {
            func audioLikely(_ id: String) -> Bool {
                let l = id.lowercased()
                return l.contains("gemini") || l.contains("audio") || l.contains("omni")
            }
            let sorted = uniqueRest.sorted { a, b in
                let la = audioLikely(a), lb = audioLikely(b)
                return la != lb ? la : a < b
            }
            return recommended + sorted
        }
        return recommended + uniqueRest.sorted()
    }

    /// Text models from a `/models` reply, recommended ones first.
    static func textModels(fromCatalog data: Data, recommended: [String]) -> [String] {
        catalog(from: data, recommended: recommended, hears: false)
    }
}
