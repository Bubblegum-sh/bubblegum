import AppKit
import SwiftUI
import BubblegumCore

/// A user group's sidebar heading: chevron, colour square, name in the group colour, count.
/// Clicking toggles collapse. Hovering (or tabbing to it) shows the "…" menu.
struct GroupHeader: View {
    let group: SessionGroup
    let count: Int
    let isOpen: Bool
    let needsAttention: Bool
    let isRenaming: Bool

    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme
    @State private var hover = false
    @FocusState private var menuFocused: Bool
    @FocusState private var toggleFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            if isRenaming {
                renameField
            } else {
                toggle
                trailingSlot
            }
        }
        // 3 + 22/2 = 14 pt from the edge: the slot's centre lines up with the session rows'
        // unread dots (8 pt dot, 10 pt from the edge).
        .padding(.trailing, 3)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover && !isRenaming ? theme.text3.opacity(0.08) : .clear))
        .onHover { hover = $0 }
        .contextMenu { if !isRenaming { GroupMenuItems(group: group) } }
        .padding(.top, 6)
    }

    /// A tap gesture, not a Button, so the heading can be dragged to reorder groups.
    private var toggle: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(theme.text3)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
            GroupSwatch(color: group.color)
            Text(group.name.uppercased())
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(theme.groupC(group.color))
            Text("· \(count)")
                .foregroundStyle(theme.groupC(group.color))
                .fixedSize()
            Spacer(minLength: 0)
        }
        .font(TFFont.groupLabel)
        .tracking(0.6)
        .padding(8)
        .contentShape(Rectangle())
        .onTapGesture { store.toggleCollapsed(group.id) }
        // Focusable like a button: Tab reaches it, Return or Space collapses / expands.
        .focusable(interactions: .activate)
        .focused($toggleFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.return, .space]) { _ in store.toggleCollapsed(group.id); return .handled }
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.accentC, lineWidth: 2).opacity(toggleFocused ? 1 : 0))
        .accessibilityElement(children: .ignore)
        .accessibilityAction { store.toggleCollapsed(group.id) }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("\(GroupNaming.title(group.name)), \(count) \(count == 1 ? "session" : "sessions")"
                            + (needsAttention ? ", needs attention" : ""))
        .accessibilityValue(isOpen ? "expanded" : "collapsed")
        .accessibilityAddTraits(.isHeader)
    }

    private var showsMenu: Bool { hover || menuFocused }

    /// Right edge: the attention dot, replaced by the "…" menu on hover or keyboard focus.
    private var trailingSlot: some View {
        ZStack {
            if needsAttention && !showsMenu {
                Circle().fill(theme.accentC).frame(width: 8, height: 8)
                    .help("A session in this group needs your attention")
                    .accessibilityHidden(true) // announced by the heading's label
            }
            menuButton
        }
        .frame(width: 22, height: 22)
    }

    private var menuButton: some View {
        Menu {
            GroupMenuItems(group: group)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(theme.text2)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .frame(width: 22, height: 22)
        .focused($menuFocused)
        .opacity(showsMenu ? 1 : 0)
        .help("\(GroupNaming.title(group.name)) actions")
        .accessibilityLabel("\(GroupNaming.title(group.name)) actions")
    }

    private var renameField: some View {
        HStack(spacing: 6) {
            GroupSwatch(color: group.color)
            RenameField(initial: group.name, label: "Group name", font: .system(size: 12, weight: .semibold)) { name in
                store.commitRenameGroup(group.id, to: name)
            } onCancel: {
                store.cancelRenameGroup()
            }
        }
        .padding(.vertical, 4)
        .padding(.leading, 22)
        .padding(.trailing, 4)
    }
}

/// The group heading menu ("…" and right-click): Add new session, Rename, Change colour, Delete.
/// Its shortcuts work while the menu is open (⌘T adds the new session to this group).
struct GroupMenuItems: View {
    let group: SessionGroup
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme

