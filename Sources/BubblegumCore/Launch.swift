import Foundation

/// How a session's CLI is started.
public enum LaunchMode: Equatable, Sendable {
    /// A new conversation. `sessionId` names it up front where the CLI allows it (Claude, Gemini).
    case new(sessionId: String?)
    /// Continue this conversation.
    case resume(id: String)
    /// Continue the most recent conversation in the folder (Codex when its id is unknown).
    case resumeLatest
}

/// Builds the command that starts a session's provider CLI (S-2, BUB-10).
public enum LaunchCommand {
    /// Exit code the launch script uses when the provider's command is not on PATH.
    public static let commandNotFoundExitCode: Int32 = 127

    /// Single-quotes a string for POSIX shells.
    public static func shellQuote(_ s: String) -> String {
        "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    /// A path dropped onto a terminal, typed in as it would be in Terminal.app: shell
    /// metacharacters get a backslash. A name with control characters (APFS allows `\r`,
    /// ESC, …) is written as `$'…'` with those characters spelled out, so none of them
    /// reaches the PTY: a raw `\r` would end the line and run the rest of the name.
    public static func dropPath(_ path: String) -> String {
        if path.unicodeScalars.contains(where: isControl) {
            var out = "$'"
            for s in path.unicodeScalars {
                switch s {
                case "\\": out += "\\\\"
                case "'": out += "\\'"
                case _ where s.value < 0x80 && isControl(s): out += String(format: "\\x%02x", s.value)
                case _ where isControl(s): out += String(format: "\\u%04x", s.value)
                default: out.unicodeScalars.append(s)
                }
            }
            return out + "'"
        }
        let special = Set(" \t\n\\'\"`$&|;<>()[]{}*?!#~=%^")
        var out = ""
        for ch in path {
            if special.contains(ch) { out.append("\\") }
            out.append(ch)
        }
        return out
    }

    /// C0 and C1 controls and DEL.
    private static func isControl(_ s: Unicode.Scalar) -> Bool {
        s.value < 0x20 || (0x7F...0x9F).contains(s.value)
    }

    /// Ids we pass on the command line: UUID-like tokens only, so nothing odd reaches the shell
    /// even quoted. Codex accepts a session name too, but we only ever store its UUID.
    static func isSafeId(_ id: String) -> Bool {
        !id.isEmpty && id.count <= 128 && id.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-" || $0 == "_") }
    }

    /// Keeps Codex's hooks in its own process (see `command(provider:mode:)`).
    public static let codexNoDaemon = "--no-daemon"

    /// The provider command line (without `exec`), e.g. `claude --resume 'abc'`, `codex resume --no-daemon --last`.
    public static func command(provider: ProviderID, mode: LaunchMode) -> String {
        let exe = provider.descriptor.executable
        switch (provider, mode) {
        case (.claude, .new(let id?)) where UUID(uuidString: id) != nil:
            return exe + " --session-id " + shellQuote(id)
        case (.claude, .resume(let id)) where isSafeId(id):
            return exe + " --resume " + shellQuote(id)
        case (.claude, .resumeLatest):
            return exe + " --continue"
        // Codex runs without its shared background server: hooks run in that server, with the
        // environment of whichever Codex started it, so `BUBBLEGUM_SESSION_ID` would name the
        // wrong session (or none).
        case (.codex, .resume(let id)) where isSafeId(id):
            return exe + " resume " + codexNoDaemon + " " + shellQuote(id)
        case (.codex, .resumeLatest):
            return exe + " resume " + codexNoDaemon + " --last"
        case (.codex, _):
            return exe + " " + codexNoDaemon
        case (.gemini, .new(let id?)) where isSafeId(id):
            return exe + " --session-id " + shellQuote(id)
        case (.gemini, .resume(let id)) where isSafeId(id):
            return exe + " --resume " + shellQuote(id)
        case (.gemini, .resumeLatest):
            return exe + " --resume latest"
        default:
            return exe
        }
    }

    /// Window title the launch script sets when the agent has exited, just before it becomes an
    /// interactive shell: the app turns the session into a terminal session (BUB-19).
    public static let agentExitedTitle = "bubblegum:agent-exited"

    /// The `-c` script run by the login + interactive shell: cd into the folder, explain and exit
    /// with `commandNotFoundExitCode` when the command is missing, otherwise run the CLI. When it
    /// exits (`/exit`, ⌃D), the script announces it with `agentExitedTitle` and replaces itself
    /// with an interactive login shell in the same folder (same pid), so the session carries on
    /// as a plain terminal. `set -m` gives the CLI its own process group, so the terminal's
    /// foreground tells it apart from the shell.
    public static func script(provider: ProviderID, directory: String, mode: LaunchMode, shell: String = "/bin/zsh") -> String {
        let d = provider.descriptor
        let notFound = "printf '\\r\\n\\033[1m\(d.executable) was not found in your PATH.\\033[0m\\r\\n"
            + "Install \(d.fullName) (\(d.installDocsURL.absoluteString)), or check that ~/.zshrc (or ~/.zprofile) adds it to PATH.\\r\\n'; "
            + "exit \(commandNotFoundExitCode)"
        let handOff = "printf '\\033]2;\(agentExitedTitle)\\007'; exec \(shellQuote(shell)) -l -i"
        return "cd \(shellQuote(directory)) && { command -v \(d.executable) >/dev/null 2>&1 || { \(notFound); }; "
            + "set -m 2>/dev/null; \(command(provider: provider, mode: mode)); \(handOff); }"
    }

    /// Claude launch: `resumeId` continues a saved conversation; otherwise `newSessionId` (a UUID)
    /// names the new one, so its transcript is `<session id>.jsonl` from the start.
    public static func script(directory: String, resumeId: String?, newSessionId: String? = nil) -> String {
        script(provider: .claude, directory: directory, mode: mode(resumeId: resumeId, newSessionId: newSessionId))
    }

    static func mode(resumeId: String?, newSessionId: String?) -> LaunchMode {
        if let resumeId, !resumeId.isEmpty { return .resume(id: resumeId) }
        return .new(sessionId: newSessionId)
    }

    /// Arguments for `$SHELL`: login + interactive, so ~/.zprofile and ~/.zshrc apply. A terminal
    /// session (BUB-19) is that shell itself, left at its prompt: no `-c`, no `exec`; the process
    /// starts in the session's folder.
    public static func arguments(provider: ProviderID, directory: String, mode: LaunchMode) -> [String] {
        guard provider.isAgent else { return ["-l", "-i"] }
        return ["-l", "-i", "-c", script(provider: provider, directory: directory, mode: mode, shell: shell())]
    }

    /// The user's shell, falling back to zsh.
    public static func shell(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        if let sh = environment["SHELL"], !sh.isEmpty, FileManager.default.isExecutableFile(atPath: sh) { return sh }
        if let pw = getpwuid(getuid()), let p = pw.pointee.pw_shell {
            let s = String(cString: p)
            if !s.isEmpty { return s }
        }
        return "/bin/zsh"
    }

    /// "zsh", "bash", "fish": the header chip and hints of a terminal session.
    public static func shellName(environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        let name = URL(fileURLWithPath: shell(environment: environment)).lastPathComponent
        return name.isEmpty ? "zsh" : name
    }

    /// Variables a running Claude Code (or Codex / Gemini CLI) sets for its own child processes.
    public static let inheritedSessionMarkers = [
        "CLAUDECODE", "CLAUDE_PID", "CLAUDE_CODE_ENTRYPOINT", "CLAUDE_CODE_EXECPATH",
        "CLAUDE_CODE_SESSION_ID", "CLAUDE_CODE_CHILD_SESSION", "CLAUDE_CODE_SESSION_ATTENDED",
        "CLAUDE_CODE_CHILD_NOTES_DIR", "CLAUDE_CODE_MESSAGING_SOCKET", "CLAUDE_CODE_MESSAGING_TOKEN",
        "CLAUDE_CODE_SSE_PORT", "BUBBLEGUM_SESSION_ID", "FLAMINGO_SESSION_ID",
        // Codex and Gemini equivalents, for an app launched from one of their terminals.
        "CODEX_THREAD_ID", "CODEX_SANDBOX", "CODEX_SANDBOX_NETWORK_DISABLED", "GEMINI_SESSION_ID", "GEMINI_CLI",
    ]

    /// Environment for the child: the app's environment plus terminal and session variables.
    public static func environment(sessionId: UUID, base: [String: String] = ProcessInfo.processInfo.environment) -> [String] {
        var env = base
        // Don't leak a parent claude session's markers into ours (e.g. when the app
        // was launched from a terminal running Claude Code).
        for key in inheritedSessionMarkers { env.removeValue(forKey: key) }
        env["TERM"] = "xterm-256color"
        env["COLORTERM"] = "truecolor"
        env["TERM_PROGRAM"] = "Bubblegum"
        env["BUBBLEGUM_SESSION_ID"] = sessionId.uuidString
        env["LANG"] = env["LANG"] ?? "en_US.UTF-8"
        return env.map { "\($0.key)=\($0.value)" }.sorted()
    }
}

/// sessions.json contents.
public struct PersistedState: Codable, Equatable {
    public var sessions: [Session]
    public var groups: [SessionGroup]
    public var selectedId: UUID?
    public var archivedOpen: Bool
    public var ungroupedOpen: Bool

