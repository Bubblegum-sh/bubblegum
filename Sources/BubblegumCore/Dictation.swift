import Foundation

// BUB-34: dictation. The UI-free rules: how dictated text goes into the PTY, where the
// prompt line is, which code words help the recogniser, and how the shortcut behaves.

/// How the dictation shortcut (⌥Space) works.
public enum DictationShortcutMode: String, CaseIterable, Sendable {
    /// Hold while speaking; release to insert. A quick tap keeps listening until the next press.
    case hold
    /// Press to start, press again to insert.
    case toggle
}

/// Where the words show while listening.
public enum DictationLiveText: String, CaseIterable, Sendable {
    /// A floating panel over the bottom of the terminal.
    case panel
    /// At the terminal cursor, in the prompt line (the panel when the cursor isn't on one).
    case cursor
}

/// What happens to the text once dictation stops.
public enum DictationAfter: String, CaseIterable, Sendable {
    /// Text goes into the prompt; the user reviews it and presses ⏎.
    case insert
    /// Text goes into the prompt and is submitted.
    case send
}

/// Bytes written to the PTY for dictated text.
public enum DictationInsert {
    static let pasteStart = "\u{1B}[200~"
    static let pasteEnd = "\u{1B}[201~"

    /// The text as a bracketed paste (`ESC[200~ … ESC[201~`), so the agent treats newlines
    /// as part of the prompt instead of submitting it. Control characters other than line
    /// breaks and tabs are dropped, which also keeps the text from ending the paste early.
    /// With `send`, a carriage return after the paste submits the prompt.
    public static func sequence(for text: String, send: Bool = false) -> String {
        let clean = sanitize(text)
        guard !clean.isEmpty else { return "" }
        return pasteStart + clean + pasteEnd + (send ? "\r" : "")
    }

    /// Line breaks become `\r` (what a terminal sends for a pasted newline); other C0/C1
    /// controls and DEL are removed.
    public static func sanitize(_ text: String) -> String {
        let unified = text.replacingOccurrences(of: "\r\n", with: "\n")
        var out = String.UnicodeScalarView()
        for s in unified.unicodeScalars {
            switch s.value {
            case 0x0A, 0x0D: out.append("\r")
            case 0x09: out.append(s)
            case 0x00...0x1F, 0x7F...0x9F: continue
            default: out.append(s)
            }
        }
        return String(out)
    }
}

/// Finds the agent's prompt line (where the cursor waits for input) in the terminal text.
public enum PromptLine {
    /// Characters agents and shells draw before the input: Claude Code `>`, Codex `›`,
    /// Gemini `>`, zsh/fish `❯ ➜ $ % #`.
    static let markers: Set<Character> = [">", "›", "❯", "➜", "→", "$", "%", "#", "λ"]
    /// Box drawing around an input box, skipped before looking for the marker.
    static let frame: Set<Character> = ["│", "┃", "║", "|", "╭", "╰", "▌", "▐"]

    /// Whether `line` (one terminal row) is a prompt line with the cursor after its marker.
    /// `cursorColumn` counts terminal cells from 0.
    public static func isPrompt(_ line: String, cursorColumn: Int) -> Bool {
        guard let markerColumn = markerColumn(in: line) else { return false }
        return cursorColumn > markerColumn
    }

    /// Cell column of the prompt marker, when the row starts (after spaces and frame
    /// characters) with one.
    public static func markerColumn(in line: String) -> Int? {
        var col = 0
        for ch in line {
            if ch == " " || ch == "\u{00A0}" || frame.contains(ch) {
                col += 1
                continue
            }
            return markers.contains(ch) ? col : nil
        }
        return nil
    }
}

extension PromptLine {
    static let ruleCharacters: Set<Character> = ["─", "━", "═", "╌", "┄", "╭", "╮", "╰", "╯", "└", "┘", "┌", "┐", "│", "┃", "-", " "]

    /// A horizontal rule an agent draws under its input box (`────`, `╰───╯`).
    public static func isRule(_ line: String) -> Bool {
        let body = line.trimmingCharacters(in: .whitespaces)
        guard body.count >= 8 else { return false }
        return body.allSatisfy { ruleCharacters.contains($0) } && body.contains(where: { $0 == "─" || $0 == "━" || $0 == "═" })
    }

    /// The agent's status line: the row right after the first rule below the cursor
    /// (Claude Code: `▸▸ auto mode on (shift+tab to cycle)`), when its last `freeCells` cells
    /// are blank. nil without a rule (a plain shell) or when text reaches its right end.
    public static func statusRow(below cursorRow: Int, rows: [String], cols: Int, freeCells: Int, maxDistance: Int = 8) -> Int? {
        let last = min(cursorRow + maxDistance, rows.count - 1)
        guard cursorRow + 1 <= last else { return nil }
        for r in (cursorRow + 1)...last where isRule(rows[r]) {
            let status = r + 1
            guard status < rows.count else { return nil }
            let used = DictationLayout.cells(String(rows[status].reversed().drop(while: { $0 == " " }).reversed()))
            return used <= cols - freeCells ? status : nil
        }
        return nil
    }
}

