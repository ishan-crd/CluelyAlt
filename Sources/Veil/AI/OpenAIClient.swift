import Foundation

/// OpenAI-compatible Chat Completions with streaming + tool calls (OpenAI, OpenRouter, CLIProxyAPI, LM Studio, Ollama…).
struct OpenAIClient: LLMClient {
    let baseURL: String
    let apiKey: String
    let model: String
    let fastModel: String

    func stream(_ req: LLMRequest, onEvent: @escaping @Sendable (LLMEvent) -> Void) async throws {
        var messages: [[String: Any]] = [["role": "system", "content": req.system]]
        for turn in req.turns {
            if let img = turn.imageJPEG {
                messages.append(["role": turn.role.rawValue, "content": [
                    ["type": "text", "text": turn.text],
                    ["type": "image_url", "image_url": ["url": "data:image/jpeg;base64,\(img.base64EncodedString())"]],
                ]])
            } else {
                messages.append(["role": turn.role.rawValue, "content": turn.text])
            }
        }

        for _ in 0..<8 {
            var body: [String: Any] = [
                "model": req.fast ? fastModel : model,
                "max_tokens": req.maxTokens,
                "stream": true,
                "messages": messages,
            ]
            if req.repo != nil {
                body["tools"] = RepoContext.toolSpecs.map {
                    ["type": "function", "function": ["name": $0.name, "description": $0.description, "parameters": $0.jsonSchema]]
                }
            }
            let turn = try await streamOnce(body: body, onEvent: onEvent)
            guard !turn.calls.isEmpty, let repo = req.repo else { return }

            onEvent(.resetText)
            messages.append(["role": "assistant", "content": turn.text,
                             "tool_calls": turn.calls.map { ["id": $0.id, "type": "function",
                                                             "function": ["name": $0.name, "arguments": $0.args]] }])
            for call in turn.calls {
                let input = jsonObject(call.args.isEmpty ? "{}" : call.args) ?? [:]
                onEvent(.status(ToolStatus.describe(call.name, input)))
                messages.append(["role": "tool", "tool_call_id": call.id, "content": repo.runTool(name: call.name, input: input)])
            }
        }
    }

    private struct Call { var id = ""; var name = ""; var args = "" }
    private struct TurnResult { var text = ""; var calls: [Call] = [] }

    private func streamOnce(body: [String: Any], onEvent: @escaping @Sendable (LLMEvent) -> Void) async throws -> TurnResult {
        let base = baseURL.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: "\(base)/chat/completions") else { throw VeilError.message("Invalid base URL") }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "content-type")
        if !apiKey.isEmpty { request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "authorization") }
        request.httpBody = try JSONSerialization.data(withJSONObject: body)

        var result = TurnResult()
        var calls: [Int: Call] = [:]
        for try await data in try await SSE.lines(request) {
            if data == "[DONE]" { break }
            guard let obj = jsonObject(data) else { continue }
            if let err = obj["error"] as? [String: Any] { throw VeilError.message(err["message"] as? String ?? "API error") }
            guard let choice = (obj["choices"] as? [[String: Any]])?.first,
                  let delta = choice["delta"] as? [String: Any] else { continue }
            if let t = delta["content"] as? String, !t.isEmpty { result.text += t; onEvent(.text(t)) }
            for tc in delta["tool_calls"] as? [[String: Any]] ?? [] {
                let i = tc["index"] as? Int ?? 0
                var c = calls[i] ?? Call()
                if let id = tc["id"] as? String { c.id = id }
                if let f = tc["function"] as? [String: Any] {
                    if let n = f["name"] as? String { c.name += n }
                    if let a = f["arguments"] as? String { c.args += a }
                }
                calls[i] = c
            }
        }
        result.calls = calls.sorted { $0.key < $1.key }.map { $0.value }
        return result
    }
}
