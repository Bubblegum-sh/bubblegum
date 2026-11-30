import Foundation

/// One event written by `hook.sh`: `{"bubblegum": "<BUBBLEGUM_SESSION_ID>", "payload": <hook JSON>}`.
/// The payload comes from Claude Code, Codex or Gemini CLI; their event names map onto the same kinds.
/// Files from before the renames use the key `"flamingo"` or `"tf"`; all are accepted.
public struct HookEvent: Equatable, Sendable {
    public enum Kind: String, Sendable {
        case sessionStart = "SessionStart"
        case userPromptSubmit = "UserPromptSubmit"
        case notification = "Notification"
        case stop = "Stop"

        /// Claude Code's names, plus Codex (`PermissionRequest`) and Gemini CLI (`BeforeAgent`,
        /// `AfterAgent`) equivalents.
        public init?(eventName: String) {
            switch eventName {
            case "SessionStart": self = .sessionStart
            case "UserPromptSubmit", "BeforeAgent": self = .userPromptSubmit
            case "Notification", "PermissionRequest": self = .notification
            case "Stop", "AfterAgent": self = .stop
            default: return nil
            }
        }
    }

    public var appSessionId: UUID
    public var kind: Kind?
    public var rawEventName: String?
    public var providerSessionId: String?
    public var cwd: String?
    public var message: String?
    public var transcriptPath: String?
    /// The model Claude Code reports in the payload (SessionStart has it, before any answer).
    public var payloadModel: String?
    /// Filled in off the main thread from the transcript's tail (see `HookEventWatcher`).
    public var modelInfo: ModelInfo?

    public init(appSessionId: UUID, kind: Kind?, rawEventName: String? = nil, providerSessionId: String? = nil, cwd: String? = nil, message: String? = nil, transcriptPath: String? = nil, payloadModel: String? = nil, modelInfo: ModelInfo? = nil) {
        self.appSessionId = appSessionId
        self.kind = kind
        self.rawEventName = rawEventName ?? kind?.rawValue
        self.providerSessionId = providerSessionId
        self.cwd = cwd
        self.message = message
        self.transcriptPath = transcriptPath
        self.payloadModel = payloadModel
        self.modelInfo = modelInfo
    }

    /// Parses an event file. Returns nil for malformed files or a missing/invalid `tf` id.
    public static func parse(_ data: Data) -> HookEvent? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = (obj["bubblegum"] ?? obj["flamingo"] ?? obj["tf"]) as? String,
              let id = UUID(uuidString: raw) else { return nil }
        let payload = obj["payload"] as? [String: Any] ?? [:]
        let name = payload["hook_event_name"] as? String
        let sid = (payload["session_id"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return HookEvent(
            appSessionId: id,
            kind: name.flatMap(Kind.init(eventName:)),
            rawEventName: name,
            providerSessionId: sid,
            cwd: payload["cwd"] as? String,
            message: (payload["message"] as? String) ?? permissionMessage(payload),
            transcriptPath: payload["transcript_path"] as? String,
            payloadModel: (payload["model"] as? String).flatMap { $0.isEmpty ? nil : $0 }
        )
    }
}

/// Codex's PermissionRequest has no message: "Needs permission: <command>" from its tool input.
private func permissionMessage(_ payload: [String: Any]) -> String? {
    guard payload["hook_event_name"] as? String == "PermissionRequest" else { return nil }
    let input = payload["tool_input"] as? [String: Any]
    let command: String? = {
        if let c = input?["command"] as? String { return c }
        if let parts = input?["command"] as? [String] {
            // ["bash", "-lc", "npm i"] → "npm i"
            if parts.count == 3, parts[1] == "-lc" || parts[1] == "-c" { return parts[2] }
            return parts.joined(separator: " ")
        }
        return nil
    }()
    let what = command ?? (payload["tool_name"] as? String)
    return what.map { "Needs permission: " + $0 } ?? "Needs permission"
}

/// What the app should tell the user after an event.
public struct SessionAlert: Equatable, Sendable {
    public enum Kind: Equatable, Sendable { case done, needsAnswer }
    public var sessionId: UUID
    public var kind: Kind
    public var title: String
    public var subtitle: String
    public var body: String
}

public enum SessionReducer {
    /// Applies a hook event to a session (section 6 of the spec).
    /// - Parameter isFocused: the app is active and this session is selected.
    /// - Returns: the alert to post, if any (N-3, N-7).
    @discardableResult
    public static func apply(_ event: HookEvent, to s: inout Session, isFocused: Bool, now: Date = Date()) -> SessionAlert? {
        if let sid = event.providerSessionId { s.providerSessionId = sid }
        if let current = event.payloadModel {
            // The payload names the model now in use; effort is only known from an answer with that model.
            let effort = [event.modelInfo, s.modelInfo].compactMap { $0 }.first { $0.model == current }?.effort
            s.modelInfo = ModelInfo(model: current, effort: effort)
        } else if let info = event.modelInfo {
            s.modelInfo = info
        }
        s.lastActivity = now
        guard let kind = event.kind else { return nil }

        switch kind {
        case .sessionStart:
            // No status change, except that "Starting…" means "no hook event yet":
            // once Claude reports in, it is waiting for the user's first prompt.
            if s.status == .starting { s.status = .idle }
            return nil

        case .userPromptSubmit:
            s.status = .working
            s.lastMessage = nil
            return nil

        case .notification:
            let message = event.message ?? "\(s.provider.descriptor.displayName) needs your attention"
            if s.status == .idle {
                // N-7: Claude's idle reminder. Update the message, don't notify again.
                s.lastMessage = message
                return nil
            }
            s.status = .waiting
            s.lastMessage = message
            if isFocused { return nil }
            s.unread = true
            return SessionAlert(sessionId: s.id, kind: .needsAnswer, title: s.name, subtitle: "Needs your answer", body: message)

        case .stop:
            s.status = .idle
            s.lastMessage = nil
            if isFocused { return nil }
            s.unread = true
            return SessionAlert(sessionId: s.id, kind: .done, title: s.name, subtitle: "Done", body: "\(s.provider.descriptor.displayName) finished and is waiting for your next task")
        }
    }
}