/// File and symbol names from a session folder, passed to the recogniser so terms like
/// `useEffect` come out right.
public enum CodeWords {
    /// Folders never worth reading: dependencies, build output, VCS data.
    static let skippedFolders: Set<String> = [
        ".git", ".hg", ".svn", ".build", "build", "dist", "out", "node_modules", "Pods", "Carthage",
        "DerivedData", ".next", ".nuxt", "target", "vendor", "venv", ".venv", "__pycache__", ".idea",
        ".vscode", "coverage", ".gradle", ".swiftpm", ".cache", "tmp"
    ]
    static let sourceExtensions: Set<String> = [
        "swift", "m", "mm", "h", "c", "cc", "cpp", "hpp", "rs", "go", "py", "rb", "js", "jsx", "ts", "tsx",
        "mjs", "cjs", "vue", "svelte", "kt", "kts", "java", "scala", "cs", "fs", "php", "ex", "exs", "dart",
        "lua", "zig", "sql", "sh"
    ]

    /// Up to `limit` names, most frequent first. Reads at most `maxFiles` source files of up
    /// to 256 KB each, `maxDepth` folders deep.
    public static func collect(in directory: String, limit: Int = 120, maxFiles: Int = 400, maxDepth: Int = 4) -> [String] {
        let root = URL(fileURLWithPath: directory, isDirectory: true)
        let fm = FileManager.default
        var counts: [String: Int] = [:]
        var filesRead = 0
        var queue: [(URL, Int)] = [(root, 0)]
        var visited = 0

        while !queue.isEmpty, visited < 5_000 {
            let (dir, depth) = queue.removeFirst()
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey, .fileSizeKey],
                                                          options: [.skipsHiddenFiles]) else { continue }
            for url in items.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                visited += 1
                let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .fileSizeKey])
                let name = url.lastPathComponent
                if values?.isDirectory == true {
                    if depth < maxDepth, !skippedFolders.contains(name) { queue.append((url, depth + 1)) }
                    continue
                }
                let ext = url.pathExtension.lowercased()
                guard sourceExtensions.contains(ext) else { continue }
                let stem = url.deletingPathExtension().lastPathComponent
                if isCodeLike(stem) { counts[stem, default: 0] += 3 }
                guard filesRead < maxFiles, (values?.fileSize ?? 0) <= 256 * 1024,
                      let text = try? String(contentsOf: url, encoding: .utf8) else { continue }
                filesRead += 1
                for word in identifiers(in: text) { counts[word, default: 0] += 1 }
            }
        }
        return rank(counts, limit: limit)
    }

    /// Declared names (types, functions, constants) in source text that look like code.
    public static func identifiers(in source: String) -> [String] {
        var out: [String] = []
        let keywords: Set<String> = [
            "func", "class", "struct", "enum", "protocol", "extension", "actor", "typealias", "interface", "type",
            "function", "const", "let", "var", "def", "fn", "trait", "impl", "module", "record", "object", "val"
        ]
        var previous = ""
        for token in tokens(source) {
            if keywords.contains(previous), isCodeLike(token) { out.append(token) }
            previous = token
        }
        return out
    }

    /// camelCase, PascalCase with an inner capital, snake_case or SCREAMING_CASE, 3–40 chars.
    /// Plain words ("model", "Session") are left to the recogniser.
    public static func isCodeLike(_ word: String) -> Bool {
        guard (3...40).contains(word.count), let first = word.first, first.isLetter || first == "_" else { return false }
        guard word.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" }) else { return false }
        let letters = word.filter(\.isLetter)
        guard letters.count >= 2 else { return false }
        if word.contains("_") { return word.trimmingCharacters(in: CharacterSet(charactersIn: "_")).contains("_") }
        let inner = word.dropFirst()
        return inner.contains(where: \.isUppercase) && inner.contains(where: \.isLowercase)
    }

    static func rank(_ counts: [String: Int], limit: Int) -> [String] {
        counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .prefix(limit)
            .map(\.key)
    }

    private static func tokens(_ s: String) -> [String] {
        var out: [String] = []
        var current = ""
        for ch in s {
            if ch.isLetter || ch.isNumber || ch == "_" {
                current.append(ch)
            } else if !current.isEmpty {
                out.append(current)
                current = ""
            }
        }
        if !current.isEmpty { out.append(current) }
        return out
    }
}

/// The text heard so far: finished phrases plus the still-changing tail.
public struct DictationTranscript: Equatable, Sendable {
    public private(set) var final: String = ""
    public private(set) var volatile: String = ""

    public init(final: String = "", volatile: String = "") {
        self.final = final
        self.volatile = volatile
    }

