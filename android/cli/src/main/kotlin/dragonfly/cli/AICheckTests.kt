// AI check tests (AICheck.kt): all step classifications, provider key ownership, Gemini AQ. /
// 403 Blocked / ApiDisabled, ParsPack, Offline, passive results, and blocking summaries.
package dragonfly.cli

import dragonfly.*
import dragonfly.AICheck.Reason
import dragonfly.AICheck.State
import dragonfly.AICheck.StepID

object AICheckTests {
    val tests: List<Pair<String, () -> Unit>> = listOf(
        "aiCheckEachFailureStopsAtItsStep" to ::classify,
        "aiCheckAFailedStepSkipsTheRestAndAReplyProvesTheOnesBefore" to ::failSkips,
        "aiCheckASuccessClearsAnEarlierFailure" to ::passClears,
        "aiCheckHeardAudioSaysNothingAboutTheTextModel" to ::hearIsNotText,
        "aiCheckBusyPassesAndNeedsNobody" to ::busyPasses,
        "aiCheckKeyPrefixesTellWhoseKeyItIs" to ::prefixes,
        "aiCheckBalanceIsTheSmallerOfKeyLimitAndCredits" to ::balance,
        "aiCheckListedModelsReadsEveryID" to ::listed,
        "aiCheckMessagesNameTheServiceAndTheProxyHintFollowsTheProxy" to ::messages,
        "aiCheckAllFourStepsPassOnAGoodService" to ::clientPasses,
        "aiCheckAModelTheServiceNoLongerListsIsMissing" to ::clientNoModel,
        "aiCheckTheHearCatalogCountsOnlyWhenItSaysWhatHears" to ::clientHearCatalog,
        "aiCheckAManagementKeyIsNeverSent" to ::clientMgmtKey,
        "aiCheckOpenRouterReadsItsBalance" to ::clientBalance,
        "aiCheckUnreachableAsksTheProxyAndTheNetworkLooksAgain" to ::clientUnreachable,
        "aiCheckRealRequestsKeepTheStepsCurrent" to ::clientPassive,
        "aiCheckSimulatedReasonsForScreenshots" to ::simulated,
        "aiCheckOnlyWhatTheUserMustFixIsSaidBeyondSettings" to ::blocking,
    )

    private fun check(ok: Boolean, what: String) { if (!ok) throw AssertionError(what) }
    private fun <T> equal(expected: T, actual: T, what: String) { if (expected != actual) throw AssertionError("$what: expected «$expected», got «$actual»") }
    private fun http(code: Int) = AIException(AIException.Kind.Http, code)

    fun classify() {
        equal(AICheck.Failure(StepID.Reach, Reason.Unreachable, null), AICheck.classify(AIException(AIException.Kind.Network), StepID.Text), "network")
        equal(AICheck.Failure(StepID.Reach, Reason.Unreachable, null), AICheck.classify(AIException(AIException.Kind.Timeout), StepID.Hear), "timeout")
        equal(AICheck.Failure(StepID.Reach, Reason.Blocked, 403), AICheck.classify(AIException(AIException.Kind.RegionBlocked, 403), StepID.Text), "blocked")
        equal(AICheck.Failure(StepID.Key, Reason.ApiDisabled, 403), AICheck.classify(AIException(AIException.Kind.ApiDisabled, 403), StepID.Text), "apiDisabled")
        equal(AICheck.Failure(StepID.Key, Reason.InvalidKey, null), AICheck.classify(AIException(AIException.Kind.InvalidKey), StepID.Text), "401")
        equal(AICheck.Failure(StepID.Key, Reason.NoCredit, 402), AICheck.classify(http(402), StepID.Text), "402")
        equal(AICheck.Failure(StepID.Text, Reason.NoModel, 404), AICheck.classify(http(404), StepID.Text), "text 404")
        equal(AICheck.Failure(StepID.Text, Reason.NoModel, 400), AICheck.classify(http(400), StepID.Text), "text 400")
        equal(AICheck.Failure(StepID.Text, Reason.Busy, null), AICheck.classify(AIException(AIException.Kind.RateLimited), StepID.Text), "429")
        equal(AICheck.Failure(StepID.Key, Reason.ServerError, 503), AICheck.classify(http(503), StepID.Key), "5xx")
        equal(null, AICheck.classify(AIException(AIException.Kind.Hijacked), StepID.Text), "hijacked")
        for (code in listOf(400, 404, 415, 422)) equal(AICheck.Failure(StepID.Hear, Reason.Deaf, code), AICheck.classify(http(code), StepID.Hear), "hear $code")
        equal(AICheck.Failure(StepID.Text, Reason.ServerError, 415), AICheck.classify(http(415), StepID.Text), "text 415")
        equal(AICheck.Failure(StepID.Hear, Reason.Busy, null), AICheck.classify(AIException(AIException.Kind.RateLimited), StepID.Hear), "hear 429")
    }

