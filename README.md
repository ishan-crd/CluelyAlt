# Veil

An invisible, native macOS meeting copilot. Veil listens to your calls, transcribes them on-device, keeps live notes, and answers questions from your screen, the conversation and **your codebase**. It's built for engineers who ship with AI agents and need to explain the code to their founder or team on the spot.

The overlay is excluded from screen sharing and recordings, so other people on the call can't see it.

- **Native and light.** Swift, SwiftUI and AppKit with Liquid Glass. There's no Electron, Python or bundled models. Speech recognition runs on Apple's on-device SpeechAnalyzer, the same engine as system dictation.
- **Hidden from capture.** The overlay uses `NSWindow.sharingType = .none` and is verified against ScreenCaptureKit and `screencapture`. Veil has no Dock icon and never appears in ⌘-Tab.
- **Understands your code.** Point Veil at a repo and it builds a branch brief (commits, changed files, uncommitted work). The AI gets read-only tools to search code, read files and inspect diffs and history. Answers cite `file:line`, and clicking a citation opens it in Cursor or VS Code.
- **Uses your Claude subscription.** Run through your local Claude Code (`claude -p`), through CLIProxyAPI, through the Anthropic API, or through any OpenAI-compatible endpoint.

## Features

| | |
|---|---|
| **Live transcript** | System audio is labelled "Them" and your mic is labelled "You". The mic's echo of speaker audio is filtered out. File names and symbols from your repo are fed to the recognizer so technical terms come out right. |
| **Live insights** | A rolling topic and summary, plus 3–4 actions generated from the conversation (e.g. *Find where X is implemented*). |
| **Ask AI ⌘↵** | Answers the latest question asked of you using the transcript, a screenshot and your repo. The first line is bold and safe to say out loud, followed by supporting bullets with `file:line` citations. |
| **One-click actions** | What should I say? · Where is this in the code? · Brief me on my branch · Follow-up questions · Recap · Explain my screen |
| **Question detection** | When someone stops talking for about 0.8 s, Veil finalizes the sentence and checks it locally for a question, with no AI round-trip. If it is one, Veil answers automatically (you can turn this off). |
| **Follow-ups and history** | Ask follow-ups inline and step back through earlier answers. |
| **Sessions** | Each call's transcript and Q&A are saved as JSON in `~/Library/Application Support/Veil/Sessions`. |
| **Automation** | `veil://ask?q=…`, `veil://action/branchBrief`, `veil://listen`, `veil://toggle`. These work from Raycast and Shortcuts. |

## Shortcuts

| | |
|---|---|
| ⌘ ↵ | Catch the latest question (even mid-sentence) and answer it |
| ⌘ \\ | Show / hide |
| ⌘ ⇧ ↵ | Type a question |
| ⌘ ⇧ L | Start / stop listening |
| ⌘ ⌥ ⇧ E | Where is this in the code? |
| ⌘ ⇧ K | Clear session |
| ⌘ ⌥ ⇧ T | Click-through mode |
| ⌃ ⌘ ← ↑ → ↓ | Move the overlay |
| ⌘ ⌥ ⇧ [ / ] | Previous / next answer |

While Veil is hidden, only ⌘\\ and ⌘⇧L stay registered, so other apps get their shortcuts back.

## Build and install

Requires macOS 26 and Xcode 26 or newer.

```sh
./scripts/build.sh --install     # builds, signs, installs to ~/Applications/Veil.app and launches
```

On first use macOS asks for these permissions:

- **Microphone**, for your side of the conversation.
- **Screen & System Audio Recording**, for other participants' audio and screenshots. Enable Veil under System Settings → Privacy & Security.
- **Access data from other apps**, which appears once when Veil runs Claude Code.

## AI setup

Open Settings from the ••• menu or the menu-bar icon.

**Claude Code (default).** This needs no setup if `claude` is installed and logged in. Veil runs it headless and read-only inside your repo (it can read, grep, glob and run `git log/diff/show`). Usage counts against your Claude subscription. Answers use Claude Sonnet 5.5 by default (Opus 5.5 and Haiku 5.5 are also selectable), and Live Insights use Haiku 5.5. A typical code question returns its first words in about 2 s.

**CLIProxyAPI (subscription as an API).** Run [CLIProxyAPI](https://github.com/router-for-me/CLIProxyAPI) and log in with your Claude account. Then choose one of:
- *Anthropic API / CLIProxy*, with base URL `http://localhost:8317` and the API key from your proxy config.
- *OpenAI-compatible*, with base URL `http://localhost:8317/v1`.

This path uses Veil's own tool loop and prompt caching, which makes it the fastest option.

**Anthropic API.** Use base URL `https://api.anthropic.com` and your API key.

Under **Project**, choose the repo you're working on. The base branch is auto-detected. You can preview the exact branch overview the AI receives.

## Layout

```
Sources/Veil
├── App/        entry point, hotkey wiring, URL scheme
├── Overlay/    invisible NSPanel, window/menu-bar management, file opener
├── Views/      glass theme, command bar, insights, response, markdown, settings
├── Audio/      SpeechAnalyzer transcriber, mic + ScreenCaptureKit audio, screenshots
├── AI/         prompts, Anthropic / OpenAI-compatible / Claude Code streaming clients
├── Code/       git-backed repo context and read-only code tools
├── Core/       app model (session, insights, answers), settings + keychain
└── Support/    Carbon hotkeys, permissions, logging
```

Logs are written to `~/Library/Logs/Veil.log`.
