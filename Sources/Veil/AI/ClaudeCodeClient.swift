import Foundation

/// Uses the locally installed `claude` CLI in headless mode, so answers are billed to the user's Claude
/// subscription and Claude can explore the repository itself (read-only tools only).
struct ClaudeCodeClient: LLMClient {
    let binary: String
    let model: String
    let fastModel: String

    func stream(_ req: LLMRequest, onEvent: @escaping @Sendable (LLMEvent) -> Void) async throws {
        var prompt = ""
        let history = req.turns.dropLast()
        if !history.isEmpty {
            prompt += "Earlier in this conversation:\n"
            for t in history { prompt += "\(t.role == .user ? "User" : "You"): \(t.text)\n\n" }
            prompt += "---\n"
        }
        if let last = req.turns.last {
            if let img = last.imageJPEG {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("veil-screen-\(UUID().uuidString.prefix(8)).jpg")
                try img.write(to: url)
                prompt += "A screenshot of my screen right now is at \(url.path) — read it with the Read tool only if the question needs it.\n\n"
            }
            prompt += last.text
        }

        var args = ["-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
                    "--model", req.fast ? fastModel : model,
                    "--append-system-prompt", req.system,
                    "--strict-mcp-config", "--setting-sources", "project,local",
                    "--no-session-persistence",
                    "--disallowedTools", "Edit", "Write", "NotebookEdit", "WebFetch", "WebSearch", "Task", "Agent"]
        if req.repo != nil {
            args += ["--allowedTools", "Read", "Grep", "Glob", "LS",
                     "Bash(git log:*)", "Bash(git diff:*)", "Bash(git show:*)", "Bash(git status:*)",
                     "Bash(git blame:*)", "Bash(git grep:*)", "Bash(git ls-files:*)"]
        } else {
            args += ["--allowedTools", "Read"]
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = args
        process.currentDirectoryURL = req.repo?.root ?? FileManager.default.homeDirectoryForCurrentUser
        var env = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        env["PATH"] = "\(home)/.local/bin:/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
        env["CLAUDE_CODE_DISABLE_NONESSENTIAL_TRAFFIC"] = "1"
        process.environment = env

        let stdin = Pipe(), stdout = Pipe(), stderr = Pipe()
        process.standardInput = stdin
        process.standardOutput = stdout
        process.standardError = stderr

        do { try process.run() } catch {
            throw VeilError.message("Couldn't launch Claude Code at \(binary). Set the path in Settings → AI.")
        }
        stdin.fileHandleForWriting.write(Data(prompt.utf8))
        try? stdin.fileHandleForWriting.close()

        let errBox = TextBox()
        stderr.fileHandleForReading.readabilityHandler = { h in
            let d = h.availableData
            if !d.isEmpty { errBox.append(String(decoding: d, as: UTF8.self)) }
        }

        var resultError: String?
        do {
            try await withTaskCancellationHandler {
                for try await line in stdout.fileHandleForReading.bytes.lines {
                    guard let obj = jsonObject(line), let type = obj["type"] as? String else { continue }
                    switch type {
                    case "stream_event":
                        guard let ev = obj["event"] as? [String: Any] else { break }
                        if ev["type"] as? String == "content_block_delta",
                           let delta = ev["delta"] as? [String: Any], let t = delta["text"] as? String {
                            onEvent(.text(t))
                        }
                    case "assistant":
                        let content = (obj["message"] as? [String: Any])?["content"] as? [[String: Any]] ?? []
                        for block in content where block["type"] as? String == "tool_use" {
                            onEvent(.resetText)
                            onEvent(.status(ToolStatus.describe(block["name"] as? String ?? "", block["input"] as? [String: Any] ?? [:])))
                        }
                    case "result":
                        if obj["is_error"] as? Bool == true {
                            resultError = (obj["result"] as? String) ?? (obj["subtype"] as? String) ?? "Claude Code error"
                        }
                    default: break
                    }
                }
            } onCancel: {
                process.terminate()
            }
        }
        process.waitUntilExit()
        stderr.fileHandleForReading.readabilityHandler = nil
        if let resultError { throw VeilError.message(resultError) }
        if process.terminationStatus != 0 && !Task.isCancelled {
            let e = errBox.value.trimmingCharacters(in: .whitespacesAndNewlines)
            throw VeilError.message(e.isEmpty ? "Claude Code exited with status \(process.terminationStatus)" : String(e.suffix(400)))
        }
    }
}