    fun failSkips() {
        val c = AICheck().fail(StepID.Key, Reason.InvalidKey)
        equal(State.Ok(), c[StepID.Reach], "reach proven")
        equal(State.Fail(Reason.InvalidKey), c[StepID.Key], "key")
        equal(State.Skipped, c[StepID.Text], "text skipped")
        equal(State.Skipped, c[StepID.Hear], "hear skipped")
        equal(StepID.Key, c.failure?.step, "failure")
        equal(State.Untested, AICheck().fail(StepID.Key, Reason.MgmtKey, reached = false)[StepID.Reach], "nothing sent")
    }

    fun passClears() {
        val c = AICheck().fail(StepID.Reach, Reason.Unreachable).copy(proxy = AICheck.ProxyHint.None).pass(StepID.Text, 1.5)
        equal(null, c.failure, "cleared")
        check(c[StepID.Reach] == State.Ok() && c[StepID.Text] == State.Ok(1.5), "proven")
        equal(State.Untested, c[StepID.Hear], "hearing open again")
        equal(null, c.proxy, "no proxy hint")
    }

    fun hearIsNotText() {
        val c = AICheck().fail(StepID.Reach, Reason.Unreachable).pass(StepID.Hear, 0.9)
        equal(State.Untested, c[StepID.Text], "text unproven")
        equal(State.Ok(0.9), c[StepID.Hear], "hear")
        val d = AICheck().fail(StepID.Hear, Reason.Deaf, 400)
        equal(State.Untested, d[StepID.Text], "text still unproven")
        val m = AICheck().fail(StepID.Text, Reason.NoModel, 404).pass(StepID.Hear, 1.0)
        equal(Reason.NoModel, m.failure?.reason, "a missing text model stays missing")
    }

    fun blocking() {
        loadStrings("en")
        val needs = setOf(Reason.InvalidKey, Reason.ApiDisabled, Reason.MgmtKey, Reason.NoCredit, Reason.NoModel, Reason.NoJSON, Reason.BadAddress, Reason.Deaf)
        for (r in Reason.values()) {
            val b = AICheck.simulated(r).blocking("Google Gemini", "openai/gpt-x", "google/omni-y")
            equal(r in needs, b != null, "blocking $r")
        }
        equal(null, AICheck().blocking("Google Gemini", "t", "h"), "nothing known yet")
        equal("The Google Gemini key doesn't work" to "Listening needs this fixed first",
              AICheck.simulated(Reason.InvalidKey).blocking("Google Gemini", "t", "h"), "key")
        equal("ZenMux doesn't have the model gpt-x." to "Subtitles go on; notes pause",
              AICheck.simulated(Reason.NoModel).blocking("ZenMux", "openai/gpt-x", "h"), "short model, notes only")
        equal("omni-y can't hear audio.",
              AICheck.simulated(Reason.Deaf).blocking("ZenMux", "t", "google/omni-y")?.first, "deaf")
        equal(null, AICheck.simulated(Reason.InvalidKey).pass(StepID.Hear, 1.0).blocking("Google Gemini", "t", "h"), "fixed")
    }

