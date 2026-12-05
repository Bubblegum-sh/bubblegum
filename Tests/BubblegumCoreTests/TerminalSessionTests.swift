import Foundation
import Testing
@testable import BubblegumCore

/// BUB-19: pure terminal sessions.
@Suite struct TerminalSessionTests {
    private let home = NSHomeDirectory()

    private func terminal(_ status: SessionStatus = .shell) -> Session {
        Session(name: "Bubblegum shell", directory: home + "/code/bubblegum", provider: .terminal, status: status)
    }

    private func event(_ name: String, for s: Session, agent: ProviderID? = nil, sid: String? = nil,
                       message: String? = nil, model: String? = nil) -> HookEvent {
        HookEvent(appSessionId: s.id, kind: HookEvent.Kind(eventName: name), rawEventName: name, providerSessionId: sid,
                  message: message, payloadModel: model, agent: agent)
    }

    // MARK: Provider

    @Test func agentsLeaveOutTerminal() {
        #expect(ProviderID.agents == [.claude, .codex, .gemini])
        #expect(!ProviderID.terminal.isAgent)
        #expect(ProviderID.terminal.descriptor.displayName == "Terminal")
        #expect(ProviderID.terminal.descriptor.shortTag == "sh")
        #expect(!ProviderRegistry.all.map(\.id).contains(.terminal))
        #expect(HookInstaller.events(for: .terminal).isEmpty)
        #expect(HookInstaller.events(for: .claude).contains("SessionEnd"))
    }

    @Test func readyNeverIncludesTerminal() {
        let statuses = [ProviderStatus(id: .claude, state: .ready), ProviderStatus(id: .terminal, state: .ready)]
        #expect(ProviderRules.ready(statuses) == [.claude])
    }

    // MARK: Launch

    @Test func launchesALoginShellWithoutCommand() {
        let args = LaunchCommand.arguments(provider: .terminal, directory: "/tmp/x", mode: .new(sessionId: nil))
        #expect(args == ["-l", "-i"])
        // Agents still get the cd + run script.
        #expect(LaunchCommand.arguments(provider: .claude, directory: "/tmp/x", mode: .new(sessionId: nil)).contains("-c"))
    }

    @Test func agentExitHandsOverToAShell() {
        let s = LaunchCommand.script(provider: .codex, directory: "/x", mode: .new(sessionId: nil), shell: "/bin/zsh")
        #expect(s.contains("; codex --no-daemon; printf '\\033]2;\(LaunchCommand.agentExitedTitle)\\007'; exec '/bin/zsh' -l -i; }"))
        #expect(!s.contains("exec codex"))
    }

    @Test func agentSessionBecomesTerminal() {
        var s = Session(name: "a", directory: home + "/code/bubblegum", provider: .claude, providerSessionId: "c1", status: .idle)
        s.modelInfo = ModelInfo(model: "claude-opus-5-5", effort: "high")
        s.terminalTitle = "✳ Done"
        s.agentSessionBecameTerminal()
        #expect(s.provider == .terminal)
        #expect(s.lastAgent == .claude)
        #expect(s.conversationProvider == .claude)
        #expect(s.providerSessionId == "c1")
        #expect(s.status == .shell)
        #expect(s.subtitle == "Claude exited · ~/code/bubblegum")
        #expect(s.currentProvider == .terminal)
    }

    @Test func alwaysStartsFresh() {
        var s = terminal(.paused)
        s.providerSessionId = "7f3a2c1e-0000-0000-0000-000000000000"
        s.lastAgent = .claude
        let plan = ProviderResume.plan(for: s, resume: true, claimedIds: [], paths: AppPaths.standard(environment: [:]))
        #expect(plan.mode == .new(sessionId: nil))
        #expect(plan.storeId == nil)
    }

    @Test func shellName() {
        #expect(LaunchCommand.shellName(environment: ["SHELL": "/bin/zsh"]) == "zsh")
        #expect(LaunchCommand.shellName(environment: ["SHELL": "/bin/bash"]) == "bash")
    }

    // MARK: Status and subtitle

    @Test func shellStatuses() {
        #expect(SessionStatus.shell.label == "Shell")
        #expect(SessionStatus.running.label == "Running")
        #expect(SessionStatus.shell.isRunning)
        #expect(SessionStatus.running.isRunning)
    }

