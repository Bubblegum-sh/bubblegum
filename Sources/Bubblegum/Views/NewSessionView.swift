import SwiftUI
import BubblegumCore

/// S-1: the New session sheet (⌘T / "+"): Open project…, Quick session, Recent projects.
/// With Terminal picked (⌥⌘T, BUB-19) it is the New terminal sheet: the same choices start a shell.
struct NewSessionView: View {
    @EnvironmentObject private var store: SessionStore
    @EnvironmentObject private var settings: AppSettings
    @EnvironmentObject private var providers: ProviderDetector
    @Environment(\.theme) private var theme
    @Environment(\.openSettings) private var openSettings
    @FocusState private var filterFocused: Bool

    var body: some View {
        let list = store.visibleRecents
        ZStack(alignment: .top) {
            Color.black.opacity(0.42)
                .onTapGesture { store.closeNewSessionSheet() }
                .accessibilityHidden(true)

            VStack(spacing: 0) {
                HStack {
                    title
                    Spacer()
                    Text(isTerminal ? "⌥⌘T" : "⌘T").font(.system(size: 11)).foregroundStyle(theme.text3)
                }
                .padding(.horizontal, 18)
                .padding(.top, 16)
                .padding(.bottom, 4)

                HStack(spacing: 10) {
                    OptionCard(
                        icon: "folder",
                        iconTint: theme.accentC,
                        title: "Open project…",
                        detail: isTerminal ? "Open a \(shellName) prompt in a folder" : "Choose a folder to work in",
                        hint: "⌘O",
                        shortcut: "⌘O",
                        monoHint: false
                    ) { store.openProjectWithPicker() }
                    OptionCard(
                        icon: "bolt",
                        iconTint: theme.text2,
                        title: isTerminal ? "Quick terminal" : "Quick session",
                        detail: "No project — starts in \(quickFolderPhrase)",
                        hint: "\(Session.abbreviate(settings.quickSessionFolder)) · ⌘N",
                        shortcut: "⌘N",
                        monoHint: true
                    ) { store.startQuickSession() }
                }
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 16)

                providerPicker

                Rectangle().fill(theme.borderC).frame(height: 1)

                HStack(spacing: 10) {
                    GroupLabel(text: "Recent projects")
                    Spacer()
                    filterField
                }
                .padding(.horizontal, 18)
                .padding(.top, 12)
                .padding(.bottom, 6)

                recentList(list)

                HStack(spacing: 16) {
                    Text("↑↓ select")
                    Text("↩ open")
                    Text(list.count > 1 ? "⌘1–⌘\(list.count) quick open" : "⌘1 quick open")
                    Spacer()
                    Text("esc cancel")
                }
                .font(.system(size: 11))
                .foregroundStyle(theme.text3)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
                .background(theme.sidebarC)
            }
            .frame(width: 600)
            .background(RoundedRectangle(cornerRadius: 12).fill(theme.elevatedC))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.borderC))
            .shadow(color: .black.opacity(0.5), radius: 25, y: 20)
            .padding(.top, 110)
            .accessibilityElement(children: .contain)
            .accessibilityLabel(group.map { "New \(noun) in \($0.name) group" } ?? "New \(noun)")
            .accessibilityAddTraits(.isModal)
        }
        .onAppear { DispatchQueue.main.async { filterFocused = true } }
        .onChange(of: store.newSessionFilter) { _, _ in store.newSessionIndex = 0 }
        .onExitCommand { store.closeNewSessionSheet() }
    }

    private var group: SessionGroup? { store.group(store.newSessionGroupId) }
    private var isTerminal: Bool { store.newSessionIsTerminal }
    private var noun: String { isTerminal ? "terminal" : "session" }
    private var shellName: String { LaunchCommand.shellName() }

    // MARK: Provider (BUB-10)

    /// Ready agents, then Terminal (always available, BUB-19).
    @ViewBuilder
    private var providerPicker: some View {
        let ready = providers.ready
        Group {
            HStack(spacing: 12) {
                GroupLabel(text: "Run")
                HStack(spacing: 2) {
                    ForEach(ready, id: \.self) { id in
                        providerOption(id)
                    }
                    if !ready.isEmpty {
                        Rectangle().fill(theme.borderC).frame(width: 1).padding(.vertical, 5).padding(.horizontal, 4)
                    }
                    terminalOption
                }
                .padding(2)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.sidebarC))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderC))
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Provider")
                Button("Manage…") { openSettings() }
                    .buttonStyle(.plain)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.accentTextC)
                    .help("Settings › Providers")
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 18)
            .padding(.bottom, 6)
        }
        Text(pickerHint)
            .font(.system(size: 11))
            .foregroundStyle(theme.text3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 60)
            .padding(.trailing, 18)
            .padding(.bottom, 12)
    }

    /// What the picked option starts, then any provider that isn't ready.
    private var pickerHint: String {
        let what = isTerminal
            ? "A plain \(shellName) prompt with your ~/.\(shellName)rc. Type claude, codex or gemini in it any time: the session becomes that agent until you exit."
            : "Starts \(store.newSessionProvider.descriptor.fullName) straight away. Exiting it ends the session."
        return notReadyNote.map { what + "\n" + $0 } ?? what
    }

    private var terminalOption: some View {
        let on = isTerminal
        return Button { store.newSessionProvider = .terminal } label: {
            HStack(spacing: 8) {
                Text(">_")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundStyle(theme.text2)
                    .accessibilityHidden(true)
                Text("Terminal")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(on ? theme.text1 : theme.text2)
                    .lineLimit(1)
                    .fixedSize()
                // Dropped first when the row is short of room (the tooltip still names it).
                ViewThatFits(in: .horizontal) {
                    Text("⌥⌘T").font(.system(size: 10)).foregroundStyle(theme.text3).lineLimit(1).fixedSize()
                    Color.clear.frame(width: 0, height: 0)
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? theme.selectedRowC : .clear))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.accentC, lineWidth: 1).opacity(on ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("A plain \(shellName) prompt, no agent (⌥⌘T)")
        .accessibilityLabel("Terminal")
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    private func providerOption(_ id: ProviderID) -> some View {
        let on = store.newSessionProvider == id
        let isDefault = id == store.effectiveDefaultProvider
        return Button { store.newSessionProvider = id } label: {
            HStack(spacing: 8) {
                ProviderTagText(provider: id)
                    .fixedSize()
                Text(id.descriptor.displayName)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(on ? theme.text1 : theme.text2)
                    .lineLimit(1)
                    .fixedSize()
                if isDefault {
                    // Dropped first when the row is short of room (Settings › Providers names the default).
                    ViewThatFits(in: .horizontal) {
                        Text("default").font(.system(size: 10)).foregroundStyle(theme.text3).lineLimit(1).fixedSize()
                        Color.clear.frame(width: 0, height: 0)
                    }
                }
            }
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 7).fill(on ? theme.selectedRowC : .clear))
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.accentC, lineWidth: 1).opacity(on ? 1 : 0))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(id.descriptor.displayName + (isDefault ? ", default" : ""))
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }

    /// "Gemini isn’t ready (installed, not signed in). Fix it in Settings › Providers."
    private var notReadyNote: String? {
        let names = (providers.statuses ?? []).filter { $0.state == .notSignedIn }.map(\.id.descriptor.displayName)
        guard !names.isEmpty else { return nil }
        let list = ListFormatter.localizedString(byJoining: names)
        return "\(list) \(names.count == 1 ? "isn’t" : "aren’t") ready (installed, not signed in). Fix it in Settings › Providers."
    }

    /// "New session", or "New session in [■ Work] group" from a group's Add new session.
    @ViewBuilder
    private var title: some View {
        if let g = group {
            HStack(spacing: 7) {
                Text("New \(noun) in")
                HStack(spacing: 6) {
                    GroupSwatch(color: g.color)
                    Text(g.name).foregroundStyle(theme.groupC(g.color)).lineLimit(1)
                }
                .padding(.vertical, 2)
                .padding(.leading, 7)
                .padding(.trailing, 9)
                .background(Capsule().fill(theme.sidebarC))
                .overlay(Capsule().stroke(theme.borderC))
                Text("group")
            }
            .font(.system(size: 15, weight: .semibold))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("New \(noun) in \(g.name) group")
            .accessibilityAddTraits(.isHeader)
        } else {
            Text("New \(noun)")
                .font(.system(size: 15, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
        }
    }

    /// "your Documents folder", "your home folder", "your scratch folder".
    private var quickFolderPhrase: String {
        let path = settings.quickSessionFolder
        if Session.abbreviate(path) == "~" { return "your home folder" }
        return "your \(SessionNaming.defaultName(for: path)) folder"
    }

    // MARK: Filter field (keyboard focus lives here so typing filters)

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(theme.text3)
                .accessibilityHidden(true)
            TextField("Filter recent", text: $store.newSessionFilter)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .focused($filterFocused)
                .accessibilityLabel("Filter recent projects")
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.escape) { store.closeNewSessionSheet(); return .handled }
                .onSubmit { store.openRecent(at: store.newSessionIndex) }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .frame(width: 200)
        .background(RoundedRectangle(cornerRadius: 6).fill(theme.sidebarC))
    }

    // MARK: Recent list

    @ViewBuilder
    private func recentList(_ list: [RecentProject]) -> some View {
        VStack(spacing: 2) {
            if list.isEmpty {
                Text(store.newSessionFilter.isEmpty
                     ? "No recent projects yet — open a project to start"
                     : "No recent projects match")
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 12)
            }
            ForEach(Array(list.enumerated()), id: \.element.path) { i, project in
                RecentRow(
                    project: project,
                    meta: RecentProjects.meta(sessionCount: store.sessionCount(inFolder: project.path), lastOpened: project.lastOpened),
                    shortcut: "⌘\(i + 1)",
                    focused: i == store.newSessionIndex
                ) {
                    store.openRecent(at: i)
                }
                .onHover { if $0 { store.newSessionIndex = i } }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 8)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Recent projects")
    }

    private func move(_ delta: Int) {
        let count = store.visibleRecents.count
        guard count > 0 else { return }
        store.newSessionIndex = (store.newSessionIndex + delta + count) % count
    }
}

