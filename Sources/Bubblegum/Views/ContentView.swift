import SwiftUI
import BubblegumCore

/// Main window: fixed-width sidebar + detail, content under the (hidden) title bar.
struct ContentView: View {
    static let sidebarWidth: CGFloat = 268

    @EnvironmentObject private var store: SessionStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var updates: UpdateController
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let theme = settings.theme
        ZStack {
            HStack(spacing: 0) {
                SidebarView()
                    .frame(width: Self.sidebarWidth)
                Rectangle().fill(theme.borderC).frame(width: 1)
                SessionDetailView()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .overlayPreferenceValue(SessionInfoAnchorKey.self) { anchor in
                if let s = store.session(store.infoSessionId) {
                    SessionInfoOverlay(session: s, anchor: anchor, contentLeading: Self.sidebarWidth + 1)
                        .id(s.id)
                }
            }
            // BUB-26 star card and BUB-38 archive toast: non-modal, bottom-right, under any sheet
            // that opens while they show.
            VStack(alignment: .trailing, spacing: 12) {
                // BUB-39: "Automatic updates are on", "… is ready" + Restart, "You're up to date".
                if let toast = updates.toast {
                    UpdateToastView(toast: toast)
                        .id(toast.id)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                if let toast = store.archiveToast {
                    ArchiveToastView(toast: toast)
                        .id(toast.id)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
                StarPromptView()
            }
            .animation(.easeOut(duration: 0.25), value: store.archiveToast)
            .animation(.easeOut(duration: 0.25), value: updates.toast)
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            if store.showQuickSwitcher {
                QuickSwitcherView()
                    .transition(.opacity)
            }
            if store.showNewSession {
                NewSessionView()
                    .transition(.opacity)
            }
            if let request = store.groupSheet {
                GroupSheetView(request: request)
                    .id(request.id)
                    .transition(.opacity)
            }
            if let g = store.group(store.confirmDeleteGroupId) {
                GroupDeleteDialog(group: g)
                    .transition(.opacity)
            }
            if let prompt = store.autoArchivePrompt {
                AutoArchiveDialog(prompt: prompt)
                    .id(prompt.id)
                    .transition(.opacity)
            }
            // BUB-41: over everything, the first thing a new user sees.
            if store.showWelcome {
                WelcomeView()
                    .transition(.opacity)
            }
            // BUB-39: the update window, over everything else.
            if let dialog = updates.dialog {
                UpdateDialogView(dialog: dialog)
                    .transition(.opacity)
            }
        }
        .background(theme.windowC)
        .background(WindowChrome())
        .foregroundStyle(theme.text1)
        .tint(theme.accentFillC)
        .ignoresSafeArea()
        .environment(\.theme, theme)
        .preferredColorScheme(theme.isDark ? .dark : .light)
        .onAppear { applyTerminalAppearance() }
        .onChange(of: settings.appearance) { _, _ in applyTerminalAppearance() }
        .onChange(of: settings.fontSize) { _, _ in applyTerminalAppearance() }
        .onChange(of: store.settingsOpenRequest) { _, _ in openSettings() }
        .sheet(isPresented: $store.showHookSheet) {
            HookSetupSheet()
                .environment(\.theme, theme)
        }
        .alert(store.errorTitle, isPresented: errorBinding, presenting: store.errorMessage) { _ in
            Button("OK") { store.errorMessage = nil }
        } message: { Text($0) }
        .confirmationDialog(
            "Restart “\(store.session(store.confirmRestartId)?.name ?? "")”?",
            isPresented: restartBinding, titleVisibility: .visible
        ) {
            Button("Restart") { if let id = store.confirmRestartId { store.restart(id) } }
            Button("Cancel", role: .cancel) { store.confirmRestartId = nil }
        } message: {
            Text(restartMessage)
        }
        .confirmationDialog(
            "Delete “\(store.session(store.confirmDeleteId)?.name ?? "")”?",
            isPresented: deleteBinding, titleVisibility: .visible
        ) {
            Button("Delete Session", role: .destructive) { if let id = store.confirmDeleteId { store.delete(id) } }
            Button("Cancel", role: .cancel) { store.confirmDeleteId = nil }
        } message: {
            Text(deleteMessage)
        }
    }

    private var restartMessage: String {
        let s = store.session(store.confirmRestartId)
        if s?.status == .running {
            return "A command is running. Restarting stops it and starts a fresh \(LaunchCommand.shellName())."
        }
        let name = (s?.currentProvider ?? .claude).descriptor.displayName
        if s?.isTerminal == true {
            return "\(name) is working. Restarting stops it and starts a fresh \(LaunchCommand.shellName())."
        }
        return "\(name) is working. Restarting stops the current task and resumes the conversation."
    }

    /// S-8: the confirmation says when a running CLI process will be stopped.
    private var deleteMessage: String {
        let s = store.session(store.confirmDeleteId)
        if s?.isTerminal == true {
            var base = "The session is removed from Bubblegum."
            if let agent = s?.lastAgent { base += " \(agent.descriptor.displayName)’s transcript on disk is not touched." }
            guard let id = store.confirmDeleteId, store.terminals.isRunning(id) else { return base }
            return "Its \(LaunchCommand.shellName()) process and anything running in it will be stopped. " + base
        }
        let d = (s?.provider ?? .claude).descriptor
        let base = "The session is removed from Bubblegum. \(d.displayName)’s transcript on disk is not touched."
        guard let id = store.confirmDeleteId, store.terminals.isRunning(id) else { return base }
        let working = s?.status == .working
        return (working ? "\(d.displayName) is working. " : "") + "Its \(d.executable) process will be stopped. " + base
    }

    private func applyTerminalAppearance() {
        store.terminals.applyAppearance(theme: settings.theme, fontSize: settings.fontSize)
    }

    private var errorBinding: Binding<Bool> {
        Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })
    }
    private var restartBinding: Binding<Bool> {
        Binding(get: { store.confirmRestartId != nil }, set: { if !$0 { store.confirmRestartId = nil } })
    }
    private var deleteBinding: Binding<Bool> {
        Binding(get: { store.confirmDeleteId != nil }, set: { if !$0 { store.confirmDeleteId = nil } })
    }
}

