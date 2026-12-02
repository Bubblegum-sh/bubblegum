import Foundation
import Testing
@testable import BubblegumCore

private func providerPaths() -> AppPaths {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-provider-tests-\(UUID().uuidString)", isDirectory: true)
    return AppPaths(
        supportDirectory: base.appendingPathComponent("Application Support/Bubblegum", isDirectory: true),
        claudeDirectory: base.appendingPathComponent(".claude", isDirectory: true),
        codexDirectory: base.appendingPathComponent(".codex", isDirectory: true),
        geminiDirectory: base.appendingPathComponent(".gemini", isDirectory: true)
    )
}

private func json(_ url: URL) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
}

private func write(_ text: String, to url: URL) throws {
    try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    try Data(text.utf8).write(to: url)
}

@Suite struct ProviderModelTests {
    @Test func oldSessionsDecodeAsClaude() throws {
        let data = Data(#"{"sessions":[{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"a","directory":"/a","claudeSessionId":"c1"}]}"#.utf8)
        let state = try PersistedState.decode(data)
        #expect(state.sessions[0].provider == .claude)
        #expect(state.sessions[0].providerSessionId == "c1")
    }

    @Test func unknownProviderFallsBackToClaude() throws {
        let data = Data(#"{"sessions":[{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"a","directory":"/a","provider":"copilot"}]}"#.utf8)
        #expect(try PersistedState.decode(data).sessions[0].provider == .claude)
    }

    @Test func providerAndIdSurviveSaveAndLoad() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bg-\(UUID().uuidString).json")
        var s = Session(name: "x", directory: "/x", provider: .codex, providerSessionId: "t1")
        s.launchedAt = Date(timeIntervalSince1970: 1_800_000_000)
        try PersistedState(sessions: [s]).save(to: url)
        let raw = try String(contentsOf: url, encoding: .utf8)
        #expect(raw.contains(#""claudeSessionId" : "t1""#)) // older versions still read it
        #expect(raw.contains(#""provider" : "codex""#))
        let loaded = try #require(PersistedState.load(from: url))
        #expect(loaded.sessions[0].provider == .codex)
        #expect(loaded.sessions[0].providerSessionId == "t1")
        #expect(loaded.sessions[0].launchedAt == s.launchedAt)
    }

    @Test func registryTags() {
        #expect(ProviderRegistry.all.map(\.shortTag) == ["cl", "cx", "gm"])
        #expect(ProviderRegistry.all.map(\.executable) == ["claude", "codex", "gemini"])
    }

    @Test func notFoundSubtitleNamesTheCommand() {
        var s = Session(name: "x", directory: "/x", provider: .gemini, status: .ended)
        s.commandNotFound = true
        #expect(s.subtitle == "gemini not found")
    }
}

@Suite struct ProviderRulesTests {
    let ready = ProviderStatus(id: .claude, path: "/c", state: .ready)

    @Test func defaultStaysWhileReady() {
        let st = [ProviderStatus(id: .claude, state: .ready), ProviderStatus(id: .codex, state: .ready)]
        #expect(ProviderRules.effectiveDefault(stored: .codex, statuses: st) == (.codex, false))
    }

    @Test func defaultFallsBackToFirstReady() {
        let st = [ProviderStatus(id: .claude, state: .notSignedIn), ProviderStatus(id: .codex, state: .notInstalled),
                  ProviderStatus(id: .gemini, state: .ready)]
        #expect(ProviderRules.effectiveDefault(stored: .claude, statuses: st) == (.gemini, true))
    }

    @Test func defaultKeptWithNothingReadyOrNoDetection() {
        let none = ProviderID.allCases.map { ProviderStatus(id: $0, state: .notInstalled) }
        #expect(ProviderRules.effectiveDefault(stored: .codex, statuses: none) == (.codex, false))
        #expect(ProviderRules.effectiveDefault(stored: .codex, statuses: nil) == (.codex, false))
    }

    @Test func prefixRule() {
        let onlyClaude = [ProviderStatus(id: .claude, state: .ready), ProviderStatus(id: .codex, state: .notSignedIn)]
        let two = [ProviderStatus(id: .claude, state: .ready), ProviderStatus(id: .codex, state: .ready)]
        let claude = Session(name: "a", directory: "/a")
        let codex = Session(name: "b", directory: "/b", provider: .codex)
        #expect(!ProviderRules.showsPrefix(statuses: onlyClaude, sessions: [claude]))
        #expect(ProviderRules.showsPrefix(statuses: two, sessions: [claude]))
        #expect(ProviderRules.showsPrefix(statuses: onlyClaude, sessions: [claude, codex]))
        #expect(!ProviderRules.showsPrefix(statuses: nil, sessions: [claude]))
    }
}

@Suite struct ProviderLaunchTests {
    let id = "0b9d3c3e-1f2a-4b5c-9d8e-7f6a5b4c3d2e"

