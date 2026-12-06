import AppKit
import SwiftUI
import BubblegumCore

struct SessionDetailView: View {
    /// Space between the terminal text and the window on the left and right.
    static let terminalInset: CGFloat = 22

    @EnvironmentObject private var store: SessionStore
    @EnvironmentObject private var settings: AppSettings
    @Environment(\.theme) private var theme
    @State private var branchOpen = false

    var body: some View {
        VStack(spacing: 0) {
            header
                .frame(height: 52)
                .background(theme.windowC)
                .overlay(alignment: .bottom) { Rectangle().fill(theme.borderC).frame(height: 1) }

            ZStack(alignment: .bottom) {
                theme.terminalC
                if let s = store.selected, s.status == .folderMissing {
                    FolderMissingView(session: s)
                } else if let s = store.selected {
                    TerminalHost(
                        sessionId: s.id,
                        status: s.status,
                        focusToken: store.terminalFocusRequest,
                        holdFocus: store.renamingId != nil || store.renamingGroupId != nil,
                        registry: store.terminals
                    )
                    // BUB-34: live dictation at the cursor, in the terminal's own coordinates.
                    .overlay(alignment: .topLeading) { DictationInlineLayer(sessionId: s.id) }
                    .padding(.top, s.notice == nil ? 18 : 64)
                    .padding(.horizontal, Self.terminalInset)
                    .padding(.bottom, s.status == .ended ? 64 : 16)
                    .accessibilityLabel("Terminal")

                    if s.status == .ended {
                        EndedBar(session: s)
                    } else {
                        DictationPanelLayer()
                    }
                    if let notice = s.notice {
                        NoticeBar(text: notice) { store.dismissNotice(s.id) }
                            .frame(maxHeight: .infinity, alignment: .top)
                    }
                } else {
                    emptyState
                }
            }

            if settings.dictationEnabled, let s = store.selected, s.status != .ended, s.status != .folderMissing {
                DictationBar()
            }
        }
        .overlayPreferenceValue(BranchPillAnchorKey.self) { branchSwitcher($0) }
        .onChange(of: store.selectedId) { _, _ in branchOpen = false }
    }