/// Gives the window a 52 pt transparent title bar (an empty unified toolbar), so the
/// traffic lights are vertically centered on the sidebar's top row and the 52 pt
/// detail header, as on the Main window artboard.
struct WindowChrome: NSViewRepresentable {
    /// Also tells the main window apart from Settings (BUB-24 shortcut hints).
    static let toolbarIdentifier = "BubblegumMain"

    final class ChromeView: NSView {
        private var observers: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbar == nil else { return }
            let toolbar = NSToolbar(identifier: WindowChrome.toolbarIdentifier)
            toolbar.displayMode = .iconOnly
            toolbar.allowsUserCustomization = false
            window.toolbar = toolbar
            window.toolbarStyle = .unified
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.titlebarSeparatorStyle = .none
            window.styleMask.insert(.fullSizeContentView)

            // In full screen macOS draws the toolbar as an opaque band above the content,
            // covering our top row and header. There are no traffic lights to align with
            // there, so hide it while in full screen.
            let center = NotificationCenter.default
            observers = [
                center.addObserver(forName: NSWindow.willEnterFullScreenNotification, object: window, queue: .main) { [weak window] _ in
                    window?.toolbar?.isVisible = false
                },
                center.addObserver(forName: NSWindow.willExitFullScreenNotification, object: window, queue: .main) { [weak window] _ in
                    window?.toolbar?.isVisible = true
                },
            ]
            toolbar.isVisible = !window.styleMask.contains(.fullScreen)
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
        }
    }

    func makeNSView(context: Context) -> NSView { ChromeView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Lets an empty area of our custom title region drag the window (and double-click to zoom).
struct WindowDragArea: NSViewRepresentable {
    final class DragView: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                window?.performZoom(nil)
            } else {
                window?.performDrag(with: event)
            }
        }
    }

    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Small square icon button used in the sidebar and toolbar (26 pt, rounded hover).
struct IconButton: View {
    let systemImage: String
    let label: String
    var tint: Color? = nil
    var size: CGFloat = 13
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: size, weight: .medium))
                .foregroundStyle(tint ?? theme.text2)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 6).fill(hover ? theme.text3.opacity(0.18) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// 8 pt status dot with a tooltip (status is never conveyed by color alone).
struct StatusDot: View {
    let status: SessionStatus
    var size: CGFloat = 8
    @Environment(\.theme) private var theme

    var body: some View {
        // BUB-19: a shell at its prompt is a hollow ring; every other status is a filled dot.
        Circle()
            .fill(status == .shell ? Color.clear : theme.statusC(status))
            .overlay {
                if status == .shell { Circle().strokeBorder(theme.statusC(status), lineWidth: 1.5) }
            }
            .frame(width: size, height: size)
            .help(status.label)
            .accessibilityLabel("Status: \(status.label)")
    }
}
