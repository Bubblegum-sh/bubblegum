import SwiftUI
import BubblegumCore

/// BUB-26 (GitHub star prompt artboard): a non-modal card in the main window's bottom-right
/// corner. "Enjoying Bubblegum?" with Star on GitHub / Maybe later / Don't ask again, then
/// "Thanks for the support" for 4 s.
struct StarPromptView: View {
    @EnvironmentObject private var starPrompt: StarPromptController

    var body: some View {
        Group {
            switch starPrompt.stage {
            case .prompt: StarPromptCard().transition(.opacity.combined(with: .move(edge: .bottom)))
            case .thanks: StarThanksCard().transition(.opacity)
            case .hidden: EmptyView()
            }
        }
        .animation(.easeOut(duration: 0.25), value: starPrompt.stage)
        .padding(20)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }
}

private struct StarPromptCard: View {
    @EnvironmentObject private var starPrompt: StarPromptController
    @Environment(\.theme) private var theme

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(nsImage: BubblegumIcon.image(size: 80))
                .resizable()
                .frame(width: 40, height: 40)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("Enjoying Bubblegum?")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(theme.text1)
                        .accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    CloseButton { starPrompt.later() }
                }
                Text("Bubblegum is free and open source. A star on GitHub helps other developers find it.")
                    .font(.system(size: 12))
                    .lineSpacing(3)
                    .foregroundStyle(theme.text2)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Button { starPrompt.star() } label: {
                        HStack(spacing: 7) {
                            Image(systemName: "star.fill").font(.system(size: 11)).accessibilityHidden(true)
                            Text("Star on GitHub")
                        }
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(theme.shortcutBadgeOnAccentC)
                        .padding(.horizontal, 12)
                        .frame(height: 30)
                        .background(RoundedRectangle(cornerRadius: 7).fill(theme.accentC))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)

                    Button { starPrompt.later() } label: {
                        Text("Maybe later")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(theme.text1)
                            .padding(.horizontal, 12)
                            .frame(height: 30)
                            .background(RoundedRectangle(cornerRadius: 7).fill(theme.elevatedC))
                            .overlay(RoundedRectangle(cornerRadius: 7).stroke(theme.popoverBorderC))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 6)
                Button { starPrompt.dontAskAgain() } label: {
                    Text("Don’t ask again")
                        .font(.system(size: 11))
                        .foregroundStyle(theme.text3)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(EdgeInsets(top: 16, leading: 16, bottom: 14, trailing: 16))
        .frame(width: 372, alignment: .leading)
        .modifier(StarCardChrome())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Enjoying Bubblegum?")
    }
}

private struct CloseButton: View {
    let action: () -> Void
    @Environment(\.theme) private var theme
    @State private var hover = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(.system(size: 9, weight: .semibold))
                .foregroundStyle(theme.text2)
                .frame(width: 22, height: 22)
                .background(RoundedRectangle(cornerRadius: 5).fill(hover ? theme.text3.opacity(0.18) : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hover = $0 }
        .help("Close — ask me later")
        .accessibilityLabel("Close — ask me later")
    }
}

private struct StarThanksCard: View {
    @Environment(\.theme) private var theme
    @State private var remaining: CGFloat = 1

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: "star.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(theme.accentTextC)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(theme.selectedRowC))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Thanks for the support")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(theme.text1)
                    Text("GitHub opened in your browser.")
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text2)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            // Time left before the card fades.
            GeometryReader { geo in
                Rectangle().fill(theme.accentC).frame(width: geo.size.width * remaining)
            }
            .frame(height: 2)
            .background(theme.borderC)
            .accessibilityHidden(true)
        }
        .frame(width: 372)
        .modifier(StarCardChrome())
        .accessibilityElement(children: .combine)
        .onAppear {
            withAnimation(.linear(duration: StarPrompt.thanksDuration)) { remaining = 0 }
            NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested, userInfo: [
                .announcement: "Thanks for the support. GitHub opened in your browser.",
                .priority: NSAccessibilityPriorityLevel.medium.rawValue,
            ])
        }
    }
}

/// Popover surface shared by both cards.
private struct StarCardChrome: ViewModifier {
    @Environment(\.theme) private var theme

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: 12).fill(theme.popoverC))
            .clipShape(RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(theme.popoverBorderC))
            .shadow(color: .black.opacity(theme.isDark ? 0.5 : 0.18), radius: 20, y: 16)
    }
}
