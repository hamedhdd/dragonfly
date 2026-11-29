import Foundation
import Testing
@testable import Dragonfly

/// Answers the AI service requests from the test, and keeps what was asked. Requests reach a URLProtocol
/// with the body as a stream, not `httpBody`.
final class AIStub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var reply: (Int, String) = (200, "")
    nonisolated(unsafe) static var seen: [(at: Date, body: [String: Any])] = []
    /// Where each request went and the key it carried, in order.
    nonisolated(unsafe) static var sent: [(host: String, auth: String?)] = []
    /// Answers each request by what it asked, instead of `reply`.
    nonisolated(unsafe) static var respond: (([String: Any]) -> (Int, String))?
    private static let lock = NSLock()

    static func reset(_ status: Int = 200, _ body: String) {
        lock.withLock { reply = (status, body); seen = []; sent = []; respond = nil }
    }

    static func chatReply(_ text: String, finish: String? = "stop") -> String {
        var choice: [String: Any] = ["message": ["content": text]]
        if let finish { choice["finish_reason"] = finish }
        return String(data: try! JSONSerialization.data(withJSONObject: ["choices": [choice]]), encoding: .utf8)!
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        var data = Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buf = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable { let n = stream.read(&buf, maxLength: buf.count); if n <= 0 { break }; data.append(buf, count: n) }
            stream.close()
        }
        let body = (try? JSONSerialization.jsonObject(with: data) as? [String: Any]) ?? [:]
        let (status, text) = Self.lock.withLock {
            Self.seen.append((Date(), body))
            Self.sent.append((request.url?.host ?? "", request.value(forHTTPHeaderField: "Authorization")))
            return Self.respond?(body) ?? Self.reply
        }
        let headers = text.hasPrefix("{") ? ["Content-Type": "application/json"] : nil
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(text.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

/// The key file and the the AI service client share `AIKey`'s state, so these run one at a time in a temp folder.
@MainActor @Suite(.serialized) struct AIClientTests {
    let folder: URL

    init() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("dragonfly-key-\(UUID().uuidString)")
        AIKey.folderOverride = folder
    }

    private func client() -> AIClient {
        AIKey.save("sk-test-0000000000")
        let ai = AIClient()
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [AIStub.self]
        ai.session = URLSession(configuration: config)
        return ai
    }

    // MARK: Custom service

    private func customClient() -> AIClient {
        let ai = client()
        ai.config = { AIConfig(provider: .custom, base: URL(string: "http://localhost:9/v1/"), textModel: "m") }
        return ai
    }

    @Test func aServerThatRefusesTemplateKwargsIsAskedWithoutThem() async throws {
        AIStub.reset(200, "")
        AIStub.respond = { body in body["chat_template_kwargs"] != nil ? (400, "{}") : (200, AIStub.chatReply("好")) }
        let ai = customClient()
        #expect(try await ai.chat(content: "x", instruction: "Translate.", priority: .translate) == "好")
        _ = try await ai.chat(content: "y", instruction: "Translate.", priority: .translate)
        let bodies = AIStub.seen.map(\.body)
        #expect(bodies.count == 3 && bodies[0]["chat_template_kwargs"] != nil && bodies[1]["chat_template_kwargs"] == nil)
        // Not sent again once refused.
        #expect(bodies[2]["chat_template_kwargs"] == nil)
    }

    @Test func aRefusalForSomethingElseKeepsThinkingOff() async throws {
        AIStub.reset(200, "")
        // No JSON mode on this server: 400 with or without the kwargs. Asked again without JSON mode.
        AIStub.respond = { body in body["response_format"] != nil ? (400, "{}") : (200, AIStub.chatReply("好")) }
        let ai = customClient()
        #expect(try await ai.chat(content: "x", instruction: "Notes.", priority: .translate, json: true) == "好")
        #expect(AIStub.seen.last?.body["response_format"] == nil && AIStub.seen.last?.body["chat_template_kwargs"] != nil)
        _ = try await ai.chat(content: "y", instruction: "Translate.", priority: .translate)
        #expect(AIStub.seen.last?.body["chat_template_kwargs"] != nil)
    }

    // MARK: Notes apart

    private func notesClient(own: Bool) -> AIClient {
        let ai = client()
        AIKey.save("sk-main-1111111111", "custom")
        ai.config = { AIConfig(provider: .custom, base: URL(string: "https://main.example/v1/"), textModel: "mt",
                                 notesModel: "big", notesBase: own ? URL(string: "https://notes.example/v1/") : nil,
                                 notesOwnService: own) }
        return ai
    }

    @Test func notesGoToTheirModelAndServerTranslationStays() async throws {
        AIStub.reset(200, AIStub.chatReply("{}"))
        let ai = notesClient(own: true)
        AIKey.save("sk-notes-222222222", AIClient.notesKeyName)
        _ = try await ai.chat(content: "x", instruction: "Notes.", priority: .notes, json: true)
        _ = try await ai.chat(content: "y", instruction: "Translate.", priority: .translate)
        #expect(AIStub.seen.map { $0.body["model"] as? String } == ["big", "mt"])
        #expect(AIStub.sent.map(\.host) == ["notes.example", "main.example"])
        #expect(AIStub.sent.map(\.auth) == ["Bearer sk-notes-222222222", "Bearer sk-main-1111111111"])
    }

    @Test func notesWithoutTheirOwnKeyUseTheTranslationKey() async throws {
        AIStub.reset(200, AIStub.chatReply("{}"))
        let ai = notesClient(own: true)
        _ = try await ai.chat(content: "x", instruction: "Notes.", priority: .notes)
        #expect(AIStub.sent.first?.auth == "Bearer sk-main-1111111111")
        // The same service, another model: same address and key.
        let same = notesClient(own: false)
        AIKey.save("sk-notes-222222222", AIClient.notesKeyName)
        _ = try await same.chat(content: "x", instruction: "Notes.", priority: .notes)
        #expect(AIStub.sent.last?.host == "main.example" && AIStub.sent.last?.auth == "Bearer sk-main-1111111111")
        #expect(AIStub.seen.last?.body["model"] as? String == "big")
    }

    @Test func aRefusedNotesKeyLeavesTranslationWorking() async throws {
        AIStub.reset(200, "")
        AIStub.respond = { body in body["model"] as? String == "big" ? (401, "{}") : (200, AIStub.chatReply("好")) }
        let ai = notesClient(own: true)
        await #expect(throws: AIClient.Failure.invalidKey) {
            try await ai.chat(content: "x", instruction: "Notes.", priority: .notes)
        }
        #expect(ai.keyState != .invalid)
        #expect(try await ai.chat(content: "y", instruction: "Translate.", priority: .translate) == "好")
    }

    @Test func notesAtAnUnusableAddressSendNothing() async throws {
        AIStub.reset(200, AIStub.chatReply("{}"))
        let ai = client()
        AIKey.save("sk-main-1111111111", "custom")
        AIKey.save("sk-notes-222222222", AIClient.notesKeyName)
        ai.config = { AIConfig(provider: .custom, base: URL(string: "https://main.example/v1/"), textModel: "mt",
                                 notesOwnService: true, notesBadAddress: true) }
        await #expect(throws: AIClient.Failure.noKey) {
            try await ai.chat(content: "x", instruction: "Notes.", priority: .notes)
        }
        #expect(AIStub.sent.isEmpty)
    }

    @Test func notesFallBackToTranslationUntilSet() {
        let base = URL(string: "https://main.example/v1/")
        let plain = AIConfig(provider: .custom, base: base, textModel: "mt")
        #expect(!plain.notesApart && plain.forNotes == plain)
        let model = AIConfig(provider: .custom, base: base, textModel: "mt", notesModel: "big")
        #expect(model.notesApart && model.forNotes.textModel == "big" && model.forNotes.base == base)
        // Only the custom service splits.
        let gem = AIConfig(provider: .gemini, base: AIProvider.gemini.base, textModel: "x", notesModel: "big")
        #expect(!gem.notesApart && gem.forNotes.textModel == "x")
    }

    // MARK: Retries

    @Test func finalNotesKeepRetryingForAboutAMinute() {
        #expect(AIClient.retryWaits(.translate).isEmpty)
        #expect(AIClient.retryWaits(.speak, patient: true).isEmpty)
        #expect(AIClient.retryWaits(.notes) == [1, 2, 4])
        let patient = AIClient.retryWaits(.notes, patient: true)
        #expect(patient.count == 6)
        #expect((50...70).contains(patient.reduce(0, +)))
    }

    @Test func heardAudioRetriesAndTextFailsFast() {
        #expect(AIClient.retryWaits(.translate, audio: true) == [1, 2, 4, 8])
        #expect(AIClient.retryWaits(.speak, audio: true) == [1])
        #expect(AIClient.retryWaits(.translate, audio: false).isEmpty)
    }

    @Test func retryAfterIsSecondsOrADate() {
        #expect(AIClient.retryAfterSeconds("5") == 5)
        #expect(AIClient.retryAfterSeconds(nil) == nil)
        #expect(AIClient.retryAfterSeconds("soon") == nil)
        let now = Date(timeIntervalSince1970: 1_700_000_000)  // Tue, 14 Nov 2023 22:13:20 GMT
        #expect(AIClient.retryAfterSeconds("Tue, 14 Nov 2023 22:13:30 GMT", now: now) == 10)
    }

    @Test func heardAudioOutlastsA429AndTextFallsBackMeanwhile() async throws {
        AIStub.reset(200, "")
        var first = true
        AIStub.respond = { _ in
            if first { first = false; return (429, "{}") }
            return (200, AIStub.chatReply("ORIGINAL: hi\nTRANSLATION: 你好"))
        }
        let ai = client()
        async let heard = ai.chat(content: "x", instruction: "Hear.", priority: .translate, audio: Data([0, 1]))
        // The 429 pauses the gate: a text translation now fails at once (its caller uses Google)
        // instead of spending the pause in the queue.
        try await Task.sleep(for: .milliseconds(300))
        await #expect(throws: AIClient.Failure.rateLimited) {
            try await ai.chat(content: "y", instruction: "Translate.", priority: .translate)
        }
        let reply = try await heard
        #expect(reply.hasPrefix("ORIGINAL"))
        #expect(AIStub.seen.count == 2)
        let gap = AIStub.seen[1].at.timeIntervalSince(AIStub.seen[0].at)
        #expect(gap >= 1 && gap < 2)
        #expect(ai.rateLimitedAt == nil)
    }

    // MARK: Key file

    @Test func keyFileIsOnlyForThisUser() throws {
        #expect(AIKey.save("sk-abc1234567890"))
        let file = folder.appendingPathComponent("ai-key-gemini")
        let fm = FileManager.default
        #expect(try fm.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(try fm.attributesOfItem(atPath: folder.path)[.posixPermissions] as? Int == 0o700)
        #expect(try file.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true)
        #expect(try String(contentsOf: file, encoding: .utf8) == "sk-abc1234567890")
    }

    @Test func keyIsNotInUserDefaults() {
        let key = "sk-not-in-defaults-\(UUID().uuidString)"
        AIKey.save(key)
        let values = UserDefaults.standard.dictionaryRepresentation().values.map { "\($0)" }
        #expect(!values.contains(where: { $0.contains(key) }))
    }

    @Test func keyReadsTrimmedAndRemoves() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try "  sk-spaced-key \n".write(to: folder.appendingPathComponent("ai-key-gemini"), atomically: true, encoding: .utf8)
        AIKey.folderOverride = folder // forget the cached value
        #expect(AIKey.read() == "sk-spaced-key")
        AIKey.remove()
        #expect(AIKey.read() == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.appendingPathComponent("ai-key-gemini").path))
    }

    @Test func emptyKeyFileIsNoKey() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try " \n".write(to: folder.appendingPathComponent("ai-key-gemini"), atomically: true, encoding: .utf8)
        AIKey.folderOverride = folder
        #expect(AIKey.read() == nil)
    }

    @Test func eachServiceHasItsOwnKeyFile() throws {
        #expect(AIKey.save("AIza-gem-111", "gemini"))
        #expect(AIKey.save("sk-zen-222", "zenmux"))
        let file = folder.appendingPathComponent("ai-key-zenmux")
        #expect(try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int == 0o600)
        #expect(AIKey.read("gemini") == "AIza-gem-111" && AIKey.read("zenmux") == "sk-zen-222" && AIKey.read("parspack") == nil)
        AIKey.remove("zenmux")
        #expect(AIKey.read("zenmux") == nil && AIKey.read() == "AIza-gem-111")
    }

    @Test func maskedShowsOnlyTheEnds() {
        #expect(AIKey.masked("sk-abcdefghij3f9a") == "sk-" + String(repeating: "•", count: 12) + "3f9a")
        #expect(AIKey.masked("short") == "sk-…")
    }

    // MARK: Client

    @Test func contentGoesInTheSystemMessageAndThinkingIsOff() async throws {
        let ai = client()
        AIStub.reset(200, AIStub.chatReply(" Hello. "))
        let out = try await ai.chat(content: "你好。", instruction: "Translate the system message.", priority: .translate)
        #expect(out == "Hello.")
        let body = try #require(AIStub.seen.first?.body)
        #expect(body["reasoning_effort"] as? String == "minimal")
        #expect(body["stream"] as? Bool == false)
        let messages = try #require(body["messages"] as? [[String: Any]])
        #expect(messages.count == 2)
        #expect(messages[0]["role"] as? String == "system")
        #expect(messages[0]["content"] as? String == "你好。")
        #expect(messages[1]["role"] as? String == "user")
        #expect(messages[1]["content"] as? String == "Translate the system message.")
    }

    @Test func eachRequestIsReportedWithServiceModelAndUse() async throws {
        let ai = client()
        var calls: [AICall] = []
        ai.onCall = { calls.append($0) }
        AIStub.reset(200, AIStub.chatReply("ok"))
        _ = try await ai.chat(content: "x", instruction: "y", priority: .translate)
        _ = try await ai.chat(content: "x", instruction: "y", priority: .notes)
        _ = try await ai.chat(content: "x", instruction: "y", priority: .notes, model: "gemini-3.8-flash", role: "speakers")
        #expect(calls.map(\.provider) == ["gemini", "gemini", "gemini"])
        #expect(calls.map(\.role) == ["translate", "notes", "speakers"])
        #expect(calls.map(\.model) == ["gemini-3.5-flash-lite", "gemini-3.5-flash-lite", "gemini-3.8-flash"])
        #expect(calls.allSatisfy { $0.outcome == "ok" })
    }

    @Test func voiceRequestsAreReportedWithFirstAudio() async throws {
        let ai = client()
        var calls: [AICall] = []
        ai.onCall = { calls.append($0) }
        AIStub.reset(200, #"{"candidates":[{"content":{"parts":[{"inlineData":{"mimeType":"audio/pcm","data":"MDEyMzQ1Njc4OQ=="}}]}}]}"#)   // Gemini native JSON audio
        var chunks = 0
        for try await _ in ai.speech("你好世界") { chunks += 1 }
        #expect(chunks == 1)
        let c = try #require(calls.first)
        #expect(c.role == "voice" && c.provider == "gemini" && c.model == "gemini-3.8-flash-tts")
        #expect(c.outcome == "ok" && c.chars == 4 && c.firstAudio != nil && c.promptTokens == 0)
    }

    @Test func aJSONObjectInPlainTextCountsAsJSON() {
        func reply(_ t: String) -> [String: Any] { ["choices": [["message": ["content": t]]]] }
        #expect(AIClient.answersJSON(reply("{\"ok\": true}")))
        #expect(AIClient.answersJSON(reply("```json\n{\"ok\": true}\n```")))
        #expect(!AIClient.answersJSON(reply("ok")))
        #expect(!AIClient.answersJSON(nil))
    }

    @Test func rejectedKeyIsMarkedInvalid() async {
        let ai = client()
        AIStub.reset(401, "{}")
        await #expect(throws: AIClient.Failure.invalidKey) {
            try await ai.chat(content: "x", instruction: "y", priority: .translate)
        }
        #expect(ai.keyState == .invalid)
        #expect(!ai.usable)
    }

    @Test func searchStyleRepliesAreDropped() async {
        let ai = client()
        AIStub.reset(200, AIStub.chatReply("根据现有检索证据，……"))
        await #expect(throws: AIClient.Failure.hijacked) {
            try await ai.chat(content: "x", instruction: "y", priority: .translate)
        }
        AIStub.reset(200, AIStub.chatReply("As an AI language model, I cannot help."))
        await #expect(throws: AIClient.Failure.hijacked) {
            try await ai.chat(content: "x", instruction: "y", priority: .translate)
        }
    }

    @Test func noKeyMeansNoRequest() async {
        let ai = client()
        AIKey.remove()
        AIStub.reset(200, AIStub.chatReply("Hello."))
        await #expect(throws: AIClient.Failure.noKey) {
            try await ai.chat(content: "x", instruction: "y", priority: .translate)
        }
        #expect(AIStub.seen.isEmpty)
    }

    @Test func startsAreSpacedAndGoInPriorityOrder() async throws {
        let ai = client()
        AIStub.reset(200, AIStub.chatReply("ok"))
        // The first call takes the gate; the next three queue behind it, asked in reverse priority.
        _ = try await ai.chat(content: "first", instruction: "i", priority: .notes)
        async let notes = ai.chat(content: "notes", instruction: "i", priority: .notes)
        async let translate = ai.chat(content: "translate", instruction: "i", priority: .translate)
        async let speak = ai.chat(content: "speak", instruction: "i", priority: .speak)
        _ = try await (notes, translate, speak)
        let order = AIStub.seen.map { (($0.body["messages"] as? [[String: Any]])?.first?["content"] as? String) ?? "" }
        #expect(order == ["first", "speak", "translate", "notes"])
        let times = AIStub.seen.map(\.at)
        for (a, b) in zip(times, times.dropFirst()) {
            #expect(b.timeIntervalSince(a) >= 0.18)
        }
    }
}
