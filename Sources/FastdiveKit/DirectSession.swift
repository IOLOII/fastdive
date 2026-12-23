import Foundation

/// A session without Claude Code: it asks a provider over HTTPS, with the person's own key.
///
/// The engine does not notice. It gets its prompt used, its tools listed and called, and one
/// `result` line for every request, also for one that it interrupts.
@MainActor
final class DirectSession: Session {
    var onLine: ((Data) -> Void)?
    /// Never called. What goes wrong here ends a request and not the session.
    var onClose: ((String) -> Void)?

    private let provider: Provider
    private let key: String
    private let refused: () -> Void
    private let channel = Channel()
    /// When the connection was used last.
    private var used = Date.distantPast
    private var over = false

    private var system = ""
    private var tools: [Tool] = []
    /// What the engine wants to be asked after some of its tools: their names, and its word for it.
    private var hooks: [(tools: String, id: JSON)] = []

    /// The last turn runs while `busy` is set.
    private var turns: [Turn] = []
    private var busy = false
    private var waiting: [[Part]] = []
    /// The answer that is being written.
    private var reader: Reader?
    private var task: URLSessionTask?
    /// What the engine still has to answer.
    private var asked: [String: Question] = [:]
    private var count = 0
    private var results: [String: Call.Result] = [:]
    /// The engine needs no more words from the model.
    private var enough = false

    private enum Question {
        case tools(JSON)
        case call(Call)
        case hook
    }

    /// `refused` is called when the provider does not accept the key.
    init(_ provider: Provider, key: String, refused: @escaping () -> Void) {
        (self.provider, self.key, self.refused) = (provider, key, refused)
    }

    func start(arguments: [String], environment: [String: String]) {
        if let i = arguments.firstIndex(of: "--system-prompt"), i + 1 < arguments.count { system = arguments[i + 1] }
        wake()
    }

    func stop() {
        over = true
        reader = nil
        channel.close()
    }

    /// Opens the connection with a question that costs nothing.
    func wake() {
        guard !over, Date().timeIntervalSince(used) > 60 else { return }
        used = Date()
        channel.send(provider.request(provider.about, key: key)) { [weak self] answer in
            guard let self, provider.trouble(answer) == .key else { return }
            refused()
        }
    }

    // MARK: The engine

    func send(_ line: Data) {
        guard !over, let line = JSON(line) else { return }
        switch line["type"].string {
        case "control_request": control(line["request_id"], line["request"])
        case "control_response": answered(line["response"])
        case "user": begin(line["message"]["content"].items.compactMap(Self.part))
        default: break
        }
    }

    private func control(_ id: JSON, _ request: JSON) {
        if request["subtype"].string == "initialize" {
            hooks = request["hooks"]["PostToolUse"].items.flatMap { hook in hook["hookCallbackIds"].items.map { (hook["matcher"].string, $0) } }
            return ask(.tools(id), message("tools/list", [:]))
        }
        tell(["type": "control_response", "response": ["subtype": "success", "request_id": id]])
        if request["subtype"].string == "interrupt" { interrupt() }
    }

    private func answered(_ response: JSON) {
        guard let question = asked.removeValue(forKey: response["request_id"].string) else { return }
        let answer = response["response"]
        let result = answer["mcp_response"]["result"]
        switch question {
        case .tools(let id):
            tools = result["tools"].items.map { Tool(name: $0["name"].string, description: $0["description"].string, schema: $0["inputSchema"]) }
            tell(["type": "control_response", "response": ["subtype": "success", "request_id": id]])
            return
        case .call(let call):
            let failed = result["isError"].bool ?? true
            let parts = result["content"].items.compactMap(Self.part)
            // Claude takes only words in a result that is marked as failed. These words say it anyway.
            results[call.id] = Call.Result(parts: parts, failed: failed && parts.count == 1)
            if !failed, let hook = hooks.first(where: { $0.tools.split(separator: "|").contains { $0 == call.name || $0.hasSuffix("__\(call.name)") } }) {
                ask(.hook, ["subtype": "hook_callback", "callback_id": hook.id, "tool_use_id": .text(call.id), "input": ["hook_event_name": "PostToolUse"]])
            }
        case .hook:
            // A later call in the same answer can still have something to do.
            enough = answer["continue"].bool == false
        }
        proceed()
    }

    private static func part(_ block: JSON) -> Part? {
        switch (block["type"].string, block["source"]) {
        case ("text", _): .text(block["text"].string)
        case ("image", .object(let source)): .picture(type: JSON.object(source)["media_type"].string, data: JSON.object(source)["data"])
        case ("image", _): .picture(type: block["mimeType"].string, data: block["data"])
        default: nil
        }
    }

