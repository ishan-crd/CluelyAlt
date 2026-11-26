import Foundation

struct ChatTurn {
    enum Role: String { case user, assistant }
    var role: Role
    var text: String
    var imageJPEG: Data? = nil
}

enum LLMEvent {
    case text(String)        // incremental answer text
    case resetText           // discard text so far (pre-tool "let me check…" chatter)
    case status(String)      // e.g. "Searching code for `foo`"
}

struct LLMRequest {
    var system: String
    var turns: [ChatTurn]
    var fast: Bool = false
    var maxTokens: Int = 1800
    var repo: RepoContext? = nil   // enables code tools when non-nil
}

protocol LLMClient: Sendable {
    func stream(_ req: LLMRequest, onEvent: @escaping @Sendable (LLMEvent) -> Void) async throws
}

extension LLMClient {
    /// Collects a full (non-streamed to UI) completion; used for insights and question detection.
    func complete(_ req: LLMRequest) async throws -> String {
        let box = TextBox()
        try await stream(req) { event in
            switch event {
            case .text(let t): box.append(t)
            case .resetText: box.reset()
            case .status: break
            }
        }
        return box.value
    }
}

final class TextBox: @unchecked Sendable {
    private var s = ""
    private let lock = NSLock()
    func append(_ t: String) { lock.withLock { s += t } }
    func reset() { lock.withLock { s = "" } }
    var value: String { lock.withLock { s } }
}

enum ToolStatus {
    static func describe(_ name: String, _ input: [String: Any]) -> String {
        switch name {
        case "search_code": return "Searching code for “\(input["query"] as? String ?? "")”"
        case "read_file": return "Reading \(input["path"] as? String ?? "file")"
        case "list_files": return "Listing files"
        case "branch_diff": return "Reading branch diff \(input["path"] as? String ?? "")"
        case "git_log": return "Reading git history"
        case "Read": return "Reading \(((input["file_path"] as? String) ?? "") .split(separator: "/").suffix(2).joined(separator: "/"))"
        case "Grep": return "Searching code for “\(input["pattern"] as? String ?? "")”"
        case "Glob": return "Finding files \(input["pattern"] as? String ?? "")"
        case "Bash": return "Running \((input["command"] as? String ?? "").prefix(48))"
        default: return "Using \(name)"
        }
    }
}

/// Line-oriented SSE reader over URLSession bytes.
enum SSE {
    static func lines(_ request: URLRequest) async throws -> AsyncThrowingStream<String, Error> {
        let (bytes, response) = try await URLSession.shared.bytes(for: request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var body = ""
            for try await line in bytes.lines { body += line; if body.count > 2000 { break } }
            throw VeilError.message("HTTP \(http.statusCode): \(Self.errorMessage(body))")
        }
        return AsyncThrowingStream { cont in
            let task = Task {
                do {
                    for try await line in bytes.lines {
                        if line.hasPrefix("data:") {
                            cont.yield(String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces))
                        }
                    }
                    cont.finish()
                } catch { cont.finish(throwing: error) }
            }
            cont.onTermination = { _ in task.cancel() }
        }
    }

    static func errorMessage(_ body: String) -> String {
        if let data = body.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            if let e = obj["error"] as? [String: Any], let m = e["message"] as? String { return m }
            if let m = obj["message"] as? String { return m }
        }
        return String(body.prefix(300))
    }
}

func jsonObject(_ s: String) -> [String: Any]? {
    guard let d = s.data(using: .utf8) else { return nil }
    return try? JSONSerialization.jsonObject(with: d) as? [String: Any]
}
