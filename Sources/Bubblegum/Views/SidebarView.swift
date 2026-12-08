import SwiftUI
import BubblegumCore

struct SidebarView: View {
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme
    @FocusState private var searchFocused: Bool

    var body: some View {
        VStack(spacing: 8) {
            // Top row (design: 14 pt top padding, 26 pt row, 6 pt below). The traffic
            // lights sit on the left of this row; WindowChrome centers them on it.
            HStack(spacing: 0) {
                WindowDragArea()
                NewMenuButton()
            }
            .frame(height: 26)
            .padding(.top, 14)
            .padding(.bottom, 6)
            .padding(.trailing, 2)
            .background(WindowDragArea())

            searchField

            ScrollViewReader { proxy in
                ScrollView {
                    TimelineView(.periodic(from: .now, by: 30)) { context in
                        let shortcutIds = store.shortcutHintsVisible ? store.shortcutIds : []
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(store.sidebarItems) { item in
                                itemView(item, now: context.date, shortcutIds: shortcutIds)
                                    .modifier(SidebarDragDrop(item: item, drag: dragItem(item)))
                            }
                        }
                    }
                }
                .scrollIndicators(.never)
                .accessibilityLabel("Sessions")
                // Keep the selected row in view in long lists: ⌘↓/⌘↑, ⌘1…9, the quick
                // switcher and notification clicks can select a row that is scrolled away.
                .onAppear { reveal(store.selectedId, proxy, animated: false) }
                .onChange(of: store.selectedId) { _, id in reveal(id, proxy, animated: true) }
                .onChange(of: store.infoSessionId) { _, id in reveal(id, proxy, animated: true) }
                .onChange(of: store.archivedOpen) { _, _ in reveal(store.selectedId, proxy, animated: true) }
                .onChange(of: store.ungroupedOpen) { _, _ in reveal(store.selectedId, proxy, animated: true) }
            }

            footer
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 12)
        .background(theme.sidebarC)
        .onChange(of: store.searchFocusRequest) { _, _ in searchFocused = true }
    }

    /// Scrolls just enough to show the row (anchor nil), and only when it is in the list.
    private func reveal(_ id: UUID?, _ proxy: ScrollViewProxy, animated: Bool) {
        guard let id, store.visibleIds.contains(id) else { return }
        // For the first row, go all the way up so its group label shows too.
        let items = store.sidebarItems
        let key = store.visibleIds.first == id ? (items.first?.id ?? SidebarItem.row(id).id) : SidebarItem.row(id).id
        // After this update, so a row just added (new session, expanded archive) exists.
        // The lazy stack only estimates heights of rows it hasn't built, so a far jump can land
        // short; a second pass once those rows are laid out puts the row fully in view.
        DispatchQueue.main.async {
            if animated {
                withAnimation(.easeInOut(duration: 0.2)) { proxy.scrollTo(key) }
            } else {
                proxy.scrollTo(key)
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + (animated ? 0.25 : 0.05)) {
                guard store.selectedId == id || store.infoSessionId == id else { return }
                proxy.scrollTo(key)
            }
        }
    }

    // MARK: Search (F-1)

    private var searchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(theme.text3)
                .accessibilityHidden(true)
            TextField("Search sessions", text: $store.query)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($searchFocused)
                .accessibilityLabel("Search sessions (⌘F)")
                .onExitCommand {
                    store.query = ""
                    searchFocused = false
                    store.focusTerminal()
                }
                .onSubmit {
                    if let first = store.visibleIds.first { store.select(first) }
                }
            if store.query.isEmpty {
                Text("⌘F")
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(theme.text3)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(theme.sidebarC))
                    .accessibilityHidden(true)
            } else {
                Button {
                    store.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(theme.text3)
                }
                .buttonStyle(.plain)
                .help("Clear search")
                .accessibilityLabel("Clear search")
            }
        }
        .padding(.vertical, 6)
        .padding(.leading, 8)
        .padding(.trailing, 6)
        .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevatedC))
        .padding(.horizontal, 2)
    }

    // MARK: List items (L-1)

    @ViewBuilder
    private func itemView(_ item: SidebarItem, now: Date, shortcutIds: [UUID]) -> some View {
        switch item {
        case .label(let text):
            GroupLabel(text: text)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .padding(.horizontal, 8)
        case .group(let id, let count, let isOpen, let attention):
            if let g = store.group(id) {
                GroupHeader(group: g, count: count, isOpen: isOpen, needsAttention: attention,
                            isRenaming: store.renamingGroupId == id)
            }
        case .ungrouped(let count, let isOpen, let attention):
            UngroupedHeader(count: count, isOpen: isOpen, needsAttention: attention)
        case .archivedToggle(let count, let isOpen):
            Button {
                store.archivedOpen.toggle()
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 8, weight: .bold))
                        .rotationEffect(.degrees(isOpen ? 90 : 0))
                    GroupLabel(text: "Archived · \(count)")
                    Spacer()
                }
                .foregroundStyle(theme.text3)
                .padding(8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
            .accessibilityLabel("Archived, \(count) sessions")
            .accessibilityValue(isOpen ? "expanded" : "collapsed")
        case .row(let id):
            if let s = store.session(id) {
                let hints = store.shortcutHintsVisible
                SessionRow(
                    session: s,
                    isSelected: store.selectedId == id,
                    isRenaming: store.renamingId == id && !store.renamingInHeader,
                    now: now,
                    // Rows under their own heading don't repeat the group.
                    groupTag: (s.isArchived || !store.query.isEmpty) ? store.group(s.groupId) : nil,
                    shortcutHint: hints ? shortcutIds.firstIndex(of: id).map { $0 + 1 } : nil,
                    showsShortcutHints: hints
                )
            }
        }
    }

    /// Session rows and group headings can be dragged (the store ignores a drag that starts
    /// while renaming that item or searching).
    private func dragItem(_ item: SidebarItem) -> SidebarDragItem? {
        switch item {
        case .row(let id): return .session(id)
        case .group(let id, _, _, _): return .group(id)
        default: return nil
        }
    }

    // MARK: Footer (H-2, BUB-10)

    /// Provider tags; above them, only while hooks are missing, the Install prompt.
    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !store.hooksInstalled {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.system(size: 10))
                        .foregroundStyle(theme.statusC(.working))
                        .accessibilityHidden(true)
                    Text("Hooks not installed")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text2)
                    Spacer(minLength: 0)
                    Button("Install…") { store.showHookSheet = true }
                        .controlSize(.small)
                        .help("Install hooks for \(missingHooksNames) so statuses and notifications work")
                }
                .padding(.trailing, 4)
            }
            ProviderFooter()
                .padding(.trailing, -4)
        }
        .padding(.top, 8)
        .padding(.leading, 4)
        .padding(.trailing, 4)
        .overlay(alignment: .top) { Rectangle().fill(theme.borderC).frame(height: 1) }
    }

    private var missingHooksNames: String {
        let names = store.providersMissingHooks.map(\.descriptor.fullName)
        return names.isEmpty ? "Claude Code" : ListFormatter.localizedString(byJoining: names)
    }
}

