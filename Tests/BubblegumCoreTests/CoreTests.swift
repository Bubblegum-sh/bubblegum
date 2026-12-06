import Foundation
import Testing
@testable import BubblegumCore

private func tempPaths() -> AppPaths {
    let base = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-tests-\(UUID().uuidString)", isDirectory: true)
    // Mimic the real layout so the marker substring appears in the hook path.
    return AppPaths(
        supportDirectory: base.appendingPathComponent("Application Support/Bubblegum", isDirectory: true),
        claudeDirectory: base.appendingPathComponent(".claude", isDirectory: true)
    )
}

private func readJSON(_ url: URL) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as! [String: Any]
}

@Suite struct HookInstallerTests {
    @Test func installsIntoMissingSettings() throws {
        let p = tempPaths()
        let inst = HookInstaller(paths: p)
        #expect(!inst.isInstalled())
        try inst.install()
        #expect(inst.isInstalled())
        #expect(FileManager.default.isExecutableFile(atPath: p.hookScript.path))
        #expect(!FileManager.default.fileExists(atPath: p.claudeSettingsBackup.path))
        let hooks = try readJSON(p.claudeSettings)["hooks"] as! [String: Any]
        for e in HookInstaller.events {
            let groups = hooks[e] as! [[String: Any]]
            #expect(groups.count == 1)
            let cmd = (groups[0]["hooks"] as! [[String: Any]])[0]["command"] as! String
            #expect(cmd.hasPrefix("\"") && cmd.hasSuffix("\""))
        }
    }

    @Test func preservesUnrelatedKeysAndBacksUp() throws {
        let p = tempPaths()
        try FileManager.default.createDirectory(at: p.claudeDirectory, withIntermediateDirectories: true)
        let original = """
        {"model":"opus","permissions":{"allow":["Bash(ls)"]},
         "hooks":{"Stop":[{"hooks":[{"type":"command","command":"say done"}]}],
                  "PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"x"}]}]}}
        """
        try Data(original.utf8).write(to: p.claudeSettings)
        let inst = HookInstaller(paths: p)
        try inst.install()
        try inst.install() // idempotent

        #expect(try Data(contentsOf: p.claudeSettingsBackup).count > 0)
        let s = try readJSON(p.claudeSettings)
        #expect(s["model"] as? String == "opus")
        #expect((s["permissions"] as? [String: Any])?["allow"] as? [String] == ["Bash(ls)"])
        let hooks = s["hooks"] as! [String: Any]
        #expect((hooks["PreToolUse"] as! [[String: Any]]).count == 1)
        let stop = hooks["Stop"] as! [[String: Any]]
        #expect(stop.count == 2) // user's + ours, ours not duplicated
        #expect(((stop[0]["hooks"] as! [[String: Any]])[0]["command"] as! String) == "say done")
        #expect(inst.isInstalled())
    }

