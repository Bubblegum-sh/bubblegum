import SwiftUI
import BubblegumCore

/// One sidebar row (L-2, L-3): status dot, name, subtitle, and time/unread.
/// Hovering (or tabbing to it) swaps the time/unread for a "…" menu with the row's actions.
struct SessionRow: View {
    let session: Session
    let isSelected: Bool
    let isRenaming: Bool
    let now: Date
    /// Shown as a small colour square after the name where rows are not under their
    /// group heading (search results, Archived).
    var groupTag: SessionGroup? = nil
    /// BUB-24: while ⌘ is held, the row's ⌘N number (1…9), or nil for a row ⌘N can't reach.
    var shortcutHint: Int? = nil
    var showsShortcutHints = false

    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme
    @State private var hover = false
    /// The pointer is over the "…" itself (it turns pink).
    @State private var menuHover = false
    @FocusState private var menuFocused: Bool
    @FocusState private var rowFocused: Bool

    var body: some View {
        HStack(spacing: 6) {
            if isRenaming {
                renameField
            } else {
                // A tap gesture, not a Button: on macOS a Button keeps the mouse press to itself,
                // so the sidebar's drag (onDrag on this row) would never start.
                // Focusable like a button: Tab reaches it (per the system's keyboard navigation
                // setting), Return or Space opens the session.
                content
                    .onTapGesture { store.select(session.id) }
                    .simultaneousGesture(TapGesture(count: 2).onEnded { store.beginRename(session.id) })
                    .focusable(interactions: .activate)
                    .focused($rowFocused)
                    .focusEffectDisabled()
                    .onKeyPress(keys: [.return, .space]) { _ in store.select(session.id); return .handled }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(accessibilityText)
                    .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
                    .accessibilityAction { store.select(session.id) }
            }

            if !isRenaming {
                meta
                    .opacity(showsMenu || showsShortcutHints ? 0 : 1)
                    .overlay(alignment: .trailing) {
                        if showsShortcutHints {
                            if let n = shortcutHint { shortcutBadge(n) }
                        } else {
                            menuButton
                        }
                    }
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? theme.selectedRowC : (hover ? theme.elevatedC.opacity(0.5) : .clear))
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 8).strokeBorder(selectedBorder.color, lineWidth: selectedBorder.width)
                    .allowsHitTesting(false)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.accentC, lineWidth: 2).opacity(rowFocused ? 1 : 0))
        .opacity(rowOpacity)
        .onHover { hover = $0 }
        .contextMenu { SessionMenuItems(session: session) }
        .anchorPreference(key: SessionInfoAnchorKey.self, value: .bounds) { store.infoSessionId == session.id ? $0 : nil }
    }

    private var showsMenu: Bool { hover || menuFocused || Self.debugAlwaysShowsMenu }

    /// BUB-28: the selected row's inset border, in its group's colour (gray when ungrouped).
    /// Read from the store, so recolouring or moving the session updates it at once.
    /// While the ⌘ hints show (BUB-24), the pink hint border takes over.
    private var selectedBorder: (color: Color, width: CGFloat) {
        if showsShortcutHints { return (theme.accentC, 1.5) }
        return (theme.groupC(store.group(session.groupId)?.color ?? .gray), 1)
    }

    #if DEBUG
    /// `BUBBLEGUM_SHOW_ROW_MENUS=1`: the "…" stays visible for snapshots (no real hover there);
    /// `=hover` also draws it as if the pointer were over it.
    static let debugAlwaysShowsMenu = ["1", "hover"].contains(ProcessInfo.processInfo.environment["BUBBLEGUM_SHOW_ROW_MENUS"])
    static let debugMenuHover = ProcessInfo.processInfo.environment["BUBBLEGUM_SHOW_ROW_MENUS"] == "hover"
    #else
    static let debugAlwaysShowsMenu = false
    static let debugMenuHover = false
    #endif

    /// While the hints show, rows ⌘N can't reach (archived, past the 9th) step back.
    private var rowOpacity: Double {
        if showsShortcutHints && shortcutHint == nil && !isRenaming { return 0.45 }
        return session.isArchived ? 0.72 : 1
    }

    /// BUB-24 badge in place of the time/unread. The text alone carries the meaning.
    private func shortcutBadge(_ n: Int) -> some View {
        Text("⌘\(n)")
            .font(TFFont.shortcutBadge)
            .foregroundStyle(isSelected ? theme.shortcutBadgeOnAccentC : theme.accentTextC)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .frame(minWidth: 30)
            .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? theme.accentC : theme.shortcutBadgeC))
            .padding(.trailing, 10)
            .allowsHitTesting(false)
            .transition(.opacity)
            .accessibilityHidden(true)
    }

    /// The "…" target: most of the row's height at its right edge, so it is easy to hit.
    static let menuTarget = NSSize(width: 32, height: 40)

    /// Same spot as a group heading's "…": 32/2 = 16 pt from the edge, over the unread dot.
    /// A borderless Menu takes clicks only on its label image and ignores `frame` and
    /// `contentShape` on the label, so the image itself is the whole target: the dots
    /// drawn in the middle of a transparent `menuTarget`-sized image.
    private var menuButton: some View {
        Menu {
            SessionMenuItems(session: session)
        } label: {
            // Coloured here: the menu would tint a template image with the accent all the time.
            // Pink while the pointer is over it, like the plain SF Symbol it replaces.
            Image(nsImage: PaddedSymbol.image("ellipsis", pointSize: 12, weight: .semibold,
                                              color: menuHover || Self.debugMenuHover ? theme.accent : theme.textSecondary, canvas: Self.menuTarget))
        }
        .onHover { menuHover = $0 }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .focused($menuFocused)
        .opacity(showsMenu ? 1 : 0)
        .help("\(session.name) actions")
        .accessibilityLabel("\(session.name) actions")
    }

    private var content: some View {
        HStack(spacing: 10) {
            StatusDot(status: session.status)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(session.name)
                        .font(TFFont.rowName)
                        .foregroundStyle(theme.text1)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    if let g = groupTag {
                        GroupSwatch(color: g.color, size: 7).help(GroupNaming.title(g.name))
                    }
                }
                subtitle
                    .font(TFFont.subtitle)
                    .foregroundStyle(theme.text2)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 8)
        .padding(.leading, 10)
        .contentShape(Rectangle())
    }

    /// BUB-30: "<Provider> · <Status>" ("Codex · Needs your action"), or just "Terminal" for a
    /// shell with no agent in it. The path is in the header and Session Info.
    private var subtitle: Text {
        let provider = Text(session.currentProvider.descriptor.displayName).fontWeight(.semibold).foregroundColor(theme.text1)
        guard let status = session.rowStatus else { return provider }
        return provider + Text(" · ").foregroundColor(theme.text3) + Text(status)
    }

    private var meta: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Text(RelativeTime.short(from: session.lastActivity, now: now))
                .font(TFFont.time)
                .foregroundStyle(theme.text3)
            if session.unread {
                Circle().fill(theme.accentC).frame(width: 8, height: 8)
                    .help("Unread")
                    .accessibilityLabel("Unread")
            }
        }
        .padding(.trailing, 10)
        .allowsHitTesting(false)
    }

    // MARK: Rename (L-5)

    private var renameField: some View {
        HStack(spacing: 10) {
            StatusDot(status: session.status)
            VStack(alignment: .leading, spacing: 4) {
                RenameField(initial: session.name) { name in
                    store.commitRename(session.id, to: name)
                } onCancel: {
                    store.cancelRename()
                }
                Text("↩ save · esc cancel")
                    .font(TFFont.subtitle)
                    .foregroundStyle(theme.text3)
            }
        }
        .padding(.vertical, 8)
        .padding(.horizontal, 10)
    }

    private var accessibilityText: String {
        var parts = [session.name, session.currentProvider.descriptor.displayName]
        if let status = session.rowStatus { parts.append(status) }
        if let g = groupTag { parts.append(GroupNaming.title(g.name)) }
        if session.unread { parts.append("unread") }
        return parts.joined(separator: ", ")
    }
}