    fun busyPasses() {
        val c = AICheck().pass(StepID.Text, null).with(StepID.Text, State.Busy).copy(at = 1)
        check(c.passed && c.busy && !c.needsUser, "busy passes")
    }

    fun prefixes() {
        equal("gemini" to false, AICheck.owner("AIzaSyTest123"), "AI Studio")
        equal("gemini" to false, AICheck.owner(" AQ.Ab8RN6Test"), "Vertex AI Express")
        equal("openrouter" to false, AICheck.owner("sk-or-v1-abc"), "OpenRouter")
        equal("zenmux" to false, AICheck.owner(" sk-payg-abc\n"), "ZenMux")
        equal("zenmux" to true, AICheck.owner("sk-mgmt-abc"), "management")
        equal(null, AICheck.owner("sk-abc"), "ParsPack or custom")
    }

    fun balance() {
        loadStrings("en")
        val key = Json.parseObject("""{"data":{"limit_remaining":1.72}}""")
        val credits = Json.parseObject("""{"data":{"total_credits":10,"total_usage":3.92}}""")
        equal(1.72, AICheck.balance(key, credits), "smaller")
        check(Math.abs(AICheck.balance(Json.parseObject("""{"data":{"limit_remaining":null}}"""), credits)!! - 6.08) < 0.001, "no key limit")
        equal(1.72, AICheck.balance(key, null), "key only")
        equal(null, AICheck.balance(null, null), "nothing")
        val c = AICheck(balance = 0.3)
        check(c.lowBalance && c.needsUser, "low")
        check(c.balanceLine("OpenRouter")!!.contains("0.30"), "says how much")
    }

    fun listed() {
        equal(setOf("google/gemini-3.5-flash-lite", "qwen/qwen3.8-flash"),
              AICheck.listedModels("""{"data":[{"id":"models/google/gemini-3.5-flash-lite"},{"id":"qwen/qwen3.8-flash"}]}"""), "ids")
        equal(null, AICheck.listedModels("{}"), "none")
        equal(null, AICheck.listedModels("""{"data":[]}"""), "empty")
        equal(setOf("q/omni"), AICheck.listedHearing("""{"data":[{"id":"q/omni","input_modalities":["text","audio"]},{"id":"q/text","architecture":{"input_modalities":["text"]}}]}"""), "audio in")
        equal(null, AICheck.listedHearing("""{"data":[{"id":"qwen3:14b"}]}"""), "says nothing about modalities")
    }

    fun messages() {
        loadStrings("en")
        var c = AICheck().fail(StepID.Reach, Reason.Unreachable)
        check(c.message("ZenMux", "zenmux.ai", "m", "h")!!.contains("zenmux.ai"), "host")
        equal(null, c.proxyLine("ZenMux", "zenmux.ai"), "no hint before it's known")
        c = c.copy(proxy = AICheck.ProxyHint.SystemOn)
        check(c.proxyLine("ZenMux", "zenmux.ai")!!.contains("zenmux.ai"), "proxy on: the host")
        c = c.copy(proxy = AICheck.ProxyHint.None)
        check(c.proxyLine("ZenMux", "zenmux.ai")!!.contains("ZenMux"), "no proxy: the service")
        check(AICheck().fail(StepID.Reach, Reason.Blocked, 403).message("Google Gemini", "generativelanguage.googleapis.com", "m", "h")!!.contains("403"), "blocked")
        check(AICheck().fail(StepID.Key, Reason.ApiDisabled, 403).message("Google Gemini", "aiplatform.googleapis.com", "m", "h")!!.contains("Vertex AI API"), "apiDisabled")
        check(AICheck().fail(StepID.Text, Reason.NoModel, 404).message("ZenMux", "zenmux.ai", "x/y", "h")!!.contains("x/y"), "text model")
        check(AICheck().fail(StepID.Hear, Reason.Deaf, 400).message("ZenMux", "zenmux.ai", "x/y", "a/deaf")!!.contains("a/deaf"), "hear model")
        equal(null, AICheck().fail(StepID.Key, Reason.InvalidKey).copy(proxy = AICheck.ProxyHint.None).proxyLine("ZenMux", "zenmux.ai"), "not the network")
    }