    /// A result from the recogniser. Volatile results replace the tail; a final one is
    /// appended to the finished text and clears the tail.
    public mutating func apply(_ text: String, isFinal: Bool) {
        if isFinal {
            final = Self.join(final, text)
            volatile = ""
        } else {
            volatile = text
        }
    }

    /// Everything heard, finished or not; what Insert writes.
    public var full: String { Self.join(final, volatile).trimmingCharacters(in: .whitespacesAndNewlines) }

    public var isEmpty: Bool { full.isEmpty }

    public var wordCount: Int { full.split(whereSeparator: \.isWhitespace).count }

    static func join(_ a: String, _ b: String) -> String {
        let b = b.trimmingCharacters(in: .whitespaces)
        if a.isEmpty { return b }
        if b.isEmpty { return a }
        return a.hasSuffix(" ") || a.hasSuffix("\n") ? a + b : a + " " + b
    }
}

/// What a press or release of the dictation shortcut does.
public enum DictationKeyAction: Equatable, Sendable {
    case start, insert, none
}

public enum DictationShortcut {
    /// In hold mode a release sooner than this after the press is a tap: dictation keeps
    /// listening until the next press, like toggle mode.
    public static let tapThreshold: TimeInterval = 0.35

    public static func onPress(mode: DictationShortcutMode, active: Bool) -> DictationKeyAction {
        active ? .insert : .start
    }

    /// `heldFor`: seconds since the press that started dictation (nil when the press didn't start it).
    public static func onRelease(mode: DictationShortcutMode, active: Bool, heldFor: TimeInterval?) -> DictationKeyAction {
        guard mode == .hold, active, let heldFor else { return .none }
        return heldFor < tapThreshold ? .none : .insert
    }
}

/// Lays dictated text out on the terminal grid: the first line starts at the cursor, the
/// rest at the prompt's input column, each within the space left of the mic pill.
public enum DictationLayout {
    public enum Kind: Equatable, Sendable { case final, volatile }

    public struct Run: Equatable, Sendable {
        public var text: String
        public var kind: Kind
        public init(_ text: String, _ kind: Kind) {
            self.text = text
            self.kind = kind
        }
    }

    /// Lines of runs. Wraps at spaces; a word longer than a line is broken. Widths are in
    /// terminal cells (wide CJK and emoji take two).
    public static func wrap(final: String, volatile: String, firstLineCells: Int, lineCells: Int) -> [[Run]] {
        var words: [(String, Kind)] = []
        for (text, kind) in [(final, Kind.final), (volatile, Kind.volatile)] {
            for w in text.split(whereSeparator: { $0 == " " || $0 == "\n" || $0 == "\t" }) { words.append((String(w), kind)) }
        }
        var lines: [[Run]] = [[]]
        var used = 0
        var capacity = max(firstLineCells, 1)
        let rest = max(lineCells, 1)

        func append(_ text: String, _ kind: Kind) {
            if let last = lines[lines.count - 1].last, last.kind == kind {
                lines[lines.count - 1][lines[lines.count - 1].count - 1].text += text
            } else {
                lines[lines.count - 1].append(Run(text, kind))
            }
            used += cells(text)
        }
        func newLine() {
            lines.append([])
            used = 0
            capacity = rest
        }

        for (word, kind) in words {
            let width = cells(word)
            let space = used > 0 ? 1 : 0
            if used + space + width <= capacity {
                if space == 1 { append(" ", kind) }
                append(word, kind)
                continue
            }
            if width <= rest {
                // Starts the next line (a first line too short for it is left as is).
                if used > 0 || capacity < rest { newLine() }
                append(word, kind)
                continue
            }
            // Longer than a whole line: break it.
            if used > 0 {
                if used + 1 < capacity { append(" ", kind) } else { newLine() }
            }
            var chunk = ""
            for ch in word {
                if used + cells(String(chunk)) + cells(String(ch)) > capacity {
                    if !chunk.isEmpty { append(chunk, kind) }
                    chunk = ""
                    newLine()
                }
                chunk.append(ch)
            }
            if !chunk.isEmpty { append(chunk, kind) }
        }
        return lines
    }

    /// Terminal cells taken by `text`.
    public static func cells(_ text: String) -> Int {
        text.reduce(0) { $0 + cellWidth($1) }
    }

    static func cellWidth(_ ch: Character) -> Int {
        guard let s = ch.unicodeScalars.first else { return 0 }
        if s.properties.isEmojiPresentation { return 2 }
        switch s.value {
        case 0x1100...0x115F, 0x2E80...0x303E, 0x3041...0x33FF, 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xA000...0xA4CF,
             0xAC00...0xD7A3, 0xF900...0xFAFF, 0xFE30...0xFE4F, 0xFF00...0xFF60, 0xFFE0...0xFFE6, 0x20000...0x3FFFD:
            return 2
        default:
            return 1
        }
    }
}
