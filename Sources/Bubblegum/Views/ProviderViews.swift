import SwiftUI
import BubblegumCore

/// The mono text tag for a provider: `cl`, `cx`, `gm` (BUB-10). No brand logos.
struct ProviderTagText: View {
    let provider: ProviderID
    var size: CGFloat = 11
    var color: Color? = nil
    @Environment(\.theme) private var theme

    var body: some View {
        Text(provider.descriptor.shortTag)
            .font(.system(size: size, weight: .bold, design: .monospaced))
            .foregroundStyle(color ?? theme.text1)
            .accessibilityHidden(true)
    }
}

/// Small yellow dot on a tag: installed but not signed in.
struct SignInWarningDot: View {
    var size: CGFloat = 8
    var ring: Color
    @Environment(\.theme) private var theme

    var body: some View {
        Circle()
            .fill(theme.signInWarningC)
            .frame(width: size, height: size)
            .overlay(Circle().stroke(ring, lineWidth: 1.5))
            .accessibilityHidden(true)
    }
}

/// Sidebar footer (bottom left): `sh` (always, BUB-19), one tag per installed provider, a pink ring
/// on what the selected session runs now, its name (and "· default"), then Settings. Clicking the
/// tags opens Settings › Providers.
struct ProviderFooter: View {
    @EnvironmentObject private var store: SessionStore
    @EnvironmentObject private var providers: ProviderDetector
    @Environment(\.theme) private var theme
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        let installed = [Self.terminalStatus] + installedStatuses
        let active = store.selected?.currentProvider ?? store.effectiveDefaultProvider
        let isDefault = active == store.effectiveDefaultProvider
        HStack(spacing: 6) {
            Button { openSettings() } label: {
                HStack(spacing: 6) {
                    ForEach(installed) { status in
                        mark(status, isActive: status.id == active, isDefault: status.id == store.effectiveDefaultProvider)
                    }
                    Text(footerText(active: active, isDefault: isDefault))
                        .font(.system(size: 12))
                        .foregroundStyle(theme.text2)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.leading, 6)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Providers — open Settings")
            .accessibilityLabel(accessibilityText(installed, active: active, isDefault: isDefault))
            .accessibilityHint("Opens Settings › Providers")

            IconButton(systemImage: "gearshape", label: "Settings (⌘,)") { openSettings() }
        }
    }

    /// The shell is always there.
    private static let terminalStatus = ProviderStatus(id: .terminal, state: .ready)

    /// "Terminal", "Claude · in terminal" (BUB-19), "Claude · default".
    private func footerText(active: ProviderID, isDefault: Bool) -> String {
        if active == .terminal { return active.descriptor.displayName }
        if store.selected?.isTerminal == true { return active.descriptor.displayName + " · in terminal" }
        return active.descriptor.displayName + (isDefault ? " · default" : "")
    }

    /// Installed agents; before the first detection, the selected session's agent alone.
    private var installedStatuses: [ProviderStatus] {
        guard let statuses = providers.statuses else {
            let agent = store.selected?.conversationProvider ?? store.effectiveDefaultProvider
            return [ProviderStatus(id: agent, state: .ready)]
        }
        return statuses.filter(\.isInstalled)
    }

    private func mark(_ status: ProviderStatus, isActive: Bool, isDefault: Bool) -> some View {
        let warn = status.state == .notSignedIn
        let color = warn ? theme.text3 : (status.id == .terminal ? theme.text2 : theme.text1)
        return ProviderTagText(provider: status.id, size: 12, color: color)
            .frame(minWidth: 30, minHeight: 26)
            .padding(.horizontal, 2)
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(theme.accentC, lineWidth: 1.5).opacity(isActive ? 1 : 0))
            .overlay(alignment: .topTrailing) {
                if warn { SignInWarningDot(ring: theme.sidebarC).offset(x: 1, y: -1) }
            }
            .help(tooltip(status, isActive: isActive, isDefault: isDefault))
    }

    private func tooltip(_ status: ProviderStatus, isActive: Bool, isDefault: Bool) -> String {
        var parts = [status.id.descriptor.fullName, ProviderStatusText.short(status)]
        if isDefault { parts.append("Default") }
        if isActive { parts.append("This session") }
        return parts.joined(separator: " — ")
    }

    private func accessibilityText(_ installed: [ProviderStatus], active: ProviderID, isDefault: Bool) -> String {
        let list = installed.map { "\($0.id.descriptor.displayName) \(ProviderStatusText.short($0))" }.joined(separator: ", ")
        return "Providers: \(list). This session: \(footerText(active: active, isDefault: isDefault))"
    }
}

enum ProviderStatusText {
    /// "Ready · v2.1.3", "Installed · v0.13 · not signed in", "Not installed".
    static func long(_ s: ProviderStatus) -> String {
        let v = s.version.map { " · v" + $0 } ?? ""
        switch s.state {
        case .ready: return "Ready" + v
        case .notSignedIn: return "Installed" + v + " · not signed in"
        case .notInstalled: return "Not installed"
        }
    }

    static func short(_ s: ProviderStatus) -> String {
        if s.id == .terminal { return "Always available" }
        switch s.state {
        case .ready: return "Ready"
        case .notSignedIn: return "Not signed in"
        case .notInstalled: return "Not installed"
        }
    }
}