    @Test func invalidJSONIsLeftUntouched() throws {
        let p = tempPaths()
        try FileManager.default.createDirectory(at: p.claudeDirectory, withIntermediateDirectories: true)
        let bad = Data("{ not json".utf8)
        try bad.write(to: p.claudeSettings)
        #expect(throws: HookInstallError.invalidSettingsJSON(p.claudeSettings.path)) {
            try HookInstaller(paths: p).install()
        }
        #expect(try Data(contentsOf: p.claudeSettings) == bad)
        #expect(!FileManager.default.fileExists(atPath: p.claudeSettingsBackup.path))
    }

    @Test func reinstallFromNonStandardPathDoesNotDuplicate() throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-odd-\(UUID().uuidString)")
        let p = AppPaths(supportDirectory: base.appendingPathComponent("support"), claudeDirectory: base.appendingPathComponent(".claude"))
        let inst = HookInstaller(paths: p)
        #expect(!inst.hookCommand.contains(HookInstaller.marker))
        try inst.install()
        try inst.install()
        #expect(inst.isInstalled())
        let hooks = try readJSON(p.claudeSettings)["hooks"] as! [String: Any]
        for e in HookInstaller.events { #expect((hooks[e] as! [[String: Any]]).count == 1) }
    }

    @Test func devSupportDirNeverTargetsRealClaudeFolder() {
        let home = URL(fileURLWithPath: "/Users/me")
        let dev = AppPaths.standard(environment: ["BUBBLEGUM_SUPPORT_DIR": "/tmp/tf"], home: home)
        #expect(dev.claudeSettings.path == "/tmp/tf/claude/settings.json")
        let real = AppPaths.standard(environment: [:], home: home)
        #expect(real.claudeSettings.path == "/Users/me/.claude/settings.json")
        #expect(real.hookScript.path == "/Users/me/Library/Application Support/Bubblegum/hook.sh")
    }

    @Test func notInstalledWhenAnEventIsMissing() throws {
        let p = tempPaths()
        let inst = HookInstaller(paths: p)
        try inst.install()
        var s = try readJSON(p.claudeSettings)
        var hooks = s["hooks"] as! [String: Any]
        hooks.removeValue(forKey: "Notification")
        s["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: s).write(to: p.claudeSettings)
        #expect(!inst.isInstalled())
    }

    @Test func scriptWritesEventOnlyWithSessionId() throws {
        let p = tempPaths()
        try HookInstaller(paths: p).writeScript()
        // HOME points somewhere unrelated: the script must write to the configured events folder.
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-home-\(UUID().uuidString)")
        let fakeSupport = p.eventsDirectory
        func run(_ env: [String: String]) throws {
            let proc = Process()
            proc.executableURL = p.hookScript
            proc.environment = env.merging(["HOME": home.path, "PATH": "/usr/bin:/bin"]) { $1 }
            let pipe = Pipe()
            proc.standardInput = pipe
            try proc.run()
            pipe.fileHandleForWriting.write(Data(#"{"hook_event_name":"Stop","session_id":"abc"}"#.utf8))
            try pipe.fileHandleForWriting.close()
            proc.waitUntilExit()
            #expect(proc.terminationStatus == 0)
        }
        try run([:])
        #expect(HookEventWatcher.drain(directory: fakeSupport).isEmpty)
        let id = UUID()
        try run(["BUBBLEGUM_SESSION_ID": id.uuidString])
        let events = HookEventWatcher.drain(directory: fakeSupport)
        #expect(events == [HookEvent(appSessionId: id, kind: .stop, providerSessionId: "abc")])
        #expect(HookEventWatcher.drain(directory: fakeSupport).isEmpty) // files deleted
    }

    @Test func scriptQuotesEventsPathAndOutdatedScriptIsRewritten() throws {
        let p = tempPaths()
        let inst = HookInstaller(paths: p)
        #expect(!inst.updateScriptIfOutdated()) // nothing installed: nothing to do
        #expect(inst.script.contains("DIR='\(p.eventsDirectory.path)'"))
        #expect(HookInstaller.script(eventsDirectory: URL(fileURLWithPath: "/a/it's")).contains(#"DIR='/a/it'\''s'"#))

        try inst.writeScript()
        #expect(!inst.updateScriptIfOutdated()) // already current
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: p.hookScript)
        #expect(inst.updateScriptIfOutdated())
        #expect(try String(contentsOf: p.hookScript, encoding: .utf8) == inst.script)
        #expect(FileManager.default.isExecutableFile(atPath: p.hookScript.path))
    }
}

@Suite struct ReducerTests {
    func session(_ status: SessionStatus) -> Session {
        Session(name: "API migration", directory: "/tmp/api", status: status)
    }

    @Test func statusTransitions() {
        var s = session(.starting)
        SessionReducer.apply(HookEvent(appSessionId: s.id, kind: .sessionStart, providerSessionId: "c1"), to: &s, isFocused: true)
        #expect(s.status == .idle)
        #expect(s.providerSessionId == "c1")
        SessionReducer.apply(HookEvent(appSessionId: s.id, kind: .userPromptSubmit), to: &s, isFocused: true)
        #expect(s.status == .working)
        let a = SessionReducer.apply(HookEvent(appSessionId: s.id, kind: .notification, message: "Claude needs your permission to use Bash"), to: &s, isFocused: false)
        #expect(s.status == .waiting)
        #expect(s.unread)
        #expect(a?.subtitle == "Needs your answer")
        #expect(a?.body == "Claude needs your permission to use Bash")
        #expect(s.subtitle == "Claude needs your permission to use Bash")
        let b = SessionReducer.apply(HookEvent(appSessionId: s.id, kind: .stop), to: &s, isFocused: false)
        #expect(s.status == .idle)
        #expect(b?.subtitle == "Done")
    }

    @Test func noAlertWhenFocused() {
        var s = session(.working)
        #expect(SessionReducer.apply(HookEvent(appSessionId: s.id, kind: .stop), to: &s, isFocused: true) == nil)
        #expect(!s.unread)
    }

    @Test func idleReminderDoesNotNotifyAgain() {
        var s = session(.idle)
        let a = SessionReducer.apply(HookEvent(appSessionId: s.id, kind: .notification, message: "Claude is waiting for your input"), to: &s, isFocused: false)
        #expect(a == nil)
        #expect(s.status == .idle)
        #expect(s.lastMessage == "Claude is waiting for your input")
        #expect(!s.unread)
    }

    @Test func sessionStartDoesNotChangeRunningStatus() {
        var s = session(.working)
        SessionReducer.apply(HookEvent(appSessionId: s.id, kind: .sessionStart), to: &s, isFocused: true)
        #expect(s.status == .working)
    }

    @Test func parsesEventFile() {
        let id = UUID()
        let json = #"{"bubblegum":"\#(id.uuidString)","payload":{"hook_event_name":"Notification","session_id":"s9","cwd":"/x","message":"hi"}}"#
        let e = HookEvent.parse(Data(json.utf8))
        #expect(e == HookEvent(appSessionId: id, kind: .notification, providerSessionId: "s9", cwd: "/x", message: "hi"))
        #expect(HookEvent.parse(Data(#"{"tf":"nope","payload":null}"#.utf8)) == nil)
        #expect(HookEvent.parse(Data(#"{"tf":"\#(id.uuidString)","payload":null}"#.utf8))?.kind == nil)
    }
}

@Suite struct SidebarTests {
    let a = Session(name: "Bubblegum", directory: "/code/tf")
    let b = Session(name: "Parser refactor", directory: "/code/parser")
    let c = Session(name: "Landing page", directory: "/code/landing")
    let d = Session(name: "Rust experiment", directory: "/code/rust", isArchived: true)

    @Test func groups() {
        let items = SidebarLayout.items(sessions: [a, b, c, d], query: "", archivedOpen: true)
        #expect(items == [.ungrouped(count: 3), .row(a.id), .row(b.id), .row(c.id), .archivedToggle(count: 1, isOpen: true), .row(d.id)])
        let closed = SidebarLayout.items(sessions: [b], query: "", archivedOpen: false)
        #expect(closed == [.ungrouped(count: 1), .row(b.id), .archivedToggle(count: 0, isOpen: false)])
    }

    @Test func searchIncludesArchived() {
        let items = SidebarLayout.items(sessions: [a, b, c, d], query: "RUST", archivedOpen: false)
        #expect(items == [.label("Results · 1"), .row(d.id)])
        #expect(SidebarLayout.items(sessions: [a], query: "zzz", archivedOpen: true) == [.label("No sessions match")])
    }

    @Test func quickSwitcherHighlightsName() {
        let m = QuickSwitcherFilter.matches(sessions: [a, b, c, d], query: "pa")
        #expect(m.map(\.id) == [b.id, c.id])
        #expect(String(b.name[m[0].nameRange!]) == "Pa")
        #expect(String(c.name[m[1].nameRange!]) == "pa")
    }
}

@Suite struct MiscTests {
    @Test func uniqueNames() {
        #expect(SessionNaming.unique("api", existing: ["web"]) == "api")
        #expect(SessionNaming.unique("api", existing: ["api", "api 2"]) == "api 3")
        #expect(SessionNaming.validatedRename("   ") == nil)
        #expect(SessionNaming.validatedRename(" New ") == "New")
    }

    @Test func relativeTime() {
        let now = Date()
        #expect(RelativeTime.short(from: now.addingTimeInterval(-5), now: now) == "now")
        #expect(RelativeTime.short(from: now.addingTimeInterval(-60), now: now) == "1m")
        #expect(RelativeTime.short(from: now.addingTimeInterval(-12 * 60), now: now) == "12m")
        #expect(RelativeTime.short(from: now.addingTimeInterval(-3 * 86400), now: now) == "3d")
        #expect(RelativeTime.short(from: now.addingTimeInterval(-8 * 86400), now: now) == "1w")
    }

    @Test func launchScriptQuotes() {
        let s = LaunchCommand.script(directory: "/tmp/it's here", resumeId: "abc")
        #expect(s.hasPrefix("cd '/tmp/it'\\''s here' && "))
        #expect(s.contains("; claude --resume 'abc'; "))
        #expect(!LaunchCommand.script(directory: "/x", resumeId: nil).contains("--resume"))
    }

    @Test func launchScriptRunsInShell() throws {
        // With an empty PATH, claude is not found → exit 127 and a hint.
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/bin/sh")
        proc.arguments = ["-c", LaunchCommand.script(directory: "/tmp", resumeId: nil)]
        proc.environment = ["PATH": "/nonexistent"]
        let out = Pipe()
        proc.standardOutput = out
        try proc.run()
        proc.waitUntilExit()
        #expect(proc.terminationStatus == LaunchCommand.commandNotFoundExitCode)
        let text = String(decoding: out.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        #expect(text.contains("claude was not found"))
    }

    @Test func environmentStripsParentSessionMarkers() {
        let id = UUID()
        let env = LaunchCommand.environment(sessionId: id, base: ["PATH": "/bin", "CLAUDECODE": "1", "CLAUDE_CODE_CHILD_SESSION": "x", "CLAUDE_CODE_USE_BEDROCK": "1"])
        #expect(env.contains("BUBBLEGUM_SESSION_ID=\(id.uuidString)"))
        #expect(env.contains("TERM=xterm-256color"))
        #expect(env.contains("COLORTERM=truecolor"))
        #expect(env.contains("CLAUDE_CODE_USE_BEDROCK=1"))
        #expect(!env.contains { $0.hasPrefix("CLAUDECODE=") || $0.hasPrefix("CLAUDE_CODE_CHILD_SESSION=") })
    }

    @Test func persistenceRoundTripDropsRuntimeFields() throws {
        var s = Session(name: "x", directory: "/x", providerSessionId: "c", isArchived: true, status: .working)
        s.terminalTitle = "title"
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-\(UUID()).json")
        try PersistedState(sessions: [s], selectedId: s.id, archivedOpen: false).save(to: url)
        let loaded = try #require(PersistedState.load(from: url))
        #expect(loaded.sessions[0].status == .paused)
        #expect(loaded.sessions[0].terminalTitle == nil)
        #expect(loaded.sessions[0].providerSessionId == "c")
        #expect(loaded.sessions[0].isArchived)
        #expect(loaded.selectedId == s.id)
        #expect(!loaded.archivedOpen)
    }

    @Test func loadsSessionsSavedWithPinnedFlag() throws {
        let id = UUID()
        let legacy = #"{"archivedOpen":true,"sessions":[{"id":"\#(id.uuidString)","name":"api","directory":"/code/api","isPinned":true,"isArchived":false,"createdAt":"2026-11-26T10:00:00Z","lastActivity":"2026-11-26T10:00:00Z","unread":false}]}"#
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-legacy-\(UUID()).json")
        try Data(legacy.utf8).write(to: url)
        let loaded = try #require(PersistedState.load(from: url))
        #expect(loaded.sessions.map(\.id) == [id])
        #expect(SidebarLayout.items(sessions: loaded.sessions, query: "", archivedOpen: true) == [.ungrouped(count: 1), .row(id), .archivedToggle(count: 0, isOpen: true)])
    }

    @Test func toleratesMissingFieldsAndSkipsBadSessions() throws {
        let good = UUID()
        let json = #"{"sessions":[{"id":"\#(good.uuidString)","name":"api","directory":"/code/api"},{"name":"no id"},"junk",{"id":"\#(UUID().uuidString)","name":"bad date","directory":"/x","createdAt":"never","isArchived":"yes"}],"selectedId":"\#(good.uuidString)"}"#
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-load-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("sessions.json")
        try Data(json.utf8).write(to: url)

        let r = PersistedState.loadForApp(from: url)
        let state = try #require(r.state)
        #expect(state.sessions.map(\.id) == [good])
        #expect(state.sessions[0].isArchived == false && state.sessions[0].unread == false)
        #expect(state.skippedSessions == 3)
        #expect(state.selectedId == good && state.archivedOpen)
        let backup = try #require(r.backup)
        #expect(try Data(contentsOf: backup) == Data(json.utf8)) // original kept before the next save
    }

    @Test func unreadableFileIsKeptAndCleanFileIsNotCopied() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-load-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("sessions.json")
        #expect(PersistedState.loadForApp(from: url).state == nil) // missing: no backup
        #expect(PersistedState.loadForApp(from: url).backup == nil)

        try Data("{not json".utf8).write(to: url)
        let r = PersistedState.loadForApp(from: url, now: Date(timeIntervalSince1970: 0))
        #expect(r.state == nil)
        #expect(r.backup?.lastPathComponent.hasPrefix("sessions.json.unreadable-") == true)
        #expect(try Data(contentsOf: #require(r.backup)) == Data("{not json".utf8))

        try PersistedState(sessions: [Session(name: "a", directory: "/a")]).save(to: url)
        let ok = PersistedState.loadForApp(from: url)
        #expect(ok.state?.sessions.count == 1 && ok.backup == nil)
    }

    @Test func titleCleanup() {
        #expect(Session.cleanTitle("✳ Fix the tests") == "Fix the tests")
        #expect(Session.cleanTitle("⠂ ") == nil)
    }
}

/// Long lists: hundreds of sessions, active and archived mixed together in creation order.
@Suite struct LongListTests {
    /// 300 active + 200 archived; every 5th session (from index 2) is archived, so the two groups interleave.
    static func makeSessions(_ count: Int = 500) -> [Session] {
        (0..<count).map { i in
            Session(name: "Session \(i)", directory: "/code/project-\(i % 37)", isArchived: i % 5 == 2 || i % 5 == 4)
        }
    }

    let sessions = LongListTests.makeSessions()
    var active: [Session] { sessions.filter { !$0.isArchived } }
    var archived: [Session] { sessions.filter(\.isArchived) }

    @Test func groupsKeepCreationOrderAndCounts() {
        #expect(active.count == 300 && archived.count == 200)
        let items = SidebarLayout.items(sessions: sessions, query: "", archivedOpen: true)
        let expected: [SidebarItem] = [.ungrouped(count: 300)] + active.map { .row($0.id) }
            + [.archivedToggle(count: 200, isOpen: true)] + archived.map { .row($0.id) }
        #expect(items == expected)
        // Next / previous walk active first, then archived (⌘1…⌘9 skip archived: below).
        #expect(SidebarLayout.visibleIds(items) == active.map(\.id) + archived.map(\.id))
    }

    @Test func shortcutsTakeFirstNineActiveRows() {
        // BUB-24: ⌘1…⌘9 skip archived rows, even with Archived expanded or in search results.
        let items = SidebarLayout.items(sessions: sessions, query: "", archivedOpen: true)
        #expect(SidebarLayout.shortcutIds(items, sessions: sessions) == Array(active.prefix(9).map(\.id)))
        let search = SidebarLayout.items(sessions: sessions, query: "session 4", archivedOpen: false)
        let hits = SidebarLayout.visibleIds(search).filter { id in !archived.contains { $0.id == id } }
        #expect(SidebarLayout.shortcutIds(search, sessions: sessions) == Array(hits.prefix(9)))
        // Fewer than nine: only those; only archived: none.
        let few = Array(active.prefix(3)) + Array(archived.prefix(2))
        let fewItems = SidebarLayout.items(sessions: few, query: "", archivedOpen: true)
        #expect(SidebarLayout.shortcutIds(fewItems, sessions: few) == few.prefix(3).map(\.id))
        let onlyArchived = Array(archived.prefix(4))
        let archItems = SidebarLayout.items(sessions: onlyArchived, query: "", archivedOpen: true)
        #expect(SidebarLayout.shortcutIds(archItems, sessions: onlyArchived).isEmpty)
    }

    @Test func collapsedArchiveHidesOnlyArchivedRows() {
        let items = SidebarLayout.items(sessions: sessions, query: "", archivedOpen: false)
        #expect(items.count == 1 + 300 + 1) // Ungrouped, its rows, Archived
        #expect(items.last == .archivedToggle(count: 200, isOpen: false))
        #expect(SidebarLayout.visibleIds(items) == active.map(\.id))
        #expect(Set(items.map(\.id)).count == items.count) // ids unique for ForEach
    }

    @Test func ungroupedAndArchivedShowEvenWhenEmpty() {
        // Both stay visible as drop targets (drag onto Ungrouped / Archived).
        #expect(SidebarLayout.items(sessions: [], query: "", archivedOpen: true)
                == [.ungrouped(count: 0), .archivedToggle(count: 0, isOpen: true)])
        let items = SidebarLayout.items(sessions: active, query: "", archivedOpen: true)
        #expect(items.last == .archivedToggle(count: 0, isOpen: true))
    }

    @Test func searchSpansBothGroupsInCreationOrder() {
        // "Session 4" matches 4, 40…49, 400…499: 1 + 10 + 100 sessions.
        let items = SidebarLayout.items(sessions: sessions, query: "session 4", archivedOpen: false)
        let hits = sessions.filter { $0.name == "Session 4" || $0.name.hasPrefix("Session 4") }
        #expect(hits.count == 111)
        #expect(items == [.label("Results · 111")] + hits.map { .row($0.id) })
        #expect(hits.contains(where: \.isArchived) && hits.contains { !$0.isArchived })
        // Folder search: project-36 is used by sessions 36, 73, 110, …
        let folder = SidebarLayout.items(sessions: sessions, query: "project-36", archivedOpen: false)
        #expect(SidebarLayout.visibleIds(folder) == sessions.filter { $0.directory == "/code/project-36" }.map(\.id))
    }

    @Test func searchIgnoresStatusWordsInSubtitle() {
        // Every session is Paused ("Paused · /code/…"); "pa" must not match them all.
        let items = SidebarLayout.items(sessions: sessions, query: "pa", archivedOpen: true)
        #expect(items == [.label("No sessions match")])
        #expect(SidebarLayout.items(sessions: sessions, query: "ended", archivedOpen: true) == [.label("No sessions match")])
        // The subtitle's own text still matches: Claude's terminal title and its question.
        var working = Session(name: "api", directory: "/code/api", status: .working)
        working.terminalTitle = "✳ Fix the parser"
        var waiting = Session(name: "web", directory: "/code/web", status: .waiting)
        waiting.lastMessage = "Claude needs your permission to use Bash"
        #expect(SidebarLayout.matches(working, query: "parser"))
        #expect(SidebarLayout.matches(waiting, query: "permission"))
        #expect(!SidebarLayout.matches(working, query: "working"))
    }

    @Test func quickSwitcherWithEmptyQueryListsOnlyActive() {
        #expect(QuickSwitcherFilter.matches(sessions: sessions, query: "").map(\.id) == active.map(\.id))
        // A query still finds archived sessions.
        let m = QuickSwitcherFilter.matches(sessions: sessions, query: "Session 499")
        #expect(m.map(\.id) == [sessions[499].id] && sessions[499].isArchived)
    }

    @Test func persistenceRoundTripKeepsOrderAndArchiveFlags() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-long-\(UUID()).json")
        try PersistedState(sessions: sessions, selectedId: sessions[499].id, archivedOpen: false).save(to: url)
        let r = PersistedState.loadForApp(from: url)
        let loaded = try #require(r.state)
        #expect(r.backup == nil)
        #expect(loaded.sessions.map(\.id) == sessions.map(\.id))
        #expect(loaded.sessions.map(\.isArchived) == sessions.map(\.isArchived))
        #expect(loaded.selectedId == sessions[499].id && !loaded.archivedOpen)
    }

    @Test func layoutStaysFastForThousandsOfSessions() {
        // The sidebar recomputes this on every store change (title updates, hook events), so
        // it must stay linear. 5,000 sessions, layout + search, well under the limit.
        let many = LongListTests.makeSessions(5_000)
        let clock = ContinuousClock()
        let elapsed = clock.measure {
            for _ in 0..<10 {
                _ = SidebarLayout.items(sessions: many, query: "", archivedOpen: true)
                _ = SidebarLayout.items(sessions: many, query: "project-12", archivedOpen: true)
            }
        }
        #expect(elapsed < .seconds(2), "10× layout + search of 5,000 sessions took \(elapsed)")
    }
}