    // MARK: The client

    private class Fake(val respond: (String, String) -> Transport.Response) : Transport {
        val sent = mutableListOf<String>()
        override fun send(url: String, method: String, body: String?, headers: Map<String, String>, timeoutMs: Int): Transport.Response {
            synchronized(sent) { sent.add(url) }
            return respond(url, body ?: "")
        }
    }

    private fun reply(content: String) = Transport.Response(200, Json.write(mapOf(
        "choices" to listOf(mapOf("message" to mapOf("content" to content), "finish_reason" to "stop"))), pretty = false))

    private val MODELS = Json.write(mapOf("data" to listOf(
        mapOf("id" to "google/gemini-3.5-flash-lite", "input_modalities" to listOf("text"), "output_modalities" to listOf("text")),
        mapOf("id" to "qwen/qwen3.8-omni-flash", "input_modalities" to listOf("text", "audio"), "output_modalities" to listOf("text")),
        mapOf("id" to "x/text-only", "input_modalities" to listOf("text"), "output_modalities" to listOf("text")))), pretty = false)

    private fun service(url: String, body: String) = when {
        url.endsWith("models") -> Transport.Response(200, MODELS)
        "input_audio" in body -> reply("NONE")
        else -> reply("OK")
    }

    private fun client(fake: Transport, s: AppSettings, key: String = "sk-payg-test-0000"): AIClient {
        val k = AIKey(PlainProtector, service = { s.aiProvider })
        k.remove()
        k.save(key)
        return AIClient(k, fake, config = s::aiConfig)
    }

    fun clientPasses() {
        val ai = client(Fake(::service), AppSettings(aiProvider = "zenmux"))
        equal(KeyState.Ok, ai.check(), "ok")
        val c = ai.aiCheck
        check(c.passed && c.failure == null, "passed: ${c.summary}")
        check(c.steps.all { AICheck.isOk(it.state) }, "every step: ${c.summary}")
        check((c[StepID.Text] as State.Ok).seconds != null && (c[StepID.Hear] as State.Ok).seconds != null, "timed")
        equal(true, ai.hears, "hears")
    }

    fun clientNoModel() {
        val s = AppSettings(aiProvider = "zenmux", aiModels = mutableMapOf("zenmux" to "gone/model"))
        val ai = client(Fake(::service), s)
        ai.check()
        equal(AICheck.Failure(StepID.Text, Reason.NoModel, null), ai.aiCheck.failure, "absent from /models")
        equal(State.Skipped, ai.aiCheck[StepID.Hear], "hearing not reached")
        equal(KeyState.Ok, ai.keyState, "the key itself works")
    }

    fun clientHearCatalog() {
        val s = AppSettings(aiProvider = "zenmux", aiHearModels = mutableMapOf("zenmux" to "x/text-only"))
        val ai = client(Fake(::service), s)
        ai.check()
        equal(Reason.Deaf, ai.aiCheck.failure?.reason, "deaf by the catalog")
        equal(false, ai.hears, "can't hear")
        val custom = AppSettings(aiProvider = "custom", aiCustomBase = "https://x.example/v1", aiModels = mutableMapOf("custom" to "qwen3:14b"),
                                 aiHearModels = mutableMapOf("custom" to "qwen3-omni"))
        val plain = client(Fake { url, body -> if (url.endsWith("models")) Transport.Response(200, """{"data":[{"id":"qwen3:14b"},{"id":"qwen3-omni"}]}""") else service(url, body) }, custom, key = "sk-x-0000")
        plain.check()
        check(plain.aiCheck.passed && plain.aiCheck.failure == null, "passes: ${plain.aiCheck.summary}")
    }

    fun clientMgmtKey() {
        val fake = Fake(::service)
        val ai = client(fake, AppSettings(aiProvider = "zenmux"), key = "sk-mgmt-0000")
        equal(KeyState.Invalid, ai.check(), "refused")
        equal(Reason.MgmtKey, ai.aiCheck.failure?.reason, "management")
        equal(State.Untested, ai.aiCheck[StepID.Reach], "nothing sent")
        check(fake.sent.isEmpty(), "no request")
    }