/// Inline text field: Enter saves, Esc cancels, an invalid name is rejected.
/// Clicking outside the field (or moving focus away) saves; an invalid name is reverted.
/// Used for session rows and group headings.
struct RenameField: View {
    let initial: String
    var label = "Session name"
    var font = TFFont.rowName
    let onCommit: (String) -> Bool
    let onCancel: () -> Void

    @State private var text = ""
    @State private var rejected = false
    @State private var done = false
    @State private var clickMonitor: Any?
    @FocusState private var focused: Bool
    @Environment(\.theme) private var theme

    var body: some View {
        TextField(label, text: $text)
            .textFieldStyle(.plain)
            .font(font)
            .foregroundStyle(theme.text1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(theme.terminalC))
            .overlay(RoundedRectangle(cornerRadius: 5).stroke(rejected ? Color.red : theme.accentC, lineWidth: 1))
            .focused($focused)
            .accessibilityLabel(label)
            .onAppear {
                text = initial
                DispatchQueue.main.async { focused = true }
                installClickMonitor()
            }
            .onDisappear { removeClickMonitor() }
            .onSubmit {
                guard !done else { return }
                if onCommit(text) {
                    done = true
                } else {
                    rejected = true
                    NSSound.beep()
                    focused = true
                }
            }
            .onExitCommand { cancel() }
            .onChange(of: focused) { was, isNow in
                if was && !isNow { commitOrRevert() }
            }
            .onChange(of: text) { _, _ in rejected = false }
    }