    @Test func commands() {
        #expect(LaunchCommand.command(provider: .claude, mode: .new(sessionId: id)) == "claude --session-id '\(id)'")
        #expect(LaunchCommand.command(provider: .claude, mode: .resume(id: id)) == "claude --resume '\(id)'")
        #expect(LaunchCommand.command(provider: .codex, mode: .new(sessionId: nil)) == "codex --no-daemon")
        #expect(LaunchCommand.command(provider: .codex, mode: .resume(id: id)) == "codex resume --no-daemon '\(id)'")
        #expect(LaunchCommand.command(provider: .codex, mode: .resumeLatest) == "codex resume --no-daemon --last")
        #expect(LaunchCommand.command(provider: .gemini, mode: .new(sessionId: id)) == "gemini --session-id '\(id)'")
        #expect(LaunchCommand.command(provider: .gemini, mode: .resume(id: id)) == "gemini --resume '\(id)'")
        #expect(LaunchCommand.command(provider: .gemini, mode: .resumeLatest) == "gemini --resume latest")
    }

    @Test func oddIdsAreNeverPassed() {
        #expect(LaunchCommand.command(provider: .codex, mode: .resume(id: "x; rm -rf ~")) == "codex --no-daemon")
        #expect(LaunchCommand.command(provider: .gemini, mode: .new(sessionId: "$(id)")) == "gemini")
    }

    @Test func missingCommandExplainsWhichOne() throws {
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", LaunchCommand.script(provider: .codex, directory: "/tmp", mode: .new(sessionId: nil))]
        proc.environment = ["PATH": "/nonexistent"]
        let out = Pipe()
        proc.standardOutput = out
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == LaunchCommand.commandNotFoundExitCode)
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(text.contains("codex was not found"))
        #expect(text.contains("Codex CLI"))
    }
}

