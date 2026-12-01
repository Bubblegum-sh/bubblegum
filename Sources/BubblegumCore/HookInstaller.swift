import Foundation

/// Filesystem locations used by the app. Injectable so tests can use a temp folder.
public struct AppPaths: Sendable {
    public var supportDirectory: URL
    public var claudeDirectory: URL
    /// `$CODEX_HOME`, else ~/.codex.
    public var codexDirectory: URL
    /// `$GEMINI_CLI_HOME/.gemini`, else ~/.gemini.
    public var geminiDirectory: URL

    /// Where the app kept its data under its previous names, newest first: "Flamingo", then
    /// "Terminal Flamingo" (empty for dev paths).
    public var legacySupportDirectories: [URL]

    public init(supportDirectory: URL, claudeDirectory: URL, codexDirectory: URL? = nil, geminiDirectory: URL? = nil,
                legacySupportDirectories: [URL] = []) {
        self.supportDirectory = supportDirectory
        self.claudeDirectory = claudeDirectory
        // Tests that only pass Claude's folder get sibling folders, never the real ~/.codex or ~/.gemini.
        self.codexDirectory = codexDirectory ?? claudeDirectory.deletingLastPathComponent().appendingPathComponent("codex", isDirectory: true)
        self.geminiDirectory = geminiDirectory ?? claudeDirectory.deletingLastPathComponent().appendingPathComponent("gemini", isDirectory: true)
        self.legacySupportDirectories = legacySupportDirectories
    }

    /// The real locations. For development, `BUBBLEGUM_SUPPORT_DIR` overrides the app's own folder;
    /// Claude's folder then defaults to `<BUBBLEGUM_SUPPORT_DIR>/claude` (or `BUBBLEGUM_CLAUDE_DIR`) so a
    /// dev run can never write hooks into the real ~/.claude. Likewise `…/codex` and `…/gemini`.
    public static var standard: AppPaths {
        standard(environment: ProcessInfo.processInfo.environment)
    }