    public init(sessions: [Session] = [], groups: [SessionGroup] = [], selectedId: UUID? = nil,
                archivedOpen: Bool = true, ungroupedOpen: Bool = true) {
        self.sessions = sessions
        self.groups = groups
        self.selectedId = selectedId
        self.archivedOpen = archivedOpen
        self.ungroupedOpen = ungroupedOpen
    }

    enum CodingKeys: String, CodingKey { case sessions, groups, selectedId, archivedOpen, ungroupedOpen }

    /// Sessions that can't be decoded are skipped (counted in `skippedSessions`) rather than
    /// failing the whole file; the top level only needs a `sessions` array.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        var list = try c.nestedUnkeyedContainer(forKey: .sessions)
        var sessions: [Session] = []
        var skipped = 0
        while !list.isAtEnd {
            if let s = try? list.decode(Session.self) {
                sessions.append(s)
            } else {
                skipped += 1
                _ = try? list.decode(Skip.self) // advance past the bad element
            }
        }
        // Groups are optional (files from before groups have none); a bad group is dropped.
        var groups: [SessionGroup] = []
        if var g = try? c.nestedUnkeyedContainer(forKey: .groups) {
            while !g.isAtEnd {
                if let group = try? g.decode(SessionGroup.self) { groups.append(group) } else { _ = try? g.decode(Skip.self) }
            }
        }
        self.groups = groups
        // A session whose group is gone goes back to Ungrouped, after the sessions already there.
        let known = Set(groups.map(\.id))
        var next = GroupOps.nextOrder(in: nil, sessions: sessions)
        for i in sessions.indices where sessions[i].groupId.map({ !known.contains($0) }) == true {
            sessions[i].groupId = nil
            sessions[i].order = next
            next += 1
        }
        self.sessions = sessions
        self.skippedSessions = skipped
        selectedId = try? c.decodeIfPresent(UUID.self, forKey: .selectedId)
        archivedOpen = (try? c.decodeIfPresent(Bool.self, forKey: .archivedOpen)) ?? true
        ungroupedOpen = (try? c.decodeIfPresent(Bool.self, forKey: .ungroupedOpen)) ?? true
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(sessions, forKey: .sessions)
        try c.encode(groups, forKey: .groups)
        try c.encodeIfPresent(selectedId, forKey: .selectedId)
        try c.encode(archivedOpen, forKey: .archivedOpen)
        try c.encode(ungroupedOpen, forKey: .ungroupedOpen)
    }