    /// The branch switcher, opened under the branch pill; a click anywhere else closes it.
    @ViewBuilder
    private func branchSwitcher(_ anchor: Anchor<CGRect>?) -> some View {
        if branchOpen, let anchor {
            GeometryReader { proxy in
                let pill = proxy[anchor]
                let width: CGFloat = 370
                let x = min(max(pill.midX - width / 2, 8), proxy.size.width - width - 8)
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { closeBranchSwitcher() }
                        .accessibilityHidden(true)
                    BranchSwitcherPanel(git: store.git, close: closeBranchSwitcher)
                        .offset(x: x, y: pill.maxY + 6)
                }
            }
        }
    }

    private func closeBranchSwitcher() {
        branchOpen = false
        store.focusTerminal()
    }

    // MARK: Toolbar (N-2)

    @ViewBuilder
    private var header: some View {
        HStack(spacing: 10) {
            if let s = store.selected {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 8) {
                        if store.renamingId == s.id && store.renamingInHeader {
                            RenameField(initial: s.name, font: TFFont.toolbarTitle) { name in
                                store.commitRename(s.id, to: name)
                            } onCancel: {
                                store.cancelRename()
                            }
                            .frame(maxWidth: 320)
                            .id(s.id)
                        } else {
                            Text(s.name)
                                .font(TFFont.toolbarTitle)
                                .lineLimit(1)
                                .contentShape(Rectangle())
                                .onTapGesture(count: 2) { store.beginRename(s.id, inHeader: true) }
                                .help("Double-click to rename")
                                .accessibilityAction(named: "Rename") { store.beginRename(s.id, inHeader: true) }
                        }
                        // The session's group, right after its name (archived sessions too).
                        if let g = store.group(s.groupId) {
                            GroupChip(group: g, sessionId: s.id)
                        }
                    }
                    if s.status == .folderMissing || s.folderGone {
                        folderWarning(s)
                    } else {
                        Text(pathLine(s))
                            .font(TFFont.path)
                            .foregroundStyle(theme.text2)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
                .layoutPriority(1)
                WindowDragArea().frame(maxWidth: .infinity)
                BranchPill(git: store.git, isOpen: $branchOpen)
                if s.isTerminal {
                    // BUB-19: what runs now: the shell, or the agent started in it.
                    if let agent = s.activeAgent {
                        AgentChip(agent: agent, info: s.modelInfo)
                    } else {
                        ShellChip()
                    }
                } else if let info = s.modelInfo {
                    ModelPill(info: info)
                }
            } else {
                WindowDragArea()
            }
        }
        .padding(.leading, 18)
        .padding(.trailing, 18)
    }

    /// BUB-21: "⚠ Folder not found · ~/code/api". While the session still runs, its commands
    /// fail: say so, and offer to point it at the folder's new place.
    private func folderWarning(_ s: Session) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 9))
            Text("Folder not found · " + s.displayPath + (s.folderGone ? " · commands here will fail" : ""))
                .lineLimit(1)
                .truncationMode(.middle)
            if s.folderGone {
                Button("Locate Folder…") { store.locateFolder(s.id) }
                    .buttonStyle(.link)
                    .font(TFFont.path)
            }
        }
        .font(TFFont.path)
        .foregroundStyle(theme.statusC(.folderMissing))
        .help(s.folderGone ? "The folder was moved or deleted while this session runs" : "The session's folder isn't there")
        .accessibilityElement(children: .combine)
    }

    private func pathLine(_ s: Session) -> String {
        var line = s.displayPath
        if s.isTerminal {
            // "~/code/bubblegum · zsh · swift test", "~/code/bubblegum · claude".
            if let agent = s.activeAgent { return line + " · " + agent.descriptor.executable }
            line += " · " + LaunchCommand.shellName()
            if s.status == .running, let command = s.foregroundCommand { line += " · " + command }
            return line
        }
        if let id = s.providerSessionId {
            let resume = s.provider == .codex ? " resume " : " --resume "
            line += " · \(s.provider.descriptor.executable)\(resume)\(id.prefix(4))…"
        }
        return line
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Text("No sessions yet — ⌘T to start one")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(theme.text2)
            Button("New Session…") { store.showNewSessionSheet() }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Model and reasoning effort from the session's last answer (read from its transcript).
struct ModelPill: View {
    let info: ModelInfo
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 8) {
            Burst()
                .stroke(theme.accentC, style: StrokeStyle(lineWidth: 1.4, lineCap: .round))
                .frame(width: 12, height: 12)
                .accessibilityHidden(true)
            Text(info.displayModel)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.text1)
                .lineLimit(1)
            if let level = info.effortLevel, let label = info.effortLabel {
                Rectangle().fill(theme.borderC).frame(width: 1, height: 12)
                EffortBars(level: level)
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(theme.text2)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .overlay(Capsule().stroke(theme.borderC, lineWidth: 1))
        .fixedSize()
        .help("Model and reasoning effort of the last answer")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var t = "Model \(info.displayModel)"
        if let label = info.effortLabel { t += ", \(label.lowercased()) effort" }
        return t
    }
}

/// BUB-19: a terminal session at its shell: `>_ zsh`.
struct ShellChip: View {
    @Environment(\.theme) private var theme

    var body: some View {
        let shell = LaunchCommand.shellName()
        HStack(spacing: 7) {
            Text(">_")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
            Text(shell)
                .font(.system(size: 11))
        }
        .foregroundStyle(theme.text2)
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .overlay(Capsule().stroke(theme.borderC, lineWidth: 1))
        .fixedSize()
        .help("Plain \(shell), no agent")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Shell: \(shell)")
    }
}

