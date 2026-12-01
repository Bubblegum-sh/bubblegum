import Foundation

/// What a session runs (BUB-10): a coding-agent CLI, or a plain shell (BUB-19). Persisted with each
/// session; never changes for it.
public enum ProviderID: String, Codable, CaseIterable, Sendable, Identifiable {
    case claude, codex, gemini
    /// BUB-19: the user's shell in a folder, no agent. Never detected, has no hooks of its own;
    /// an agent started inside it reports through that agent's hooks.
    case terminal

    /// The coding agents, in registry order: detection, hooks, Settings and the footer use these.
    public static let agents: [ProviderID] = [.claude, .codex, .gemini]

    public var isAgent: Bool { self != .terminal }

    public var id: String { rawValue }
    public var descriptor: ProviderDescriptor { ProviderRegistry.descriptor(self) }
}

/// Static facts about a provider. Adding a provider = a new `ProviderID` case and a descriptor here,
/// plus its launch arguments in `LaunchCommand` and its hook events in `HookTarget`.
public struct ProviderDescriptor: Equatable, Sendable {
    public let id: ProviderID
    /// "Claude", "Codex", "Gemini", "Terminal": session row prefix, footer text, Session Info.
    public let displayName: String
    /// "Claude Code", "Codex CLI", "Gemini CLI": install guide link, alerts.
    public let fullName: String
    /// Command looked up in the user's zsh environment.
    public let executable: String
    /// Mono text tag: "cl", "cx", "gm", "sh".
    public let shortTag: String
    public let installDocsURL: URL
    /// Shown and copied when the provider is installed but not signed in.
    public let signInCommand: String
}

public enum ProviderRegistry {
    /// The agents' descriptors (Terminal is not a detectable provider).
    public static let all: [ProviderDescriptor] = ProviderID.agents.map(descriptor)

    public static func descriptor(_ id: ProviderID) -> ProviderDescriptor {
        switch id {
        case .claude:
            return ProviderDescriptor(id: id, displayName: "Claude", fullName: "Claude Code", executable: "claude", shortTag: "cl",
                                      installDocsURL: URL(string: "https://docs.claude.com/en/docs/claude-code/setup")!,
                                      signInCommand: "claude")
        case .codex:
            return ProviderDescriptor(id: id, displayName: "Codex", fullName: "Codex CLI", executable: "codex", shortTag: "cx",
                                      installDocsURL: URL(string: "https://github.com/openai/codex")!,
                                      signInCommand: "codex")
        case .gemini:
            return ProviderDescriptor(id: id, displayName: "Gemini", fullName: "Gemini CLI", executable: "gemini", shortTag: "gm",
                                      installDocsURL: URL(string: "https://www.geminicli.com/docs/get-started/installation")!,
                                      signInCommand: "gemini")
        case .terminal:
            // `executable` is never looked up: the session runs the user's login shell.
            return ProviderDescriptor(id: id, displayName: "Terminal", fullName: "Terminal", executable: "sh", shortTag: "sh",
                                      installDocsURL: URL(string: "https://support.apple.com/guide/terminal/welcome/mac")!,
                                      signInCommand: "")
        }
    }
}

public enum ProviderState: String, Equatable, Sendable {
    /// Installed and signed in. Only Ready counts as connected.
    case ready
    /// Installed, but the sign-in check found no credentials.
    case notSignedIn
    case notInstalled
}

public struct ProviderStatus: Equatable, Sendable, Identifiable {
    public var id: ProviderID
    public var path: String?
    public var version: String?
    public var state: ProviderState

    public init(id: ProviderID, path: String? = nil, version: String? = nil, state: ProviderState) {
        self.id = id
        self.path = path
        self.version = version
        self.state = state
    }

    public var isInstalled: Bool { state != .notInstalled }
    public var isReady: Bool { state == .ready }
}

/// Pure rules shared by the sidebar, Settings and the New session sheet.
public enum ProviderRules {
    /// Ready providers, in registry order.
    public static func ready(_ statuses: [ProviderStatus]) -> [ProviderID] {
        ProviderID.agents.filter { id in statuses.contains { $0.id == id && $0.isReady } }
    }

    /// The provider new sessions use. The stored default while it is Ready; otherwise the first
    /// Ready provider (`fellBack`). With no detection yet, or nothing Ready, the stored default.
    public static func effectiveDefault(stored: ProviderID, statuses: [ProviderStatus]?) -> (provider: ProviderID, fellBack: Bool) {
        guard let statuses else { return (stored, false) }
        let ready = ready(statuses)
        if ready.contains(stored) || ready.isEmpty { return (stored, false) }
        return (ready[0], true)
    }

    /// Session rows start their subtitle with the provider name only when more than one provider
    /// is Ready, or the list holds sessions from more than one provider.
    public static func showsPrefix(statuses: [ProviderStatus]?, sessions: [Session]) -> Bool {
        ready(statuses ?? []).count > 1 || Set(sessions.map(\.provider)).count > 1
    }
}
