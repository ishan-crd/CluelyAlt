import AVFoundation
import AppKit
import Combine
import Speech

struct TranscriptLine: Identifiable, Codable, Equatable {
    var id = UUID()
    var speaker: Speaker
    var text: String
    var time: Date
}

struct InsightAction: Identifiable, Codable, Equatable {
    var id = UUID()
    var icon: String
    var label: String
    var prompt: String
}

struct Insights: Codable, Equatable {
    var title: String
    var points: [String]
    var actions: [InsightAction]
}

struct Exchange: Identifiable, Codable {
    var id = UUID()
    var label: String
    var question: String
    var answer: String
    var usedScreen: Bool
    var time: Date
}

@MainActor
final class AppModel: ObservableObject {
    static let shared = AppModel()
    let settings = Settings.shared

    // Listening
    @Published var isListening = false
    @Published var isStarting = false
    @Published var elapsed: TimeInterval = 0
    @Published var level: Float = 0
    @Published var transcript: [TranscriptLine] = []
    @Published var partial: [Speaker: String] = [:]

    // Insights
    @Published var insights: Insights?
    @Published var insightsLoading = false

    // Response
    @Published var responseLabel = ""
    @Published var responseText = ""
    @Published var responseStatus = ""
    @Published var responseError: String?
    @Published var isAnswering = false
    @Published var usedScreen = false
    @Published var exchanges: [Exchange] = []
    @Published var historyIndex: Int? = nil

    // Question detection
    @Published var detectedQuestion: String?
    @Published var answeredQuestion: String?
    private var utterance: [Speaker: String] = [:]
    private var currentAnswerIsAuto = false

    // UI
    @Published var showTranscript = false
    @Published var showInput = false
    @Published var inputText = ""
    @Published var banner: String?
    @Published var clickThrough = false

    // Repo
    @Published var repo: RepoContext?
    @Published var repoBrief: String?
    @Published var repoLoading = false
    private var vocabulary: [String] = []

    private let micTranscriber = LiveTranscriber(speaker: .me)
    private let sysTranscriber = LiveTranscriber(speaker: .them)
    private let mic = MicCapture()
    private let system = SystemAudioCapture()
    private var timer: Timer?
    private var startedAt: Date?
    private var answerTask: Task<Void, Never>?
    private var insightsTask: Task<Void, Never>?
    private var lastInsightsCount = 0
    private var lastInsightsAt = Date.distantPast
    private var sessionID = UUID()
    private var levelAccumulator: Float = 0

    private init() {
        micTranscriber.onText = { [weak self] text, final in
            Task { @MainActor in self?.handle(text: text, final: final, speaker: .me) }
        }
        sysTranscriber.onText = { [weak self] text, final in
            Task { @MainActor in self?.handle(text: text, final: final, speaker: .them) }
        }
        micTranscriber.voiceThreshold = 0.08   // room noise on the mic
        sysTranscriber.voiceThreshold = 0.03   // system audio is clean digital silence between phrases
        sysTranscriber.onUtteranceEnd = { [weak self] in
            Task { @MainActor in self?.utteranceEnded(.them) }
        }
        micTranscriber.onUtteranceEnd = { [weak self] in
            Task { @MainActor in self?.utteranceEnded(.me) }
        }
        Task { await loadRepo() }
    }

    // MARK: Client

    var client: LLMClient {
        switch settings.provider {
        case .claudeCode:
            return ClaudeCodeClient(binary: settings.claudeBinary, model: settings.claudeCodeModel, fastModel: "haiku")
        case .anthropic:
            return AnthropicClient(baseURL: settings.anthropicBaseURL, apiKey: settings.anthropicKey,
                                   model: settings.answerModel, fastModel: settings.fastModel)
        case .openai:
            return OpenAIClient(baseURL: settings.openaiBaseURL, apiKey: settings.openaiKey,
                                model: settings.openaiAnswerModel, fastModel: settings.openaiFastModel)
        }
    }

