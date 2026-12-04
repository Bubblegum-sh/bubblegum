import Foundation
import Testing
@testable import BubblegumCore

@Suite struct DictationInsertTests {
    @Test func wrapsTextInBracketedPaste() {
        #expect(DictationInsert.sequence(for: "fix the tests") == "\u{1B}[200~fix the tests\u{1B}[201~")
    }

    @Test func neverSubmitsOnItsOwn() {
        let seq = DictationInsert.sequence(for: "first line\nsecond line\r\nthird")
        #expect(seq == "\u{1B}[200~first line\rsecond line\rthird\u{1B}[201~")
        #expect(!seq.hasSuffix("\r"))
    }

    @Test func sendAddsReturnAfterThePaste() {
        #expect(DictationInsert.sequence(for: "go", send: true) == "\u{1B}[200~go\u{1B}[201~\r")
    }

    @Test func dropsControlCharactersSoTheTextCannotEndThePaste() {
        let seq = DictationInsert.sequence(for: "a\u{1B}[201~b\u{07}c\u{7F}")
        #expect(seq == "\u{1B}[200~a[201~bc\u{1B}[201~")
    }

    @Test func emptyTextWritesNothing() {
        #expect(DictationInsert.sequence(for: "", send: true) == "")
        #expect(DictationInsert.sequence(for: "\u{1B}", send: true) == "")
    }
}

@Suite struct PromptLineTests {
    @Test func claudeCodeInputBox() {
        let line = "│ > fix the build                                  │"
        #expect(PromptLine.isPrompt(line, cursorColumn: 4))
        #expect(!PromptLine.isPrompt(line, cursorColumn: 2))
    }

    @Test func codexAndShellPrompts() {
        #expect(PromptLine.isPrompt("› ", cursorColumn: 2))
        #expect(PromptLine.isPrompt("❯ git status", cursorColumn: 12))
        #expect(PromptLine.isPrompt("$ ", cursorColumn: 2))
    }

    @Test func outputLinesAreNotPrompts() {
        #expect(!PromptLine.isPrompt("● Done. Hooks are installed", cursorColumn: 10))
        #expect(!PromptLine.isPrompt("  └  42 passed", cursorColumn: 5))
        #expect(!PromptLine.isPrompt("", cursorColumn: 0))
        #expect(!PromptLine.isPrompt("│                │", cursorColumn: 3))
    }
}

@Suite struct CodeWordsTests {
    @Test func codeLikeWords() {
        #expect(CodeWords.isCodeLike("useEffect"))
        #expect(CodeWords.isCodeLike("SessionList"))
        #expect(CodeWords.isCodeLike("hook_event"))
        #expect(CodeWords.isCodeLike("MAX_RETRIES"))
        #expect(!CodeWords.isCodeLike("Session"))
        #expect(!CodeWords.isCodeLike("model"))
        #expect(!CodeWords.isCodeLike("HTTP"))
        #expect(!CodeWords.isCodeLike("_private"))
        #expect(!CodeWords.isCodeLike("a1"))
    }

    @Test func declaredNamesFromSource() {
        let swift = """
        struct SessionList: View {
            func refreshStatus() {}
            let model = 1
            var hookWatcher: HookEventWatcher
        }
        """
        #expect(CodeWords.identifiers(in: swift) == ["SessionList", "refreshStatus", "hookWatcher"])
        let ts = "export function useSessionStore() {}\nconst API_BASE_URL = ''\n"
        #expect(CodeWords.identifiers(in: ts) == ["useSessionStore", "API_BASE_URL"])
    }

    @Test func collectsFromAFolderAndSkipsDependencies() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-codewords-\(UUID().uuidString)")
        let fm = FileManager.default
        try fm.createDirectory(at: dir.appendingPathComponent("Sources"), withIntermediateDirectories: true)
        try fm.createDirectory(at: dir.appendingPathComponent("node_modules/lib"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        try "func startDictation() {}\nfunc startDictation() {}".write(to: dir.appendingPathComponent("Sources/DictationController.swift"), atomically: true, encoding: .utf8)
        try "function leftPad() {}".write(to: dir.appendingPathComponent("node_modules/lib/index.js"), atomically: true, encoding: .utf8)

        let words = CodeWords.collect(in: dir.path)
        #expect(words.contains("DictationController"))
        #expect(words.contains("startDictation"))
        #expect(!words.contains("leftPad"))
    }

    @Test func ranksByFrequencyAndCaps() {
        #expect(CodeWords.rank(["aB": 1, "cD": 5, "eF": 5], limit: 2) == ["cD", "eF"])
    }
}

@Suite struct DictationTranscriptTests {
    @Test func volatileTailIsReplacedThenFinalised() {
        var t = DictationTranscript()
        t.apply("make the", isFinal: false)
        t.apply("make the build", isFinal: false)
        #expect(t.final == "" && t.volatile == "make the build")
        t.apply("Make the build pass.", isFinal: true)
        t.apply("then", isFinal: false)
        #expect(t.final == "Make the build pass.")
        #expect(t.full == "Make the build pass. then")
        #expect(t.wordCount == 5)
    }