/// BUB-19: an agent running in a terminal session: `cl Opus 5.5 · High effort`, pink border.
/// Before its first answer only the agent's name is known.
struct AgentChip: View {
    let agent: ProviderID
    let info: ModelInfo?
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 7) {
            ProviderTagText(provider: agent)
            Text(info?.displayModel ?? agent.descriptor.displayName)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(theme.text1)
                .lineLimit(1)
            if let label = info?.effortLabel {
                Rectangle().fill(theme.borderC).frame(width: 1, height: 12)
                Text(label + " effort")
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text2)
                    .lineLimit(1)
            }
        }
        .padding(.vertical, 4)
        .padding(.horizontal, 10)
        .overlay(Capsule().stroke(theme.accentC, lineWidth: 1))
        .fixedSize()
        .help(info == nil ? "\(agent.descriptor.fullName) is running in this terminal" : "Model and effort for this session")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var accessibilityText: String {
        var t = "\(agent.descriptor.fullName) running"
        if let info { t += ", model \(info.displayModel)" }
        if let label = info?.effortLabel { t += ", \(label.lowercased()) effort" }
        return t
    }
}

/// Five rising bars; the first `level` are filled in accent.
struct EffortBars: View {
    let level: Int
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .bottom, spacing: 2) {
            ForEach(1...ModelInfo.effortLevels.count, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1)
                    .fill(i <= level ? theme.accentC : theme.text3.opacity(0.35))
                    .frame(width: 3, height: 4 + CGFloat(i) * 1.6)
            }
        }
        .frame(height: 12, alignment: .bottom)
    }
}

/// A small eight-ray starburst.
private struct Burst: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let outer = min(rect.width, rect.height) / 2
        let inner = outer * 0.38
        for i in 0..<8 {
            let a = Double(i) * .pi / 4
            p.move(to: CGPoint(x: c.x + inner * cos(a), y: c.y + inner * sin(a)))
            p.addLine(to: CGPoint(x: c.x + outer * cos(a), y: c.y + outer * sin(a)))
        }
        return p
    }
}

/// BUB-21: in place of the terminal when the session's folder is gone. Nothing was started.
struct FolderMissingView: View {
    let session: Session
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "folder.badge.questionmark")
                    .font(.system(size: 20))
                    .foregroundStyle(theme.statusC(.folderMissing))
                Text("Folder not found")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(theme.text1)
            }
            Text(session.displayPath)
                .font(.system(size: 12, design: .monospaced))
                .foregroundStyle(theme.text1)
                .textSelection(.enabled)
                .lineLimit(2)
                .truncationMode(.middle)
            Text(SessionFolder.explanation(for: SessionFolder.state(of: session.directory)) + " " + conversationNote)
                .font(.system(size: 12))
                .foregroundStyle(theme.text2)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Locate Folder…") { store.locateFolder(session.id) }
                    .keyboardShortcut(.defaultAction)
                    .help("Choose where the folder is now; the session continues there")
                Button("Try Again") { store.retryFolder(session.id) }
                    .help("Check again, e.g. after reconnecting a drive")
                Spacer().frame(width: 12)
                if canExport {
                    Button("Export…") { store.exportSession(session.id) }
                        .help("Save the conversation as Markdown")
                }
                Button(session.isArchived ? "Unarchive" : "Archive") { store.toggleArchive(session.id) }
                Button("Delete…") { store.requestDelete(session.id) }
            }
            .padding(.top, 4)
        }
        .padding(28)
        .frame(maxWidth: 520, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 10).fill(theme.elevatedC))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.borderC))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .contain)
    }

    private var canExport: Bool { session.conversationProvider == .claude && session.providerSessionId != nil }

    private var conversationNote: String {
        session.conversationProvider == nil || session.providerSessionId == nil && session.launchedAt == nil
            ? "" : "The conversation is still saved."
    }
}

