import Foundation

/// Read-only view of a local git repository: branch brief, vocabulary for speech recognition,
/// and the code tools the AI can call (search, read, diff, log).
final class RepoContext: @unchecked Sendable {
    let root: URL
    let base: String
    let branch: String
    /// merge-base of HEAD and base, so diffs show only this branch's work (plus uncommitted changes).
    let diffBase: String

    init?(path: String, baseBranch: String) {
        let expanded = (path as NSString).expandingTildeInPath
        guard !expanded.isEmpty else { return nil }
        let url = URL(fileURLWithPath: expanded)
        guard let top = Shell.run("/usr/bin/git", ["rev-parse", "--show-toplevel"], cwd: url)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !top.isEmpty else { return nil }
        root = URL(fileURLWithPath: top)
        branch = Shell.run("/usr/bin/git", ["rev-parse", "--abbrev-ref", "HEAD"], cwd: root)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? "HEAD"
        base = baseBranch.isEmpty ? RepoContext.detectBase(root) : baseBranch
        let mb = Shell.run("/usr/bin/git", ["merge-base", base, "HEAD"], cwd: root)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        diffBase = mb.isEmpty ? base : mb
    }

    var name: String { root.lastPathComponent }

    private static func detectBase(_ root: URL) -> String {
        if let head = Shell.run("/usr/bin/git", ["symbolic-ref", "--quiet", "refs/remotes/origin/HEAD"], cwd: root)?
            .trimmingCharacters(in: .whitespacesAndNewlines), !head.isEmpty {
            return head.replacingOccurrences(of: "refs/remotes/", with: "")
        }
        for candidate in ["origin/main", "origin/master", "main", "master", "origin/develop", "develop"] {
            if Shell.run("/usr/bin/git", ["rev-parse", "--verify", "--quiet", candidate], cwd: root)?.isEmpty == false {
                return candidate
            }
        }
        return "HEAD~10"
    }

    func git(_ args: [String], limit: Int = 24_000) -> String {
        let out = Shell.run("/usr/bin/git", ["-c", "color.ui=never", "-c", "core.quotepath=off"] + args, cwd: root) ?? ""
        return out.count > limit ? String(out.prefix(limit)) + "\n…[truncated]" : out
    }

    // MARK: Brief

    /// A compact description of what this branch changes, injected into every prompt (and prompt-cached).
    func brief() -> String {
        let range = diffBase
        let commits = git(["log", "--no-merges", "--format=%h %s (%ar)", "\(range)..HEAD", "-n", "80"], limit: 6_000)
        let stat = git(["diff", "--stat=160,120", "--stat-count=120", range], limit: 9_000)
        let status = git(["status", "--short"], limit: 3_000)
        let recent = git(["log", "--format=%h %s (%ar, %an)", "-n", "15"], limit: 2_500)
        let tree = topLevelTree()

        return """
        Repository: \(name)  (path: \(root.path))
        Current branch: \(branch)   Base: \(base)

        ## Commits on this branch (vs \(base))
        \(commits.isEmpty ? "(none)" : commits)

        ## Files changed on this branch (incl. uncommitted)
        \(stat.isEmpty ? "(none)" : stat)

        ## Uncommitted changes
        \(status.isEmpty ? "(clean)" : status)

        ## Recent history
        \(recent)

        ## Layout
        \(tree)
        """
    }

    private func topLevelTree() -> String {
        let files = git(["ls-files"], limit: 2_000_000).split(separator: "\n")
        var counts: [String: Int] = [:]
        for f in files {
            let parts = f.split(separator: "/")
            let key = parts.count > 2 ? "\(parts[0])/\(parts[1])/" : (parts.count == 2 ? "\(parts[0])/" : String(f))
            counts[key, default: 0] += 1
        }
        let lines = counts.sorted { $0.key < $1.key }.prefix(120).map { "\($0.key)  (\($0.value))" }
        return "\(files.count) tracked files\n" + lines.joined(separator: "\n")
    }

    /// Identifiers likely to be spoken in a meeting: changed file names, dirs, symbols from the diff.
    func vocabulary() -> [String] {
        var words = Set<String>()
        words.insert(name)
        for part in branch.split(whereSeparator: { "/-_".contains($0) }) where part.count > 2 { words.insert(String(part)) }
        let changed = git(["diff", "--name-only", diffBase], limit: 40_000).split(separator: "\n")
        for path in changed.prefix(200) {
            let file = (String(path) as NSString).lastPathComponent
            let stem = (file as NSString).deletingPathExtension
            if stem.count > 2 { words.insert(stem) }
            for dir in path.split(separator: "/").dropLast() where dir.count > 2 { words.insert(String(dir)) }
        }
        let diff = git(["diff", "-U0", diffBase], limit: 400_000)
        let pattern = #"(?:func|function|class|struct|interface|type|def|const|enum|protocol|export\s+(?:default\s+)?(?:function|const|class))\s+([A-Za-z_][A-Za-z0-9_]{3,})"#
        if let re = try? NSRegularExpression(pattern: pattern) {
            let ns = diff as NSString
            for m in re.matches(in: diff, range: NSRange(location: 0, length: ns.length)).prefix(400) {
                words.insert(ns.substring(with: m.range(at: 1)))
            }
        }
        return Array(words).sorted()
    }