    @Test func subtitles() {
        var s = terminal()
        #expect(s.subtitle == "~/code/bubblegum")
        #expect(s.currentProvider == .terminal)
        s.status = .running
        s.foregroundCommand = "swift test"
        #expect(s.subtitle == "swift test")
        s.status = .ended
        #expect(s.subtitle == "Shell exited")
        s.status = .paused
        #expect(s.subtitle == "Paused · ~/code/bubblegum")
    }

    /// BUB-30: rows show "<Provider> · <Status>", a plain shell just "Terminal".
    @Test func rowStatus() {
        var s = terminal()
        #expect(s.rowStatus == nil)
        s.status = .running
        #expect(s.rowStatus == nil)
        s.agentStarted(.codex)
        #expect(s.currentProvider == .codex)
        #expect(s.rowStatus == "Working")
        s.status = .waiting
        #expect(s.rowStatus == "Needs your action")
        s.status = .idle
        s.unread = true
        #expect(s.rowStatus == "Updated")
        s.unread = false
        #expect(s.rowStatus == "Active")
        s.agentExited()
        #expect(s.rowStatus == nil)

        var a = Session(name: "Fix tests", directory: "/tmp/a", status: .starting)
        #expect(a.rowStatus == "Working")
        a.status = .ended
        #expect(a.rowStatus == "Stopped")
        a.status = .paused
        #expect(a.rowStatus == "Stopped")
    }

    @Test func agentStartAndExit() {
        var s = terminal()
        s.agentStarted(.claude)
        #expect(s.activeAgent == .claude)
        #expect(s.lastAgent == .claude)
        #expect(s.currentProvider == .claude)
        #expect(s.conversationProvider == .claude)
        #expect(s.status == .starting)
        s.status = .working
        s.terminalTitle = "✳ Updating Launch.swift"
        #expect(s.subtitle == "Updating Launch.swift")

        s.agentExited()
        #expect(s.activeAgent == nil)
        #expect(s.lastAgent == .claude) // export and Session Info still have it
        #expect(s.status == .shell)
        #expect(s.terminalTitle == nil)
        #expect(s.subtitle == "Claude exited · ~/code/bubblegum")
    }

    @Test func aDifferentAgentStartsOver() {
        var s = terminal()
        s.agentStarted(.claude)
        s.providerSessionId = "c1"
        s.modelInfo = ModelInfo(model: "claude-opus-5-5", effort: "high")
        s.agentExited()
        s.agentStarted(.claude)
        #expect(s.providerSessionId == "c1") // same agent: kept until its SessionStart says otherwise
        s.agentExited()
        s.agentStarted(.codex)
        #expect(s.providerSessionId == nil)
        #expect(s.modelInfo == nil)
        #expect(s.lastAgent == .codex)
    }

    @Test func agentSessionsIgnoreTerminalHelpers() {
        var s = Session(name: "a", directory: "/a", provider: .claude, status: .idle)
        s.agentStarted(.codex)
        #expect(s.activeAgent == nil)
        #expect(s.currentProvider == .claude)
        #expect(s.conversationProvider == .claude)
    }

    // MARK: Hooks

    @Test func hookEventsDriveTheAgentInsideTheShell() {
        var s = terminal()
        SessionReducer.apply(event("SessionStart", for: s, agent: .claude, sid: "c1", model: "claude-opus-5-5"), to: &s, isFocused: true)
        #expect(s.activeAgent == .claude)
        #expect(s.status == .idle)
        #expect(s.providerSessionId == "c1")
        #expect(s.modelInfo?.model == "claude-opus-5-5")

        SessionReducer.apply(event("UserPromptSubmit", for: s), to: &s, isFocused: true)
        #expect(s.status == .working)

        let alert = SessionReducer.apply(event("Stop", for: s), to: &s, isFocused: false)
        #expect(s.status == .idle)
        #expect(alert?.body.hasPrefix("Claude finished") == true)

        SessionReducer.apply(event("SessionEnd", for: s), to: &s, isFocused: true)
        #expect(s.activeAgent == nil)
        #expect(s.status == .shell)
        #expect(s.modelInfo?.model == "claude-opus-5-5")
    }

