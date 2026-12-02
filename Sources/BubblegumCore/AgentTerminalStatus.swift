import Foundation

/// The status an agent CLI reports through its terminal: Codex writes
/// `ESC ] 7501 ; state=<state>:app=codex[:kind=<kind>] BEL` whenever its turn state changes.
/// It comes from the very process the session runs, so it can never name another session, and
/// it also covers what Codex's hooks miss: no `Stop` after an interrupted turn or a refused
/// permission, and no hook at all before the first prompt.
public struct AgentTerminalStatus: Equatable, Sendable {
    /// The OSC code Codex uses.
    public static let oscCode = 7501

    public enum State: String, Sendable {
        /// Waiting for the user's next prompt (at launch, or after an interrupted turn).
        case idle
        case working
        /// Waiting on the user mid-turn: a permission prompt (`kind=permission`) or a question.
        case blocked
        /// The turn finished.
        case done
    }

    public var state: State
    /// "codex".
    public var app: String?
    /// "permission" while `blocked` on an approval.
    public var kind: String?

    public init(state: State, app: String? = nil, kind: String? = nil) {
        self.state = state
        self.app = app
        self.kind = kind
    }

    /// The agent that sent it, when it names one we know.
    public var agent: ProviderID? { app.flatMap { ProviderID(rawValue: $0) }.flatMap { $0.isAgent ? $0 : nil } }

    /// Parses an OSC 7501 payload such as `state=blocked:app=codex:kind=permission`.
    /// nil for an unknown or missing state.
    public static func parse(_ payload: String) -> AgentTerminalStatus? {
        var fields: [String: String] = [:]
        for part in payload.split(separator: ":") {
            let kv = part.split(separator: "=", maxSplits: 1)
            guard kv.count == 2 else { continue }
            fields[String(kv[0]).trimmingCharacters(in: .whitespaces)] = String(kv[1]).trimmingCharacters(in: .whitespaces)
        }
        guard let state = fields["state"].flatMap(State.init(rawValue:)) else { return nil }
        return AgentTerminalStatus(state: state, app: fields["app"], kind: fields["kind"])
    }

    public static func parse(_ payload: ArraySlice<UInt8>) -> AgentTerminalStatus? {
        parse(String(decoding: payload, as: UTF8.self))
    }

    /// Row subtitle while `blocked`, until a hook brings the exact request.
    var defaultMessage: String { kind == "permission" ? "Needs permission" : "Needs your answer" }
}

extension SessionReducer {
    /// Applies a status the agent reported through the terminal. From then on it is the
    /// session's status source; its hooks only add the conversation id, model and messages.
    @discardableResult
    public static func apply(_ report: AgentTerminalStatus, to s: inout Session, isFocused: Bool, now: Date = Date()) -> SessionAlert? {
        s.statusFromTerminal = true
        s.lastActivity = now
        let name = s.currentProvider.descriptor.displayName
        switch report.state {
        case .working:
            if s.status != .working {
                s.status = .working
                s.lastMessage = nil
            }
            return nil

        case .idle:
            // Launch, or a turn that ended without finishing (Esc, a refused permission).
            s.status = .idle
            s.lastMessage = nil
            return nil

        case .blocked:
            guard s.status != .waiting else { return nil }
            s.status = .waiting
            let message = s.lastMessage ?? report.defaultMessage
            s.lastMessage = message
            if isFocused { return nil }
            s.unread = true
            return SessionAlert(sessionId: s.id, kind: .needsAnswer, title: s.name, subtitle: "Needs your answer", body: message)

        case .done:
            let wasBusy = s.status == .working || s.status == .waiting
            s.status = .idle
            s.lastMessage = nil
            guard wasBusy, !isFocused else { return nil }
            s.unread = true
            return SessionAlert(sessionId: s.id, kind: .done, title: s.name, subtitle: "Done", body: "\(name) finished and is waiting for your next task")
        }
    }
}
