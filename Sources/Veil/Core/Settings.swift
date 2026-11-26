import Foundation
import Security

enum ProviderKind: String, CaseIterable, Identifiable, Codable {
    case claudeCode = "claude-code"
    case anthropic = "anthropic"
    case openai = "openai"

    var id: String { rawValue }
    var label: String {
        switch self {
        case .claudeCode: return "Claude Code (subscription)"
        case .anthropic: return "Anthropic API / CLIProxy"
        case .openai: return "OpenAI-compatible"
        }
    }
}

/// Persisted user preferences. Plain values live in UserDefaults, secrets in the Keychain.
@MainActor
final class Settings: ObservableObject {
    static let shared = Settings()
    private let d = UserDefaults.standard

    @Published var provider: ProviderKind { didSet { d.set(provider.rawValue, forKey: "provider") } }
    @Published var anthropicBaseURL: String { didSet { d.set(anthropicBaseURL, forKey: "anthropicBaseURL") } }
    @Published var openaiBaseURL: String { didSet { d.set(openaiBaseURL, forKey: "openaiBaseURL") } }
    @Published var answerModel: String { didSet { d.set(answerModel, forKey: "answerModel") } }
    @Published var fastModel: String { didSet { d.set(fastModel, forKey: "fastModel") } }
    @Published var openaiAnswerModel: String { didSet { d.set(openaiAnswerModel, forKey: "openaiAnswerModel") } }
    @Published var openaiFastModel: String { didSet { d.set(openaiFastModel, forKey: "openaiFastModel") } }
    @Published var claudeCodeModel: String { didSet { d.set(claudeCodeModel, forKey: "claudeCodeModel") } }
    @Published var claudeBinary: String { didSet { d.set(claudeBinary, forKey: "claudeBinary") } }
    @Published var repoPath: String { didSet { d.set(repoPath, forKey: "repoPath") } }
    @Published var baseBranch: String { didSet { d.set(baseBranch, forKey: "baseBranch") } }
    @Published var userContext: String { didSet { d.set(userContext, forKey: "userContext") } }
    @Published var captureSystemAudio: Bool { didSet { d.set(captureSystemAudio, forKey: "captureSystemAudio") } }
    @Published var captureMic: Bool { didSet { d.set(captureMic, forKey: "captureMic") } }
    @Published var includeScreenshot: Bool { didSet { d.set(includeScreenshot, forKey: "includeScreenshot") } }
    @Published var liveInsights: Bool { didSet { d.set(liveInsights, forKey: "liveInsights") } }
    @Published var autoAnswerQuestions: Bool { didSet { d.set(autoAnswerQuestions, forKey: "autoAnswerQuestions") } }
    @Published var hideFromCapture: Bool { didSet { d.set(hideFromCapture, forKey: "hideFromCapture") } }
    @Published var panelOpacity: Double { didSet { d.set(panelOpacity, forKey: "panelOpacity") } }
    @Published var localeID: String { didSet { d.set(localeID, forKey: "localeID") } }

    @Published var anthropicKey: String { didSet { Keychain.set(anthropicKey, for: "anthropicKey") } }
    @Published var openaiKey: String { didSet { Keychain.set(openaiKey, for: "openaiKey") } }

    private init() {
        let d = UserDefaults.standard
        func s(_ k: String, _ def: String) -> String { d.string(forKey: k) ?? def }
        func b(_ k: String, _ def: Bool) -> Bool { d.object(forKey: k) == nil ? def : d.bool(forKey: k) }
        provider = ProviderKind(rawValue: s("provider", "claude-code")) ?? .claudeCode
        anthropicBaseURL = s("anthropicBaseURL", "https://api.anthropic.com")
        openaiBaseURL = s("openaiBaseURL", "http://localhost:8317/v1")
        answerModel = s("answerModel", "claude-sonnet-5-5")
        fastModel = s("fastModel", "claude-haiku-5-5")
        openaiAnswerModel = s("openaiAnswerModel", "claude-sonnet-5-5")
        openaiFastModel = s("openaiFastModel", "claude-haiku-5-5")
        claudeCodeModel = s("claudeCodeModel", "sonnet")
        claudeBinary = s("claudeBinary", Settings.detectClaudeBinary())
        repoPath = s("repoPath", "")
        baseBranch = s("baseBranch", "")
        userContext = s("userContext", "")
        captureSystemAudio = b("captureSystemAudio", true)
        captureMic = b("captureMic", true)
        includeScreenshot = b("includeScreenshot", true)
        liveInsights = b("liveInsights", true)
        autoAnswerQuestions = b("autoAnswerQuestions", false)
        hideFromCapture = b("hideFromCapture", true)
        panelOpacity = d.object(forKey: "panelOpacity") == nil ? 0.82 : d.double(forKey: "panelOpacity")
        localeID = s("localeID", Locale.current.identifier)
        anthropicKey = Keychain.get("anthropicKey") ?? ""
        openaiKey = Keychain.get("openaiKey") ?? ""
    }

    static func detectClaudeBinary() -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude",
                          "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) } ?? "claude"
    }
}

enum Keychain {
    private static let service = "app.veil.secrets"

    static func set(_ value: String, for key: String) {
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: service,
                                   kSecAttrAccount as String: key]
        SecItemDelete(base as CFDictionary)
        guard !value.isEmpty else { return }
        var add = base
        add[kSecValueData as String] = Data(value.utf8)
        SecItemAdd(add as CFDictionary, nil)
    }

    static func get(_ key: String) -> String? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: key,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: AnyObject?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }
}
