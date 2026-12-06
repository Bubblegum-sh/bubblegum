import Foundation

/// Runtime status of a session. Never persisted: restored sessions start as `.paused`.
public enum SessionStatus: String, Equatable, Sendable, CaseIterable {
    /// Saved session whose process is not running (e.g. after app relaunch).
    case paused
    /// Process launched, no hook event yet.
    case starting
    /// `UserPromptSubmit` hook.
    case working
    /// `Notification` hook (permission prompt or question).
    case waiting
    /// `Stop` hook.
    case idle
    /// The claude process exited while the app was running.
    case ended
    /// BUB-19: a terminal session's shell is at its prompt.
    case shell
    /// BUB-19: a terminal session's shell is running a command (not an agent).
    case running
    /// BUB-21: the session's folder is gone (deleted, moved, or on a drive that isn't connected),
    /// so nothing was started. The session and its conversation are kept.
    case folderMissing

    public var label: String {
        switch self {
        case .paused: return "Paused"
        case .starting: return "Starting…"
        case .working: return "Working"
        case .waiting: return "Needs you"
        case .idle: return "Your turn"
        case .ended: return "Ended"
        case .shell: return "Shell"
        case .running: return "Running"
        case .folderMissing: return "Folder not found"
        }
    }

    /// Whether a terminal process is expected to be alive in this status.
    public var isRunning: Bool {
        switch self {
        case .starting, .working, .waiting, .idle, .shell, .running: return true
        case .paused, .ended, .folderMissing: return false
        }
    }
}

public struct Session: Identifiable, Equatable, Codable, Sendable {
    public var id: UUID
    public var name: String
    public var directory: String
    /// The CLI this session runs (BUB-10). Sessions saved before providers existed are Claude.
    public var provider: ProviderID
    /// The provider's own conversation id (Claude/Gemini: chosen up front; Codex: reported by its
    /// SessionStart hook or found in its session files). Saved as "claudeSessionId" for older files.
    public var providerSessionId: String?
    /// When the current conversation was started fresh; lets a Codex session find its conversation
    /// file when no hook reported its id.
    public var launchedAt: Date?
    public var isArchived: Bool
    public var createdAt: Date
    public var lastActivity: Date
    public var unread: Bool
    /// Model and effort from the last answer (persisted so it shows after relaunch).
    public var modelInfo: ModelInfo?
    /// BUB-19: the agent last started inside a terminal session. Its conversation is the one
    /// `providerSessionId` and `modelInfo` describe (export, Session Info). nil until one has run.
    public var lastAgent: ProviderID?
    /// The session's group; nil means Ungrouped.
    public var groupId: UUID?
    /// Position inside its group (manual order). Ties keep the order of the sessions array.
    public var order: Int

    // Runtime only (excluded from CodingKeys).
    public var terminalTitle: String?
    public var lastMessage: String?
    public var status: SessionStatus = .paused
    /// Set when the launch failed because the provider's command is not on PATH.
    public var commandNotFound: Bool = false
    /// The running agent reports its status through the terminal (`AgentTerminalStatus`, Codex):
    /// its hooks then no longer change the status. Reset whenever a new agent process starts.
    public var statusFromTerminal: Bool = false
    /// BUB-19 (terminal sessions): the agent running in the shell right now.
    public var activeAgent: ProviderID?
    /// BUB-19: the agent that just exited back to the shell ("Claude exited · ~/code").
    public var exitedAgent: ProviderID?
    /// BUB-19: the command the shell is running ("swift test"), while `status` is `.running`.
    public var foregroundCommand: String?
    /// How the process ended, while `status` is `.ended`.
    public var exitCode: Int32?
    /// BUB-21: the folder disappeared while the session runs. It keeps running; the header warns.
    public var folderGone: Bool = false
    /// BUB-21: a one-off note shown above the terminal until dismissed ("started a new
    /// conversation here").
    public var notice: String?

    enum CodingKeys: String, CodingKey {
        // Files written before pinning was removed may still contain "isPinned"; it is ignored.
        case id, name, directory, isArchived, createdAt, lastActivity, unread, modelInfo, groupId, order, provider, launchedAt, lastAgent
        case providerSessionId = "claudeSessionId"
    }