private struct OptionCard: View {
    let icon: String
    let iconTint: Color
    let title: String
    let detail: String
    let hint: String
    let shortcut: String
    let monoHint: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(iconTint)
                    .frame(width: 28, height: 28)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 3) {
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(theme.text1)
                    Text(detail).font(.system(size: 11)).foregroundStyle(theme.text2)
                    Text(hint)
                        .font(monoHint ? .system(size: 11, design: .monospaced) : .system(size: 11))
                        .foregroundStyle(theme.text3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 10).fill(hover ? theme.selectedRowC : theme.sidebarC))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(theme.borderC))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("\(title) (\(shortcut))")
    }
}

private struct RecentRow: View {
    let project: RecentProject
    let meta: String
    let shortcut: String
    let focused: Bool
    let action: () -> Void

    @Environment(\.theme) private var theme

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: "folder")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.text3)
                    .frame(width: 18)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(project.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.text1)
                        .lineLimit(1)
                    Text(project.displayPath)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(theme.text3)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 8)
                Text(meta)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text2)
                    .lineLimit(1)
                    .fixedSize()
                Text(shortcut)
                    .font(.system(size: 11))
                    .foregroundStyle(theme.text3)
                    .frame(width: 24, alignment: .trailing)
            }
            .padding(.vertical, 8)
            .padding(.horizontal, 10)
            .background(RoundedRectangle(cornerRadius: 8).fill(focused ? theme.selectedRowC : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(project.name), \(project.displayPath), \(meta)")
        .accessibilityHint("Opens a new session in this folder. Shortcut \(shortcut)")
        .accessibilityAddTraits(focused ? .isSelected : [])
    }
}
