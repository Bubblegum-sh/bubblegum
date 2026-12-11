import AppKit
import SwiftUI

/// Menu item icons in the menu's text colour (white in the dark theme). A plain SF Symbol in a
/// SwiftUI menu becomes a template image, which the menu tints with the app's pink accent.
///
/// The symbol sits in the middle of a taller, fixed-width canvas: NSMenu has no row-height
/// setting, but a row grows to fit its image, and the fixed width lines up every title.
enum MenuIcon {
    /// Canvas for every menu icon. Its height sets the menu row height.
    static let canvas = NSSize(width: 18, height: 26)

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
        let image = NSImage(size: canvas, flipped: false) { rect in
            guard let symbol else { return true }
            symbol.draw(in: centered(symbol.size, in: rect))
            return true
        }
        image.isTemplate = false
        cache[key] = image
        return image
    }

    /// A colour swatch on the same canvas, so the colour submenu's rows match.
    static func swatch(_ color: NSColor, size: CGFloat = 12) -> NSImage {
        let image = NSImage(size: canvas, flipped: false) { rect in
            color.setFill()
            NSBezierPath(roundedRect: centered(NSSize(width: size, height: size), in: rect).insetBy(dx: 1, dy: 1),
                         xRadius: size / 4, yRadius: size / 4).fill()
            return true
        }
        image.isTemplate = false
        return image
    }

    private static func centered(_ size: NSSize, in rect: NSRect) -> NSRect {
        NSRect(x: ((rect.width - size.width) / 2).rounded(), y: ((rect.height - size.height) / 2).rounded(),
               width: size.width, height: size.height)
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