@Suite struct RecentProjectsTests {
    let home = "/Users/me"
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func recordsNewestFirstWithoutDuplicates() {
        var r = RecentProjects()
        r.record(path: "/code/api", at: now.addingTimeInterval(-100), home: home)
        r.record(path: "/code/parser", at: now.addingTimeInterval(-50), home: home)
        r.record(path: "/code/api/", at: now, home: home)
        #expect(r.visible().map(\.path) == ["/code/api", "/code/parser"])
    }

    @Test func quickSessionFolderIsNotRecorded() {
        var r = RecentProjects()
        r.record(path: home + "/Documents", at: now, home: home, skipping: [home + "/Documents/"])
        r.record(path: "/code/api", at: now, home: home, skipping: [home + "/Documents"])
        #expect(r.entries.map(\.path) == ["/code/api"])
    }

    @Test func homeFolderIsNotRecorded() {
        var r = RecentProjects()
        r.record(path: home, at: now, home: home)
        r.record(path: home + "/", at: now, home: home)
        #expect(r.entries.isEmpty)
    }

    @Test func showsAtMostNineAndFilters() {
        var r = RecentProjects()
        for i in 0..<12 { r.record(path: "/p/proj\(i)", at: now.addingTimeInterval(Double(i)), home: home) }
        #expect(r.visible().count == 9)
        #expect(r.visible().first?.path == "/p/proj11")
        #expect(r.visible(filter: "PROJ1").map(\.path) == ["/p/proj11", "/p/proj10", "/p/proj1"])
        #expect(r.visible(filter: "zzz").isEmpty)
    }