    var body: some View {
        Button {
            store.showNewSessionSheet(inGroup: group.id)
        } label: {
            MenuLabel("Add new session", systemImage: "plus")
        }
        .keyboardShortcut("t", modifiers: .command)
        Button {
            store.beginRenameGroup(group.id)
        } label: {
            MenuLabel("Rename", systemImage: "pencil")
        }
        .keyboardShortcut("r", modifiers: .command)
        Picker(selection: colorBinding) {
            ForEach(GroupColor.allCases, id: \.self) { c in
                Label {
                    Text(c.name)
                } icon: {
                    Image(nsImage: swatchImage(theme.groupColor(c)))
                }
                .tag(c)
            }
        } label: {
            MenuLabel("Change colour", systemImage: "paintpalette")
        }
        .pickerStyle(.menu)
        Divider()
        Button(role: .destructive) {
            store.requestDeleteGroup(group.id)
        } label: {
            MenuLabel("Delete group…", systemImage: "trash")
        }
    }

    private var colorBinding: Binding<GroupColor> {
        Binding(get: { store.group(group.id)?.color ?? group.color },
                set: { store.setGroupColor(group.id, $0) })
    }
}

/// Coloured rounded square for menus (NSMenu draws SwiftUI shapes as templates, losing colour).
func swatchImage(_ color: NSColor, size: CGFloat = 12) -> NSImage {
    let image = NSImage(size: NSSize(width: size, height: size), flipped: false) { rect in
        color.setFill()
        NSBezierPath(roundedRect: rect.insetBy(dx: 1, dy: 1), xRadius: size / 4, yRadius: size / 4).fill()
        return true
    }
    image.isTemplate = false
    return image
}

/// Fixed "Ungrouped · N" heading. No menu; clicking toggles collapse like a group heading,
/// hovering shows a + that opens New session.
struct UngroupedHeader: View {
    let count: Int
    let isOpen: Bool
    let needsAttention: Bool
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme
    @State private var hover = false
    @FocusState private var plusFocused: Bool

    var body: some View {
        HStack(spacing: 0) {
            toggle
            trailingSlot
        }
        // Same right edge as a group heading (BUB-31): the slot's centre lines up with the
        // session rows' unread dots, whether or not the + is showing.
        .padding(.trailing, 3)
        .background(RoundedRectangle(cornerRadius: 6).fill(hover ? theme.text3.opacity(0.08) : .clear))
        .onHover { hover = $0 }
        .padding(.top, 6)
    }

    private var showsPlus: Bool { hover || plusFocused }

    /// Right edge: the attention dot, replaced by the + on hover or keyboard focus.
    private var trailingSlot: some View {
        ZStack {
            if needsAttention && !showsPlus {
                Circle().fill(theme.accentC).frame(width: 8, height: 8)
                    .help("An ungrouped session needs your attention")
                    .accessibilityHidden(true) // announced by the heading's label
            }
            Button {
                store.showNewSessionSheet()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(theme.text2)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 6).fill(theme.text3.opacity(0.18)).opacity(hover ? 1 : 0))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .focused($plusFocused)
            .opacity(showsPlus ? 1 : 0)
            .help("New ungrouped session")
            .accessibilityLabel("New ungrouped session")
        }
        .frame(width: 22, height: 22)
    }

    private var toggle: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(theme.text3)
                .rotationEffect(.degrees(isOpen ? 90 : 0))
            Text("UNGROUPED")
                .foregroundStyle(theme.text3)
            Text("· \(count)")
                .foregroundStyle(theme.text3)
                .fixedSize()
            Spacer(minLength: 0)
        }
        .font(TFFont.groupLabel)
        .tracking(0.6)
        .padding(8)
        .contentShape(Rectangle())
        .onTapGesture { store.ungroupedOpen.toggle() }
        .accessibilityElement(children: .ignore)
        .accessibilityAction { store.ungroupedOpen.toggle() }
        .accessibilityAddTraits(.isButton)
        .accessibilityLabel("Ungrouped, \(count) \(count == 1 ? "session" : "sessions")"
                            + (needsAttention ? ", needs attention" : ""))
        .accessibilityValue(isOpen ? "expanded" : "collapsed")
        .accessibilityAddTraits(.isHeader)
    }
}
