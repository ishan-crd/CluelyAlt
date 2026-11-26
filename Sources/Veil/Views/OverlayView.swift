import SwiftUI

struct OverlayView: View {
    @ObservedObject var model = AppModel.shared
    @ObservedObject var settings = Settings.shared

    private var showInsights: Bool { model.isListening || model.isStarting || !model.transcript.isEmpty || model.insights != nil }
    private var showResponse: Bool { !model.responseLabel.isEmpty || model.isAnswering || model.responseError != nil }

    var body: some View {
        VStack(spacing: 12) {
            CommandBar()
            if model.showInput { AskField().transition(.move(edge: .top).combined(with: .opacity)) }
            if let banner = model.banner {
                Text(banner)
                    .font(Theme.font(12.5, .medium))
                    .foregroundStyle(Theme.primary)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .glassCard(radius: 14)
                    .transition(.opacity)
            }
            HStack(alignment: .top, spacing: 12) {
                if showInsights || !showResponse {
                    InsightsPanel()
                        .frame(width: 430)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
                if showResponse {
                    ResponsePanel()
                        .frame(width: 520)
                        .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .top)))
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.top, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: showResponse)
        .animation(.spring(response: 0.32, dampingFraction: 0.86), value: showInsights)
        .animation(.spring(response: 0.3, dampingFraction: 0.9), value: model.showInput)
        .animation(.easeOut(duration: 0.2), value: model.banner)
        .environment(\.openURL, OpenURLAction { url in
            FileOpener.open(url, repoRoot: model.repo?.root) ? .handled : .systemAction
        })
    }
}

// MARK: - Command bar

struct CommandBar: View {
    @ObservedObject var model = AppModel.shared

    var body: some View {
        HStack(spacing: 14) {
            Button(action: model.toggleListening) {
                ZStack {
                    Circle().fill(model.isListening ? Color.white : Color.white.opacity(0.12))
                    if model.isStarting {
                        ProgressView().controlSize(.small).tint(.white)
                    } else {
                        Image(systemName: model.isListening ? "pause.fill" : "waveform")
                            .font(.system(size: model.isListening ? 13 : 14, weight: .bold))
                            .foregroundStyle(model.isListening ? Color.black : Color.white)
                    }
                }
                .frame(width: 32, height: 32)
            }
            .buttonStyle(.plain)
            .help(model.isListening ? "Stop listening (⌘⇧L)" : "Start listening (⌘⇧L)")

            if model.isListening {
                Waveform(level: model.level)
                Text(Self.format(model.elapsed))
                    .font(.system(size: 15, weight: .medium).monospacedDigit())
                    .foregroundStyle(Theme.primary)
            } else if !model.isStarting {
                Text("Listen")
                    .font(Theme.font(14, .medium))
                    .foregroundStyle(Theme.secondary)
            }

            Divider().frame(height: 18).overlay(Theme.hairline)

            Button { model.assistNow() } label: {
                HStack(spacing: 8) {
                    Text("Ask AI").font(Theme.font(14.5, .medium)).foregroundStyle(Theme.primary)
                    Shortcut(keys: ["⌘", "↵"])
                }
            }
            .buttonStyle(HoverButtonStyle())

            Button { WindowManager.shared.toggleOverlay() } label: {
                HStack(spacing: 8) {
                    Text("Show/Hide").font(Theme.font(14.5, .medium)).foregroundStyle(Theme.primary)
                    Shortcut(keys: ["⌘", "\\"])
                }
            }
            .buttonStyle(HoverButtonStyle())

            Menu {
                Button("Type a question…  ⌘⇧↵") { model.showInput = true; WindowManager.shared.focusInput() }
                Button("Brief me on my branch") { model.run(action: .branchBrief) }
                Button("Refresh live insights") { model.refreshInsights() }
                Divider()
                Button(model.clickThrough ? "Disable click-through" : "Enable click-through  ⌘⌥⇧T") { WindowManager.shared.toggleClickThrough() }
                Button("Clear session  ⌘⇧K") { model.resetSession() }
                Divider()
                Button("Settings…") { WindowManager.shared.showSettings() }
                Button("Quit Veil") { NSApp.terminate(nil) }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(Theme.secondary)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        .padding(.leading, 10)
        .padding(.trailing, 12)
        .padding(.vertical, 8)
        .glassCard(radius: 26)
        .fixedSize()
    }

    static func format(_ t: TimeInterval) -> String {
        let s = Int(t)
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60)
                         : String(format: "%02d:%02d", s / 60, s % 60)
    }
}

struct Waveform: View {
    let level: Float
    private let weights: [CGFloat] = [0.45, 0.8, 1.0, 0.7, 0.5]
    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<weights.count, id: \.self) { i in
                Capsule()
                    .fill(Theme.primary)
                    .frame(width: 2.5, height: 4 + CGFloat(level) * 16 * weights[i])
            }
        }
        .frame(height: 20)
        .animation(.easeOut(duration: 0.12), value: level)
    }
}