    private func cancel() {
        guard !done else { return }
        done = true
        onCancel()
    }

    /// Leaving the field saves the name; an invalid (empty) one falls back to the old name.
    private func commitOrRevert() {
        guard !done else { return }
        done = true
        if !onCommit(text) { onCancel() }
    }

    /// Mouse-downs elsewhere don't always take focus from the field (e.g. empty sidebar
    /// space or plain buttons), so watch clicks directly.
    private func installClickMonitor() {
        guard clickMonitor == nil else { return }
        clickMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { event in
            if !Self.isInsideEditingField(event) { commitOrRevert() }
            return event
        }
    }

    private func removeClickMonitor() {
        if let m = clickMonitor { NSEvent.removeMonitor(m) }
        clickMonitor = nil
    }

    private static func isInsideEditingField(_ event: NSEvent) -> Bool {
        guard let window = event.window,
              let editor = window.firstResponder as? NSTextView, editor.isFieldEditor,
              let hit = window.contentView?.hitTest(event.locationInWindow)
        else { return false }
        return hit === editor || hit.isDescendant(of: editor)
            || (editor.delegate as? NSView).map { hit === $0 || hit.isDescendant(of: $0) } ?? false
    }
}

/// A session's actions (L-7): the row's "…" menu and its right-click menu.
struct SessionMenuItems: View {
    let session: Session
    @EnvironmentObject private var store: SessionStore

    var body: some View {
        if session.isArchived {
            archive
            rename
            sessionInfo
            export
        } else {
            rename
            sessionInfo
            archive
            Divider()
            Button { store.requestRestart(session.id) } label: { MenuLabel("Restart Session", systemImage: "arrow.clockwise") }
            export
        }
        Divider()
        Button(role: .destructive) { store.requestDelete(session.id) } label: { MenuLabel("Delete Session…", systemImage: "trash") }
    }

    // The same shortcuts as the Session menu (AppCommands); here they act on this row's session.
    private var rename: some View {
        Button { store.beginRename(session.id) } label: { MenuLabel("Rename…", systemImage: "pencil") }
            .keyboardShortcut("r", modifiers: .command)
    }

    private var archive: some View {
        Button { store.toggleArchive(session.id) } label: {
            session.isArchived
                ? MenuLabel("Unarchive", systemImage: "tray.and.arrow.up")
                : MenuLabel("Archive", systemImage: "archivebox")
        }
        .keyboardShortcut("a", modifiers: [.command, .shift])
    }

    private var export: some View {
        Button { store.exportSession(session.id) } label: { MenuLabel("Export…", systemImage: "square.and.arrow.up") }
            .keyboardShortcut("e", modifiers: [.command, .shift])
    }

    private var sessionInfo: some View {
        Button { store.toggleSessionInfo(session.id) } label: { MenuLabel("Session Info", systemImage: "info.circle") }
    }
}

/// An SF Symbol drawn in the middle of a larger transparent image. A borderless `Menu` is as
/// big as its label image, so this is how its click target grows past the glyph.
enum PaddedSymbol {
    private static var cache: [String: NSImage] = [:]

    @MainActor
    static func image(_ name: String, pointSize: CGFloat, weight: NSFont.Weight, color: NSColor, canvas: NSSize) -> NSImage {
        let key = "\(name)|\(pointSize)|\(weight.rawValue)|\(color)|\(canvas.width)x\(canvas.height)"
        if let hit = cache[key] { return hit }
        let config = NSImage.SymbolConfiguration(pointSize: pointSize, weight: weight)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        let image = NSImage(size: canvas, flipped: false) { rect in
            guard let symbol else { return true }
            let s = symbol.size
            symbol.draw(in: NSRect(x: ((rect.width - s.width) / 2).rounded(), y: ((rect.height - s.height) / 2).rounded(),
                                   width: s.width, height: s.height))
            return true
        }
        image.isTemplate = false
        cache[key] = image
        return image
    }
}