    /// Only id, name and directory are required, so files from older or newer versions
    /// (missing or extra fields) still load instead of failing the whole sessions.json.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        directory = try c.decode(String.self, forKey: .directory)
        providerSessionId = try c.decodeIfPresent(String.self, forKey: .providerSessionId)
        // Missing (older files) or unknown (a newer version's provider) → Claude.
        provider = (try? c.decodeIfPresent(ProviderID.self, forKey: .provider)) ?? .claude
        launchedAt = try? c.decodeIfPresent(Date.self, forKey: .launchedAt)
        isArchived = try c.decodeIfPresent(Bool.self, forKey: .isArchived) ?? false
        createdAt = (try? c.decodeIfPresent(Date.self, forKey: .createdAt)) ?? Date()
        lastActivity = (try? c.decodeIfPresent(Date.self, forKey: .lastActivity)) ?? createdAt
        unread = try c.decodeIfPresent(Bool.self, forKey: .unread) ?? false
        modelInfo = try? c.decodeIfPresent(ModelInfo.self, forKey: .modelInfo)
        groupId = try? c.decodeIfPresent(UUID.self, forKey: .groupId)
        order = (try? c.decodeIfPresent(Int.self, forKey: .order)) ?? 0
        lastAgent = (try? c.decodeIfPresent(ProviderID.self, forKey: .lastAgent)).flatMap { $0.isAgent ? $0 : nil }
    }

    public init(
        id: UUID = UUID(),
        name: String,
        directory: String,
        provider: ProviderID = .claude,
        providerSessionId: String? = nil,
        isArchived: Bool = false,
        createdAt: Date = Date(),
        lastActivity: Date? = nil,
        unread: Bool = false,
        groupId: UUID? = nil,
        order: Int = 0,
        status: SessionStatus = .paused
    ) {
        self.id = id
        self.name = name
        self.directory = directory
        self.provider = provider
        self.providerSessionId = providerSessionId
        self.isArchived = isArchived
        self.createdAt = createdAt
        self.lastActivity = lastActivity ?? createdAt
        self.unread = unread
        self.groupId = groupId
        self.order = order
        self.status = status
    }

    /// Folder path with the home directory abbreviated to `~`.
    public var displayPath: String {
        Self.abbreviate(directory)
    }

    public static func abbreviate(_ path: String, home: String = NSHomeDirectory()) -> String {
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }

    // MARK: Terminal sessions (BUB-19)

    public var isTerminal: Bool { provider == .terminal }

    /// What runs in the session now: its agent, or in a terminal session the agent started in
    /// it, else `.terminal`. Row prefix, footer ring, header chip, alerts.
    public var currentProvider: ProviderID { isTerminal ? (activeAgent ?? .terminal) : provider }

    /// The agent whose conversation the session holds (export, Session Info): the session's
    /// provider, or the last agent run in a terminal session (nil before any has run).
    public var conversationProvider: ProviderID? { isTerminal ? lastAgent : provider }

    /// A terminal session's shell started an agent. A different agent than last time starts
    /// over: its model and conversation id are not the previous one's.
    public mutating func agentStarted(_ agent: ProviderID) {
        guard isTerminal, agent.isAgent, activeAgent != agent else { return }
        if lastAgent != agent {
            modelInfo = nil
            providerSessionId = nil
        }
        activeAgent = agent
        lastAgent = agent
        statusFromTerminal = false
        exitedAgent = nil
        foregroundCommand = nil
        terminalTitle = nil
        lastMessage = nil
        status = .starting
    }

    /// The agent in a terminal session exited: back to the shell's prompt.
    public mutating func agentExited() {
        guard isTerminal, let agent = activeAgent else { return }
        activeAgent = nil
        exitedAgent = agent
        statusFromTerminal = false
        foregroundCommand = nil
        terminalTitle = nil
        lastMessage = nil
        status = .shell
    }

    /// An agent session's CLI exited and its shell took over (BUB-19): from now on it is a terminal
    /// session whose last agent was that CLI (export and Session Info keep its conversation).
    public mutating func agentSessionBecameTerminal() {
        guard !isTerminal else { return }
        lastAgent = provider
        exitedAgent = provider
        provider = .terminal
        activeAgent = nil
        statusFromTerminal = false
        foregroundCommand = nil
        terminalTitle = nil
        lastMessage = nil
        commandNotFound = false
        status = .shell
    }

    /// BUB-21: the session now lives in `newDirectory` (Locate folder…). Returns false when its
    /// saved conversation can't follow it there: Gemini CLI keeps conversations per project folder,
    /// so it starts a new one. Claude Code and Codex find a conversation by its id from any folder.
    /// A Codex session whose conversation id never arrived starts fresh (its id must be looked up
    /// in the old folder before calling this).
    @discardableResult
    public mutating func relocate(to newDirectory: String) -> Bool {
        directory = newDirectory
        folderGone = false
        if status == .folderMissing { status = .paused }
        guard !isTerminal else { return true } // a fresh shell every time; nothing to continue
        switch provider {
        case .gemini:
            let had = providerSessionId != nil
            providerSessionId = nil
            launchedAt = nil
            return !had
        case .codex where providerSessionId == nil:
            launchedAt = nil
            return true
        default:
            return true
        }
    }

    /// A terminal session's subtitle while no agent runs in it.
    private var shellSubtitle: String {
        switch status {
        case .folderMissing: return "Folder not found · " + displayPath
        case .ended: return "Shell exited"
        case .paused: return "Paused · " + displayPath
        case .running: return foregroundCommand ?? "Running · " + displayPath
        default:
            if let a = exitedAgent { return "\(a.descriptor.displayName) exited · " + displayPath }
            return displayPath
        }
    }

    /// BUB-30: the state word a sidebar row shows after the provider ("Claude · Working").
    /// nil while no agent runs in a terminal session: that row shows just "Terminal".
    public var rowStatus: String? {
        if status == .folderMissing { return "Folder not found" }
        if isTerminal && activeAgent == nil { return nil }
        switch status {
        case .starting, .working, .running: return "Working"
        case .waiting: return "Needs your action"
        case .idle, .shell: return unread ? "Updated" : "Active"
        case .paused, .ended: return "Stopped"
        case .folderMissing: return "Folder not found"
        }
    }

    /// Detail line (Quick Switcher): the status message when Claude needs the user, otherwise the
    /// terminal title Claude sets, otherwise a status-based fallback.
    public var subtitle: String {
        if isTerminal && activeAgent == nil { return shellSubtitle }
        if status == .waiting, let m = lastMessage, !m.isEmpty { return m }
        if status == .ended { return commandNotFound ? "\(provider.descriptor.executable) not found" : "Session ended" }
        if status.isRunning, let t = Self.cleanTitle(terminalTitle, folder: (directory as NSString).lastPathComponent), !t.isEmpty { return t }
        switch status {
        case .paused: return "Paused · " + displayPath
        case .starting: return "Starting… · " + displayPath
        case .working: return "Working · " + displayPath
        case .waiting: return "Needs your answer"
        case .idle: return "Your turn · " + displayPath
        case .ended: return "Session ended"
        case .shell: return displayPath
        case .running: return "Running · " + displayPath
        case .folderMissing: return "Folder not found · " + displayPath
        }
    }

    /// Claude, Codex and Gemini prefix their terminal titles with spinner glyphs (e.g. "✳ Fix tests",
    /// "✦  Working…"). Strip them (and Gemini's padding).
    /// Also drops what Codex adds around its task name: "[ ! ] Action Required | Fix tests | api"
    /// → "Fix tests" (the folder is already on the row).
    public static func cleanTitle(_ title: String?, folder: String) -> String? {
        guard var t = cleanTitle(title) else { return nil }
        let actionRequired = "Action Required | "
        if t.hasPrefix(actionRequired) { t.removeFirst(actionRequired.count) }
        if !folder.isEmpty, t.hasSuffix(" | " + folder) { t.removeLast(folder.count + 3) }
        else if t == folder { return nil }
        let s = t.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }

    public static func cleanTitle(_ title: String?) -> String? {
        guard let title else { return nil }
        let trimmed = title.drop { ch in
            !(ch.isLetter || ch.isNumber)
        }
        let s = String(trimmed).trimmingCharacters(in: .whitespacesAndNewlines)
        return s.isEmpty ? nil : s
    }
}