// MARK: - Ask field

struct AskField: View {
    @ObservedObject var model = AppModel.shared
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(Theme.accent)
            TextField("", text: $model.inputText, prompt: Text("Ask about your screen, conversation or code…").foregroundStyle(Theme.tertiary))
                .textFieldStyle(.plain)
                .font(Theme.font(15))
                .foregroundStyle(Theme.primary)
                .focused($focused)
                .onSubmit { model.ask(custom: model.inputText) }
                .onExitCommand { model.showInput = false }
            Shortcut(keys: ["↵"])
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .frame(width: 620)
        .glassCard(radius: 18)
        .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { focused = true } }
        .onReceive(NotificationCenter.default.publisher(for: .veilFocusInput)) { _ in focused = true }
    }
}

extension Notification.Name { static let veilFocusInput = Notification.Name("veilFocusInput") }

// MARK: - Insights

struct InsightsPanel: View {
    @ObservedObject var model = AppModel.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.primary)
                Text("Live insights").font(Theme.font(16, .semibold)).foregroundStyle(Theme.primary)
                if model.insightsLoading { ProgressView().controlSize(.mini).tint(.white).padding(.leading, 2) }
                Spacer()
                Button { model.showTranscript.toggle() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: model.showTranscript ? "sparkles.rectangle.stack" : "text.alignleft")
                        Text(model.showTranscript ? "Show insights" : "Show transcript")
                    }
                    .font(Theme.font(13, .medium)).foregroundStyle(Theme.secondary)
                }
                .buttonStyle(HoverButtonStyle(radius: 8, padding: EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)))
                IconButton(systemName: "square.on.square", help: "Copy") {
                    copy(model.showTranscript ? model.transcriptText(limit: 1_000_000) : insightsText())
                }
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)

            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.horizontal, 18)

            Group {
                if model.showTranscript { TranscriptList() } else { insightsBody }
            }
            .padding(.horizontal, 18).padding(.vertical, 14)
        }
        .glassCard()
    }

    @ViewBuilder private var insightsBody: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let ins = model.insights {
                VStack(alignment: .leading, spacing: 6) {
                    Text(ins.title).font(Theme.font(15.5, .semibold)).foregroundStyle(Theme.primary)
                    ForEach(ins.points, id: \.self) { p in
                        Text(p).font(Theme.font(14)).foregroundStyle(Theme.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.isListening ? "Listening…" : "Ready when you are")
                        .font(Theme.font(15.5, .semibold)).foregroundStyle(Theme.primary)
                    Text(model.isListening
                         ? (model.transcript.isEmpty ? "Insights appear here as the conversation develops." : lastLine)
                         : (model.repo.map { "Connected to \($0.name) · \($0.branch)" } ?? "Start listening, or press ⌘↵ to ask about your screen."))
                        .font(Theme.font(14)).foregroundStyle(Theme.secondary).lineLimit(3)
                }
            }

            VStack(alignment: .leading, spacing: 2) {
                Text("Actions").font(Theme.font(15, .semibold)).foregroundStyle(Theme.primary).padding(.bottom, 4)
                if let q = model.detectedQuestion {
                    ActionRow(icon: .emoji("💬"), label: "Answer: “\(q)”") { model.answer(question: q, auto: false) }
                }
                if let actions = model.insights?.actions, !actions.isEmpty {
                    ForEach(actions) { a in
                        ActionRow(icon: .emoji(a.icon), label: a.label) {
                            model.ask(label: a.label, instruction: a.prompt, wantsScreen: false)
                        }
                    }
                }
                ForEach(defaultActions, id: \.rawValue) { a in
                    ActionRow(icon: .symbol(a.icon), label: a.label) { model.run(action: a) }
                }
            }
        }
    }

    private var defaultActions: [Prompts.Action] {
        var list: [Prompts.Action] = [.assist]
        if model.repo != nil { list.append(.codeLookup) }
        if !model.transcript.isEmpty { list += [.followUps, .recap] }
        if model.repo != nil && model.transcript.isEmpty { list.append(.branchBrief) }
        if model.transcript.isEmpty { list.append(.screen) }
        let fromInsights = model.insights?.actions.count ?? 0
        return Array(list.prefix(max(2, 5 - fromInsights)))
    }

    private var lastLine: String {
        model.transcript.last.map { "\($0.speaker == .me ? "You" : "Them"): \($0.text)" } ?? ""
    }

    private func insightsText() -> String {
        guard let i = model.insights else { return "" }
        return ([i.title] + i.points.map { "• \($0)" }).joined(separator: "\n")
    }
}