struct GroupLabel: View {
    let text: String
    @Environment(\.theme) private var theme

    var body: some View {
        Text(text.uppercased())
            .font(TFFont.groupLabel)
            .tracking(0.6)
            .foregroundStyle(theme.text3)
            .accessibilityAddTraits(.isHeader)
    }
}

/// BUB-29: the sidebar's "+" with a chevron, opening the New… menu. The shortcuts shown are the
/// app menu's (AppCommands), so they work without opening this menu.
struct NewMenuButton: View {
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme
    @State private var hover = false

    var body: some View {
        Menu {
            Button { store.showNewSessionSheet() } label: { MenuLabel("New session…", systemImage: "plus") }
                .keyboardShortcut("t", modifiers: .command)
            Button { store.startQuickSession() } label: { MenuLabel("Quick session", systemImage: "bolt") }
                .keyboardShortcut("n", modifiers: .command)
            Button { store.showNewSessionSheet(terminal: true) } label: { MenuLabel("Terminal session", systemImage: "terminal") }
                .keyboardShortcut("t", modifiers: [.command, .option])
            Divider()
            Button { store.showGroupSheet() } label: { MenuLabel("New group…", systemImage: "folder.badge.plus") }
                .keyboardShortcut("n", modifiers: [.command, .shift])
        } label: {
            HStack(spacing: 2) {
                Image(systemName: "plus")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(theme.text2)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(theme.text3)
            }
            .frame(width: 36, height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(hover ? theme.text3.opacity(0.18) : .clear))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hover = $0 }
        .help("New…")
        .accessibilityLabel("New…")
    }
}