    fun clientBalance() {
        val fake = Fake { url, body ->
            when {
                url.endsWith("/key") -> Transport.Response(200, """{"data":{"limit_remaining":0.4}}""")
                url.endsWith("/credits") -> Transport.Response(200, """{"data":{"total_credits":5,"total_usage":1}}""")
                url.endsWith("models") -> Transport.Response(200, """{"data":[{"id":"google/gemini-3.5-flash-lite","architecture":{"input_modalities":["text"]}},{"id":"qwen/qwen3.8-omni-flash","architecture":{"input_modalities":["audio","text"]}}]}""")
                else -> service(url, body)
            }
        }
        val ai = client(fake, AppSettings(aiProvider = "openrouter"), key = "sk-or-v1-0000")
        ai.check()
        equal(0.4, ai.aiCheck.balance, "the smaller")
        check(ai.aiCheck.passed && ai.aiCheck.lowBalance && ai.aiCheck.needsUser, "passed, but low: ${ai.aiCheck.summary}")
    }

    fun clientUnreachable() {
        loadStrings("en")
        var down = true
        val ai = client(Fake { url, body -> if (down) throw java.io.IOException("no route") else service(url, body) }, AppSettings(aiProvider = "zenmux"))
        ai.proxyHint = { AICheck.ProxyHint.None }
        equal(KeyState.Unreachable, ai.check(), "unreachable")
        equal("reach=fail(unreachable) key=skipped text=skipped hear=skipped proxy=none", ai.aiCheck.summary.substringBefore(" passive"), "steps")
        check(ai.aiCheck.proxyLine(ai.serviceName, ai.serviceHost) != null, "the hint")
        down = false
        ai.networkChanged()
        check(ai.aiCheck.passed, "looked again: ${ai.aiCheck.summary}")
        val calls = ai.aiCheck.at
        ai.networkChanged()
        equal(calls, ai.aiCheck.at, "no check")
    }

    fun clientPassive() {
        var answer: (String) -> Transport.Response = { reply("OK") }
        val ai = client(Fake { url, body -> if (url.endsWith("models")) Transport.Response(200, MODELS) else answer(body) }, AppSettings(aiProvider = "zenmux"))
        ai.check()
        answer = { Transport.Response(400, "{}") }
        try { ai.chat("c", "i", Priority.Translate, model = "qwen/qwen3.8-omni-flash", audio = byteArrayOf(1)) } catch (_: AIException) {}
        equal(Reason.Deaf, ai.aiCheck.failure?.reason, "deaf from a meeting")
        check(ai.aiCheck.passive, "passive")
        answer = { Transport.Response(429, "{}") }
        try { ai.chat("c", "i", Priority.Translate) } catch (_: AIException) {}
        answer = { reply("fine") }
        ai.chat("c", "i", Priority.Notes)
        equal(State.Ok::class, ai.aiCheck[StepID.Text]::class, "text proven")
        answer = { throw java.io.IOException("down") }
        try { ai.chat("c", "i", Priority.Translate) } catch (_: AIException) {}
        equal(Reason.Unreachable, ai.aiCheck.failure?.reason, "unreachable")
        answer = { reply("back") }
        ai.chat("c", "i", Priority.Translate)
        answer = { Transport.Response(503, "{}") }
        try { ai.chat("c", "i", Priority.Translate) } catch (_: AIException) {}
        check(ai.aiCheck.failure?.reason != Reason.ServerError, "ignored")
    }

    fun simulated() {
        for (r in Reason.values()) {
            val c = AICheck.simulated(r)
            if (r == Reason.Busy) check(c.busy && c.failure == null, "busy") else equal(r, c.failure?.reason, "$r")
            equal(r, AICheck.reasonNamed(AICheck.lower(r.name)), "named ${r.name}")
        }
        equal(Reason.NoJSON, AICheck.reasonNamed("noJSON"), "noJSON")
    }
}