@Suite struct ProviderHookTests {
    @Test func codexAndGeminiEventsMapToKinds() {
        func kind(_ name: String) -> HookEvent.Kind? {
            let d = Data(#"{"bubblegum":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","payload":{"hook_event_name":"\#(name)","session_id":"s"}}"#.utf8)
            return HookEvent.parse(d)?.kind
        }
        #expect(kind("BeforeAgent") == .userPromptSubmit)
        #expect(kind("AfterAgent") == .stop)
        #expect(kind("PermissionRequest") == .notification)
        #expect(kind("Notification") == .notification)
        #expect(kind("SessionStart") == .sessionStart)
        #expect(kind("BeforeTool") == nil)
    }

    @Test func codexPermissionRequestMessage() {
        let d = Data(#"{"bubblegum":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","payload":{"hook_event_name":"PermissionRequest","tool_name":"shell","tool_input":{"command":["bash","-lc","npm i"]}}}"#.utf8)
        #expect(HookEvent.parse(d)?.message == "Needs permission: npm i")
    }

    @Test func alertNamesTheProvider() throws {
        var s = Session(name: "api", directory: "/a", provider: .codex, status: .working)
        let alert = try #require(SessionReducer.apply(HookEvent(appSessionId: s.id, kind: .stop), to: &s, isFocused: false))
        #expect(alert.body.hasPrefix("Codex finished"))
    }

    @Test func installsCodexHooksJSON() throws {
        let p = providerPaths()
        let inst = HookInstaller(paths: p, provider: .codex)
        #expect(!inst.isInstalled())
        try inst.install()
        #expect(inst.isInstalled())
        let hooks = try json(p.codexHooks)["hooks"] as! [String: Any]
        #expect(Set(hooks.keys) == ["SessionStart", "UserPromptSubmit", "PermissionRequest", "Stop"])
        // Claude's settings are untouched.
        #expect(!FileManager.default.fileExists(atPath: p.claudeSettings.path))
    }

    @Test func mergesIntoExistingGeminiSettings() throws {
        let p = providerPaths()
        try write(#"{"security":{"auth":{"selectedType":"oauth-personal"}},"hooks":{"AfterAgent":[{"hooks":[{"type":"command","command":"say done"}]}]}}"#,
                  to: p.geminiSettings)
        let inst = HookInstaller(paths: p, provider: .gemini)
        try inst.install()
        #expect(inst.isInstalled())
        let s = try json(p.geminiSettings)
        #expect(((s["security"] as? [String: Any])?["auth"] as? [String: Any])?["selectedType"] as? String == "oauth-personal")
        let after = (s["hooks"] as! [String: Any])["AfterAgent"] as! [[String: Any]]
        #expect(after.count == 2) // the user's hook is kept
        let ours = (after[1]["hooks"] as! [[String: Any]])[0]
        #expect(ours["name"] as? String == "bubblegum")
        #expect(FileManager.default.fileExists(atPath: p.geminiSettings.path + ".bubblegum-backup"))
        // Installing again doesn't duplicate.
        try inst.install()
        #expect(((try json(p.geminiSettings)["hooks"] as! [String: Any])["AfterAgent"] as! [[String: Any]]).count == 2)
    }

    @Test func standardPathsHonourCodexAndGeminiHomes() {
        let home = URL(fileURLWithPath: "/Users/me")
        let p = AppPaths.standard(environment: ["CODEX_HOME": "/x/codex", "GEMINI_CLI_HOME": "/y"], home: home)
        #expect(p.codexHooks.path == "/x/codex/hooks.json")
        #expect(p.geminiSettings.path == "/y/.gemini/settings.json")
        let dev = AppPaths.standard(environment: ["BUBBLEGUM_SUPPORT_DIR": "/tmp/tf", "CODEX_HOME": "/x"], home: home)
        #expect(dev.codexHooks.path == "/tmp/tf/codex/hooks.json") // dev runs never touch real configs
        #expect(dev.geminiSettings.path == "/tmp/tf/gemini/settings.json")
    }
}

@Suite struct ProviderDetectionTests {
    @Test func parsesOutputAmidShellNoise() {
        let out = "Welcome to zsh!\n__bg_path=/opt/homebrew/bin/codex\n__bg_version=codex-cli 0.139.0\n__bg_signin=no\n"
        let r = ProviderDetection.parse(out)
        #expect(r == ProviderDetection.Result(path: "/opt/homebrew/bin/codex", version: "0.139.0", signIn: .no))
        #expect(r?.status(for: .codex).state == .notSignedIn)
    }

    @Test func unknownSignInCountsAsReady() {
        let r = ProviderDetection.Result(path: "/bin/gemini", version: nil, signIn: .unknown)
        #expect(r.status(for: .gemini).state == .ready)
        #expect(ProviderDetection.Result(path: nil, version: nil, signIn: .yes).status(for: .gemini).state == .notInstalled)
        #expect(ProviderDetection.parse("no markers") == nil)
    }

    @Test func versions() {
        #expect(ProviderDetection.cleanVersion("2.1.332 (Claude Code)") == "2.1.332")
        #expect(ProviderDetection.cleanVersion("codex-cli 0.139.0") == "0.139.0")
        #expect(ProviderDetection.cleanVersion("0.73.0") == "0.73.0")
        #expect(ProviderDetection.cleanVersion("v1.2") == "1.2")
        #expect(ProviderDetection.cleanVersion("") == nil)
    }

    @Test func scriptReportsMissingCommand() throws {
        for id in ProviderID.allCases {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = ["-c", ProviderDetection.script(for: id)]
            proc.environment = ["PATH": "/nonexistent", "HOME": "/nonexistent"]
            let out = Pipe()
            proc.standardOutput = out
            try proc.run()
            proc.waitUntilExit()
            let r = ProviderDetection.parse(String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self))
            #expect(r?.status(for: id).state == .notInstalled)
        }
    }

    @Test func scriptChecksSignInWithoutPrintingSecrets() throws {
        // A fake `gemini` on PATH, no settings: not signed in; with GEMINI_API_KEY: signed in.
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bg-bin-\(UUID().uuidString)", isDirectory: true)
        let bin = dir.appendingPathComponent("gemini")
        try write("#!/bin/sh\necho 0.73.0\n", to: bin)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: bin.path)
        func run(_ env: [String: String]) throws -> String {
            let proc = Process()
            proc.executableURL = URL(fileURLWithPath: "/bin/sh")
            proc.arguments = ["-c", ProviderDetection.script(for: .gemini)]
            proc.environment = ["PATH": dir.path + ":/usr/bin:/bin", "HOME": dir.path].merging(env) { $1 }
            let out = Pipe()
            proc.standardOutput = out
            try proc.run()
            proc.waitUntilExit()
            return String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        }
        let plain = try run([:])
        #expect(ProviderDetection.parse(plain) == ProviderDetection.Result(path: bin.path, version: "0.73.0", signIn: .no))
        let keyed = try run(["GEMINI_API_KEY": "sk-secret-value"])
        #expect(ProviderDetection.parse(keyed)?.signIn == .yes)
        #expect(!keyed.contains("sk-secret-value"))
    }
}

