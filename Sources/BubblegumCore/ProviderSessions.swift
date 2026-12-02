import Foundation

/// Codex's saved conversations: `$CODEX_HOME/sessions/YYYY/MM/DD/rollout-<local time>-<uuid>.jsonl`
/// (older ones may be `.jsonl.zst`). The first line is
/// `{"type":"session_meta","payload":{"id":"<uuid>","cwd":"/abs/path",…}}`. Codex creates the file
/// with the first prompt, not at launch, and has no way to choose the id up front.
public enum CodexSessions {
    public static func sessionsDirectory(_ paths: AppPaths) -> URL {
        paths.codexDirectory.appendingPathComponent("sessions", isDirectory: true)
    }

    static func isRollout(_ name: String) -> Bool {
        name.hasPrefix("rollout-") && (name.hasSuffix(".jsonl") || name.hasSuffix(".jsonl.zst"))
    }

    /// Whether `codex resume <id>` has a conversation to open.
    public static func exists(sessionId: String, paths: AppPaths) -> Bool {
        url(sessionId: sessionId, paths: paths, readableOnly: false) != nil
    }

    /// The conversation's rollout file. `readableOnly` skips compressed (`.zst`) ones.
    public static func url(sessionId: String, paths: AppPaths, readableOnly: Bool = true) -> URL? {
        guard LaunchCommand.isSafeId(sessionId) else { return nil }
        let id = sessionId.lowercased()
        guard let e = FileManager.default.enumerator(at: sessionsDirectory(paths), includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles]) else { return nil }
        for case let url as URL in e {
            let name = url.lastPathComponent.lowercased()
            guard isRollout(name), name.contains(id) else { continue }
            if readableOnly && !name.hasSuffix(".jsonl") { continue }
            return url
        }
        return nil
    }

    /// The first line's id and cwd.
    static func meta(of url: URL) -> (id: String, cwd: String)? {
        guard url.pathExtension == "jsonl", let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        guard let chunk = try? h.read(upToCount: 64 * 1024), !chunk.isEmpty else { return nil }
        let line = chunk.split(separator: 0x0A, maxSplits: 1, omittingEmptySubsequences: true).first ?? chunk[...]
        guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
              let payload = obj["payload"] as? [String: Any],
              let id = payload["id"] as? String, let cwd = payload["cwd"] as? String else { return nil }
        return (id, cwd)
    }

    /// The conversation a Codex session started at `launchedAt` in `directory` created: the earliest
    /// rollout created since then whose cwd is that folder and that no other session has claimed.
    public static func find(directory: String, launchedAt: Date, excluding claimed: Set<String>, paths: AppPaths,
                            now: Date = Date(), calendar: Calendar = .current) -> String? {
        let fm = FileManager.default
        let root = sessionsDirectory(paths)
        let want = (directory as NSString).standardizingPath
        let claimed = Set(claimed.map { $0.lowercased() })
        // Only the day folders from the launch day to today (local time, like Codex), at most 31.
        var days: [URL] = []
        var day = calendar.startOfDay(for: launchedAt)
        while day <= now && days.count < 31 {
            let c = calendar.dateComponents([.year, .month, .day], from: day)
            days.append(root.appendingPathComponent(String(format: "%04d/%02d/%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0), isDirectory: true))
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        var best: (date: Date, id: String)?
        for dir in days {
            guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.creationDateKey], options: [.skipsHiddenFiles]) else { continue }
            for url in files where isRollout(url.lastPathComponent) {
                let created = (try? url.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
                guard created >= launchedAt.addingTimeInterval(-2),
                      let m = meta(of: url), !claimed.contains(m.id.lowercased()),
                      (m.cwd as NSString).standardizingPath == want else { continue }
                if best == nil || created < best!.date { best = (created, m.id) }
            }
        }
        return best?.id
    }
}

/// Gemini CLI's saved conversations: `~/.gemini/tmp/<project>/chats/session-<UTC time>-<first 8 of id>.jsonl`
/// (older ones `.json`). The file is written when the session starts.
public enum GeminiSessions {
    public static func exists(sessionId: String, paths: AppPaths) -> Bool {
        guard LaunchCommand.isSafeId(sessionId), sessionId.count >= 8 else { return false }
        let fm = FileManager.default
        let suffix = "-" + sessionId.prefix(8).lowercased()
        let tmp = paths.geminiDirectory.appendingPathComponent("tmp", isDirectory: true)
        guard let projects = try? fm.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil) else { return false }
        for project in projects {
            let chats = project.appendingPathComponent("chats", isDirectory: true)
            guard let files = try? fm.contentsOfDirectory(at: chats, includingPropertiesForKeys: nil) else { continue }
            for url in files {
                let name = url.lastPathComponent.lowercased()
                guard name.hasPrefix("session-"), name.hasSuffix(suffix + ".jsonl") || name.hasSuffix(suffix + ".json") else { continue }
                // The file name only has 8 characters of the id: check the full id inside.
                if let h = try? FileHandle(forReadingFrom: url), let head = try? h.read(upToCount: 8 * 1024) {
                    try? h.close()
                    if String(decoding: head, as: UTF8.self).contains(sessionId) { return true }
                }
            }
        }
        return false
    }
}

/// How a session's CLI should start when it is opened (BUB-10).
public enum ProviderResume {
    /// - Parameters:
    ///   - resume: the user asked to continue (opening a Paused session, Restart, Resume);
    ///     false = a fresh conversation ("New session" on an ended one).
    ///   - claimedIds: other sessions' ids, so a Codex session never picks up a sibling's conversation.
    /// - Returns: the launch mode and the id to store now (nil = keep / not known yet).
    public static func plan(for s: Session, resume: Bool, claimedIds: Set<String>, paths: AppPaths,
                            claudeProjects: URL = ClaudeTranscripts.projectsDirectory(),
                            newId: () -> String = { UUID().uuidString.lowercased() }) -> (mode: LaunchMode, storeId: String?) {
        switch s.provider {
        case .terminal:
            // A fresh shell every time: there is no conversation to continue (BUB-19).
            return (.new(sessionId: nil), nil)
        case .claude, .gemini:
            // Resume only a conversation the CLI actually saved; otherwise name a new one up front.
            if resume, let id = s.providerSessionId,
               s.provider == .claude ? ClaudeTranscripts.exists(sessionId: id, in: claudeProjects) : GeminiSessions.exists(sessionId: id, paths: paths) {
                return (.resume(id: id), id)
            }
            let id = newId()
            return (.new(sessionId: id), id)
        case .codex:
            guard resume else { return (.new(sessionId: nil), nil) }
            if let id = s.providerSessionId {
                // Codex writes the conversation with the first prompt: no file = nothing to resume.
                return CodexSessions.exists(sessionId: id, paths: paths) ? (.resume(id: id), id) : (.new(sessionId: nil), nil)
            }
            guard let launched = s.launchedAt else { return (.new(sessionId: nil), nil) }
            if let found = CodexSessions.find(directory: s.directory, launchedAt: launched, excluding: claimedIds, paths: paths) {
                return (.resume(id: found), found)
            }
            // Its id never reached us (hooks not installed or not trusted yet): the latest
            // conversation in the folder. Codex starts a new one when there is none.
            return (.resumeLatest, nil)
        }
    }
}
