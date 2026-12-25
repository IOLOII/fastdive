import Foundation
@testable import FastdiveKit
import Testing

@MainActor
@Suite(.serialized)
struct SessionTests {
    private let click = (name: "act", input: #"{"steps":[{"do":"click","id":1},{"do":"type","text":"नमस्ते \"you\""}],"say":"The note says hello."}"#)

    @Test(arguments: Side.allCases)
    func aQuestionIsAnswered(_ side: Side) async throws {
        let mock = try await Mock(side.says("It is नौ o’clock."))
        let play = Play(side, mock)
        let done = await play.finish("what time is it")
        #expect(done?.ok == true && done?.text == "It is नौ o’clock.")
        #expect(play.results.count == 1 && mock.requests.count == 1)

        let request = mock.requests[0]
        let args = play.commands.first { $0.do == "spawn" }!.args!
        let prompt = args[args.firstIndex(of: "--system-prompt")! + 1]
        #expect(args[args.firstIndex(of: "--model")! + 1] == Anthropic.model)
        switch side {
        case .claude:
            #expect(request.line == "POST /v1/messages HTTP/1.1" && request.headers["x-api-key"] == secret && request.headers["anthropic-version"] == "2026-10-21")
            #expect(request.body["system"].items[0]["text"].string == prompt && request.body["output_config"]["effort"].string == "low")
            #expect(request.body["tools"].items.allSatisfy { $0["eager_input_streaming"].bool == true })
        case .gemini:
            #expect(request.line == "POST /v1beta/interactions HTTP/1.1" && request.headers["x-goog-api-key"] == secret)
            #expect(request.body["system_instruction"].string.hasPrefix(prompt) && request.body["store"].bool == false)
            #expect(request.body["generation_config"]["thinking_level"].string == "minimal")
        case .openai:
            #expect(request.line == "POST /v1/responses HTTP/1.1" && request.headers["authorization"] == "Bearer \(secret)")
            #expect(request.body["input"].items[0]["role"].string == "developer" && request.body["input"].items[0]["content"].items[0]["text"].string == prompt)
            #expect(request.body["model"].string == "gpt-6.1-terra" && request.body["store"].bool == false && request.body["reasoning"]["effort"].string == "low")
            // Without this word OpenAI makes every field of a tool a must.
            #expect(request.body["tools"].items.allSatisfy { $0["strict"].bool == false && $0["parameters"]["type"].string == "object" })
        }
        // The tools are the engine's own, with their keys in its order.
        let listed = play.down.compactMap { line in line["response"]["response"]["mcp_response"]["result"]["tools"].items }.first { !$0.isEmpty }!
        #expect(request.body["tools"].items.map { $0["name"].string } == listed.map { $0["name"].string })
        let schema = side == .claude ? "input_schema" : "parameters"
        for (sent, own) in zip(request.body["tools"].items, listed) where side == .claude { #expect(sent[schema].data == own["inputSchema"].data) }
        let act = String(decoding: request.body["tools"].items[0][schema].data, as: UTF8.self)
        #expect(act.range(of: "\"steps\"")!.lowerBound < act.range(of: "\"say\"")!.lowerBound)
        // The screen went along.
        #expect(side.said(request).joined().contains(Data("picture 1".utf8).base64EncodedString()))
    }

    @Test(arguments: Side.allCases)
    func theFirstStepRunsWhileTheRestIsWritten(_ side: Side) async throws {
        let opening: [Mock.Step] = [.head(200)] + side.begins + side.opens("act", at: 2)
        let partial: [Mock.Step] = side.grows(String(click.input.prefix(50)), at: 2) + [.wait(0.4)]
        let closing: [Mock.Step] = side.grows(String(click.input.dropFirst(50)), at: 2)
            + side.closes("act", click.input, at: 2) + [side.ends]
        let mock = try await Mock(opening + partial + closing, side.says("ok"))
        let play = Play(side, mock)
        play.ask("say hello")
        #expect(await play.until { play.times("step") == 1 })
        #expect(!play.up.contains { $0["request"]["message"]["method"].string == "tools/call" })
        #expect(await play.until { play.done != nil })
        #expect(play.times("step") == 2 && play.done?.text == "The note says hello." && play.done?.ok == true)

        // The second request is the first, with the answer as it came and the new screen behind it.
        let (first, second) = (side.said(mock.requests[0]), side.said(mock.requests[1]))
        #expect(Array(second.prefix(first.count)) == first && second.count == first.count + 3)
        #expect(second[first.count].contains(#""EqQB+/==""#))
        #expect(second[first.count + 1].contains(side.written(#"{"do":"type","text":"नमस्ते \"you\""}],"say""#)))
        #expect(second.last!.contains(Data("picture 2".utf8).base64EncodedString()) && second.last!.contains("Done."))
    }

    @Test(arguments: Side.allCases)
    func severalCallsInOneAnswer(_ side: Side) async throws {
        let mock = try await Mock(side.says("I will.", calls: [click, ("look", "{}")]), side.says("Both are done."))
        let play = Play(side, mock)
        let done = await play.finish("write and look")
        #expect(done?.text == "Both are done." && mock.requests.count == 2)
        let results = side.said(mock.requests[1]).suffix(2)
        #expect(results.map { $0.contains("toolu_2") } == [true, false] && results.last!.contains("toolu_3"))
    }

    @Test(arguments: Side.allCases)
    func whatIsOverIsSentAsWordsOnly(_ side: Side) async throws {
        let mock = try await Mock(side.says(calls: [click]), side.says("ok"), side.says("Nothing."), side.says(calls: [click]), side.says("ok"), side.says("Bye."))
        let play = Play(side, mock)
        for ask in ["say hello", "what now", "again", "goodbye"] { #expect(await play.finish(ask)?.ok == true) }
        let sent = mock.requests.map(side.said)
        #expect(sent.count == 6)
        for request in sent {
            // Each request has the screens of its own turn, and no older one.
            let old = request.prefix { !$0.contains("Mode: do.") && !$0.contains(#""type":"image""#) || $0.contains("tool_use") }
            #expect(!old.joined().contains("Body") && !old.joined().contains("cGlj"))
        }
        let last = sent[5].joined()
        #expect(["Request: say hello", "Request: what now", "Request: again", "Nothing.", "New Note", "नमस्ते"].allSatisfy(last.contains))
        #expect(last.components(separatedBy: "Mode: do.").count == 2 && last.contains("Done."))
        // Thinking goes for Claude and stays for the others, as each of them wants it.
        #expect(last.contains("EqQB") == (side != .claude))
        // What was over once is never written differently again, or no cache would find it.
        func old(_ said: [String]) -> [String] { 
            let results = ["tool_result", "function_result", "function_call_output"]
            return Array(said[..<said.lastIndex { one in one.contains(side == .openai ? #""type":"input_image""# : #""type":"image""#) && !results.contains(where: one.contains) }!])
        }
        #expect(Array(old(sent[3]).prefix(old(sent[2]).count)) == old(sent[2]) && Array(old(sent[5]).prefix(old(sent[3]).count)) == old(sent[3]))
        if side == .openai {
            // The instructions, and the end of what is over.
            let input = mock.requests[5].body["input"].items
            let marked = input.indices.filter { String(decoding: input[$0].data, as: UTF8.self).contains(Side.mark) }
            #expect(marked == [0, input.lastIndex { $0["type"].string == "function_call_output" }!])
        }
        if side == .claude {
            let marks = mock.requests[5].body["messages"].items.flatMap { $0["content"].items }.filter { !$0["cache_control"]["type"].string.isEmpty }
            #expect(marks.count == 2 && mock.requests[5].body["system"].items[0]["cache_control"]["type"].string == "ephemeral")
        }
    }

    @Test(arguments: Side.allCases)
    func anInterruptGivesOneResult(_ side: Side) async throws {
        let halfway = [.head(200)] + side.begins + side.opens("act", at: 2) + side.grows(String(click.input.prefix(50)), at: 2) + [.wait(5)]
        let mock = try await Mock([.wait(5)], halfway, side.says(calls: [click]), side.says("Fine."), side.says("Good."))
        let play = Play(side, mock)
        // Before the first byte.
        play.ask("one")
        #expect(await play.until { mock.requests.count == 1 })
        play.engine.event("stop")
        // In the middle of a call.
        play.ask("two")
        #expect(await play.until { play.times("step") == 1 })
        play.engine.event("stop")
        // While the session waits for a step.
        play.slow = true
        play.ask("three")
        #expect(await play.until { play.times("step") == 2 && mock.requests.count == 3 && play.up.contains { $0["request"]["message"]["method"].string == "tools/call" } })
        play.ask("four")
        play.slow = false
        #expect(await play.until { play.done != nil })
        #expect(play.done?.text == "Fine." && play.asked == 4 && play.results.count == 4)
        #expect(play.results.map { $0["is_error"].bool } == [true, true, true, false])
        // When nothing runs, there is nothing to end.
        play.session.send(Data(#"{"type":"control_request","request_id":"stop9","request":{"subtype":"interrupt"}}"#.utf8))
        #expect(await play.until { play.up.last?["response"]["request_id"].string == "stop9" })
        #expect(await play.finish("five")?.text == "Good." && play.results.count == 5)
        // Of the first two nothing is left. The call of the third has an answer.
        let last = side.said(mock.requests[4]).joined()
        #expect(!last.contains("Request: one") && !last.contains("Request: two\"") && last.contains("Request: three") && last.contains("The user stopped this."))
    }

    @Test(arguments: Side.allCases)
    func wordsWhileItWorksWaitForTheirTurn(_ side: Side) async throws {
        let mock = try await Mock([.wait(0.1)] + side.says("First."), side.says("Second."))
        let play = Play(side, mock)
        play.ask("first")
        #expect(await play.until { play.asked == 1 })
        play.session.send(Data(#"{"type":"user","message":{"role":"user","content":[{"type":"text","text":"Request: second"}]}}"#.utf8))
        #expect(await play.until { play.results.count == 2 })
        #expect(play.results.map { $0["result"].string } == ["First.", "Second."])
    }

    @Test(arguments: Side.allCases)
    func aDrawingEndsTheTurnWithoutTheModel(_ side: Side) async throws {
        let draw = (name: "scribble", input: #"{"items":[{"kind":"write","x":50,"y":60,"text":"= 42"}],"say":"It is forty-two."}"#)
        let mock = try await Mock(side.says(calls: [draw]), side.says("You are welcome."))
        let play = Play(side, mock)
        #expect(await play.finish("what is 6 times 7")?.text == "It is forty-two.")
        try await Task.sleep(for: .milliseconds(100))
        #expect(mock.requests.count == 1 && play.results.count == 1 && play.results[0]["is_error"].bool == false)
        #expect(await play.finish("thanks")?.text == "You are welcome.")
        let said = side.said(mock.requests[1]).joined()
        #expect(said.contains("= 42") && said.contains("Drawn."))

        // Without closing words the model goes on.
        let more = try await Mock(side.says(calls: [("scribble", #"{"items":[{"kind":"circle","id":1}]}"#)]), side.says("Marked."))
        #expect(await Play(side, more).finish("mark it")?.text == "Marked." && more.requests.count == 2)
    }

    @Test(arguments: Side.allCases)
    func aFailedStepShowsTheScreen(_ side: Side) async throws {
        let mock = try await Mock(side.says(calls: [click]), side.says("The button is gone."))
        let play = Play(side, mock)
        play.why = "it went away"
        #expect(await play.finish("say hello")?.text == "The button is gone.")
        let result = side.said(mock.requests[1]).last!
        #expect(result.contains("Step 1 did not work: it went away") && result.contains("cGlj") && result.contains(#""is_error":false"#) == (side != .openai))
    }

    @Test(arguments: Side.allCases)
    func brokenArgumentsDoNotStopIt(_ side: Side) async throws {
        let mock = try await Mock(side.says(calls: [("act", #"{"steps":[{"do":"click","id":1},{"do":"ty"#)]), side.says("Clicked."))
        let play = Play(side, mock)
        #expect(await play.finish("click")?.text == "Clicked." && play.times("step") == 1 && play.results.count == 1)
    }

    /// What a provider answers, and what the person reads then.
    private struct Case { let name: String; let steps: [Mock.Step]; let words: String; var tries = 1 }

    private func failures(_ side: Side) -> [Case] {
        func answer(_ status: Int, _ body: String) -> [Mock.Step] { [.head(status, ["Content-Type": "application/json"]), .send(body)] }
        let partly = [.head(200)] + side.begins + side.text("Let me", at: 1)
        switch side {
        case .claude:
            func error(_ status: Int, _ type: String, _ more: String = "") -> [Mock.Step] {
                answer(status, #"{"type":"error","error":{"type":"\#(type)","message":"invalid x-api-key \#(secret)"\#(more)},"request_id":"req_1"}"#)
            }
            return [
                Case(name: "401", steps: error(401, "authentication_error"), words: "Claude does not accept this key."),
                Case(name: "402", steps: error(402, "billing_error"), words: Trouble.money.words("Claude")),
                Case(name: "credit", steps: answer(400, #"{"type":"error","error":{"type":"invalid_request_error","message":"Your credit balance is too low to access the Anthropic API."}}"#), words: Trouble.money.words("Claude")),
                Case(name: "403", steps: error(403, "permission_error"), words: Trouble.shut.words("Claude")),
                Case(name: "404", steps: error(404, "not_found_error"), words: Trouble.model.words("Claude")),
                Case(name: "400", steps: error(400, "invalid_request_error"), words: "Claude had a problem (400). Please ask again."),
                Case(name: "429", steps: error(429, "rate_limit_error"), words: Trouble.limit.words("Claude")),
                Case(name: "own limit", steps: error(429, "rate_limit_error", #","details":{"error_code":"enforced_spend_limit_reached"}"#), words: Trouble.money.words("Claude")),
                Case(name: "529", steps: error(529, "overloaded_error"), words: Trouble.busy.words("Claude"), tries: 3),
                Case(name: "error in the stream", steps: partly + [side.breaks("overloaded_error")], words: Trouble.busy.words("Claude")),
                Case(name: "refusal", steps: partly + [side.ends("refusal")], words: Trouble.blocked.words("Claude")),
                Case(name: "drop", steps: partly + [.drop], words: Trouble.broken.words("Claude")),
                Case(name: "short", steps: partly, words: Trouble.broken.words("Claude")),
                Case(name: "drop at once", steps: [.drop], words: Trouble.broken.words("Claude"), tries: 3),
                Case(name: "redirect", steps: [.head(307, ["Location": "http://127.0.0.1:9/elsewhere"])], words: "Claude had a problem (307). Please ask again."),
            ]
        case .gemini:
            func error(_ status: Int, _ code: String) -> [Mock.Step] { answer(status, #"{"error":{"code":"\#(code)","message":"bad key \#(secret)"}}"#) }
            let real = #"[{"error":{"code":400,"message":"API key not valid.","status":"INVALID_ARGUMENT","details":[{"@type":"type.googleapis.com/google.rpc.ErrorInfo","reason":"API_KEY_INVALID"}]}}]"#
            return [
                Case(name: "wrong key as Google really says it", steps: answer(400, real), words: "Google does not accept this key."),
                Case(name: "401", steps: error(401, "authentication"), words: "Google does not accept this key."),
                Case(name: "402", steps: error(402, "payment_required"), words: Trouble.money.words("Google")),
                Case(name: "no billing", steps: error(400, "failed_precondition"), words: Trouble.money.words("Google")),
                Case(name: "403", steps: error(403, "permission_denied"), words: Trouble.shut.words("Google")),
                Case(name: "404", steps: error(404, "model_not_found"), words: Trouble.model.words("Google")),
                Case(name: "400", steps: error(400, "invalid_request"), words: "Google had a problem (400). Please ask again."),
                Case(name: "429", steps: error(429, "rate_limit_exceeded"), words: Trouble.limit.words("Google")),
                Case(name: "day", steps: error(429, "quota_exceeded"), words: Trouble.day.words("Google")),
                Case(name: "503", steps: error(503, "service_unavailable"), words: Trouble.busy.words("Google"), tries: 3),
                Case(name: "error in the stream", steps: partly + [side.breaks("api_error")], words: Trouble.busy.words("Google")),
                Case(name: "blocked", steps: partly + [side.breaks("safety")], words: Trouble.blocked.words("Google")),
                Case(name: "drop", steps: partly + [.drop], words: Trouble.broken.words("Google")),
                Case(name: "short", steps: partly, words: Trouble.broken.words("Google")),
                Case(name: "drop at once", steps: [.drop], words: Trouble.broken.words("Google"), tries: 3),
                Case(name: "redirect", steps: [.head(307, ["Location": "http://127.0.0.1:9/elsewhere"])], words: "Google had a problem (307). Please ask again."),
            ]
        case .openai:
            func error(_ status: Int, _ code: String, _ type: String = "invalid_request_error", _ message: String = "") -> [Mock.Step] {
                answer(status, #"{"error":{"message":"\#(message) \#(secret)","type":"\#(type)","param":null,"code":\#(code.isEmpty ? "null" : "\"\(code)\"")}}"#)
            }
            func ends(_ event: String) -> [Mock.Step] { partly + [.send(side.sse(event))] }
            return [
                Case(name: "401", steps: error(401, "invalid_api_key", "invalid_request_error", "Incorrect API key provided:"), words: "OpenAI does not accept this key."),
                Case(name: "a key without the right", steps: error(401, "missing_scope", "invalid_request_error", "You have insufficient permissions."), words: Trouble.shut.words("OpenAI")),
                Case(name: "the same without a code", steps: error(403, "", "invalid_request_error", "Missing scopes: api.model.read."), words: Trouble.shut.words("OpenAI")),
                Case(name: "credit", steps: error(429, "credit_balance_exhausted", "insufficient_quota"), words: Trouble.money.words("OpenAI")),
                Case(name: "quota", steps: error(429, "insufficient_quota", "insufficient_quota"), words: Trouble.money.words("OpenAI")),
                Case(name: "own limit", steps: error(429, "project_spend_limit_exceeded"), words: Trouble.money.words("OpenAI")),
                Case(name: "403", steps: error(403, "unsupported_country_region_territory"), words: Trouble.shut.words("OpenAI")),
                Case(name: "404", steps: error(404, "model_not_found"), words: Trouble.model.words("OpenAI")),
                Case(name: "model for others", steps: error(403, "model_not_found"), words: Trouble.model.words("OpenAI")),
                Case(name: "400", steps: error(400, "unsupported_parameter"), words: "OpenAI had a problem (400). Please ask again."),
                Case(name: "429", steps: error(429, "rate_limit_exceeded", "tokens", "Rate limit reached on tokens per min (TPM)."), words: Trouble.limit.words("OpenAI")),
                Case(name: "slow down", steps: error(429, "slow_down", "rate_limit_error"), words: Trouble.limit.words("OpenAI")),
                Case(name: "day", steps: error(429, "rate_limit_exceeded", "requests", "Rate limit reached on requests per day (RPD)."), words: Trouble.day.words("OpenAI")),
                Case(name: "503", steps: error(503, "server_is_overloaded", "service_unavailable_error"), words: Trouble.busy.words("OpenAI"), tries: 3),
                Case(name: "policy", steps: error(400, "invalid_prompt"), words: Trouble.blocked.words("OpenAI")),
                Case(name: "error in the stream", steps: partly + [side.breaks("server_error")], words: Trouble.busy.words("OpenAI")),
                Case(name: "error inside an error", steps: ends(#"{"type":"error","error":{"type":"tokens","code":"rate_limit_exceeded","message":"secret detail"}}"#), words: Trouble.limit.words("OpenAI")),
                Case(name: "failed", steps: ends(#"{"type":"response.failed","response":{"status":"failed","error":{"code":"server_error","message":"secret detail"}}}"#), words: Trouble.busy.words("OpenAI")),
                Case(name: "failed in a new way", steps: ends(#"{"type":"response.failed","response":{"status":"failed","error":{"code":"new_code","message":"secret detail"}}}"#), words: "OpenAI had a problem (new_code). Please ask again."),
                Case(name: "refusal", steps: ends(#"{"type":"response.refusal.delta","item_id":"msg_1","output_index":1,"content_index":0,"delta":"I can’t"}"#) + [side.ends], words: Trouble.blocked.words("OpenAI")),
                Case(name: "filter", steps: ends(#"{"type":"response.incomplete","response":{"status":"incomplete","incomplete_details":{"reason":"content_filter"}}}"#), words: Trouble.blocked.words("OpenAI")),
                Case(name: "drop", steps: partly + [.drop], words: Trouble.broken.words("OpenAI")),
                Case(name: "short", steps: partly, words: Trouble.broken.words("OpenAI")),
                Case(name: "drop at once", steps: [.drop], words: Trouble.broken.words("OpenAI"), tries: 3),
                Case(name: "redirect", steps: [.head(307, ["Location": "http://127.0.0.1:9/elsewhere"])], words: "OpenAI had a problem (307). Please ask again."),
            ]
        }
    }

    @Test(arguments: Side.allCases)
    func whatGoesWrongIsSaidPlainly(_ side: Side) async throws {
        for one in failures(side) {
            let mock = try await Mock()
            for _ in 0..<one.tries { mock.add(one.steps) }
            mock.add(side.says("Back again."))
            let play = Play(side, mock)
            let done = await play.finish("hello there")
            #expect(done?.text == one.words && done?.ok == false, "\(side) \(one.name): \(done?.text ?? "nothing")")
            #expect(mock.requests.count == one.tries && play.results.count == 1, "\(side) \(one.name): \(mock.requests.count) tries")
            #expect(play.refused == (one.words.contains("does not accept") ? 1 : 0), "\(side) \(one.name)")
            #expect(play.times("signin") == 0 && play.times("offline") == 0, "\(side) \(one.name)")
            // The session lives on.
            #expect(await play.finish("and now")?.text == "Back again.", "\(side) \(one.name)")
            #expect(play.results.count == 2 && !side.said(mock.requests.last!).joined().contains("hello there"), "\(side) \(one.name)")
            // The key is in the header and nowhere else.
            let seen = (play.up + play.down).map { String(decoding: $0.data, as: UTF8.self) } + mock.all.flatMap { [$0.line, String(decoding: $0.body.data, as: UTF8.self)] }
            #expect(!seen.contains { $0.contains(secret) || $0.contains("secret detail") }, "\(side) \(one.name)")
        }
    }

    @Test(arguments: Side.allCases)
    func aShortFailureIsNotNoticed(_ side: Side) async throws {
        let mock = try await Mock([.head(503), .send("{}")], [.drop], side.says("Here I am."))
        let play = Play(side, mock)
        #expect(await play.finish("hello")?.text == "Here I am." && mock.requests.count == 3 && play.results.count == 1)
    }

    @Test(arguments: Side.allCases)
    func aFailureInTheMiddleKeepsWhatWasDone(_ side: Side) async throws {
        let mock = try await Mock(side.says(calls: [click]), [.head(429), .send("{}")], side.says("Yes."))
        let play = Play(side, mock)
        #expect(await play.finish("say hello")?.ok == false)
        #expect(await play.finish("did it work")?.text == "Yes.")
        let said = side.said(mock.requests[2]).joined()
        #expect(said.contains("Request: say hello") && said.contains("नमस्ते") && play.results.count == 2)
    }

    @Test func aLongTalkStaysShort() async throws {
        let mock = try await Mock()
        for i in 0..<20 { mock.add(Side.claude.says("Answer \(i).")) }
        let play = Play(.claude, mock)
        for i in 0..<20 { #expect(await play.finish("question \(i)")?.text == "Answer \(i).") }
        let counts = mock.requests.map { $0.body["messages"].items.count }
        #expect(counts.max()! <= 31 && counts.last! < 31)
    }

    @Test(arguments: Side.allCases)
    func oneConnectionStaysOpen(_ side: Side) async throws {
        let mock = try await Mock(side.says("Hi."), side.says("Bye."))
        let play = Play(side, mock)
        #expect(await play.finish("hi")?.text == "Hi.")
        play.session.wake()
        #expect(await play.finish("bye")?.text == "Bye.")
        #expect(mock.all.map(\.asks) == [false, true, true])
        // The last one came over a connection that was already there.
        #expect(mock.all.dropLast().contains { $0.connection == mock.all.last!.connection })
    }

    @Test(arguments: Side.allCases, [1, 2, 3])
    func aStreamMayBreakAnywhere(_ side: Side, _ size: Int) async throws {
        let small = side.says("मैं लिख रहा हूँ.", calls: [click]).map { step in if case .send(let text, _) = step { Mock.Step.send(text, by: size) } else { step } }
        let mock = try await Mock(small, side.says("ok"))
        let play = Play(side, mock)
        #expect(await play.finish("say hello")?.text == "The note says hello." && play.times("step") == 2)
        #expect(play.commands.contains { $0.do == "speak" && $0.text == "मैं लिख रहा हूँ." })
        #expect(side.said(mock.requests[1]).joined().contains(side.written(#""text":"नमस्ते \"you\"""#)))
    }

    @Test(arguments: Side.allCases)
    func theFreeQuestionShowsABadKey(_ side: Side) async throws {
        let mock = try await Mock()
        mock.page(side.provider(mock.url).about, side == .gemini ? #"{"error":{"code":"authentication"}}"# : #"{"error":{"type":"authentication_error","code":"invalid_api_key"}}"#, status: 401)
        let play = Play(side, mock)
        #expect(await play.until { play.refused == 1 } && mock.requests.isEmpty)
    }

    /// Claude Code itself is played by a small script here.
    @Test func claudeCodeIsSpokenToOverItsPipes() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("claude-\(UUID().uuidString)")
        try "#!/bin/sh\necho \"$1\"\nread line\necho \"$line\"\nread line\necho no more >&2\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: file.path)
        defer { try? FileManager.default.removeItem(at: file) }
        let session = ClaudeSession(path: file.path)
        var lines: [String] = [], ends: [String] = []
        session.onLine = { lines.append(String(decoding: $0, as: UTF8.self)) }
        session.onClose = { ends.append($0) }
        func settle(_ what: () -> Bool) async { for _ in 0..<600 where !what() { try? await Task.sleep(for: .milliseconds(5)) } }
        session.start(arguments: ["-p"], environment: [:])
        session.send(Data("नमस्ते".utf8))
        await settle { lines.count == 2 }
        #expect(lines == ["-p", "नमस्ते"] && ends.isEmpty)
        session.send(Data("bye".utf8))
        await settle { !ends.isEmpty }
        #expect(ends == ["no more"])
        // One that is stopped goes without a word.
        session.start(arguments: ["again"], environment: [:])
        await settle { lines.count == 3 }
        session.stop()
        try await Task.sleep(for: .milliseconds(100))
        #expect(lines.last == "again" && ends.count == 1)
    }

    @Test func aKeyIsKeptAndRemoved() {
        let own = Keychain(service: "co.velofy.fastdive.test.\(UUID().uuidString)")
        defer { own.remove("gemini") }
        #expect(own.read("gemini") == nil && !own.has("gemini"))
        #expect(own.save("first", as: "gemini") && own.save("second", as: "gemini"))
        #expect(own.read("gemini") == "second" && own.has("gemini") && !own.has("claude"))
        own.remove("gemini")
        #expect(own.read("gemini") == nil && !own.has("gemini"))
    }

    @Test func aKeyWithOddLettersIsNotSent() async {
        #expect(await Brain.claude.test("a key") == "Claude does not accept this key.")
        #expect(await Brain.gemini.test("") == "Google does not accept this key.")
        #expect(await Brain.openai.test("sk-proj-é") == "OpenAI does not accept this key.")
    }

    @Test func aKeyTellsWhoseItIs() {
        let all: [(String, Brain?)] = [
            ("sk-ant-api03-abc", .claude), ("sk-ant-admin01-abc", .claude),
            ("AIzaSyAbc", .gemini), ("AQ.Ab8abc", .gemini),
            ("sk-proj-abc", .openai), ("sk-svcacct-abc", .openai), ("sk-admin-abc", .openai), ("sk-abc" + "T3Blbk" + "FJabc", .openai),
            // Others begin like this too, or it is no key at all.
            ("sk-abc", nil), ("sk-or-v1-abc", nil), ("gsk_abc", nil), ("sk", nil), ("aizaabc", nil), ("", nil),
        ]
        for (key, brain) in all { #expect(Brain.whose(key) == brain, "\(key)") }
    }

    /// What only OpenAI does.
    @Test func openAIGetsPicturesAndMixedCalls() async throws {
        let side = Side.openai
        let look = (name: "look", input: "{}")
        // Two calls at once, with their pieces mixed.
        let halves = (side.grows(String(click.input.prefix(49)), at: 1), side.grows(String(click.input.dropFirst(49)), at: 1))
        let mixed = side.opens("act", at: 1) + halves.0 + side.opens("look", at: 2) + halves.1 + side.grows(look.input, at: 2)
            + side.closes("look", look.input, at: 2) + side.closes("act", click.input, at: 1)
        let mock = try await Mock([.head(200)] + side.begins + mixed + [side.ends], side.says("Both are done."))
        let play = Play(side, mock)
        #expect(await play.finish("write and look")?.text == "Both are done." && play.times("step") == 2)
        let sent = mock.requests[1].body["input"].items
        #expect(sent.map { $0["type"].string } == ["", "", "reasoning", "function_call", "function_call", "function_call_output", "function_call_output"])
        #expect(sent.suffix(2).map { $0["call_id"].string } == ["toolu_2", "toolu_1"])
        // A tool answers with words and a picture.
        let parts = sent.last!["output"].items
        #expect(parts.map { $0["type"].string } == ["input_text", "input_image"] && parts[0]["text"].string.hasPrefix("Done."))
        #expect(parts[1]["image_url"].string.hasPrefix("data:image/jpeg;base64,cGlj"))
        #expect(Data(base64Encoded: String(parts[1]["image_url"].string.dropFirst(23))).map { String(decoding: $0, as: UTF8.self).hasPrefix("picture") } == true)
    }

    /// Without pieces, the end of a call has all of it. What is not whole does not go back.
    @Test func openAIReadsACallFromItsEnd() async throws {
        let side = Side.openai
        let broken = #"{"steps":[{"do":"click","id":1},{"do":"ty"#
        let mock = try await Mock([.head(200)] + side.begins + side.opens("act", at: 1) + side.closes("act", click.input, at: 1) + [side.ends], side.says("ok"),
                                  side.says(calls: [("act", broken)]), side.says("Clicked."))
        let play = Play(side, mock)
        #expect(await play.finish("say hello")?.text == "The note says hello." && play.times("step") == 2)
        #expect(await play.finish("click")?.text == "Clicked." && play.times("step") == 3)
        #expect(mock.requests[3].body["input"].items.last { $0["type"].string == "function_call" }?["arguments"].string == "{}")
    }

    @Test func jsonKeepsItsOrder() {
        let text = #"{"z":[1,-2.5e3,true,null,{}],"a":{"b":"x \" \\ \u00e9 नमस्ते","a":[]}}"#
        let json = JSON(Data(text.utf8))
        #expect(json.map { String(decoding: $0.data, as: UTF8.self) } == text && json?["a"]["b"].string == "x \" \\ é नमस्ते")
        #expect(json?["z"].items.count == 5 && json?["z"].items[2].bool == true && json?["none"]["at"].string == "")
        #expect(JSON.text("a\n\"b\"\\\u{1}").string == "a\n\"b\"\\\u{1}")
        for bad in ["", "{", "[1,]", #"{"a" 1}"#, "nul", "\"a", "{} x", "\"a\nb\"", "[1 2]", "-", "nan"] { #expect(JSON(Data(bad.utf8)) == nil, "\(bad)") }
    }
}