    /// Not persisted: how many sessions in the loaded file could not be read.
    public private(set) var skippedSessions = 0

    /// Accepts any JSON value, so the container moves on to the next element.
    private struct Skip: Decodable { init(from decoder: Decoder) {} }

    public static func == (a: PersistedState, b: PersistedState) -> Bool {
        a.sessions == b.sessions && a.groups == b.groups && a.selectedId == b.selectedId && a.archivedOpen == b.archivedOpen
            && a.ungroupedOpen == b.ungroupedOpen
    }

    /// Parses sessions.json. nil when the file is missing or unreadable; never touches the file.
    public static func load(from url: URL) -> PersistedState? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? decode(data)
    }

    static func decode(_ data: Data) throws -> PersistedState {
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try dec.decode(PersistedState.self, from: data)
    }

    public struct LoadResult {
        public var state: PersistedState?
        /// Where a copy of an unreadable (or partly unreadable) file was kept, if one was.
        public var backup: URL?
    }

    /// Loads sessions.json for the app. The next save overwrites the file, so when it can't be
    /// read (or some sessions can't), the original is kept as `sessions.json.unreadable-<date>`
    /// first instead of being lost.
    public static func loadForApp(from url: URL, now: Date = Date()) -> LoadResult {
        guard let data = try? Data(contentsOf: url) else { return LoadResult() }
        let state = try? decode(data)
        guard state == nil || state!.skippedSessions > 0 else { return LoadResult(state: state) }
        return LoadResult(state: state, backup: keepCopy(of: url, now: now))
    }

    static func keepCopy(of url: URL, now: Date) -> URL? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent(url.lastPathComponent + ".unreadable-" + f.string(from: now))
        do {
            try FileManager.default.copyItem(at: url, to: backup)
            return backup
        } catch {
            NSLog("Bubblegum: could not keep a copy of \(url.path): \(error)")
            return nil
        }
    }

    public func save(to url: URL) throws {
        let enc = JSONEncoder()
        enc.dateEncodingStrategy = .iso8601
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try enc.encode(self)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
