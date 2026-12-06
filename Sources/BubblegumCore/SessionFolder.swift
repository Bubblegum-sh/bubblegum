import Foundation

/// Whether a session's folder is there to start in (BUB-21).
public enum FolderState: Equatable, Sendable {
    case present
    /// Deleted, moved or renamed.
    case missing
    /// The folder is on a drive (`/Volumes/<name>/…`) that isn't connected right now.
    case driveNotConnected(name: String)
}

public enum SessionFolder {
    public static func state(of path: String, exists: (String) -> Bool = RecentProjects.directoryExists) -> FolderState {
        if exists(path) { return .present }
        let parts = (path as NSString).standardizingPath.split(separator: "/", omittingEmptySubsequences: true)
        if parts.count >= 2, parts[0] == "Volumes", !exists("/Volumes/" + parts[1]) {
            return .driveNotConnected(name: String(parts[1]))
        }
        return .missing
    }

    /// The closest folder above `path` that still exists: where "Locate folder…" starts looking.
    public static func nearestExistingAncestor(of path: String, exists: (String) -> Bool = RecentProjects.directoryExists) -> String? {
        var p = (path as NSString).standardizingPath
        while p != "/" && !p.isEmpty {
            p = (p as NSString).deletingLastPathComponent
            if exists(p) { return p }
        }
        return nil
    }

    public static func same(_ a: String, _ b: String) -> Bool {
        RecentProjects.normalize(a) == RecentProjects.normalize(b)
    }

    /// What the session's folder-not-found screen says happened.
    public static func explanation(for state: FolderState) -> String {
        switch state {
        case .driveNotConnected(let name):
            return "It's on the drive “\(name)”, which isn't connected. Connect it and try again, or locate the folder."
        case .missing, .present:
            return "It may have been moved, renamed or deleted. Locate it to continue here, or try again if it's back."
        }
    }
}