    @Test func prunesMissingFolders() {
        var r = RecentProjects()
        r.record(path: "/keep", at: now, home: home)
        r.record(path: "/gone", at: now, home: home)
        let changed = r.prune(exists: { $0 == "/keep" })
        #expect(changed)
        #expect(r.entries.map(\.path) == ["/keep"])
        let changedAgain = r.prune(exists: { _ in true })
        #expect(!changedAgain)
    }

    @Test func persistenceRoundTrip() throws {
        var r = RecentProjects()
        r.record(path: "/code/api", at: now, home: home)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-recents-\(UUID()).json")
        try r.save(to: url)
        #expect(RecentProjects.load(from: url) == r)
        #expect(RecentProjects.load(from: url.appendingPathExtension("missing")).entries.isEmpty)
    }

    @Test func meta() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        let noon = Date(timeIntervalSince1970: 1_800_014_400) // 2027-01-15 12:00 UTC... any midday
        let n = cal.date(bySettingHour: 12, minute: 0, second: 0, of: noon)!
        #expect(RecentProjects.meta(sessionCount: 2, lastOpened: n.addingTimeInterval(-3600), now: n, calendar: cal) == "2 sessions · 1h ago")
        #expect(RecentProjects.meta(sessionCount: 1, lastOpened: n.addingTimeInterval(-5 * 3600), now: n, calendar: cal) == "1 session · today")
        #expect(RecentProjects.meta(sessionCount: 0, lastOpened: n.addingTimeInterval(-24 * 3600), now: n, calendar: cal) == "yesterday")
        #expect(RecentProjects.meta(sessionCount: 0, lastOpened: n.addingTimeInterval(-3 * 86400), now: n, calendar: cal) == "3d ago")
        #expect(RecentProjects.meta(sessionCount: 0, lastOpened: n.addingTimeInterval(-8 * 86400), now: n, calendar: cal) == "1w ago")
        #expect(RecentProjects.meta(sessionCount: 0, lastOpened: n.addingTimeInterval(-20), now: n, calendar: cal) == "just now")
    }

    @Test func quickSessionNames() {
        #expect(SessionNaming.unique(SessionNaming.quickSessionName, existing: ["Quick session"]) == "Quick session 2")
    }
}

