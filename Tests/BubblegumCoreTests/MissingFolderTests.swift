import Foundation
import Testing
@testable import BubblegumCore

/// BUB-21: sessions whose folder was deleted or moved.
@Suite struct MissingFolderTests {
    private func tempDir() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bub21-" + UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func paths() -> AppPaths {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("bub21-paths-" + UUID().uuidString, isDirectory: true)
        return AppPaths(
            supportDirectory: base.appendingPathComponent("Support", isDirectory: true),
            claudeDirectory: base.appendingPathComponent(".claude", isDirectory: true),
            codexDirectory: base.appendingPathComponent(".codex", isDirectory: true),
            geminiDirectory: base.appendingPathComponent(".gemini", isDirectory: true)
        )
    }

    // MARK: Folder state

    @Test func presentFolder() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(SessionFolder.state(of: dir.path) == .present)
    }

    @Test func deletedOrMovedFolder() throws {
        let dir = try tempDir()
        let moved = dir.deletingLastPathComponent().appendingPathComponent(dir.lastPathComponent + "-moved")
        try FileManager.default.moveItem(at: dir, to: moved)
        defer { try? FileManager.default.removeItem(at: moved) }
        #expect(SessionFolder.state(of: dir.path) == .missing)
    }

    @Test func aFileIsNotAFolder() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("f.txt")
        try Data().write(to: file)
        #expect(SessionFolder.state(of: file.path) == .missing)
    }

    @Test func folderOnADisconnectedDrive() {
        let exists: (String) -> Bool = { $0 == "/Volumes" || $0 == "/Volumes/Work" }
        #expect(SessionFolder.state(of: "/Volumes/Backup/code/api", exists: exists) == .driveNotConnected(name: "Backup"))
        // The drive is there, the folder isn't.
        #expect(SessionFolder.state(of: "/Volumes/Work/code/api", exists: exists) == .missing)
        #expect(SessionFolder.state(of: "/Users/me/code/api", exists: exists) == .missing)
    }

    @Test func locateStartsInTheNearestFolderThatExists() {
        let exists: (String) -> Bool = { ["/", "/Users", "/Users/me", "/Users/me/code"].contains($0) }
        #expect(SessionFolder.nearestExistingAncestor(of: "/Users/me/code/api/src", exists: exists) == "/Users/me/code")
        #expect(SessionFolder.nearestExistingAncestor(of: "/Volumes/Backup/api", exists: { $0 == "/" }) == "/")
    }

    @Test func sameFolderIgnoresTrailingSlashesAndDots() {
        #expect(SessionFolder.same("/Users/me/code/api/", "/Users/me/code/./api"))
        #expect(!SessionFolder.same("/Users/me/code/api", "/Users/me/code/api2"))
    }

    // MARK: Status

    @Test func folderMissingIsNotRunning() {
        #expect(SessionStatus.folderMissing.label == "Folder not found")
        #expect(!SessionStatus.folderMissing.isRunning)
    }

    @Test func rowAndDetailLines() {
        var s = Session(name: "api", directory: NSHomeDirectory() + "/code/api", status: .folderMissing)
        #expect(s.rowStatus == "Folder not found")
        #expect(s.subtitle == "Folder not found · ~/code/api")
        // A terminal session's row shows it too (otherwise it is just "Terminal").
        s.provider = .terminal
        #expect(s.rowStatus == "Folder not found")
        #expect(s.subtitle == "Folder not found · ~/code/api")
    }

    // MARK: Locate folder…

    @Test func claudeKeepsItsConversation() {
        var s = Session(name: "api", directory: "/old/api", provider: .claude, providerSessionId: "abc", status: .folderMissing)
        s.folderGone = true
        let kept = s.relocate(to: "/new/api")
        #expect(kept)
        #expect(s.directory == "/new/api")
        #expect(s.providerSessionId == "abc")
        #expect(s.status == .paused)
        #expect(!s.folderGone)
    }

    @Test func codexKeepsAKnownConversation() {
        var s = Session(name: "api", directory: "/old/api", provider: .codex, providerSessionId: "abc", status: .folderMissing)
        s.launchedAt = Date()
        let kept = s.relocate(to: "/new/api")
        #expect(kept)
        #expect(s.providerSessionId == "abc")
        #expect(s.launchedAt != nil)
    }

    @Test func codexWithoutAnIdStartsFreshInsteadOfTheNewFoldersLatest() {
        var s = Session(name: "api", directory: "/old/api", provider: .codex, status: .folderMissing)
        s.launchedAt = Date()
        let kept = s.relocate(to: "/new/api")
        #expect(kept)
        #expect(s.launchedAt == nil)
        let plan = ProviderResume.plan(for: s, resume: true, claimedIds: [], paths: paths())
        #expect(plan.mode == .new(sessionId: nil))
    }

    @Test func geminiStartsANewConversationAndSaysSo() {
        var s = Session(name: "api", directory: "/old/api", provider: .gemini, providerSessionId: "abc", status: .folderMissing)
        let kept = s.relocate(to: "/new/api")
        #expect(!kept)
        #expect(s.providerSessionId == nil)
        // Nothing saved yet: nothing to lose, nothing to say.
        var fresh = Session(name: "api", directory: "/old/api", provider: .gemini, status: .folderMissing)
        let freshKept = fresh.relocate(to: "/new/api")
        #expect(freshKept)
    }

    @Test func terminalSessionKeepsItsLastAgentsConversation() {
        var s = Session(name: "api", directory: "/old/api", provider: .terminal, providerSessionId: "abc", status: .folderMissing)
        s.lastAgent = .gemini
        let kept = s.relocate(to: "/new/api")
        #expect(kept)
        #expect(s.providerSessionId == "abc")
    }

    @Test func aRunningSessionKeepsItsStatus() {
        var s = Session(name: "api", directory: "/old/api", status: .working)
        s.folderGone = true
        s.relocate(to: "/new/api")
        #expect(s.status == .working)
        #expect(!s.folderGone)
    }
}