    // MARK: Repo

    func loadRepo() async {
        let path = settings.repoPath, base = settings.baseBranch
        guard !path.isEmpty else { repo = nil; repoBrief = nil; return }
        repoLoading = true
        let result = await Task.detached(priority: .userInitiated) { () -> (RepoContext, String, [String])? in
            guard let ctx = RepoContext(path: path, baseBranch: base) else { return nil }
            return (ctx, ctx.brief(), ctx.vocabulary())
        }.value
        repoLoading = false
        if let (ctx, brief, vocab) = result {
            repo = ctx; repoBrief = brief; vocabulary = vocab
        } else {
            repo = nil; repoBrief = nil; vocabulary = []
            flash("That folder isn't a git repository")
        }
    }

    // MARK: Listening

    func toggleListening() {
        if isListening || isStarting { Task { await stopListening() } } else { Task { await startListening() } }
    }

    func startListening() async {
        guard !isListening, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        sessionID = UUID()
        transcript = []
        partial = [:]
        insights = nil
        lastInsightsCount = 0
        elapsed = 0

        var problems: [String] = []
        let vocab = vocabulary
        let locale = settings.localeID

        if settings.captureMic {
            if await AVCaptureDevice.requestAccess(for: .audio) {
                do {
                    try await micTranscriber.start(localeID: locale, vocabulary: vocab)
                    mic.onBuffer = { [weak self] buf in
                        self?.micTranscriber.feed(buf)
                        let l = AudioLevel.rms(buf)
                        Task { @MainActor in self?.pushLevel(l) }
                    }
                    try mic.start()
                } catch {
                    Log.info("mic start failed: \(error)")
                    problems.append("Mic: \(error.localizedDescription)")
                }
            } else {
                problems.append("Microphone access denied (System Settings → Privacy → Microphone)")
            }
        }
        if settings.captureSystemAudio {
            do {
                try await sysTranscriber.start(localeID: locale, vocabulary: vocab)
                system.onBuffer = { [weak self] buf in
                    self?.sysTranscriber.feed(buf)
                    let l = AudioLevel.rms(buf)
                    Task { @MainActor in self?.pushLevel(l) }
                }
                try await system.start()
                Log.info("system audio capture started")
            } catch {
                Log.info("system audio start failed: \(error)")
                if (error as NSError).code == -3801 { Permissions.requestScreenCapture() }
                problems.append("System audio: \(error.localizedDescription) — allow Veil in System Settings → Privacy & Security → Screen & System Audio Recording")
            }
        }

        if !problems.isEmpty { flash(problems.joined(separator: " · "), seconds: 6) }
        guard problems.count < (settings.captureMic ? 1 : 0) + (settings.captureSystemAudio ? 1 : 0) else {
            await stopListening(); return
        }
        isListening = true
        startedAt = Date()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let s = self.startedAt else { return }
                self.elapsed = Date().timeIntervalSince(s)
                self.level *= 0.6
                self.maybeRefreshInsights()
            }
        }
    }

    func stopListening() async {
        timer?.invalidate(); timer = nil
        mic.stop()
        await system.stop()
        await micTranscriber.stop()
        await sysTranscriber.stop()
        for (speaker, text) in partial where !text.isEmpty {
            transcript.append(TranscriptLine(speaker: speaker, text: text, time: Date()))
        }
        partial = [:]
        isListening = false
        level = 0
        saveSession()
    }

    private func pushLevel(_ l: Float) { level = max(level * 0.8, l) }

    private func handle(text: String, final: Bool, speaker: Speaker) {
        guard isListening || isStarting else { return }
        if final {
            partial[speaker] = nil
            guard !text.isEmpty else { return }
            if isEcho(text, speaker: speaker) { return }
            utterance[speaker, default: ""] += (utterance[speaker]?.isEmpty == false ? " " : "") + text
            // Merge consecutive fragments from the same speaker within a few seconds into one line.
            if let last = transcript.last, last.speaker == speaker, Date().timeIntervalSince(last.time) < 4 {
                transcript[transcript.count - 1].text += " " + text
                transcript[transcript.count - 1].time = Date()
            } else {
                transcript.append(TranscriptLine(speaker: speaker, text: text, time: Date()))
            }
        } else {
            partial[speaker] = text
        }
    }

    /// With speakers (no headphones) the mic hears the other participants too. Drop "me" lines that
    /// duplicate recent system-audio lines, and replace "me" lines that turn out to be system audio.
    private func isEcho(_ text: String, speaker: Speaker) -> Bool {
        let words = Self.wordSet(text)
        if speaker == .me && words.count < 3 {
            // Short mic fragments while the other side is talking are almost always speaker bleed.
            let themActive = !(partial[.them] ?? "").isEmpty
                || transcript.last.map { $0.speaker == .them && Date().timeIntervalSince($0.time) < 3 } == true
            return themActive
        }
        guard words.count >= 3 else { return false }
        let recent = transcript.suffix(6).filter { Date().timeIntervalSince($0.time) < 12 }
        if speaker == .me {
            let theirs = recent.filter { $0.speaker == .them }.map(\.text) + [partial[.them] ?? ""]
            return theirs.contains { Self.similarity(words, Self.wordSet($0)) > 0.5 }
        }
        transcript.removeAll { line in
            line.speaker == .me && Date().timeIntervalSince(line.time) < 12
                && Self.similarity(words, Self.wordSet(line.text)) > 0.5
        }
        return false
    }

    private static func wordSet(_ s: String) -> Set<String> {
        Set(s.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init))
    }

    private static func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        return Double(a.intersection(b).count) / Double(min(a.count, b.count))
    }

    func transcriptText(limit: Int = 14_000) -> String {
        var lines = transcript.map { "\($0.speaker == .me ? "Me" : "Them"): \($0.text)" }
        for s in [Speaker.them, .me] { if let p = partial[s], !p.isEmpty { lines.append("\(s == .me ? "Me" : "Them"): \(p)") } }
        var out = lines.joined(separator: "\n")
        if out.count > limit { out = "…" + out.suffix(limit) }
        return out
    }

    // MARK: Insights

    private func maybeRefreshInsights() {
        guard settings.liveInsights, isListening, insightsTask == nil else { return }
        let words = transcript.reduce(0) { $0 + $1.text.split(separator: " ").count }
        let newWords = words - lastInsightsCount
        let since = Date().timeIntervalSince(lastInsightsAt)
        if (newWords >= 25 && since > 20) || (insights == nil && words >= 12) || (newWords >= 120) {
            refreshInsights()
        }
    }

    func refreshInsights() {
        let text = transcriptText(limit: 8_000)
        guard !text.isEmpty else { flash("Nothing transcribed yet"); return }
        lastInsightsCount = transcript.reduce(0) { $0 + $1.text.split(separator: " ").count }
        lastInsightsAt = Date()
        insightsLoading = true
        var context = Prompts.insightsSystem
        if let r = repo { context += "\n\nThe user's codebase is \(r.name) (branch \(r.branch)). Code-related actions are very useful." }
        if !settings.userContext.isEmpty { context += "\n\nAbout the user: \(settings.userContext)" }
        let previous = insights.map { "Previous notes title: \($0.title)" } ?? ""
        let req = LLMRequest(system: context,
                             turns: [ChatTurn(role: .user, text: "\(previous)\nTranscript so far:\n\(text)")],
                             fast: true, maxTokens: 700)
        let client = self.client
        insightsTask = Task {
            defer { Task { @MainActor in self.insightsTask = nil; self.insightsLoading = false } }
            guard let raw = try? await client.complete(req), let parsed = Self.parseInsights(raw) else { return }
            await MainActor.run { self.insights = parsed }
        }
    }

    nonisolated static func parseInsights(_ raw: String) -> Insights? {
        guard let start = raw.firstIndex(of: "{"), let end = raw.lastIndex(of: "}") else { return nil }
        guard let obj = jsonObject(String(raw[start...end])) else { return nil }
        let actions = (obj["actions"] as? [[String: Any]] ?? []).compactMap { a -> InsightAction? in
            guard let label = a["label"] as? String else { return nil }
            return InsightAction(icon: a["icon"] as? String ?? "✨", label: label, prompt: a["prompt"] as? String ?? label)
        }
        return Insights(title: obj["title"] as? String ?? "Live insights",
                        points: obj["points"] as? [String] ?? [], actions: Array(actions.prefix(4)))
    }

    // MARK: Question detection (auto-answer)

    /// Called ~0.8s after a speaker goes quiet. The recognizer has just been forced to finalize,
    /// so give the final results a moment to land, then check whether they asked the user something.
    private func utteranceEnded(_ speaker: Speaker) {
        Task {
            try? await Task.sleep(for: .milliseconds(300))
            let text = utterance[speaker]?.trimmingCharacters(in: .whitespaces) ?? ""
            utterance[speaker] = nil
            guard speaker == .them, !text.isEmpty, let q = QuestionDetector.extract(from: text) else { return }
            if let answered = answeredQuestion, QuestionDetector.same(answered, q) { return }
            detectedQuestion = q
            Log.info("question detected: \(q)")
            if settings.autoAnswerQuestions && (!isAnswering || currentAnswerIsAuto) {
                answer(question: q, auto: true)
            }
        }
    }

    /// ⌘↵: finalize whatever is being said right now, then answer the latest question (or assist generally).
    func assistNow() {
        Task {
            if isListening {
                responseLabel = "Listening for the question…"
                responseText = ""; responseError = nil; isAnswering = true; responseStatus = "Catching the question"
                await withTaskGroup(of: Void.self) { g in
                    g.addTask { await self.micTranscriber.flush() }
                    g.addTask { await self.sysTranscriber.flush() }
                }
                try? await Task.sleep(for: .milliseconds(350))
                if let text = utterance[.them], let q = QuestionDetector.extract(from: text) {
                    utterance[.them] = nil
                    detectedQuestion = q
                }
            }
            if let q = latestQuestion() {
                answer(question: q, auto: false, wantsScreen: settings.includeScreenshot)
            } else {
                run(action: .assist)
            }
        }
    }

    /// The most recent question asked of the user in the last ~2 minutes.
    private func latestQuestion() -> String? {
        if let q = detectedQuestion { return q }
        for line in transcript.reversed() where Date().timeIntervalSince(line.time) < 120 {
            guard line.speaker == .them else { continue }
            if let q = QuestionDetector.extract(from: line.text) { return q }
        }
        return nil
    }

    func answer(question q: String, auto: Bool, wantsScreen: Bool? = nil) {
        answeredQuestion = q
        detectedQuestion = nil
        let screen = wantsScreen ?? (settings.includeScreenshot && QuestionDetector.mentionsScreen(q))
        ask(label: q,
            instruction: "I was just asked: \"\(q)\"\nGive me the answer to say. Use the transcript for context; if it's about code, ground it in the repository.",
            wantsScreen: screen)
        currentAnswerIsAuto = auto
    }

    // MARK: Answers

    func run(action: Prompts.Action) {
        ask(label: action.label, instruction: action.instruction,
            wantsScreen: action.wantsScreen && settings.includeScreenshot)
    }

    func ask(custom question: String) {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { run(action: .assist); return }
        ask(label: q, instruction: q, wantsScreen: settings.includeScreenshot && QuestionDetector.mentionsScreen(q))
    }

    func ask(label: String, instruction: String, wantsScreen: Bool) {
        answerTask?.cancel()
        currentAnswerIsAuto = false
        historyIndex = nil
        responseLabel = label
        responseText = ""
        responseError = nil
        responseStatus = wantsScreen ? "Looking at your screen" : "Thinking"
        usedScreen = false
        isAnswering = true
        showInput = false
        inputText = ""

        let transcriptSnapshot = transcriptText()
        let system = Prompts.system(userContext: settings.userContext, repoBrief: repoBrief,
                                    hasTools: repo != nil)
        let repo = self.repo
        let client = self.client
        let priorTurns = exchanges.suffix(3).flatMap { [ChatTurn(role: .user, text: $0.question), ChatTurn(role: .assistant, text: $0.answer)] }

        answerTask = Task {
            var image: Data?
            if wantsScreen { image = try? await ScreenGrabber.captureJPEG() }
            var userText = ""
            if !transcriptSnapshot.isEmpty { userText += "Live transcript (most recent last):\n\(transcriptSnapshot)\n\n" }
            userText += "Request: \(instruction)"
            let turns = priorTurns + [ChatTurn(role: .user, text: userText, imageJPEG: image)]
            await MainActor.run {
                self.usedScreen = image != nil
                self.responseStatus = repo != nil ? "Thinking" : "Answering"
            }
            let req = LLMRequest(system: system, turns: turns, fast: false, maxTokens: 1800, repo: repo)
            let buffer = TextBox()
            do {
                try await client.stream(req) { event in
                    switch event {
                    case .text(let t):
                        buffer.append(t)
                        let v = buffer.value
                        Task { @MainActor in if !Task.isCancelled { self.responseText = v; self.responseStatus = "" } }
                    case .resetText:
                        buffer.reset()
                        Task { @MainActor in self.responseText = "" }
                    case .status(let s):
                        Task { @MainActor in self.responseStatus = s }
                    }
                }
                let final = buffer.value
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.responseText = final
                    self.responseStatus = ""
                    self.isAnswering = false
                    self.exchanges.append(Exchange(label: label, question: instruction, answer: final,
                                                   usedScreen: image != nil, time: Date()))
                    self.saveSession()
                }
            } catch {
                await MainActor.run {
                    guard !Task.isCancelled else { return }
                    self.responseError = error.localizedDescription
                    self.responseStatus = ""
                    self.isAnswering = false
                }
            }
        }
    }

    func cancelAnswer() {
        answerTask?.cancel()
        isAnswering = false
        responseStatus = ""
    }

    func clearResponse() {
        cancelAnswer()
        responseText = ""
        responseLabel = ""
        responseError = nil
        historyIndex = nil
    }

    func resetSession() {
        clearResponse()
        exchanges = []
        transcript = []
        partial = [:]
        insights = nil
        lastInsightsCount = 0
        detectedQuestion = nil
        answeredQuestion = nil
        utterance = [:]
        flash("Session cleared")
    }

    func showHistory(_ delta: Int) {
        guard !exchanges.isEmpty, !isAnswering else { return }
        let current = historyIndex ?? exchanges.count - 1
        let next = min(max(0, current + delta), exchanges.count - 1)
        historyIndex = next
        let e = exchanges[next]
        responseLabel = e.label
        responseText = e.answer
        usedScreen = e.usedScreen
        responseError = nil
    }

    func flash(_ message: String, seconds: Double = 3) {
        banner = message
        Task {
            try? await Task.sleep(for: .seconds(seconds))
            if banner == message { banner = nil }
        }
    }

    // MARK: Persistence

    static var sessionsDir: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Veil/Sessions", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func saveSession() {
        guard !transcript.isEmpty || !exchanges.isEmpty else { return }
        struct Saved: Codable { var id: UUID; var savedAt: Date; var repo: String?; var transcript: [TranscriptLine]; var exchanges: [Exchange] }
        let saved = Saved(id: sessionID, savedAt: Date(), repo: repo?.name, transcript: transcript, exchanges: exchanges)
        let url = Self.sessionsDir.appendingPathComponent("\(sessionID.uuidString).json")
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted]
        Task.detached { try? encoder.encode(saved).write(to: url) }
    }
}
