import Foundation
import Testing
@testable import BubblegumCore

// Follow-up to BUB-10: Codex and Gemini sessions behave like Claude ones. Payloads and file
// lines below are copied from real Codex CLI 0.173 runs.

private func tempPaths() -> AppPaths {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-parity-tests-\(UUID().uuidString)", isDirectory: true)
    return AppPaths(
        supportDirectory: base.appendingPathComponent("Application Support/Bubblegum", isDirectory: true),
        claudeDirectory: base.appendingPathComponent(".claude", isDirectory: true),
        codexDirectory: base.appendingPathComponent(".codex", isDirectory: true),
        geminiDirectory: base.appendingPathComponent(".gemini", isDirectory: true)
    )
}

private func event(_ payload: String, app: UUID = UUID()) -> HookEvent? {
    HookEvent.parse(Data(#"{"bubblegum":"\#(app.uuidString)","payload":\#(payload)}"#.utf8))
}

@Suite struct AgentTerminalStatusTests {
    @Test func parsesCodexPayloads() {
        #expect(AgentTerminalStatus.parse("state=idle:app=codex") == AgentTerminalStatus(state: .idle, app: "codex"))
        #expect(AgentTerminalStatus.parse("state=working:app=codex")?.state == .working)
        let blocked = AgentTerminalStatus.parse("state=blocked:app=codex:kind=permission")
        #expect(blocked == AgentTerminalStatus(state: .blocked, app: "codex", kind: "permission"))
        #expect(blocked?.agent == .codex)
        #expect(AgentTerminalStatus.parse(Array("state=done:app=codex".utf8)[...])?.state == .done)
        #expect(AgentTerminalStatus.parse("state=thinking:app=codex") == nil)
        #expect(AgentTerminalStatus.parse("app=codex") == nil)
        #expect(AgentTerminalStatus.parse("state=idle:app=terminal")?.agent == nil)
    }

    @Test func launchLeavesStarting() {
        // Codex sends no hook before the first prompt: the terminal's idle is the first sign of life.
        var s = Session(name: "api", directory: "/a", provider: .codex, status: .starting)
        #expect(SessionReducer.apply(AgentTerminalStatus(state: .idle), to: &s, isFocused: false) == nil)
        #expect(s.status == .idle)
        #expect(s.statusFromTerminal)
    }

    @Test func permissionPromptNeedsTheUserOnce() {
        var s = Session(name: "api", directory: "/a", provider: .codex, status: .working)
        let alert = SessionReducer.apply(AgentTerminalStatus(state: .blocked, kind: "permission"), to: &s, isFocused: false)
        #expect(s.status == .waiting)
        #expect(s.lastMessage == "Needs permission")
        #expect(s.unread)
        #expect(alert?.kind == .needsAnswer)
        #expect(SessionReducer.apply(AgentTerminalStatus(state: .blocked, kind: "permission"), to: &s, isFocused: false) == nil)
    }

    @Test func refusedPermissionGoesBackToIdleQuietly() {
        // Real sequence after Esc on a permission prompt: working, then idle; no Stop hook.
        var s = Session(name: "api", directory: "/a", provider: .codex, status: .waiting)
        #expect(SessionReducer.apply(AgentTerminalStatus(state: .working), to: &s, isFocused: false) == nil)
        #expect(SessionReducer.apply(AgentTerminalStatus(state: .idle), to: &s, isFocused: false) == nil)
        #expect(s.status == .idle)
        #expect(s.lastMessage == nil)
    }

    @Test func doneNotifiesOnlyAfterATurn() {
        var s = Session(name: "api", directory: "/a", provider: .codex, status: .working)
        let alert = SessionReducer.apply(AgentTerminalStatus(state: .done), to: &s, isFocused: false)
        #expect(alert?.kind == .done)
        #expect(alert?.body == "Codex finished and is waiting for your next task")
        #expect(s.status == .idle)
        // Already idle: no second "Done".
        #expect(SessionReducer.apply(AgentTerminalStatus(state: .done), to: &s, isFocused: false) == nil)
        // Focused: status only.
        var f = Session(name: "api", directory: "/a", provider: .codex, status: .working)
        #expect(SessionReducer.apply(AgentTerminalStatus(state: .done), to: &f, isFocused: true) == nil)
        #expect(!f.unread)
    }

    @Test func hooksNoLongerMoveATerminalReportedStatus() throws {
        let app = UUID()
        var s = Session(id: app, name: "api", directory: "/a", provider: .codex, status: .working)
        SessionReducer.apply(AgentTerminalStatus(state: .working), to: &s, isFocused: false)
        // The hook's PermissionRequest brings the exact request but neither a status change nor an alert.
        let permission = try #require(event(#"{"hook_event_name":"PermissionRequest","session_id":"01a2387b-b1bb-7900-9d50-0096a29a67d8","model":"gpt-6-luna","tool_name":"Bash","tool_input":{"command":"touch ~/x","description":"Allow?"}}"#, app: app))
        #expect(SessionReducer.apply(permission, to: &s, isFocused: false) == nil)
        #expect(s.status == .working)
        #expect(s.providerSessionId == "01a2387b-b1bb-7900-9d50-0096a29a67d8")
        #expect(s.modelInfo?.model == "gpt-6-luna")
        // The terminal then blocks: the alert carries the hook's message.
        let alert = SessionReducer.apply(AgentTerminalStatus(state: .blocked, kind: "permission"), to: &s, isFocused: false)
        #expect(alert?.body == "Needs permission: touch ~/x")
        // A Stop hook arriving after the terminal said idle does not notify again.
        SessionReducer.apply(AgentTerminalStatus(state: .done), to: &s, isFocused: false)
        let stop = try #require(event(#"{"hook_event_name":"Stop","session_id":"01a2387b-b1bb-7900-9d50-0096a29a67d8"}"#, app: app))
        #expect(SessionReducer.apply(stop, to: &s, isFocused: false) == nil)
    }

    @Test func aNewAgentInATerminalStartsWithHookStatusAgain() {
        var s = Session(name: "t", directory: "/t", provider: .terminal, status: .shell)
        s.agentStarted(.codex)
        SessionReducer.apply(AgentTerminalStatus(state: .idle, app: "codex"), to: &s, isFocused: false)
        #expect(s.statusFromTerminal)
        s.agentExited()
        #expect(!s.statusFromTerminal)
        s.agentStarted(.claude)
        #expect(!s.statusFromTerminal)
    }
}

@Suite struct ProviderHookParityTests {
    @Test func subagentEventsDoNotMoveTheStatus() throws {
        let e = try #require(event(#"{"hook_event_name":"Stop","session_id":"root","agent_id":"sub-1","agent_type":"worker"}"#))
        #expect(e.kind == nil)
        #expect(e.providerSessionId == "root")
        var s = Session(name: "api", directory: "/a", provider: .codex, status: .working)
        #expect(SessionReducer.apply(e, to: &s, isFocused: false) == nil)
        #expect(s.status == .working)
    }

    @Test func codexSessionStartCarriesTheModel() throws {
        let e = try #require(event(#"{"hook_event_name":"SessionStart","session_id":"01a2387b-b1bb-7900-9d50-0096a29a67d8","model":"gpt-6-luna","permission_mode":"default","source":"startup"}"#))
        var s = Session(name: "api", directory: "/a", provider: .codex, status: .starting)
        SessionReducer.apply(e, to: &s, isFocused: false)
        #expect(s.modelInfo == ModelInfo(model: "gpt-6-luna"))
        #expect(s.status == .idle)
    }
}

@Suite struct ProviderModelParityTests {
    @Test func codexRolloutModelAndEffort() {
        let tail = """
        {"timestamp":"2026-12-02T20:36:26.546Z","type":"session_meta","payload":{"id":"x","cwd":"/a"}}
        {"timestamp":"2026-12-02T20:36:27.000Z","type":"turn_context","payload":{"turn_id":"t1","model":"gpt-6-luna","summary":"none"}}
        {"timestamp":"2026-12-02T20:40:00.000Z","type":"turn_context","payload":{"turn_id":"t2","model":"gpt-6","effort":"high"}}
        {"timestamp":"2026-12-02T20:40:01.000Z","type":"event_msg","payload":{"type":"token_count"}}
        """
        #expect(ModelInfo.latest(inTranscriptTail: Data(tail.utf8)) == ModelInfo(model: "gpt-6", effort: "high"))
    }

    @Test func geminiChatModel() {
        let tail = """
        {"sessionId":"1234abcd-0000-4000-8000-000000000003","projectHash":"p","startTime":"2026-12-02T10:00:00Z","kind":"main"}
        {"id":"m1","type":"user","content":"hi"}
        {"id":"m2","type":"gemini","model":"gemini-3-pro","content":"hello","tokens":{"input":10,"output":3,"total":13}}
        {"$set":{"lastUpdated":"2026-12-02T10:00:05Z"}}
        """
        #expect(ModelInfo.latest(inTranscriptTail: Data(tail.utf8)) == ModelInfo(model: "gemini-3-pro"))
    }

    @Test func otherModelIdsShowAsTheyAre() {
        #expect(ModelInfo.displayName(for: "gpt-6-luna") == "gpt-6-luna")
    }
}

@Suite struct CodexSessionInfoTests {
    let id = "01a23879-0b1b-7291-a275-bb398cd8ee10"

    func rollout(_ paths: AppPaths, _ lines: [String]) throws -> URL {
        let url = CodexSessions.sessionsDirectory(paths).appendingPathComponent("2026/12/02/rollout-2026-12-02T21-36-26-\(id).jsonl")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data((lines.joined(separator: "\n") + "\n").utf8).write(to: url)
        return url
    }

    @Test func readsModelTimeAndTokens() async throws {
        let paths = tempPaths()
        let url = try rollout(paths, [
            #"{"timestamp":"2026-12-02T20:36:26.546Z","type":"session_meta","payload":{"id":"\#(id)","cwd":"/a"}}"#,
            #"{"timestamp":"2026-12-02T20:36:27.000Z","type":"turn_context","payload":{"model":"gpt-6-luna"}}"#,
            #"{"timestamp":"2026-12-02T20:36:30.000Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":14918,"cached_input_tokens":10496,"output_tokens":67,"total_tokens":14985}}}}"#,
            #"{"timestamp":"2026-12-02T20:37:26.546Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":29930,"cached_input_tokens":20992,"output_tokens":84,"total_tokens":30014}}}}"#,
        ])
        #expect(CodexSessions.url(sessionId: id, paths: paths)?.lastPathComponent == url.lastPathComponent)
        #expect(CodexSessions.url(sessionId: id.uppercased(), paths: paths)?.lastPathComponent == url.lastPathComponent)

        let reader = SessionInfoReader(provider: CodexSessionInfoProvider(paths: paths), sessionId: id)
        let info = try #require(await reader.refresh())
        #expect(info.provider == .codex)
        #expect(info.model == "gpt-6-luna")
        #expect(info.tokens == TokenUsage(input: 29930 - 20992, output: 84, cacheRead: 20992))
        #expect(info.totalDuration == 60)

        // Lines added later are read from where the last read stopped.
        let h = try FileHandle(forWritingTo: url)
        try h.seekToEnd()
        try h.write(contentsOf: Data((#"{"timestamp":"2026-12-02T20:38:26.546Z","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":40000,"cached_input_tokens":30000,"output_tokens":100}}}}"# + "\n").utf8))
        try h.close()
        let next = try #require(await reader.refresh())
        #expect(next.tokens == TokenUsage(input: 10000, output: 100, cacheRead: 30000))
        #expect(next.totalDuration == 120)
    }

    @Test func noRolloutNoInfo() async {
        let reader = SessionInfoReader(provider: CodexSessionInfoProvider(paths: tempPaths()), sessionId: id)
        #expect(await reader.refresh() == nil)
        #expect(SessionInfoSources.make(provider: .gemini, sessionId: id) == nil)
        #expect(SessionInfoSources.make(provider: .codex, sessionId: id) != nil)
    }
}

@Suite struct CodexTitleTests {
    @Test func dropsFolderAndActionRequired() {
        #expect(Session.cleanTitle("⠦ Reply with hi | cx1", folder: "cx1") == "Reply with hi")
        #expect(Session.cleanTitle("[ ! ] Action Required | Run approval test command | cx1", folder: "cx1") == "Run approval test command")
        #expect(Session.cleanTitle("cx1", folder: "cx1") == nil)
        #expect(Session.cleanTitle("✳ Fix tests", folder: "api") == "Fix tests")
        #expect(Session.cleanTitle("Deploy | prod notes", folder: "api") == "Deploy | prod notes")
    }

    @Test func rowSubtitleUsesTheCleanTitle() {
        var s = Session(name: "x", directory: "/tmp/cx1", provider: .codex, status: .idle)
        s.terminalTitle = "Reply with hi | cx1"
        #expect(s.subtitle == "Reply with hi")
        s.terminalTitle = "cx1"
        #expect(s.subtitle == "Your turn · /tmp/cx1")
    }
}