struct ActionRow: View {
    enum Icon { case emoji(String), symbol(String) }
    let icon: Icon
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Group {
                    switch icon {
                    case .emoji(let e): Text(e).font(.system(size: 14))
                    case .symbol(let s): Image(systemName: s).font(.system(size: 13, weight: .medium)).foregroundStyle(Theme.accent)
                    }
                }
                .frame(width: 20)
                Text(label).font(Theme.font(14.5)).foregroundStyle(Theme.primary).lineLimit(1)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(HoverButtonStyle(radius: 10, padding: EdgeInsets(top: 7, leading: 8, bottom: 7, trailing: 8)))
        .padding(.horizontal, -8)
    }
}

struct TranscriptList: View {
    @ObservedObject var model = AppModel.shared

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if model.transcript.isEmpty && model.partial.isEmpty {
                        Text(model.isListening ? "Listening… speak or play audio." : "No transcript yet.")
                            .font(Theme.font(14)).foregroundStyle(Theme.tertiary)
                    }
                    ForEach(model.transcript) { line in row(line.speaker, line.text, partial: false) }
                    ForEach([Speaker.them, .me], id: \.self) { s in
                        if let p = model.partial[s], !p.isEmpty { row(s, p, partial: true) }
                    }
                    Color.clear.frame(height: 1).id("end")
                }
            }
            .frame(maxHeight: 380)
            .onChange(of: model.transcript.count) { proxy.scrollTo("end") }
            .onChange(of: model.partial) { proxy.scrollTo("end") }
            .onAppear { proxy.scrollTo("end") }
        }
    }

    private func row(_ s: Speaker, _ text: String, partial: Bool) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(s == .me ? "You" : "Them")
                .font(Theme.font(11.5, .semibold))
                .foregroundStyle(s == .me ? Theme.me : Theme.them)
                .frame(width: 38, alignment: .leading)
            Text(text).font(Theme.font(14)).foregroundStyle(partial ? Theme.secondary : Theme.primary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}

// MARK: - Response

struct ResponsePanel: View {
    @ObservedObject var model = AppModel.shared
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Text("AI response").font(Theme.font(16, .semibold)).foregroundStyle(Theme.accent)
                HStack(spacing: 6) {
                    Image(systemName: model.usedScreen ? "display" : "sparkles").font(.system(size: 11, weight: .semibold))
                    Text(model.responseLabel).lineLimit(1).truncationMode(.tail)
                }
                .font(Theme.font(13, .medium))
                .foregroundStyle(Theme.secondary)
                .padding(.horizontal, 10).padding(.vertical, 5)
                .background(Capsule().fill(Color.white.opacity(0.07)))
                .overlay(Capsule().strokeBorder(Theme.hairline))
                .frame(maxWidth: 260, alignment: .leading)
                Spacer(minLength: 0)
                if model.exchanges.count > 1 && !model.isAnswering {
                    IconButton(systemName: "chevron.left", help: "Previous answer", size: 12) { model.showHistory(-1) }
                    IconButton(systemName: "chevron.right", help: "Next answer", size: 12) { model.showHistory(1) }
                }
                IconButton(systemName: copied ? "checkmark" : "square.on.square", help: "Copy") {
                    copy(model.responseText); copied = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { copied = false }
                }
                IconButton(systemName: "xmark.circle", help: "Close") { model.clearResponse() }
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 10)

            Rectangle().fill(Theme.hairline).frame(height: 1).padding(.horizontal, 18)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    if model.usedScreen && model.isAnswering {
                        Label("Viewed screen", systemImage: "eye").font(Theme.font(11.5, .medium)).foregroundStyle(Theme.tertiary)
                    }
                    if let err = model.responseError {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.danger)
                            Text(err).font(Theme.font(13.5)).foregroundStyle(Theme.primary).textSelection(.enabled)
                        }
                    }
                    if !model.responseText.isEmpty { MarkdownView(text: model.responseText) }
                    if !model.responseStatus.isEmpty { ShimmerText(text: model.responseStatus + "…") }
                }
                .padding(.horizontal, 18).padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 460)
            .fixedSize(horizontal: false, vertical: true)

            FollowUpField()
        }
        .glassCard()
    }
}

struct FollowUpField: View {
    @ObservedObject var model = AppModel.shared
    @State private var text = ""
    var body: some View {
        HStack(spacing: 8) {
            TextField("", text: $text, prompt: Text("Ask a follow-up…").foregroundStyle(Theme.tertiary))
                .textFieldStyle(.plain).font(Theme.font(13.5)).foregroundStyle(Theme.primary)
                .onSubmit { let q = text; text = ""; model.ask(custom: q) }
            if model.isAnswering {
                IconButton(systemName: "stop.circle", help: "Stop", size: 14) { model.cancelAnswer() }
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.06)))
        .padding(.horizontal, 14).padding(.bottom, 14)
    }
}

func copy(_ s: String) {
    NSPasteboard.general.clearContents()
    NSPasteboard.general.setString(s, forType: .string)
}