@Suite struct ProviderSessionsTests {
    @Test func codexFindsItsRolloutByFolderAndTime() throws {
        let p = providerPaths()
        let launched = Date().addingTimeInterval(-60)
        let c = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        let day = CodexSessions.sessionsDirectory(p).appendingPathComponent(String(format: "%04d/%02d/%02d", c.year!, c.month!, c.day!))
        func rollout(_ id: String, cwd: String) throws {
            try write(#"{"timestamp":"x","type":"session_meta","payload":{"id":"\#(id)","cwd":"\#(cwd)"}}"# + "\n{}\n",
                      to: day.appendingPathComponent("rollout-2026-11-30T10-00-00-\(id).jsonl"))
        }
        try rollout("aaaaaaaa-0000-0000-0000-000000000001", cwd: "/other")
        try rollout("aaaaaaaa-0000-0000-0000-000000000002", cwd: "/proj")
        #expect(CodexSessions.find(directory: "/proj", launchedAt: launched, excluding: [], paths: p) == "aaaaaaaa-0000-0000-0000-000000000002")
        #expect(CodexSessions.find(directory: "/proj", launchedAt: launched, excluding: ["aaaaaaaa-0000-0000-0000-000000000002"], paths: p) == nil)
        #expect(CodexSessions.find(directory: "/proj", launchedAt: Date().addingTimeInterval(3600), excluding: [], paths: p) == nil)
        #expect(CodexSessions.exists(sessionId: "aaaaaaaa-0000-0000-0000-000000000001", paths: p))
        #expect(!CodexSessions.exists(sessionId: "aaaaaaaa-0000-0000-0000-000000000009", paths: p))
    }

    @Test func geminiExistsChecksTheFullId() throws {
        let p = providerPaths()
        let id = "1234abcd-0000-4000-8000-000000000001"
        try write(#"{"sessionId":"\#(id)","projectHash":"h"}"# + "\n",
                  to: p.geminiDirectory.appendingPathComponent("tmp/proj/chats/session-2026-11-30T10-00-1234abcd.jsonl"))
        #expect(GeminiSessions.exists(sessionId: id, paths: p))
        #expect(!GeminiSessions.exists(sessionId: "1234abcd-0000-4000-8000-000000000002", paths: p))
    }

    @Test func resumePlans() throws {
        let p = providerPaths()
        let projects = p.claudeDirectory.appendingPathComponent("projects")
        // Gemini without a saved conversation: a new one, named up front.
        let g = Session(name: "g", directory: "/g", provider: .gemini, providerSessionId: "1234abcd-0000-4000-8000-000000000003")
        let gp = ProviderResume.plan(for: g, resume: true, claimedIds: [], paths: p, claudeProjects: projects, newId: { "new-id" })
        #expect(gp.mode == .new(sessionId: "new-id") && gp.storeId == "new-id")
        // Codex never launched: new, id unknown.
        let fresh = Session(name: "c", directory: "/c", provider: .codex)
        #expect(ProviderResume.plan(for: fresh, resume: true, claimedIds: [], paths: p, claudeProjects: projects).mode == .new(sessionId: nil))
        // Codex launched before, id never reported and no rollout found: the latest in the folder.
        var launched = fresh
        launched.launchedAt = Date().addingTimeInterval(-60)
        #expect(ProviderResume.plan(for: launched, resume: true, claimedIds: [], paths: p, claudeProjects: projects).mode == .resumeLatest)
        // "New session" on an ended Codex session: always fresh.
        #expect(ProviderResume.plan(for: launched, resume: false, claimedIds: [], paths: p, claudeProjects: projects).mode == .new(sessionId: nil))
        // Codex with a known id but no conversation file (never prompted): fresh.
        var known = fresh
        known.providerSessionId = "aaaaaaaa-0000-0000-0000-000000000005"
        #expect(ProviderResume.plan(for: known, resume: true, claimedIds: [], paths: p, claudeProjects: projects).mode == .new(sessionId: nil))
    }
}