    private func message(_ method: JSON, _ parameters: JSON) -> JSON {
        ["subtype": "mcp_message", "server_name": "mac", "message": ["jsonrpc": "2.0", "id": .init(integerLiteral: count + 1), "method": method, "params": parameters]]
    }

    private func ask(_ question: Question, _ request: JSON) {
        count += 1
        asked["\(count)"] = question
        tell(["type": "control_request", "request_id": .text("\(count)"), "request": request])
    }

    /// The engine answers some lines at once, so none reaches it from inside another.
    private func tell(_ line: JSON) {
        let data = line.data
        DispatchQueue.main.async {
            MainActor.assumeIsolated { if !self.over { self.onLine?(data) } }
        }
    }

    // MARK: Turns

    private func begin(_ words: [Part]) {
        if busy { return waiting.append(words) }
        // Seldom and many at once, because each time all of the rest has to be read anew.
        if turns.count >= 16 { turns.removeFirst(8) }
        turns.append(Turn(asked: words))
        busy = true
        request()
    }

    private func request(again: Int = 0) {
        (enough, results, used) = (false, [:], Date())
        let reader = provider.reader()
        self.reader = reader
        var request = provider.request(provider.path, key: key)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = provider.body(system: system, tools: tools, turns: turns).data
        var heard = false
        task = channel.send(request) { [weak self] event in
            guard let self, self.reader === reader else { return }
            heard = true
            hear(reader.read(event))
        } onEnd: { [weak self] answer in
            guard let self, self.reader === reader else { return }
            let trouble = provider.trouble(answer) ?? .broken
            // Nothing of it has reached the person yet, so another try is not noticed. After a long
            // silence it would be.
            guard trouble.passes, !heard, again < 2, answer.error?.code != .timedOut else { return fail(trouble) }
            DispatchQueue.main.asyncAfter(deadline: .now() + (again == 0 ? 0.2 : 1)) {
                if self.reader === reader { self.request(again: again + 1) }
            }
        }
    }

    private func hear(_ heard: [Heard]) {
        for one in heard {
            switch one {
            case .event(let event):
                tell(["type": "stream_event", "event": event, "parent_tool_use_id": .null])
            case .call(let call):
                ask(.call(call), message("tools/call", ["name": .text(call.name), "arguments": call.input, "_meta": ["claudecode/toolUseId": .text(call.id)]]))
            case .ends(let trouble):
                guard let round = reader?.round else { return }
                (reader, used) = (nil, Date())
                if let trouble { return fail(trouble) }
                // The engine ends a turn early only when no other call is still to come.
                tell(["type": "stream_event", "event": ["type": "message_stop"], "parent_tool_use_id": .null])
                turns[turns.count - 1].rounds.append(round)
                if round.calls.isEmpty { return finish(round.text) }
                proceed()
            }
        }
    }

    /// Goes on when the answer is complete and all of its calls have their results.
    private func proceed() {
        guard busy, reader == nil, asked.isEmpty else { return }
        settle()
        enough ? finish("") : request()
    }

    /// Puts the results where they belong. A call must not stay without one.
    private func settle() {
        let turn = turns.count - 1, round = turns[turn].rounds.count - 1
        guard round >= 0 else { return }
        for c in turns[turn].rounds[round].calls.indices where turns[turn].rounds[round].calls[c].result == nil {
            let stopped = Call.Result(parts: [.text("The user stopped this.")], failed: true)
            turns[turn].rounds[round].calls[c].result = results[turns[turn].rounds[round].calls[c].id] ?? stopped
        }
    }

    private func interrupt() {
        guard busy else { return }
        drop()
        finish("", as: "error_during_execution", failed: true)
    }

    private func fail(_ trouble: Trouble) {
        drop()
        // A model that does not want to answer would see its reason again.
        if trouble == .blocked { turns[turns.count - 1].rounds = [] }
        if trouble == .key { refused() }
        finish(trouble.words(provider.name), failed: true)
    }

    /// Lets go of the answer that is being written, and of what the engine was asked for it.
    private func drop() {
        task.map(channel.cancel)
        reader = nil
        asked = [:]
        settle()
    }

    private func finish(_ text: String, as subtype: JSON = "success", failed: Bool = false) {
        busy = false
        if turns[turns.count - 1].rounds.isEmpty { turns.removeLast() } else { turns[turns.count - 1].pare(provider.lasts) }
        tell(["type": "result", "subtype": subtype, "is_error": .init(booleanLiteral: failed), "result": .text(text)])
        if !waiting.isEmpty { begin(waiting.removeFirst()) }
    }
}
