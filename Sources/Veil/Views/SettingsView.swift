import SwiftUI

struct SettingsView: View {
    var body: some View {
        TabView {
            AISettings().tabItem { Label("AI", systemImage: "sparkles") }
            ProjectSettings().tabItem { Label("Project", systemImage: "chevron.left.forwardslash.chevron.right") }
            AudioSettings().tabItem { Label("Listening", systemImage: "waveform") }
            AppearanceSettings().tabItem { Label("Privacy", systemImage: "eye.slash") }
            ShortcutSettings().tabItem { Label("Shortcuts", systemImage: "command") }
        }
        .padding(.top, 8)
        .frame(width: 640, height: 560)
    }
}

private struct AISettings: View {
    @ObservedObject var s = Settings.shared
    @State private var testResult: String?
    @State private var testing = false

    var body: some View {
        Form {
            Picker("Provider", selection: $s.provider) {
                ForEach(ProviderKind.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.radioGroup)

            switch s.provider {
            case .claudeCode:
                Section {
                    TextField("claude binary", text: $s.claudeBinary)
                    Picker("Model", selection: $s.claudeCodeModel) {
                        Text("Sonnet 5.5 (fast, recommended)").tag("sonnet")
                        Text("Opus 5.5 (deepest, slower)").tag("opus")
                        Text("Haiku 5.5 (fastest)").tag("haiku")
                    }
                } footer: {
                    Text("Runs your local Claude Code in read-only mode inside your repo, billed to your Claude subscription. Claude can search and read code and git history itself. Live insights always use Haiku 5.5.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .anthropic:
                Section {
                    TextField("Base URL", text: $s.anthropicBaseURL)
                    SecureField("API key", text: $s.anthropicKey)
                    TextField("Answer model", text: $s.answerModel)
                    TextField("Fast model (insights)", text: $s.fastModel)
                } footer: {
                    Text("Use https://api.anthropic.com with an API key, or point at CLIProxyAPI (e.g. http://localhost:8317) to use your Claude subscription. Tool use + prompt caching are enabled — this is the fastest option.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .openai:
                Section {
                    TextField("Base URL (…/v1)", text: $s.openaiBaseURL)
                    SecureField("API key", text: $s.openaiKey)
                    TextField("Answer model", text: $s.openaiAnswerModel)
                    TextField("Fast model (insights)", text: $s.openaiFastModel)
                } footer: {
                    Text("Any OpenAI-compatible endpoint: OpenAI, OpenRouter, CLIProxyAPI (http://localhost:8317/v1), LM Studio, Ollama.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }

            Section("About you") {
                TextEditor(text: $s.userContext)
                    .font(.system(size: 12))
                    .frame(height: 70)
                Text("Optional: your role, company, product, who you usually meet with. Added to every prompt.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            HStack {
                Button(testing ? "Testing…" : "Test connection") { test() }.disabled(testing)
                if let testResult { Text(testResult).font(.caption).foregroundStyle(.secondary).lineLimit(2) }
            }
        }
        .formStyle(.grouped)
    }

    private func test() {
        testing = true; testResult = nil
        let client = AppModel.shared.client
        Task {
            let start = Date()
            do {
                let r = try await client.complete(LLMRequest(system: "Reply with exactly: ok",
                                                             turns: [ChatTurn(role: .user, text: "ping")], fast: true, maxTokens: 10))
                testResult = "✓ \(r.trimmingCharacters(in: .whitespacesAndNewlines).prefix(30)) — \(String(format: "%.1fs", Date().timeIntervalSince(start)))"
            } catch {
                testResult = "✗ \(error.localizedDescription)"
            }
            testing = false
        }
    }
}

private struct ProjectSettings: View {
    @ObservedObject var s = Settings.shared
    @ObservedObject var model = AppModel.shared
    @State private var showBrief = false

    var body: some View {
        Form {
            Section {
                HStack {
                    TextField("Repository folder", text: $s.repoPath)
                    Button("Choose…") { choose() }
                }
                TextField("Base branch (auto-detected if empty)", text: $s.baseBranch)
                HStack {
                    Button(model.repoLoading ? "Indexing…" : "Reload repository") { Task { await model.loadRepo() } }
                        .disabled(model.repoLoading)
                    if let r = model.repo {
                        Text("✓ \(r.name) · \(r.branch) → \(r.base)").font(.caption).foregroundStyle(.secondary)
                    }
                }
            } header: { Text("Codebase") } footer: {
                Text("Veil reads this repo (read-only) so it can answer “where is the code for X?” and “what did this PR change?”. Its branch overview is attached to every question, and file names / symbols are fed to speech recognition so technical terms are transcribed correctly.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            if let brief = model.repoBrief {
                Section("Branch overview sent to the AI") {
                    DisclosureGroup("Show", isExpanded: $showBrief) {
                        ScrollView {
                            Text(brief).font(.system(size: 11, design: .monospaced)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }.frame(height: 220)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            s.repoPath = url.path
            Task { await model.loadRepo() }
        }
    }
}

private struct AudioSettings: View {
    @ObservedObject var s = Settings.shared
    var body: some View {
        Form {
            Section {
                Toggle("Transcribe other participants (system audio)", isOn: $s.captureSystemAudio)
                Toggle("Transcribe me (microphone)", isOn: $s.captureMic)
                TextField("Language (locale id)", text: $s.localeID)
            } footer: {
                Text("Transcription runs fully on-device with Apple's SpeechAnalyzer — no audio leaves your Mac. The first start downloads the language model.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section {
                Toggle("Live insights (rolling summary + suggested actions)", isOn: $s.liveInsights)
                Toggle("Auto-answer when someone asks me a question", isOn: $s.autoAnswerQuestions)
                Toggle("Attach a screenshot to ⌘↵ requests", isOn: $s.includeScreenshot)
            } footer: {
                Text("When someone stops talking (~0.8s of silence) Veil finalizes the sentence and checks locally whether it was a question for you. ⌘↵ always grabs the latest question, even mid-sentence.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}

private struct AppearanceSettings: View {
    @ObservedObject var s = Settings.shared
    var body: some View {
        Form {
            Section {
                Toggle("Hide Veil from screen sharing & recordings", isOn: $s.hideFromCapture)
                    .onChange(of: s.hideFromCapture) { WindowManager.shared.applyPrivacy() }
            } footer: {
                Text("Veil's windows are excluded from screen capture (Zoom, Meet, Teams, QuickTime, screenshots). Veil also has no Dock icon and never appears in the app switcher.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Section("Look") {
                Slider(value: $s.panelOpacity, in: 0...1) { Text("Panel darkness") }
            }
        }
        .formStyle(.grouped)
    }
}

private struct ShortcutSettings: View {
    var body: some View {
        Form {
            Section("Global shortcuts") {
                ForEach(Shortcuts.all, id: \.title) { b in
                    HStack {
                        Text(b.title)
                        Spacer()
                        Text(b.display).font(.system(size: 12, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