    public static func standard(environment env: [String: String], home: URL = FileManager.default.homeDirectoryForCurrentUser) -> AppPaths {
        let support = env["BUBBLEGUM_SUPPORT_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
        let claude = env["BUBBLEGUM_CLAUDE_DIR"].map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? support?.appendingPathComponent("claude", isDirectory: true)
        let codex = support?.appendingPathComponent("codex", isDirectory: true)
            ?? env["CODEX_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true) }
            ?? home.appendingPathComponent(".codex", isDirectory: true)
        let gemini = support?.appendingPathComponent("gemini", isDirectory: true)
            ?? env["GEMINI_CLI_HOME"].flatMap { $0.isEmpty ? nil : URL(fileURLWithPath: $0, isDirectory: true).appendingPathComponent(".gemini", isDirectory: true) }
            ?? home.appendingPathComponent(".gemini", isDirectory: true)
        return AppPaths(
            supportDirectory: support ?? home.appendingPathComponent("Library/Application Support/Bubblegum", isDirectory: true),
            claudeDirectory: claude ?? home.appendingPathComponent(".claude", isDirectory: true),
            codexDirectory: codex,
            geminiDirectory: gemini,
            legacySupportDirectories: support == nil
                ? ["Flamingo", "TerminalFlamingo"].map {
                    home.appendingPathComponent("Library/Application Support/\($0)", isDirectory: true)
                }
                : []
        )
    }

    public var sessionsFile: URL { supportDirectory.appendingPathComponent("sessions.json") }
    public var recentsFile: URL { supportDirectory.appendingPathComponent("recents.json") }
    public var hookScript: URL { supportDirectory.appendingPathComponent("hook.sh") }
    public var eventsDirectory: URL { supportDirectory.appendingPathComponent("events", isDirectory: true) }
    public var claudeSettings: URL { claudeDirectory.appendingPathComponent("settings.json") }
    public var claudeSettingsBackup: URL { claudeDirectory.appendingPathComponent("settings.json.bubblegum-backup") }
    /// Codex reads user hooks from `$CODEX_HOME/hooks.json`.
    public var codexHooks: URL { codexDirectory.appendingPathComponent("hooks.json") }
    public var geminiSettings: URL { geminiDirectory.appendingPathComponent("settings.json") }

    /// The file a provider's hook entries go into.
    public func hookSettingsFile(_ provider: ProviderID) -> URL {
        switch provider {
        case .claude: return claudeSettings
        case .codex: return codexHooks
        case .gemini: return geminiSettings
        // Never written: a terminal session has no hooks of its own (see `HookInstaller.events`).
        case .terminal: return supportDirectory.appendingPathComponent("terminal-hooks.json")
        }
    }
}

public enum HookInstallError: LocalizedError, Equatable {
    case invalidSettingsJSON(String)
    case settingsNotAnObject(String)
    case io(String)

    public var errorDescription: String? {
        switch self {
        case .invalidSettingsJSON(let path):
            return "\(path) is not valid JSON. Fix or move the file, then try again. It was not changed."
        case .settingsNotAnObject(let path):
            return "\(path) must contain a JSON object. It was not changed."
        case .io(let message):
            return message
        }
    }
}

/// Installs the hook script and merges hook entries into a provider's settings (spec section 6, BUB-10):
/// `~/.claude/settings.json`, `~/.codex/hooks.json` or `~/.gemini/settings.json`. All three use the
/// same shape: `{"hooks": {"<Event>": [{"hooks": [{"type": "command", "command": "…"}]}]}}`.
public struct HookInstaller: Sendable {
    /// Claude Code's events.
    public static let events = events(for: .claude)

    /// The events each provider reports start, working, needs-you and done through. Claude's
    /// `SessionEnd` tells a terminal session (BUB-19) that the agent started in it has exited.
    public static func events(for provider: ProviderID) -> [String] {
        switch provider {
        case .claude: return ["SessionStart", "UserPromptSubmit", "Notification", "Stop", "SessionEnd"]
        case .codex: return ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Stop"]
        case .gemini: return ["SessionStart", "BeforeAgent", "Notification", "AfterAgent"]
        case .terminal: return []
        }
    }

    /// Extra fields on our entry: Gemini CLI shows hooks by name.
    static func entryExtras(for provider: ProviderID) -> [String: Any] {
        provider == .gemini ? ["name": "bubblegum"] : [:]
    }
    /// Substring identifying our entries in settings.json.
    public static let marker = "Bubblegum/hook.sh"
    /// Markers of entries written under previous names ("Flamingo/hook.sh" also matches
    /// "TerminalFlamingo/hook.sh"); they are ours too and get replaced on install.
    public static let legacyMarkers = ["Flamingo/hook.sh"]

    /// The hook script. The events folder is written in (shell-quoted) from `AppPaths`, so it
    /// always matches the folder the app watches, including `BUBBLEGUM_SUPPORT_DIR` dev runs.
    public static func script(eventsDirectory: URL) -> String {
        """
        #!/bin/sh
        [ -n "$BUBBLEGUM_SESSION_ID" ] || exit 0
        DIR=\(LaunchCommand.shellQuote(eventsDirectory.path))
        mkdir -p "$DIR" || exit 0
        PAYLOAD=$(cat)
        [ -n "$PAYLOAD" ] || PAYLOAD=null
        TMP="$DIR/.$$.tmp"
        printf '{"bubblegum":"%s","payload":%s}\\n' "$BUBBLEGUM_SESSION_ID" "$PAYLOAD" > "$TMP" && mv "$TMP" "$DIR/$(date +%s)-$$.json"
        exit 0

        """
    }

    public var script: String { Self.script(eventsDirectory: paths.eventsDirectory) }

    public var paths: AppPaths
    public var provider: ProviderID

    public init(paths: AppPaths = .standard, provider: ProviderID = .claude) {
        self.paths = paths
        self.provider = provider
    }

    public var events: [String] { Self.events(for: provider) }
    public var settingsFile: URL { paths.hookSettingsFile(provider) }
    public var settingsBackup: URL { settingsFile.appendingPathExtension("bubblegum-backup") }
    var settingsDirectory: URL { settingsFile.deletingLastPathComponent() }

    /// The command string stored in settings.json. The path contains a space, so it is quoted.
    public var hookCommand: String { "\"\(paths.hookScript.path)\"" }

    // MARK: Status

    /// Installed = script exists and is executable AND every event contains our entry.
    public func isInstalled() -> Bool {
        let fm = FileManager.default
        guard fm.isExecutableFile(atPath: paths.hookScript.path),
              let data = try? Data(contentsOf: settingsFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return Self.containsAllEntries(obj, command: hookCommand, events: events)
    }

    /// True when settings.json still has entries for a hook script that is not this install's
    /// (e.g. the pre-rename `…/Flamingo/hook.sh`), so they need rewriting.
    public func hasStaleEntries() -> Bool {
        guard let data = try? Data(contentsOf: settingsFile),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = obj["hooks"] as? [String: Any] else { return false }
        let command = hookCommand
        return hooks.values.contains { value in
            (value as? [[String: Any]] ?? []).contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains { h in
                    Self.isOurs(h, command: command) && (h["command"] as? String) != command
                }
            }
        }
    }

    /// Installed means every event has an entry with exactly this install's command
    /// (an entry for an old script path does not count).
    static func containsAllEntries(_ settings: [String: Any], command: String, events: [String] = events) -> Bool {
        guard let hooks = settings["hooks"] as? [String: Any] else { return false }
        return events.allSatisfy { event in
            guard let groups = hooks[event] as? [[String: Any]] else { return false }
            return groups.contains { group in
                (group["hooks"] as? [[String: Any]] ?? []).contains { ($0["command"] as? String) == command }
            }
        }
    }

    /// Our entry: the command contains the marker or a legacy one (the pre-rename
    /// `Flamingo/hook.sh` or `TerminalFlamingo/hook.sh`), or is exactly this install's command.
    static func isOurs(_ hook: [String: Any], command: String? = nil) -> Bool {
        guard let c = hook["command"] as? String else { return false }
        return ([marker] + legacyMarkers).contains { c.contains($0) } || (command != nil && c == command)
    }

    // MARK: Install

    public func install() throws {
        try writeScript()
        try mergeSettings()
    }

    func writeScript() throws {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: paths.supportDirectory, withIntermediateDirectories: true)
            try fm.createDirectory(at: paths.eventsDirectory, withIntermediateDirectories: true)
            try Data(script.utf8).write(to: paths.hookScript, options: .atomic)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: paths.hookScript.path)
        } catch {
            throw HookInstallError.io("Could not write the hook script: \(error.localizedDescription)")
        }
    }

    /// Rewrites an installed hook script whose contents differ from this version's (e.g. one
    /// written before the events folder came from `AppPaths`). Does nothing when none is
    /// installed. Returns true when it rewrote the script.
    @discardableResult
    public func updateScriptIfOutdated() -> Bool {
        guard let current = try? Data(contentsOf: paths.hookScript), current != Data(script.utf8) else { return false }
        do { try writeScript(); return true } catch {
            NSLog("Bubblegum: could not update the hook script: \(error)")
            return false
        }
    }

    func mergeSettings() throws {
        let fm = FileManager.default
        let url = settingsFile
        var settings: [String: Any] = [:]
        let exists = fm.fileExists(atPath: url.path)

        if exists {
            let data: Data
            do { data = try Data(contentsOf: url) } catch {
                throw HookInstallError.io("Could not read \(url.path): \(error.localizedDescription)")
            }
            if !data.allSatisfy({ $0 == 0x20 || $0 == 0x0A || $0 == 0x0D || $0 == 0x09 }) {
                let parsed: Any
                do { parsed = try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) } catch {
                    throw HookInstallError.invalidSettingsJSON(url.path)
                }
                guard let obj = parsed as? [String: Any] else { throw HookInstallError.settingsNotAnObject(url.path) }
                settings = obj
            }
        }

        let merged = Self.merge(settings, command: hookCommand, events: events, extras: Self.entryExtras(for: provider))
        let out: Data
        do {
            out = try JSONSerialization.data(withJSONObject: merged, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
        } catch {
            throw HookInstallError.io("Could not encode settings: \(error.localizedDescription)")
        }

        do {
            try fm.createDirectory(at: settingsDirectory, withIntermediateDirectories: true)
            if exists {
                if fm.fileExists(atPath: settingsBackup.path) {
                    try fm.removeItem(at: settingsBackup)
                }
                try fm.copyItem(at: url, to: settingsBackup)
            }
            var data = out
            data.append(0x0A)
            try data.write(to: url, options: .atomic)
        } catch {
            throw HookInstallError.io("Could not write \(url.path): \(error.localizedDescription)")
        }
    }

    /// Pure merge: for each event drop previous entries of ours, keep everything else, append ours.
    public static func merge(_ settings: [String: Any], command: String, events: [String] = events,
                             extras: [String: Any] = [:]) -> [String: Any] {
        var settings = settings
        var hooks = settings["hooks"] as? [String: Any] ?? [:]
        for event in events {
            var groups = hooks[event] as? [[String: Any]] ?? []
            groups = groups.compactMap { group in
                guard let inner = group["hooks"] as? [[String: Any]] else { return group }
                let kept = inner.filter { !isOurs($0, command: command) }
                if kept.count == inner.count { return group }
                if kept.isEmpty { return nil }
                var g = group
                g["hooks"] = kept
                return g
            }
            let entry: [String: Any] = ["type": "command", "command": command].merging(extras) { a, _ in a }
            groups.append(["hooks": [entry]])
            hooks[event] = groups
        }
        settings["hooks"] = hooks
        return settings
    }
}