/// BUB-21: a one-off note above the terminal, dismissed with ×.
struct NoticeBar: View {
    let text: String
    let dismiss: () -> Void
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "info.circle")
                .foregroundStyle(theme.text2)
            Text(text)
                .font(.system(size: 12))
                .foregroundStyle(theme.text2)
                .lineLimit(2)
            Spacer()
            Button(action: dismiss) { Image(systemName: "xmark") }
                .buttonStyle(.borderless)
                .help("Dismiss")
                .accessibilityLabel("Dismiss")
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevatedC))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderC))
        .padding(.horizontal, 22)
        .padding(.top, 12)
    }
}

/// S-7: shown when the session's CLI process has exited.
struct EndedBar: View {
    let session: Session
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme

    var body: some View {
        if session.isTerminal { shellEnded } else { agentEnded }
    }

    /// BUB-19: the shell itself exited (`exit`, ⌃D). One action only.
    private var shellEnded: some View {
        HStack(spacing: 10) {
            Image(systemName: "stop.circle")
                .foregroundStyle(theme.text3)
            Text(shellEndedText)
                .font(.system(size: 12))
                .foregroundStyle(theme.text2)
                .lineLimit(2)
            Spacer()
            Button("Start again") { store.startFresh(session.id) }
                .keyboardShortcut(.defaultAction)
                .help("Start a fresh \(LaunchCommand.shellName()) in \(session.displayPath)")
        }
        .modifier(EndedBarChrome())
    }

    private var shellEndedText: String {
        let code = session.exitCode.map { " (code \($0))" } ?? ""
        return "Shell exited\(code). Scrollback stays until you start again."
    }

    private var agentEnded: some View {
        HStack(spacing: 10) {
            Image(systemName: session.commandNotFound ? "exclamationmark.triangle.fill" : "stop.circle")
                .foregroundStyle(session.commandNotFound ? theme.statusC(.working) : theme.text3)
            Text(session.commandNotFound
                 ? "\(session.provider.descriptor.executable) was not found in your PATH. Check ~/.zshrc or ~/.zprofile, then resume."
                 : "Session ended")
                .font(.system(size: 12))
                .foregroundStyle(theme.text2)
                .lineLimit(2)
            Spacer()
            Button("New session") { store.startFresh(session.id) }
                .help("Start a fresh \(session.provider.descriptor.displayName) conversation in this folder")
            Button("Resume") { store.resume(session.id) }
                .keyboardShortcut(.defaultAction)
                .help(session.providerSessionId == nil && session.launchedAt == nil
                      ? "Start \(session.provider.descriptor.displayName) again" : "Resume the previous conversation")
        }
        .modifier(EndedBarChrome())
    }
}

private struct EndedBarChrome: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 14)
            .frame(height: 48)
            .background(RoundedRectangle(cornerRadius: 8).fill(theme.elevatedC))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderC))
            .padding(.horizontal, 22)
            .padding(.bottom, 10)
    }
}

/// Hosts the cached terminal view for the selected session. Swapping sessions only
/// swaps subviews; the processes keep running in the registry (S-3).
struct TerminalHost: NSViewRepresentable {
    let sessionId: UUID
    /// Included so the view updates when the registry replaces the terminal (restart / resume).
    let status: SessionStatus
    let focusToken: Int
    /// A name field is being edited: the terminal leaves keyboard focus to it.
    let holdFocus: Bool
    let registry: TerminalRegistry

    final class Coordinator {
        var lastFocusToken: Int?
    }

    final class HostView: NSView {
        weak var current: NSView?
        override var isFlipped: Bool { true }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> HostView {
        let v = HostView()
        v.wantsLayer = true
        return v
    }

    func updateNSView(_ host: HostView, context: Context) {
        let term = registry.view(for: sessionId)
        if host.current !== term {
            host.current?.removeFromSuperview()
            if let term {
                term.removeFromSuperview()
                term.frame = host.bounds
                term.autoresizingMask = [.width, .height]
                host.addSubview(term)
            }
            host.current = term
        }
        // T-2: take focus only when explicitly requested (selection, new session),
        // never on background status updates.
        if let term, !holdFocus, context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async { term.window?.makeFirstResponder(term) }
        }
    }
}
