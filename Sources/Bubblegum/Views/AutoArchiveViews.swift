import SwiftUI
import BubblegumCore

/// BUB-38 (Auto-archive modal artboard): "N sessions inactive for over a week", the oldest four,
/// and Never ask · Archive now · Always archive automatically. Esc or a click outside = not now.
struct AutoArchiveDialog: View {
    let prompt: AutoArchivePrompt
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme

    var body: some View {
        let now = Date()
        let sessions = prompt.ids.compactMap { store.session($0) }
        let preview = Array(sessions.prefix(AutoArchive.previewCount))
        let more = sessions.count - preview.count
        ZStack(alignment: .top) {
            Color.black.opacity(theme.isDark ? 0.55 : 0.28)
                .onTapGesture { store.dismissAutoArchivePrompt() }
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .top, spacing: 14) {
                    Image(systemName: "archivebox")
                        .font(.system(size: 18))
                        .foregroundStyle(theme.accentTextC)
                        .frame(width: 40, height: 40)
                        .background(RoundedRectangle(cornerRadius: 10).fill(theme.selectedRowC))
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(AutoArchive.sessions(sessions.count)) inactive for \(AutoArchive.overPhrase(days: prompt.thresholdDays))")
                            .font(.system(size: 15, weight: .semibold))
                            .accessibilityAddTraits(.isHeader)
                        Text("Archive them to tidy up the sidebar. They move to the Archived section, and you can open or unarchive any of them later.")
                            .font(.system(size: 12))
                            .lineSpacing(2)
                            .foregroundStyle(theme.text2)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 20)
                .padding(.top, 20)

                VStack(alignment: .leading, spacing: 0) {
                    ForEach(preview) { s in row(s, now: now) }
                    if more > 0 {
                        Rectangle().fill(theme.borderC).frame(height: 1)
                        Text("and \(more) more")
                            .font(.system(size: 12))
                            .foregroundStyle(theme.text3)
                            .padding(.leading, 28)
                            .frame(height: 28)
                    }
                }
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 8).fill(theme.terminalC))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(theme.borderC))
                .padding(.horizontal, 20)
                .padding(.top, 16)

                HStack(spacing: 7) {
                    Image(systemName: "info.circle").font(.system(size: 11)).accessibilityHidden(true)
                    Text("Running sessions and ones waiting for you are never archived.")
                }
                .font(.system(size: 11))
                .foregroundStyle(theme.text3)
                .padding(.horizontal, 20)
                .padding(.top, 12)

                Rectangle().fill(theme.borderC).frame(height: 1).padding(.top, 18)

                HStack(spacing: 8) {
                    Button { store.neverAskAboutInactive() } label: {
                        Text("Never ask")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.text3)
                            .padding(.horizontal, 4)
                            .frame(height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                    Button { store.archiveInactiveNow() } label: {
                        Text("Archive now")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.text1)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevatedC))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(theme.popoverBorderC))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button { store.archiveInactiveAlways() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "arrow.clockwise").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                            Text("Always archive automatically")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.shortcutBadgeOnAccentC)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 7).fill(theme.accentC))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(.defaultAction)
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 14)
            }
            .frame(width: 460)
            .background(RoundedRectangle(cornerRadius: 12).fill(theme.popoverC))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.popoverBorderC))
            .shadow(color: .black.opacity(theme.isDark ? 0.6 : 0.2), radius: 30, y: 24)
            .padding(.top, 140)
            .accessibilityElement(children: .contain)
            .accessibilityAddTraits(.isModal)
        }
        .onExitCommand { store.dismissAutoArchivePrompt() }
    }

    private func row(_ s: Session, now: Date) -> some View {
        let group = store.group(s.groupId)
        return HStack(spacing: 9) {
            if let group {
                GroupSwatch(color: group.color, size: 7)
            } else {
                Circle().fill(theme.text3).frame(width: 7, height: 7).accessibilityHidden(true)
            }
            Text(s.name)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            Text(group?.name ?? "Ungrouped")
                .font(.system(size: 11))
                .foregroundStyle(theme.text3)
                .lineLimit(1)
            Text(AutoArchive.age(of: s, now: now))
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(theme.text3)
                .frame(width: 34, alignment: .trailing)
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .frame(height: 30)
        .accessibilityElement(children: .combine)
    }
}

/// BUB-38: bottom-right toast after an archive run, for 6 s, with Undo when it archived something.
struct ArchiveToastView: View {
    let toast: ArchiveToast
    @EnvironmentObject private var store: SessionStore
    @Environment(\.theme) private var theme
    @State private var hoverClose = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "archivebox")
                .font(.system(size: 14))
                .foregroundStyle(theme.accentTextC)
                .frame(width: 32, height: 32)
                .background(Circle().fill(theme.selectedRowC))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(toast.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(theme.text1)
                Text(toast.subtitle)
                    .font(.system(size: 12))
                    .foregroundStyle(theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if toast.run != nil {
                Button { store.undoArchiveRun() } label: {
                    Text("Undo")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(theme.text1)
                        .padding(.horizontal, 10)
                        .frame(height: 26)
                        .background(RoundedRectangle(cornerRadius: 6).fill(theme.elevatedC))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(theme.popoverBorderC))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button { store.dismissArchiveToast() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(theme.text2)
                    .frame(width: 22, height: 22)
                    .background(RoundedRectangle(cornerRadius: 5).fill(hoverClose ? theme.text3.opacity(0.18) : .clear))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hoverClose = $0 }
            .accessibilityLabel("Dismiss")
        }
        .padding(EdgeInsets(top: 12, leading: 14, bottom: 12, trailing: 12))
        .frame(width: 360)
        .background(RoundedRectangle(cornerRadius: 12).fill(theme.popoverC))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.popoverBorderC))
        .shadow(color: .black.opacity(theme.isDark ? 0.5 : 0.18), radius: 20, y: 16)
        .accessibilityElement(children: .contain)
        .onAppear {
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: "\(toast.title). \(toast.subtitle)",
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
        }
    }
}
