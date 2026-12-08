import AppKit
import SwiftUI

/// Menu item icons in the menu's text colour (white in the dark theme). A plain SF Symbol in a
/// SwiftUI menu becomes a template image, which the menu tints with the app's pink accent.
enum MenuIcon {
    private static var cache: [String: NSImage] = [:]

    @MainActor
    static func image(_ name: String, dark: Bool) -> NSImage {
        let key = "\(name)|\(dark)"
        if let hit = cache[key] { return hit }
        // The menu's own label colour in each theme (menus follow the app theme).
        let color = dark ? NSColor(white: 1, alpha: 0.85) : NSColor(white: 0, alpha: 0.85)
        let config = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [color]))
        let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(config)
        let size = symbol?.size ?? NSSize(width: 16, height: 16)
        let image = NSImage(size: size, flipped: false) { rect in
            symbol?.draw(in: rect)
            return true
        }
        image.isTemplate = false
        cache[key] = image
        return image
    }
}

/// A menu item's title and icon, the icon drawn by `MenuIcon`.
struct MenuLabel: View {
    let title: String
    let systemImage: String
    @Environment(\.theme) private var theme

    init(_ title: String, systemImage: String) {
        self.title = title
        self.systemImage = systemImage
    }

    var body: some View {
        Label {
            Text(title)
        } icon: {
            Image(nsImage: MenuIcon.image(systemImage, dark: theme.isDark))
        }
    }
}