    // MARK: Tools

    static let toolSpecs: [ToolSpec] = [
        ToolSpec(name: "search_code",
                 description: "Search the repository with git grep (case-insensitive, regex). Returns matching lines as path:line:text. Use to locate where something is implemented.",
                 properties: ["query": .init(type: "string", description: "Regex or literal text to search for"),
                              "path_glob": .init(type: "string", description: "Optional pathspec glob, e.g. 'src/**/*.ts'")],
                 required: ["query"]),
        ToolSpec(name: "read_file",
                 description: "Read a file (or a line range) from the repository. Output lines are prefixed with line numbers.",
                 properties: ["path": .init(type: "string", description: "Repo-relative path"),
                              "start_line": .init(type: "integer", description: "1-based start line (optional)"),
                              "end_line": .init(type: "integer", description: "1-based end line (optional)")],
                 required: ["path"]),
        ToolSpec(name: "list_files",
                 description: "List tracked files whose path contains the given text (case-insensitive).",
                 properties: ["contains": .init(type: "string", description: "Substring to filter paths by; empty lists everything")],
                 required: []),
        ToolSpec(name: "branch_diff",
                 description: "Show the diff of this branch against the base branch (including uncommitted changes), optionally for one path.",
                 properties: ["path": .init(type: "string", description: "Optional repo-relative path or directory")],
                 required: []),
        ToolSpec(name: "git_log",
                 description: "Show recent commits with changed files, optionally limited to a path.",
                 properties: ["path": .init(type: "string", description: "Optional repo-relative path"),
                              "count": .init(type: "integer", description: "Number of commits (default 15)")],
                 required: []),
    ]

    func runTool(name: String, input: [String: Any]) -> String {
        switch name {
        case "search_code":
            let q = input["query"] as? String ?? ""
            guard !q.isEmpty else { return "error: empty query" }
            var args = ["grep", "-n", "-I", "-i", "-E", "--max-count=8", "--untracked", "-e", q]
            if let glob = input["path_glob"] as? String, !glob.isEmpty { args += ["--", ":(glob)\(glob)"] }
            let out = git(args, limit: 14_000)
            let lines = out.split(separator: "\n").prefix(150).map { String($0.prefix(240)) }
            return lines.isEmpty ? "no matches" : lines.joined(separator: "\n")
        case "read_file":
            guard let path = input["path"] as? String, let url = safeURL(path) else { return "error: invalid path" }
            guard let text = try? String(contentsOf: url, encoding: .utf8) else { return "error: cannot read \(path)" }
            let all = text.components(separatedBy: "\n")
            let start = max(1, (input["start_line"] as? Int) ?? 1)
            let end = min(all.count, (input["end_line"] as? Int) ?? (start + 299))
            guard start <= end else { return "error: empty range (file has \(all.count) lines)" }
            let body = (start...end).map { "\($0)\t\(all[$0 - 1])" }.joined(separator: "\n")
            return "\(path) (lines \(start)-\(end) of \(all.count))\n" + String(body.prefix(30_000))
        case "list_files":
            let needle = (input["contains"] as? String ?? "").lowercased()
            let files = git(["ls-files"], limit: 3_000_000).split(separator: "\n")
            let hits = needle.isEmpty ? Array(files) : files.filter { $0.lowercased().contains(needle) }
            return hits.prefix(250).joined(separator: "\n") + (hits.count > 250 ? "\n…(\(hits.count) total)" : "")
        case "branch_diff":
            var args = ["diff", "-U3", diffBase]
            if let p = input["path"] as? String, !p.isEmpty { args += ["--", p] }
            let out = git(args, limit: 26_000)
            return out.isEmpty ? "no differences" : out
        case "git_log":
            let n = min(50, max(1, (input["count"] as? Int) ?? 15))
            var args = ["log", "--stat=120,80", "--format=%n%h %s (%ar, %an)", "-n", "\(n)"]
            if let p = input["path"] as? String, !p.isEmpty { args += ["--", p] }
            return git(args, limit: 12_000)
        default:
            return "error: unknown tool \(name)"
        }
    }

    private func safeURL(_ relative: String) -> URL? {
        let url = root.appendingPathComponent(relative).standardizedFileURL
        return url.path.hasPrefix(root.standardizedFileURL.path) ? url : nil
    }
}

struct ToolSpec {
    struct Prop { let type: String; let description: String }
    let name: String
    let description: String
    let properties: [String: Prop]
    let required: [String]

    var jsonSchema: [String: Any] {
        ["type": "object",
         "properties": properties.mapValues { ["type": $0.type, "description": $0.description] },
         "required": required]
    }
}

enum Shell {
    /// Runs a process synchronously and returns stdout (nil on launch failure). Output is drained while running.
    static func run(_ launchPath: String, _ args: [String], cwd: URL? = nil, timeout: TimeInterval = 20) -> String? {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: launchPath)
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        let data = out.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        timer.cancel()
        return String(decoding: data, as: UTF8.self)
    }
}