    @Test func emptyUntilSomethingIsHeard() {
        var t = DictationTranscript()
        #expect(t.isEmpty)
        t.apply("  ", isFinal: false)
        #expect(t.isEmpty)
    }
}

@Suite struct DictationShortcutTests {
    @Test func pressStartsOrInserts() {
        #expect(DictationShortcut.onPress(mode: .hold, active: false) == .start)
        #expect(DictationShortcut.onPress(mode: .toggle, active: true) == .insert)
    }

    @Test func holdReleaseInsertsButATapKeepsListening() {
        #expect(DictationShortcut.onRelease(mode: .hold, active: true, heldFor: 1.2) == .insert)
        #expect(DictationShortcut.onRelease(mode: .hold, active: true, heldFor: 0.1) == .none)
        #expect(DictationShortcut.onRelease(mode: .hold, active: true, heldFor: nil) == .none)
    }

    @Test func toggleIgnoresRelease() {
        #expect(DictationShortcut.onRelease(mode: .toggle, active: true, heldFor: 2) == .none)
    }
}

@Suite struct DictationLayoutTests {
    private func text(_ lines: [[DictationLayout.Run]]) -> [String] { lines.map { $0.map(\.text).joined() } }

    @Test func firstLineStartsAtTheCursorThenWrapsAtTheInputColumn() {
        let lines = DictationLayout.wrap(final: "make the build pass", volatile: "", firstLineCells: 9, lineCells: 12)
        #expect(text(lines) == ["make the", "build pass"])
    }

    @Test func keepsFinalAndVolatileRunsApart() {
        let lines = DictationLayout.wrap(final: "fix SessionList", volatile: "and hooks", firstLineCells: 40, lineCells: 40)
        #expect(lines == [[.init("fix SessionList", .final), .init(" and hooks", .volatile)]])
    }

    @Test func breaksWordsLongerThanALine() {
        let lines = DictationLayout.wrap(final: "abcdefghij", volatile: "", firstLineCells: 4, lineCells: 4)
        #expect(text(lines) == ["abcd", "efgh", "ij"])
    }

    @Test func wideCharactersTakeTwoCells() {
        #expect(DictationLayout.cells("日本") == 4)
        #expect(DictationLayout.cells("abc") == 3)
        let lines = DictationLayout.wrap(final: "日本語 テスト", volatile: "", firstLineCells: 6, lineCells: 6)
        #expect(text(lines) == ["日本語", "テスト"])
    }

    @Test func emptyTextIsOneEmptyLine() {
        #expect(DictationLayout.wrap(final: "", volatile: "", firstLineCells: 10, lineCells: 10) == [[]])
    }
}

@Suite struct StatusRowTests {
    private let rule = String(repeating: "─", count: 40)

    @Test func claudeCodeStatusLineBelowTheInputBox() {
        let rows = [rule, "> fix the build", rule, "  ▸▸ auto mode on (shift+tab to cycle)", ""]
        #expect(PromptLine.statusRow(below: 1, rows: rows, cols: 60, freeCells: 4) == 3)
    }

    @Test func skipsWrappedInputLinesBeforeTheRule() {
        let rows = ["> a long prompt that", "  wraps onto two lines", rule, "  ? for shortcuts"]
        #expect(PromptLine.statusRow(below: 0, rows: rows, cols: 60, freeCells: 4) == 3)
    }

    @Test func noneWhenTextReachesTheRightEnd() {
        let rows = ["> x", rule, String(repeating: "a", count: 58)]
        #expect(PromptLine.statusRow(below: 0, rows: rows, cols: 60, freeCells: 4) == nil)
    }

    @Test func noneInAPlainShell() {
        #expect(PromptLine.statusRow(below: 0, rows: ["$ ls", "", ""], cols: 60, freeCells: 4) == nil)
    }

    @Test func rules() {
        #expect(PromptLine.isRule(rule))
        #expect(PromptLine.isRule("╰" + rule + "╯"))
        #expect(!PromptLine.isRule("--------"))
        #expect(!PromptLine.isRule("> ────────"))
    }
}