// MARK: - Naming

public enum SessionNaming {
    /// Default name for a folder: its last path component.
    public static func defaultName(for directory: String) -> String {
        let name = URL(fileURLWithPath: directory).lastPathComponent
        return name.isEmpty ? directory : name
    }

    /// Returns `base`, or `base 2`, `base 3`, … so it does not clash with `existing`.
    public static func unique(_ base: String, existing: [String]) -> String {
        let taken = Set(existing)
        if !taken.contains(base) { return base }
        var n = 2
        while taken.contains("\(base) \(n)") { n += 1 }
        return "\(base) \(n)"
    }

    public static let quickSessionName = "Quick session"
    /// BUB-19: a Quick session started as a terminal.
    public static let quickTerminalName = "Quick terminal"

    /// Validates a rename. Returns the trimmed name, or nil when it must be rejected.
    public static func validatedRename(_ input: String) -> String? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

// MARK: - Relative time

public enum RelativeTime {
    /// "now", "1m", "12m", "3h", "3d", "1w".
    public static func short(from date: Date, now: Date = Date()) -> String {
        let s = max(0, Int(now.timeIntervalSince(date)))
        if s < 60 { return "now" }
        let m = s / 60
        if m < 60 { return "\(m)m" }
        let h = m / 60
        if h < 24 { return "\(h)h" }
        let d = h / 24
        if d < 7 { return "\(d)d" }
        return "\(d / 7)w"
    }
}
