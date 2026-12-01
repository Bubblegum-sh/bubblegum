import Darwin
import Foundation

/// What a terminal session's shell is running (BUB-19), from the pty's foreground process group.
/// The fallback for agents without an exit hook, and the source of the Running status.
public enum ForegroundProcess {
    /// What the pty's foreground is.
    public enum State: Equatable, Sendable {
        /// The shell itself: it is at its prompt.
        case shell
        /// Another process group leads: a command or an agent.
        case command(pid_t)
    }

    /// Compares the pty's foreground process group with the shell's pid. nil when either is unknown.
    public static func state(ptyFD: Int32, shellPid: pid_t) -> State? {
        guard ptyFD >= 0, shellPid > 0 else { return nil }
        let group = tcgetpgrp(ptyFD)
        guard group > 0 else { return nil }
        return group == shellPid ? .shell : .command(group)
    }

    /// A running command, as shown in the sidebar.
    public struct Command: Equatable, Sendable {
        /// "swift test", "tail -f logs/app.log".
        public var text: String
        /// The agent it is, if any: `claude`, `node /opt/homebrew/bin/gemini`, `codex resume --last`.
        public var agent: ProviderID?

        public init(text: String, agent: ProviderID?) {
            self.text = text
            self.agent = agent
        }
    }

    /// Reads a process's arguments. nil when they can't be read (it has exited).
    public static func command(pid: pid_t) -> Command? {
        guard let argv = arguments(pid: pid), !argv.isEmpty else { return nil }
        return command(argv: argv)
    }

    public static func command(argv: [String]) -> Command {
        Command(text: displayText(argv), agent: agent(argv: argv))
    }

    /// The first word's file name and the rest: `/usr/bin/swift test` → "swift test". At most 80 characters.
    static func displayText(_ argv: [String]) -> String {
        guard let first = argv.first else { return "" }
        let words = [baseName(first)] + argv.dropFirst()
        let text = words.joined(separator: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        return text.count > 80 ? String(text.prefix(79)) + "…" : text
    }

    /// The agent a command line starts: its program, or the script an interpreter (node, bun…) runs.
    static func agent(argv: [String]) -> ProviderID? {
        guard let first = argv.first else { return nil }
        var words = [first]
        if interpreters.contains(baseName(first)), argv.count > 1 { words.append(argv[1]) }
        for word in words {
            var name = baseName(word)
            for ext in [".js", ".mjs", ".cjs"] where name.hasSuffix(ext) { name = String(name.dropLast(ext.count)) }
            if let id = ProviderID.agents.first(where: { $0.descriptor.executable == name }) { return id }
        }
        return nil
    }

    /// Programs that run an agent's script (npm installs of Claude Code, Codex and Gemini CLI).
    static let interpreters: Set<String> = ["node", "bun", "deno"]

    /// `-zsh` (a login shell's argv[0]) → "zsh"; `/opt/homebrew/bin/codex` → "codex".
    static func baseName(_ word: String) -> String {
        let name = (word as NSString).lastPathComponent
        return name.hasPrefix("-") ? String(name.dropFirst()) : name
    }

    /// `KERN_PROCARGS2`: argc, the executable path, padding, then argc NUL-terminated arguments.
    static func arguments(pid: pid_t) -> [String]? {
        var mib: [Int32] = [CTL_KERN, KERN_PROCARGS2, pid]
        var size = 0
        guard sysctl(&mib, 3, nil, &size, nil, 0) == 0, size > MemoryLayout<Int32>.size else { return nil }
        var buffer = [UInt8](repeating: 0, count: size)
        guard sysctl(&mib, 3, &buffer, &size, nil, 0) == 0 else { return nil }
        return parseProcArgs(Array(buffer.prefix(size)))
    }

    static func parseProcArgs(_ buffer: [UInt8]) -> [String]? {
        let intSize = MemoryLayout<Int32>.size
        guard buffer.count > intSize else { return nil }
        let argc = buffer.withUnsafeBytes { $0.loadUnaligned(as: Int32.self) }
        guard argc > 0 else { return nil }
        var i = intSize
        // Skip the executable path, then the NUL padding after it.
        while i < buffer.count && buffer[i] != 0 { i += 1 }
        while i < buffer.count && buffer[i] == 0 { i += 1 }
        var args: [String] = []
        while i < buffer.count && args.count < Int(argc) {
            let start = i
            while i < buffer.count && buffer[i] != 0 { i += 1 }
            args.append(String(decoding: buffer[start..<i], as: UTF8.self))
            i += 1
        }
        return args.isEmpty ? nil : args
    }
}