    @Test func eventWithoutAgentDefaultsToClaude() {
        var s = terminal()
        SessionReducer.apply(event("UserPromptSubmit", for: s), to: &s, isFocused: true)
        #expect(s.activeAgent == .claude)
        #expect(s.status == .working)
    }

    @Test func codexNotificationNamesCodex() {
        var s = terminal()
        let alert = SessionReducer.apply(event("PermissionRequest", for: s), to: &s, isFocused: false)
        #expect(s.activeAgent == .codex)
        #expect(s.status == .waiting)
        #expect(alert?.kind == .needsAnswer)
    }

    @Test func sessionEndLeavesAgentSessionsAlone() {
        var s = Session(name: "a", directory: "/a", provider: .claude, status: .idle)
        SessionReducer.apply(event("SessionEnd", for: s), to: &s, isFocused: true)
        #expect(s.status == .idle)
    }

    @Test func agentHints() {
        #expect(HookEvent.agentHint(eventName: "BeforeAgent", transcriptPath: nil) == .gemini)
        #expect(HookEvent.agentHint(eventName: "PermissionRequest", transcriptPath: nil) == .codex)
        #expect(HookEvent.agentHint(eventName: "Stop", transcriptPath: "/Users/a/.codex/sessions/x.jsonl") == .codex)
        #expect(HookEvent.agentHint(eventName: "Stop", transcriptPath: "/Users/a/.claude/projects/x.jsonl") == .claude)
        #expect(HookEvent.agentHint(eventName: "Stop", transcriptPath: nil) == nil)
    }

    // MARK: Persistence

    @Test func lastAgentPersistsButRuntimeStateDoesNot() throws {
        var s = terminal()
        s.agentStarted(.gemini)
        let data = try JSONEncoder().encode(s)
        let raw = String(decoding: data, as: UTF8.self)
        #expect(raw.contains(#""lastAgent":"gemini""#))
        #expect(raw.contains(#""provider":"terminal""#))
        let back = try JSONDecoder().decode(Session.self, from: data)
        #expect(back.provider == .terminal)
        #expect(back.lastAgent == .gemini)
        #expect(back.activeAgent == nil)
        #expect(back.status == .paused)
    }

    // MARK: Foreground process

    @Test func recognisesAgentsInCommandLines() {
        #expect(ForegroundProcess.command(argv: ["claude"]).agent == .claude)
        #expect(ForegroundProcess.command(argv: ["/opt/homebrew/bin/codex", "resume", "--last"]).agent == .codex)
        #expect(ForegroundProcess.command(argv: ["node", "/opt/homebrew/bin/gemini"]).agent == .gemini)
        #expect(ForegroundProcess.command(argv: ["node", "/x/node_modules/@openai/codex/bin/codex.js"]).agent == .codex)
        #expect(ForegroundProcess.command(argv: ["swift", "test"]).agent == nil)
        #expect(ForegroundProcess.command(argv: ["vim", "claude"]).agent == nil) // only an interpreter's script counts
    }

    @Test func commandText() {
        #expect(ForegroundProcess.command(argv: ["/usr/bin/swift", "test"]).text == "swift test")
        #expect(ForegroundProcess.command(argv: ["tail", "-f", "logs/app.log"]).text == "tail -f logs/app.log")
        let long = ForegroundProcess.command(argv: ["echo", String(repeating: "a", count: 200)]).text
        #expect(long.count == 80)
        #expect(long.hasSuffix("…"))
    }

    @Test func parsesProcArgs() {
        var buf = withUnsafeBytes(of: Int32(2)) { Array($0) }
        buf += Array("/usr/bin/swift".utf8) + [0, 0, 0]
        buf += Array("swift".utf8) + [0] + Array("test".utf8) + [0]
        buf += Array("PATH=/usr/bin".utf8) + [0] // environment follows argv
        #expect(ForegroundProcess.parseProcArgs(buf) == ["swift", "test"])
    }

    @Test func readsOwnArguments() {
        let args = ForegroundProcess.arguments(pid: getpid())
        #expect(args?.isEmpty == false)
    }
}