@Suite struct MigrationTests {
    func layout() -> (home: URL, paths: AppPaths) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-home-\(UUID().uuidString)")
        return (home, AppPaths.standard(environment: [:], home: home))
    }

    /// 0 = "Flamingo", 1 = "Terminal Flamingo".
    @Test(arguments: [0, 1]) func movesDataAndRewritesOldHookEntries(previousName: Int) throws {
        let (home, paths) = layout()
        let fm = FileManager.default
        #expect(paths.legacySupportDirectories.map(\.lastPathComponent) == ["Flamingo", "TerminalFlamingo"])
        let legacy = paths.legacySupportDirectories[previousName]
        try fm.createDirectory(at: legacy, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: legacy.appendingPathComponent("sessions.json"))
        // settings.json as the old app wrote it, plus an unrelated user hook and key.
        let oldCommand = "\"\(legacy.appendingPathComponent("hook.sh").path)\""
        var hooks: [String: Any] = [:]
        for e in HookInstaller.events { hooks[e] = [["hooks": [["type": "command", "command": oldCommand]]]] }
        hooks["Stop"] = (hooks["Stop"] as! [[String: Any]]) + [["hooks": [["type": "command", "command": "say done"]]]]
        try fm.createDirectory(at: paths.claudeDirectory, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["hooks": hooks, "model": "opus"]).write(to: paths.claudeSettings)

        let installer = HookInstaller(paths: paths)
        #expect(installer.hasStaleEntries())
        #expect(!installer.isInstalled()) // old path does not count as installed

        let r = LegacyMigration.run(paths: paths)
        #expect(r == LegacyMigration.Result(movedData: true, rewroteHooks: true))
        #expect(!fm.fileExists(atPath: legacy.path))
        #expect(fm.fileExists(atPath: paths.sessionsFile.path))
        #expect(installer.isInstalled())
        #expect(!installer.hasStaleEntries())
        let s = try JSONSerialization.jsonObject(with: Data(contentsOf: paths.claudeSettings)) as! [String: Any]
        #expect(s["model"] as? String == "opus")
        let h = s["hooks"] as! [String: Any]
        for e in HookInstaller.events {
            let cmds = (h[e] as! [[String: Any]]).flatMap { ($0["hooks"] as! [[String: Any]]).map { $0["command"] as! String } }
            #expect(!cmds.contains(oldCommand))
            #expect(cmds.filter { $0 == installer.hookCommand }.count == 1)
        }
        #expect(String(decoding: try Data(contentsOf: paths.hookScript), as: UTF8.self).contains("BUBBLEGUM_SESSION_ID"))
        _ = home
    }

    @Test func doesNothingWhenAlreadyMigrated() {
        let (_, paths) = layout()
        #expect(LegacyMigration.run(paths: paths) == LegacyMigration.Result())
    }

    @Test(arguments: ["tf", "flamingo"]) func parsesEventsFromBeforeTheRename(key: String) {
        let id = UUID()
        let e = HookEvent.parse(Data(#"{"\#(key)":"\#(id.uuidString)","payload":{"hook_event_name":"Stop"}}"#.utf8))
        #expect(e?.appSessionId == id)
        #expect(e?.kind == .stop)
    }

    @Test func newestPreviousFolderWins() throws {
        let (_, paths) = layout()
        let fm = FileManager.default
        for (i, dir) in paths.legacySupportDirectories.enumerated() {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try Data("\(i)".utf8).write(to: dir.appendingPathComponent("marker"))
        }
        #expect(LegacyMigration.run(paths: paths).movedData)
        #expect(String(decoding: try Data(contentsOf: paths.supportDirectory.appendingPathComponent("marker")), as: UTF8.self) == "0")
    }
}

@Suite struct ModelInfoTests {
    @Test func displayNames() {
        #expect(ModelInfo.displayName(for: "claude-opus-5-5") == "Opus 5.5")
        #expect(ModelInfo.displayName(for: "claude-sonnet-5-5") == "Sonnet 5.5")
        #expect(ModelInfo.displayName(for: "claude-fable-5-2") == "Fable 5.2")
        #expect(ModelInfo.displayName(for: "claude-haiku-4-5-20251001") == "Haiku 4.5")
        #expect(ModelInfo.displayName(for: "claude-3-5-sonnet-20241022") == "Sonnet 3.5")
        #expect(ModelInfo.displayName(for: "claude-opus-5-5[1m]") == "Opus 5.5 (1M)")
        #expect(ModelInfo.displayName(for: "claude-opus-4-20250514") == "Opus 4")
    }

    @Test func effortLevels() {
        #expect(ModelInfo(model: "m", effort: "low").effortLevel == 1)
        #expect(ModelInfo(model: "m", effort: "high").effortLevel == 3)
        #expect(ModelInfo(model: "m", effort: "high").effortLabel == "High")
        #expect(ModelInfo(model: "m", effort: "xhigh").effortLabel == "Extra high")
        #expect(ModelInfo(model: "m", effort: "max").effortLevel == 5)
        #expect(ModelInfo(model: "m").effortLevel == nil)
    }

    @Test func readsLatestFromTranscriptTail() throws {
        let lines = [
            #"{"type":"assistant","message":{"model":"claude-sonnet-5-5"},"effort":"low"}"#,
            #"{"type":"user","message":{"content":"hi"}}"#,
            #"{"type":"assistant","message":{"model":"claude-opus-5-5"},"effort":"high","perTurnEffort":"high"}"#,
            #"{"type":"assistant","message":{"model":"<synthetic>"}}"#,
            #"{"type":"last-prompt"}"#,
            "not json",
        ]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-transcript-\(UUID()).jsonl")
        try Data(lines.joined(separator: "\n").utf8).write(to: url)
        #expect(ModelInfo.latest(inTranscript: url) == ModelInfo(model: "claude-opus-5-5", effort: "high"))
        // A small tail window that starts mid-line still finds a complete record.
        #expect(ModelInfo.latest(inTranscript: url, tailBytes: 200)?.model == "claude-opus-5-5")
        #expect(ModelInfo.latest(inTranscript: url.appendingPathExtension("missing")) == nil)
    }

    @Test func apiRequestRecordAlsoWorks() {
        let tail = Data(#"{"type":"api-request","params":{"model":"claude-opus-5-5","output_config":{"effort":"medium"}}}"#.utf8)
        #expect(ModelInfo.latest(inTranscriptTail: tail) == ModelInfo(model: "claude-opus-5-5", effort: "medium"))
    }

    @Test func hookEventCarriesTranscriptAndUpdatesSession() {
        let id = UUID()
        let e = HookEvent.parse(Data(#"{"bubblegum":"\#(id.uuidString)","payload":{"hook_event_name":"Stop","transcript_path":"/tmp/t.jsonl"}}"#.utf8))
        #expect(e?.transcriptPath == "/tmp/t.jsonl")
        var s = Session(id: id, name: "x", directory: "/x", status: .working)
        var ev = e!
        ev.modelInfo = ModelInfo(model: "claude-opus-5-5", effort: "high")
        SessionReducer.apply(ev, to: &s, isFocused: true)
        #expect(s.modelInfo?.displayModel == "Opus 5.5")
        // Events without model info keep the last known value.
        SessionReducer.apply(HookEvent(appSessionId: id, kind: .userPromptSubmit), to: &s, isFocused: true)
        #expect(s.modelInfo?.effort == "high")
    }

    @Test func modelInfoIsPersisted() throws {
        var s = Session(name: "x", directory: "/x")
        s.modelInfo = ModelInfo(model: "claude-opus-5-5", effort: "high")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-mi-\(UUID()).json")
        try PersistedState(sessions: [s]).save(to: url)
        #expect(PersistedState.load(from: url)?.sessions.first?.modelInfo == s.modelInfo)
    }
}

@Suite struct SessionStartModelTests {
    @Test func sessionStartShowsModelBeforeFirstAnswer() {
        let id = UUID()
        // Real SessionStart payload shape (captured from Claude Code).
        let json = #"{"bubblegum":"\#(id.uuidString)","payload":{"session_id":"72700620","transcript_path":"/nope.jsonl","cwd":"/x","hook_event_name":"SessionStart","source":"startup","model":"claude-opus-5-5"}}"#
        let e = HookEvent.parse(Data(json.utf8))!
        #expect(e.payloadModel == "claude-opus-5-5")
        var s = Session(id: id, name: "x", directory: "/x", status: .starting)
        SessionReducer.apply(e, to: &s, isFocused: true)
        #expect(s.modelInfo == ModelInfo(model: "claude-opus-5-5", effort: nil))
    }

    @Test func effortIsKeptOnlyForTheSameModel() {
        let id = UUID()
        var s = Session(id: id, name: "x", directory: "/x", status: .idle)
        s.modelInfo = ModelInfo(model: "claude-opus-5-5", effort: "high")
        SessionReducer.apply(HookEvent(appSessionId: id, kind: .sessionStart, payloadModel: "claude-opus-5-5"), to: &s, isFocused: true)
        #expect(s.modelInfo?.effort == "high")
        SessionReducer.apply(HookEvent(appSessionId: id, kind: .sessionStart, payloadModel: "claude-sonnet-5-5"), to: &s, isFocused: true)
        #expect(s.modelInfo == ModelInfo(model: "claude-sonnet-5-5", effort: nil))
        // A resumed transcript with that model supplies the effort.
        var e = HookEvent(appSessionId: id, kind: .sessionStart, payloadModel: "claude-sonnet-5-5")
        e.modelInfo = ModelInfo(model: "claude-sonnet-5-5", effort: "low")
        SessionReducer.apply(e, to: &s, isFocused: true)
        #expect(s.modelInfo?.effort == "low")
    }

    @Test func transcriptExistence() throws {
        let projects = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-projects-\(UUID())")
        let dir = projects.appendingPathComponent("-Users-me-code-api")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("abc.jsonl"))
        #expect(ClaudeTranscripts.exists(sessionId: "abc", in: projects))
        #expect(!ClaudeTranscripts.exists(sessionId: "never-messaged", in: projects))
        #expect(!ClaudeTranscripts.exists(sessionId: "", in: projects))
        #expect(!ClaudeTranscripts.exists(sessionId: "../x", in: projects))
        let home = URL(fileURLWithPath: "/Users/me")
        #expect(ClaudeTranscripts.projectsDirectory(environment: [:], home: home).path == "/Users/me/.claude/projects")
        #expect(ClaudeTranscripts.projectsDirectory(environment: ["CLAUDE_CONFIG_DIR": "/cfg"], home: home).path == "/cfg/projects")
    }
}

@Suite struct TranscriptExporterTests {
    let utc = TimeZone(identifier: "UTC")!

    func jsonl(_ records: [[String: Any]]) -> Data {
        Data(records.map { String(data: try! JSONSerialization.data(withJSONObject: $0), encoding: .utf8)! }.joined(separator: "\n").utf8)
    }

    var sample: Data {
        jsonl([
            ["type": "ai-title", "aiTitle": "Fix the tests"],
            ["type": "user", "timestamp": "2026-11-27T10:41:00.000Z", "message": ["role": "user", "content": "run the tests please"]],
            ["type": "user", "isMeta": true, "message": ["content": [["type": "text", "text": "meta stuff"]]]],
            ["type": "assistant", "timestamp": "2026-11-27T10:41:05.000Z", "message": ["content": [["type": "thinking", "thinking": "secret"]]]],
            ["type": "assistant", "timestamp": "2026-11-27T10:41:06.000Z", "message": ["content": [["type": "text", "text": "Running them now."]]]],
            ["type": "assistant", "message": ["content": [["type": "tool_use", "id": "t1", "name": "Bash", "input": ["command": "npm test"]]]]],
            ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t1", "content": "42 passed ```inner```", "is_error": false]]]],
            ["type": "assistant", "message": ["content": [["type": "text", "text": "All **42** tests pass."]]]],
            ["type": "assistant", "isSidechain": true, "message": ["content": [["type": "text", "text": "subagent chatter"]]]],
            ["type": "user", "timestamp": "2026-11-27T10:45:00.000Z", "message": ["content": "<command-name>/model</command-name>\n<command-args>opus</command-args>"]],
            ["type": "user", "message": ["content": "<local-command-caveat>Caveat: ignore</local-command-caveat>"]],
            ["type": "user", "message": ["content": [["type": "text", "text": "thanks"], ["type": "image", "source": [:]]]]],
        ])
    }

    @Test func rendersConversation() {
        let md = TranscriptExporter.markdown(
            transcript: sample,
            metadata: .init(title: "API migration", directory: "/tmp/api", model: ModelInfo(model: "claude-opus-5-5", effort: "high"),
                            claudeSessionId: "abc", exportedAt: Date(timeIntervalSince1970: 1_800_000_000)),
            timeZone: utc)
        #expect(md.hasPrefix("# API migration\n"))
        #expect(md.contains("- **Model:** Opus 5.5 · High effort"))
        #expect(md.contains("- **Claude session:** `abc`"))
        #expect(md.contains("## You · 2026-11-27 10:41\n\nrun the tests please"))
        #expect(md.contains("## Claude · 2026-11-27 10:41\n\nRunning them now."))
        #expect(md.contains("<summary>Bash: npm test</summary>"))
        #expect(md.contains("**Output**\n\n````\n42 passed ```inner```\n````"))  // fence longer than inner backticks
        #expect(md.contains("All **42** tests pass."))
        #expect(md.contains("`/model opus`"))
        #expect(md.contains("thanks\n\n_[image]_"))
        #expect(!md.contains("secret"))
        #expect(!md.contains("meta stuff"))
        #expect(!md.contains("subagent chatter"))
        #expect(!md.contains("Caveat"))
        // One Claude heading for the whole answer (text + tool + text), then the next user turn.
        #expect(md.components(separatedBy: "## Claude").count == 2)
        #expect(md.components(separatedBy: "## You").count == 3)
        #expect(TranscriptExporter.aiTitle(transcript: sample) == "Fix the tests")
    }

    @Test func emptyTranscript() {
        let md = TranscriptExporter.markdown(transcript: Data(), metadata: .init(title: "x"), timeZone: utc)
        #expect(md.contains("_No messages in this session yet._"))
    }

    @Test func truncatesLongToolOutput() {
        let long = String(repeating: "a", count: TranscriptExporter.maxToolText + 10)
        let data = jsonl([
            ["type": "assistant", "message": ["content": [["type": "tool_use", "id": "t", "name": "Read", "input": ["file_path": "/x"]]]]],
            ["type": "user", "message": ["content": [["type": "tool_result", "tool_use_id": "t", "content": [["type": "text", "text": long]], "is_error": true]]]],
        ])
        let md = TranscriptExporter.markdown(transcript: data, metadata: .init(title: "x"), timeZone: utc)
        #expect(md.contains("**Error**"))
        #expect(md.contains("… (10 more characters)"))
        #expect(md.contains("<summary>Read: /x</summary>"))
    }

    @Test func fileNamesAndLookup() throws {
        #expect(TranscriptExporter.suggestedFileName(for: "API: v2/beta") == "API- v2-beta.md")
        #expect(TranscriptExporter.suggestedFileName(for: "  ") == "Session.md")
        let projects = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-proj-\(UUID())")
        let dir = projects.appendingPathComponent("-x")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        try Data().write(to: dir.appendingPathComponent("s1.jsonl"))
        #expect(ClaudeTranscripts.url(sessionId: "s1", in: projects)?.lastPathComponent == "s1.jsonl")
        #expect(ClaudeTranscripts.url(sessionId: "s2", in: projects) == nil)
    }
}

@Suite struct VersionTests {
    @Test func infoPlistMatchesAppVersion() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Info.plist"))
        let plist = try #require(try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any])
        // The release workflow bumps the version, so check its shape rather than a literal value.
        #expect(AppVersion.version.range(of: #"^[0-9]+\.[0-9]+\.[0-9]+(-[0-9A-Za-z.]+)?$"#, options: .regularExpression) != nil)
        #expect(Int(AppVersion.build) != nil)
        #expect(plist["CFBundleShortVersionString"] as? String == AppVersion.version)
        #expect(plist["CFBundleVersion"] as? String == AppVersion.build)
        #expect(plist["NSHumanReadableCopyright"] as? String == AppVersion.copyright)
        let license = try String(contentsOf: root.appendingPathComponent("LICENSE"), encoding: .utf8)
        #expect(license.hasPrefix("MIT License"))
    }
}

@Suite struct GitTests {
    @Test func parsesStatus() {
        let s = Git.parseStatus("""
        # branch.oid 1234567890abcdef
        # branch.head feat/session-hooks
        # branch.upstream origin/feat/session-hooks
        # branch.ab +2 -1
        1 .M N... 100644 100644 100644 abc abc Sources/a.swift
        2 R. N... 100644 100644 100644 abc abc R100 new.swift\told.swift
        ? notes.txt
        """)
        #expect(s == GitStatus(branch: "feat/session-hooks", head: "1234567", changes: 3, ahead: 2, behind: 1))
        #expect(s.displayName == "feat/session-hooks")
    }

    @Test func parsesDetachedAndInitial() {
        let d = Git.parseStatus("# branch.oid abcdef0123\n# branch.head (detached)\n")
        #expect(d.branch == nil && d.displayName == "abcdef0")
        let i = Git.parseStatus("# branch.oid (initial)\n# branch.head main\n")
        #expect(i.branch == "main" && i.head == "" && i.changes == 0)
    }

    @Test func parsesBranches() {
        let b = Git.parseBranches("""
        refs/heads/main\t1700000000\t\tMerge pull request #12
        refs/heads/feat/x\t1700000100\tahead 2, behind 1\tAdd x\twith tab
        refs/remotes/origin/HEAD\t1700000000\t\t
        refs/remotes/origin/release/0.1\t1690000000\t\tBump version
        refs/remotes/origin\t1690000000\t\t
        """)
        #expect(b.map(\.name) == ["main", "feat/x", "origin/release/0.1"])
        #expect(b[1].ahead == 2 && b[1].behind == 1 && b[1].subject == "Add x\twith tab")
        #expect(b[2].isRemote && b[2].localName == "release/0.1")
    }

    @Test func parsesReflog() {
        let names = Git.parseReflog("""
        checkout: moving from main to feat/x
        commit: something
        checkout: moving from fix/y to main
        checkout: moving from feat/x to fix/y
        """)
        #expect(names == ["feat/x", "main", "fix/y"])
    }

    @Test func groupsSections() {
        let b = ["a", "b", "c", "d", "e"].map { GitBranch(name: $0, isRemote: false) } + [GitBranch(name: "origin/a", isRemote: true)]
        let s = Git.sections(b, current: "a", recentNames: ["a", "d", "zzz"])
        #expect(s.current?.name == "a")
        #expect(s.recent.map(\.name) == ["d", "b", "c"])
        #expect(s.otherLocal.map(\.name) == ["e"])
        #expect(s.remote.map(\.name) == ["origin/a"])
        #expect(Git.filter(b, query: "A").map(\.name) == ["a", "origin/a"])
    }
}

@Suite struct GitIntegrationTests {
    @Test(.timeLimit(.minutes(1))) func largeStderrDoesNotDeadlock() throws {
        // 200 KB on stderr, well past the 64 KB pipe buffer, while stdout stays open.
        let r = try #require(Git.runProcess("/bin/sh", ["-c", "head -c 200000 /dev/zero | tr '\\0' e >&2; echo done"], in: "/tmp"))
        #expect(r.status == 0)
        #expect(r.out == "done\n")
        #expect(r.err.count == 200_000)
    }

    @Test func statusBranchesSwitchCreate() throws {
        guard Git.executable != nil else { return }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("bubblegum-git-\(UUID().uuidString)").path
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(atPath: dir) }
        #expect(Git.status(in: dir) == nil) // not a repo

        func git(_ args: String...) { _ = Git.run(args, in: dir) }
        git("init", "-q", "-b", "main")
        git("-c", "user.name=t", "-c", "user.email=t@example.com", "commit", "-q", "--allow-empty", "-m", "first")
        #expect(Git.status(in: dir)?.branch == "main")

        try Git.createBranch("feat/x", in: dir)
        #expect(Git.status(in: dir)?.branch == "feat/x")
        #expect(throws: GitError.self) { try Git.createBranch("bad name..", in: dir) }

        try "hi".write(toFile: dir + "/a.txt", atomically: true, encoding: .utf8)
        #expect(Git.status(in: dir)?.changes == 1)

        let main = try #require(Git.branches(in: dir).first { $0.name == "main" })
        #expect(main.subject == "first")
        try Git.switchTo(main, localNames: ["main", "feat/x"], in: dir)
        #expect(Git.status(in: dir)?.branch == "main")
        #expect(Git.recentlyCheckedOut(in: dir).prefix(2) == ["main", "feat/x"])
    }
}
