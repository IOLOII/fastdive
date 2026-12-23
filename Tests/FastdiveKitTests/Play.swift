import Foundation
@testable import FastdiveKit

let secret = "test-key-1234567890"

/// Answers in the form of each provider, as its documentation shows them.
enum Side: String, CaseIterable, CustomStringConvertible {
    case claude, gemini, openai
    var description: String { rawValue }

    @MainActor func provider(_ url: URL) -> Provider {
        switch self {
        case .claude: var p = Anthropic(); p.host = url; return p
        case .gemini: var p = Google(); p.host = url; return p
        case .openai: var p = OpenAI(); p.host = url; return p
        }
    }

    /// One whole answer.
    func says(_ text: String = "", calls: [(name: String, input: String)] = []) -> [Mock.Step] {
        [.head(200)] + begins + (text.isEmpty ? [] : self.text(text, at: 1)) + calls.enumerated().flatMap { call($1.name, $1.input, at: $0 + 2) } + [ends]
    }

    /// The start, and some thinking.
    var begins: [Mock.Step] {
        switch self {
        case .claude: [.send(sse(
            #"{"type":"message_start","message":{"id":"msg_1","type":"message","role":"assistant","content":[],"model":"claude-sonnet-5-6","stop_reason":null,"stop_sequence":null,"usage":{"input_tokens":25,"output_tokens":1}}}"#,
            #"{"type":"content_block_start","index":0,"content_block":{"type":"thinking","thinking":"","signature":""}}"#,
            #"{"type":"ping"}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"thinking_delta","thinking":""}}"#,
            #"{"type":"content_block_delta","index":0,"delta":{"type":"signature_delta","signature":"EqQB+/=="}}"#,
            #"{"type":"content_block_stop","index":0}"#))]
        case .gemini: [.send(sse(
            #"{"interaction":{"id":"","status":"in_progress","object":"interaction","model":"gemini-helium"},"event_type":"interaction.created"}"#,
            #"{"interaction_id":"","status":"in_progress","event_type":"interaction.status_update"}"#,
            #"{"index":0,"step":{"signature":"","type":"thought"},"event_type":"step.start"}"#,
            #"{"index":0,"delta":{"signature":"EqQB+/==","type":"thought_signature"},"event_type":"step.delta"}"#,
            #"{"index":0,"event_type":"step.stop"}"#))]
        case .openai: [.send(sse(
            #"{"type":"response.created","response":{"id":"resp_1","object":"response","status":"in_progress","model":"gpt-6.1-terra","output":[],"store":false},"sequence_number":0}"#,
            #"{"type":"response.in_progress","response":{"id":"resp_1","object":"response","status":"in_progress","output":[]},"sequence_number":1}"#,
            #"{"type":"response.output_item.added","output_index":0,"item":{"id":"rs_1","type":"reasoning","encrypted_content":"half","summary":[]},"sequence_number":2}"#,
            #"{"type":"response.output_item.done","output_index":0,"item":{"id":"rs_1","type":"reasoning","encrypted_content":"EqQB+/==","summary":[]},"sequence_number":3}"#))]
        }
    }

    func text(_ text: String, at i: Int) -> [Mock.Step] {
        let halves = [String(text.prefix(text.count / 2)), String(text.dropFirst(text.count / 2))].map { String(decoding: JSON.text($0).data, as: UTF8.self) }
        switch self {
        case .claude: return [.send(sse(
            #"{"type":"content_block_start","index":\#(i),"content_block":{"type":"text","text":""}}"#,
            #"{"type":"content_block_delta","index":\#(i),"delta":{"type":"text_delta","text":\#(halves[0])}}"#,
            #"{"type":"content_block_delta","index":\#(i),"delta":{"type":"text_delta","text":\#(halves[1])}}"#,
            #"{"type":"content_block_stop","index":\#(i)}"#))]
        case .gemini: return [.send(sse(
            #"{"index":\#(i),"step":{"type":"model_output"},"event_type":"step.start"}"#,
            #"{"index":\#(i),"delta":{"text":\#(halves[0]),"type":"text"},"event_type":"step.delta"}"#,
            #"{"index":\#(i),"delta":{"text":\#(halves[1]),"type":"text"},"event_type":"step.delta"}"#,
            #"{"index":\#(i),"event_type":"step.stop"}"#))]
        case .openai:
            let whole = String(decoding: JSON.text(text).data, as: UTF8.self)
            return [.send(sse(
                #"{"type":"response.output_item.added","output_index":\#(i),"item":{"id":"msg_\#(i)","type":"message","status":"in_progress","content":[],"role":"assistant"},"sequence_number":4}"#,
                #"{"type":"response.content_part.added","item_id":"msg_\#(i)","output_index":\#(i),"content_index":0,"part":{"type":"output_text","annotations":[],"logprobs":[],"text":""},"sequence_number":5}"#,
                #"{"type":"response.output_text.delta","item_id":"msg_\#(i)","output_index":\#(i),"content_index":0,"delta":\#(halves[0]),"logprobs":[],"obfuscation":"x7","sequence_number":6}"#,
                #"{"type":"response.output_text.delta","item_id":"msg_\#(i)","output_index":\#(i),"content_index":0,"delta":\#(halves[1]),"logprobs":[],"obfuscation":"","sequence_number":7}"#,
                #"{"type":"response.output_text.done","item_id":"msg_\#(i)","output_index":\#(i),"content_index":0,"text":\#(whole),"logprobs":[],"sequence_number":8}"#,
                #"{"type":"response.output_item.done","output_index":\#(i),"item":{"id":"msg_\#(i)","type":"message","status":"completed","content":[{"type":"output_text","annotations":[],"logprobs":[],"text":\#(whole)}],"phase":"final_answer","role":"assistant"},"sequence_number":9}"#))]
        }
    }

    func call(_ name: String, _ input: String, at i: Int) -> [Mock.Step] { opens(name, at: i) + grows(input, at: i) + closes(name, input, at: i) }

    func opens(_ name: String, at i: Int) -> [Mock.Step] {
        switch self {
        case .claude: [.send(sse(#"{"type":"content_block_start","index":\#(i),"content_block":{"type":"tool_use","id":"toolu_\#(i)","name":"\#(name)","input":{}}}"#))]
        case .gemini: [.send(sse(#"{"index":\#(i),"step":{"id":"toolu_\#(i)","signature":"c2ln","type":"function_call","name":"\#(name)","arguments":{}},"event_type":"step.start"}"#))]
        case .openai: [.send(sse(#"{"type":"response.output_item.added","output_index":\#(i),"item":{"id":"fc_\#(i)","type":"function_call","status":"in_progress","arguments":"","call_id":"toolu_\#(i)","name":"\#(name)"},"sequence_number":10}"#))]
        }
    }

    /// The arguments, seven letters at a time.
    func grows(_ input: String, at i: Int) -> [Mock.Step] {
        stride(from: 0, to: input.count, by: 7).map { from in
            let piece = String(decoding: JSON.text(String(input.dropFirst(from).prefix(7))).data, as: UTF8.self)
            return switch self {
            case .claude: .send(sse(#"{"type":"content_block_delta","index":\#(i),"delta":{"type":"input_json_delta","partial_json":\#(piece)}}"#))
            case .gemini: .send(sse(#"{"index":\#(i),"delta":{"arguments":\#(piece),"type":"arguments_delta"},"event_type":"step.delta"}"#))
            case .openai: .send(sse(#"{"type":"response.function_call_arguments.delta","item_id":"fc_\#(i)","output_index":\#(i),"delta":\#(piece),"obfuscation":"q","sequence_number":11}"#))
            }
        }
    }

    func closes(_ name: String, _ input: String, at i: Int) -> [Mock.Step] {
        let whole = String(decoding: JSON.text(input).data, as: UTF8.self)
        return switch self {
        case .claude: [.send(sse(#"{"type":"content_block_stop","index":\#(i)}"#))]
        case .gemini: [.send(sse(#"{"index":\#(i),"event_type":"step.stop"}"#))]
        case .openai: [.send(sse(
            #"{"type":"response.function_call_arguments.done","item_id":"fc_\#(i)","output_index":\#(i),"arguments":\#(whole),"sequence_number":12}"#,
            #"{"type":"response.output_item.done","output_index":\#(i),"item":{"id":"fc_\#(i)","type":"function_call","status":"completed","arguments":\#(whole),"call_id":"toolu_\#(i)","name":"\#(name)"},"sequence_number":13}"#))]
        }
    }

    var ends: Mock.Step { ends("tool_use") }

    func ends(_ why: String) -> Mock.Step {
        switch self {
        case .claude: .send(sse(#"{"type":"message_delta","delta":{"stop_reason":"\#(why)","stop_sequence":null},"usage":{"output_tokens":15}}"#, #"{"type":"message_stop"}"#))
        case .gemini: .send(sse(
            #"{"interaction":{"id":"","status":"requires_action","usage":{"total_input_tokens":11},"object":"interaction"},"event_type":"interaction.completed"}"#) + "event: done\r\ndata: [DONE]\r\n\r\n")
        case .openai: .send(sse(#"{"type":"response.completed","response":{"id":"resp_1","object":"response","status":"completed","error":null,"incomplete_details":null,"output":[],"usage":{"input_tokens":11,"output_tokens":5}},"sequence_number":14}"#))
        }
    }

    /// An error in the middle of a stream.
    func breaks(_ code: String) -> Mock.Step {
        switch self {
        case .claude: .send(sse(#"{"type":"error","error":{"type":"\#(code)","message":"secret detail"}}"#))
        case .gemini: .send(sse(#"{"event_type":"error","error":{"code":"\#(code)","message":"secret detail"}}"#))
        case .openai: .send(sse(#"{"type":"error","code":"\#(code)","message":"secret detail","param":null,"sequence_number":15}"#))
        }
    }

    func sse(_ events: String...) -> String { events.map { "event: x\r\ndata: \($0)\r\n\r\n" }.joined() }

    // What the requests hold, in one form for all.

    /// The conversation of a request, without the marks for the cache.
    func said(_ request: Mock.Request) -> [String] {
        let all = self == .claude ? request.body["messages"].items.flatMap { m in m["content"].items.map { (m["role"].string, $0) } } : request.body["input"].items.map { ("", $0) }
        return all.map { role, block in
            role + String(decoding: block.data, as: UTF8.self).replacingOccurrences(of: #","cache_control":{"type":"ephemeral"}"#, with: "")
                .replacingOccurrences(of: Self.mark, with: "")
        }
    }

    /// The mark for the cache of OpenAI.
    static let mark = #","prompt_cache_breakpoint":{"mode":"explicit"}"#

    /// How a request writes a part of a call's arguments. OpenAI has them as a string.
    func written(_ input: String) -> String {
        self == .openai ? String(String(decoding: JSON.text(input).data, as: UTF8.self).dropFirst().dropLast()) : input
    }
}

/// The real engine and a real session, on a Mac that is only played.
@MainActor
final class Play {
    let engine = Engine()
    let session: DirectSession
    private(set) var commands: [Command] = []
    /// Lines that the session gave to the engine, and the other way.
    private(set) var up: [JSON] = []
    private(set) var down: [JSON] = []
    private(set) var refused = 0
    /// Steps do not end by themselves.
    var slow = false
    /// Why a step does not work.
    var why: String?
    private var words = [String]()

    init(_ side: Side, _ mock: Mock) {
        var refuse = {}
        session = DirectSession(side.provider(mock.url), key: secret) { refuse() }
        refuse = { [unowned self] in refused += 1 }
        engine.onLine = { [unowned self] in
            down.append(JSON($0)!)
            session.send($0)
        }
        session.onLine = { [unowned self] in
            up.append(JSON($0)!)
            engine.line($0)
        }
        engine.onCommand = { [unowned self] in run($0) }
        engine.event("start")
    }

    deinit { MainActor.assumeIsolated { session.stop() } }

    private static let app: [String: Any] = ["app": "Notes", "bundle": "com.apple.Notes", "window": "Notes"]

    private func run(_ c: Command) {
        commands.append(c)
        DispatchQueue.main.async { [self] in
            switch c.do {
            case "spawn": break
            case "see":
                let nodes: [[String: Any]] = [
                    ["r": "AXButton", "n": "New Note", "x": 10, "y": 10, "w": 80, "h": 20],
                    ["r": "AXTextArea", "n": "Body \(times("see"))", "x": 100, "y": 50, "w": 800, "h": 700, "f": true],
                ]
                engine.event("screen", Self.app.merging(["n": c.n!, "w": 1000, "h": 800, "pw": 500, "nodes": nodes]) { $1 }, picture: Data("picture \(times("see"))".utf8))
            case "where": engine.event("here", Self.app.merging(["n": c.n!]) { $1 })
            case "step": if !slow { engine.event("step", ["n": c.n!, "ok": why == nil, "why": why ?? ""]) }
            default: break
            }
        }
        if c.do == "spawn" { session.start(arguments: c.args!, environment: c.env!) }
    }

    func ask(_ text: String) { engine.event("ask", ["text": text]) }
    func times(_ what: String) -> Int { commands.filter { $0.do == what }.count }
    var done: Command? { commands.last { $0.do == "done" } }
    /// Requests of the person that reached the session, and the ends that it gave.
    var asked: Int { down.filter { $0["type"].string == "user" }.count }
    var results: [JSON] { up.filter { $0["type"].string == "result" } }

    /// Waits until this is so, for three seconds at most.
    func until(_ what: () -> Bool) async -> Bool {
        for _ in 0..<600 {
            if what() { return true }
            try? await Task.sleep(for: .milliseconds(5))
        }
        return false
    }

    /// Asks, and waits for the last word.
    func finish(_ text: String) async -> Command? {
        let before = times("done")
        ask(text)
        return await until { times("done") > before } ? done : nil
    }
}
