import Foundation

/// Anthropic Messages API with streaming + tool use. Works against api.anthropic.com or any
/// Anthropic-compatible proxy (e.g. CLIProxyAPI turning a Claude subscription into an API).
struct AnthropicClient: LLMClient {
    let baseURL: String
    let apiKey: String
    let model: String
    let fastModel: String

    func stream(_ req: LLMRequest, onEvent: @escaping @Sendable (LLMEvent) -> Void) async throws {
        var messages: [[String: Any]] = req.turns.map { turn in
            var content: [[String: Any]] = []
            if let img = turn.imageJPEG {
                content.append(["type": "image",
                                "source": ["type": "base64", "media_type": "image/jpeg", "data": img.base64EncodedString()]])
            }
            content.append(["type": "text", "text": turn.text.isEmpty ? "…" : turn.text])
            return ["role": turn.role.rawValue, "content": content]
        }

        for _ in 0..<8 {
            var body: [String: Any] = [
                "model": req.fast ? fastModel : model,
                "max_tokens": req.maxTokens,
                "stream": true,
                "system": [["type": "text", "text": req.system, "cache_control": ["type": "ephemeral"]]],
                "messages": messages,
            ]
            if req.repo != nil {
                body["tools"] = RepoContext.toolSpecs.map {
                    ["name": $0.name, "description": $0.description, "input_schema": $0.jsonSchema]
                }
            }

            let turn = try await streamOnce(body: body, onEvent: onEvent)
            guard turn.stopReason == "tool_use", let repo = req.repo, !turn.toolUses.isEmpty else { return }

            onEvent(.resetText)
            var assistantContent: [[String: Any]] = []
            if !turn.text.isEmpty { assistantContent.append(["type": "text", "text": turn.text]) }
            var results: [[String: Any]] = []
            for use in turn.toolUses {
                assistantContent.append(["type": "tool_use", "id": use.id, "name": use.name, "input": use.input])
                onEvent(.status(ToolStatus.describe(use.name, use.input)))
                let output = repo.runTool(name: use.name, input: use.input)
                results.append(["type": "tool_result", "tool_use_id": use.id, "content": output])
            }
            messages.append(["role": "assistant", "content": assistantContent])
            messages.append(["role": "user", "content": results])
        }
    }

    private struct ToolUse { var id: String; var name: String; var json: String; var input: [String: Any] = [:] }
    private struct TurnResult { var text = ""; var toolUses: [ToolUse] = []; var stopReason = "" }

    private func streamOnce(body: [String: Any], onEvent: @escaping @Sendable (LLMEvent) -> Void) async throws -> TurnResult {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        let path = base.hasSuffix("/v1") ? "\(base)/messages" : "\(base)/v1/messages"
        guard let url = URL(string: path) else { throw VeilError.message("Invalid Anthropic base URL") }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        request.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        if !apiKey.isEmpty {
            request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            if !base.contains("api.anthropic.com") { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization") }
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        var result = TurnResult()
        var current: ToolUse?
        for try await data in try await SSE.lines(request) {
            guard let event = jsonObject(data), let type = event["type"] as? String else { continue }
            switch type {
            case "content_block_start":
                if let block = event["content_block"] as? [String: Any], block["type"] as? String == "tool_use" {
                    current = ToolUse(id: block["id"] as? String ?? UUID().uuidString, name: block["name"] as? String ?? "", json: "")
                }
            case "content_block_delta":
                guard let delta = event["delta"] as? [String: Any] else { break }
                if let t = delta["text"] as? String { result.text += t; onEvent(.text(t)) }
                if let p = delta["partial_json"] as? String { current?.json += p }
            case "content_block_stop":
                if var use = current {
                    use.input = jsonObject(use.json.isEmpty ? "{}" : use.json) ?? [:]
                    result.toolUses.append(use)
                    current = nil
                }
            case "message_delta":
                if let d = event["delta"] as? [String: Any], let r = d["stop_reason"] as? String { result.stopReason = r }
            case "error":
                let msg = (event["error"] as? [String: Any])?["message"] as? String ?? "Unknown API error"
                throw VeilError.message(msg)
            default: break
            }
        }
        return result
    }
}
