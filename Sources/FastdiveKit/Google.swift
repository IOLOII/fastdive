import Foundation

/// The Interactions API of Gemini, without anything stored at Google.
/// https://aistudio.google.com/api-reference/interactions-api/create-interaction
struct Google: Provider {
    static let model = "gemini-helium"

    let name = "Google"
    var host = URL(string: "https://generativelanguage.googleapis.com")!
    let path = "v1beta/interactions"
    let about = "v1beta/models/\(Self.model)"

    func sign(_ request: inout URLRequest, with key: String) {
        request.setValue(key, forHTTPHeaderField: "x-goog-api-key")
    }

    /// Gemini learned to give places in thousandths of the picture.
    private static let places = "x and y are always pixels of the picture, as in the list. Never give them as parts of a thousand."

    func body(system: String, tools: [Tool], turns: [Turn]) -> JSON {
        var steps: [JSON] = []
        for turn in turns {
            steps.append(["type": "user_input", "content": .list(turn.asked.map(content))])
            for round in turn.rounds {
                steps += round.said
                steps += round.calls.map { call in
                    [
                        "type": "function_result", "call_id": .text(call.id), "name": .text(call.name),
                        "result": .list((call.result?.parts ?? []).map(content)), "is_error": .init(booleanLiteral: call.result?.failed ?? true),
                    ]
                }
            }
        }
        return [
            "model": .text(Self.model),
            "store": false,
            "stream": true,
            "system_instruction": .text("\(system)\n\n\(Self.places)"),
            "tools": .list(tools.map {
                ["type": "function", "name": .text($0.name), "description": .text($0.description), "parameters": Self.typed($0.schema)]
            }),
            // This model always thinks. This is the least.
            "generation_config": [
                "thinking_level": "minimal", "stream_function_call_arguments": true, "tool_choice": "validated", "max_output_tokens": 16000,
            ],
            "input": .list(steps),
        ]
    }

    /// Google wants a type wherever there is a list of choices.
    private static func typed(_ schema: JSON) -> JSON {
        switch schema {
        case .atom: return schema
        case .list(let all): return .list(all.map(typed))
        case .object(let all):
            let inner = JSON.object(all.map { ($0.key, typed($0.value)) })
            return schema["enum"].items.isEmpty || !schema["type"].string.isEmpty ? inner : inner.with("type", "string")
        }
    }

    private func content(_ part: Part) -> JSON {
        switch part {
        case .text(let text): ["type": "text", "text": .text(text.isEmpty ? "-" : text)]
        case .picture(let type, let data): ["type": "image", "mime_type": .text(type), "data": data]
        }
    }

    func reader() -> Reader { GoogleReader() }

    /// Google wants every step of an answer back, for good.
    /// https://aistudio.google.com/docs/thinking#stateless-mode
    func lasts(_ part: JSON) -> Bool { true }

    /// Errors come from two places at Google, in two forms, and in one of them inside a list.
    /// https://aistudio.google.com/docs/api-errors
    func trouble(status: Int, body: JSON) -> Trouble? {
        let error = (body.items.first ?? body)["error"]
        if error["details"].items.contains(where: { $0["reason"].string == "API_KEY_INVALID" }) { return .key }
        if let known = Self.trouble(error["code"].string) { return known }
        switch status {
        case 401: return .key
        case 402: return .money
        case 403: return .shut
        case 404: return .model
        case 429: return .limit
        case 500...: return .busy
        default: return error["status"].string == "FAILED_PRECONDITION" ? .money : nil
        }
    }

    static func trouble(_ code: String) -> Trouble? {
        switch code {
        case "authentication": .key
        case "permission_denied": .shut
        // A project without billing, where the free use does not count.
        case "payment_required", "failed_precondition": .money
        case "not_found", "model_not_found": .model
        case "rate_limit_exceeded", "too_many_requests": .limit
        case "quota_exceeded": .day
        case "api_error", "service_unavailable", "deadline_exceeded": .busy
        case "safety", "recitation", "language", "prohibited_content", "spii", "blocklist", "content_blocked": .blocked
        default: nil
        }
    }
}

/// Tells the engine about an answer of Gemini in the words of the Claude API.
private final class GoogleReader: Reader {
    private(set) var round = Round()
    private var step = JSON.null
    private var written = ""

    func read(_ event: JSON) -> [Heard] {
        switch event["event_type"].string {
        case "interaction.created":
            return [.event(["type": "message_start", "message": ["usage": [:]]])]
        case "step.start":
            (step, written) = (event["step"], "")
            switch step["type"].string {
            case "function_call":
                return [.event(["type": "content_block_start", "content_block": ["type": "tool_use", "id": step["id"], "name": step["name"]]])]
            case "model_output":
                return text(step["content"].items.map { $0["text"].string }.joined())
            default:
                return []
            }
        case "step.delta":
            let delta = event["delta"]
            switch delta["type"].string {
            case "text": return text(delta["text"].string)
            case "arguments_delta": return arguments(delta["arguments"].string)
            case "thought_signature": step = step.with("signature", delta["signature"])
            case "thought_summary": step = step.with("summary", .list(step["summary"].items + [delta["content"]]))
            default: break
            }
            return []
        case "step.stop":
            return close()
        case "interaction.completed":
            let status = event["interaction"]["status"].string
            return [.ends(["failed", "cancelled"].contains(status) ? .odd(status) : nil)]
        case "error":
            let code = event["error"]["code"].string
            return [.ends(Google.trouble(code) ?? .odd(code))]
        default:
            return []
        }
    }

    private func text(_ more: String) -> [Heard] {
        if more.isEmpty { return [] }
        written += more
        return [.event(["type": "content_block_delta", "delta": ["type": "text_delta", "text": .text(more)]])]
    }

    private func arguments(_ more: String) -> [Heard] {
        written += more
        return [.event(["type": "content_block_delta", "delta": ["type": "input_json_delta", "partial_json": .text(more)]])]
    }

    private func close() -> [Heard] {
        switch step["type"].string {
        case "model_output":
            if written.isEmpty { return [] }
            round.text += written
            step = step.with("content", [["type": "text", "text": .text(written)]])
        case "function_call":
            // Without pieces, the start of the step had all of them.
            let heard = written.isEmpty ? arguments(String(decoding: step["arguments"].data, as: UTF8.self)) : []
            step = step.with("arguments", .arguments(written))
            round.said.append(step)
            round.calls.append(Call(id: step["id"].string, name: step["name"].string, input: step["arguments"]))
            return heard + [.call(round.calls[round.calls.count - 1])]
        default:
            break
        }
        round.said.append(step)
        return []
    }
}
