import Foundation

/// The Responses API of OpenAI, without anything stored there for later.
/// https://developers.openai.com/api/reference/resources/responses/methods/create
struct OpenAI: Provider {
    /// The fast one for pictures of a screen and for computer use.
    /// https://developers.openai.com/api/docs/models/gpt-6.1-terra
    static let model = "gpt-6.1-terra"

    let name = "OpenAI"
    var host = URL(string: "https://api.openai.com")!
    let path = "v1/responses"
    let about = "v1/models/\(Self.model)"

    func sign(_ request: inout URLRequest, with key: String) {
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    }

    func body(system: String, tools: [Tool], turns: [Turn]) -> JSON {
        var input = [Self.marked(["role": "developer", "content": [["type": "input_text", "text": .text(system)]]])]
        for (i, turn) in turns.enumerated() {
            // What is over does not change any more. OpenAI itself marks the end of the turn that runs.
            if i == turns.count - 1, let last = input.lastIndex(where: Self.takesMark) { input[last] = Self.marked(input[last]) }
            input.append(["role": "user", "content": .list(turn.asked.map(content))])
            for round in turn.rounds {
                input += round.said
                // There is no sign for a call that failed. Its words say so.
                input += round.calls.map { call in
                    ["type": "function_call_output", "call_id": .text(call.id), "output": .list((call.result?.parts ?? []).map(content))]
                }
            }
        }
        return [
            "model": .text(Self.model),
            "store": false,
            "stream": true,
            // Without any thinking it is quicker still, but OpenAI advises this much for work with tools.
            // https://developers.openai.com/api/docs/guides/reasoning#reasoning-effort
            "reasoning": ["effort": "low"],
            "max_output_tokens": 16000,
            // A strict tool must always get all of its fields, and each of them takes time to write.
            "tools": .list(tools.map {
                ["type": "function", "name": .text($0.name), "description": .text($0.description), "parameters": $0.schema.typed, "strict": false]
            }),
            "input": .list(input),
        ]
    }

    /// Only what goes in can carry a mark, and not what the model said.
    private static func takesMark(_ item: JSON) -> Bool {
        ["developer", "user"].contains(item["role"].string) || item["type"].string == "function_call_output"
    }

    /// Everything up to the end of this item can be read from the cache next time.
    /// https://developers.openai.com/api/docs/guides/prompt-caching
    private static func marked(_ item: JSON) -> JSON {
        let name = item["role"].string.isEmpty ? "output" : "content"
        guard let last = item[name].items.last else { return item }
        return item.with(name, .list(item[name].items.dropLast() + [last.with("prompt_cache_breakpoint", ["mode": "explicit"])]))
    }

    private func content(_ part: Part) -> JSON {
        switch part {
        case .text(let text): return ["type": "input_text", "text": .text(text.isEmpty ? "-" : text)]
        case .picture(let type, let data):
            guard case .atom(let raw) = data else { return .null }
            // The picture is far below the size where it would be made smaller, so its places stay true.
            return ["type": "input_image", "detail": "auto", "image_url": .atom(Data("\"data:\(type);base64,".utf8) + raw.dropFirst())]
        }
    }

    func reader() -> Reader { OpenAIReader() }

    /// OpenAI wants every part of an answer back, and leaves out old thinking by itself.
    /// https://developers.openai.com/api/docs/guides/reasoning#preserve-reasoning-across-calls
    func lasts(_ part: JSON) -> Bool { true }

    func trouble(status: Int, body: JSON) -> Trouble? {
        if let known = Self.trouble(body["error"]) { return known }
        switch status {
        case 401: return .key
        case 403: return .shut
        case 404: return .model
        case 429: return .limit
        case 500...: return .busy
        default: return nil
        }
    }

    /// https://developers.openai.com/api/docs/guides/error-codes
    static func trouble(_ error: JSON) -> Trouble? {
        let message = error["message"].string.lowercased()
        // A good key that was made without the right to do this. It comes with the status of a wrong one.
        if error["code"].string == "missing_scope" || message.contains("missing scopes") { return .shut }
        switch error["code"].string {
        case "model_not_found": return .model
        case "credit_balance_exhausted", "organization_spend_limit_exceeded", "project_spend_limit_exceeded", "api_key_spend_limit_exceeded",
             "organization_usage_limit_exceeded": return .money
        case "rate_limit_exceeded", "slow_down": return message.contains("per day") ? .day : .limit
        case "server_error", "server_is_overloaded": return .busy
        case "invalid_prompt", "bio_policy", "misalignment_policy_violation", "image_content_policy_violation": return .blocked
        default: return error["type"].string == "insufficient_quota" ? .money : nil
        }
    }
}

/// Tells the engine about an answer of GPT in the words of the Claude API.
/// https://developers.openai.com/api/reference/resources/responses/streaming-events
private final class OpenAIReader: Reader {
    private(set) var round = Round()
    /// The place of the call that is being written, and whether a piece of it came.
    private var at: Int?
    private var grown = false

    func read(_ event: JSON) -> [Heard] {
        switch event["type"].string {
        case "response.created":
            return [.event(["type": "message_start", "message": ["usage": [:]]])]
        case "response.output_item.added":
            let item = event["item"]
            guard item["type"].string == "function_call" else { return [] }
            (at, grown) = (event["output_index"].int, false)
            return [.event(["type": "content_block_start", "content_block": ["type": "tool_use", "id": item["call_id"], "name": item["name"]]])]
        case "response.output_text.delta":
            return [.event(["type": "content_block_delta", "delta": ["type": "text_delta", "text": event["delta"]]])]
        case "response.function_call_arguments.delta":
            // The engine adds a piece to the call that began last. Any other call is read when it is complete.
            return event["output_index"].int == at ? arguments(event["delta"]) : []
        case "response.output_item.done":
            return close(event["item"], at: event["output_index"].int)
        case "response.refusal.delta", "response.refusal.done":
            return [.ends(.blocked)]
        case "response.completed":
            return [.ends(nil)]
        case "response.incomplete":
            return [.ends(event["response"]["incomplete_details"]["reason"].string == "content_filter" ? .blocked : nil)]
        case "response.failed":
            return [.ends(trouble(event["response"]["error"]))]
        case "error":
            return [.ends(trouble(event["error"]["message"].string.isEmpty ? event : event["error"]))]
        default:
            return []
        }
    }

    private func trouble(_ error: JSON) -> Trouble { OpenAI.trouble(error) ?? .odd(error["code"].string) }

    private func arguments(_ more: JSON) -> [Heard] {
        grown = true
        return [.event(["type": "content_block_delta", "delta": ["type": "input_json_delta", "partial_json": more]])]
    }

    /// The end of a part has all of it once more, and only that goes back.
    private func close(_ item: JSON, at place: Int?) -> [Heard] {
        switch item["type"].string {
        case "message":
            round.text += item["content"].items.map { $0["text"].string }.joined()
        case "function_call":
            let heard = place == at && !grown ? arguments(item["arguments"]) : []
            let written = item["arguments"].string
            round.said.append(JSON(Data(written.utf8)) == nil ? item.with("arguments", "{}") : item)
            round.calls.append(Call(id: item["call_id"].string, name: item["name"].string, input: .arguments(written)))
            return heard + [.call(round.calls[round.calls.count - 1])]
        default:
            break
        }
        round.said.append(item)
        return []
    }
}
