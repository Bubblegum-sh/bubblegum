import AppKit
import BubblegumCore

/// "About Bubblegum": name, version and icon from code, so it is complete even when the
/// app runs without its bundle (e.g. from Xcode, where there is no Info.plist or AppIcon).
@MainActor
enum About {
    static func show() {
        let credits = NSAttributedString(
            string: "Run several Claude Code sessions side by side.",
            attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]
        )
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "Bubblegum",
            .applicationVersion: AppVersion.version,
            .version: AppVersion.build,
            .applicationIcon: appIcon,
            .credits: credits,
            NSApplication.AboutPanelOptionKey(rawValue: "Copyright"): AppVersion.copyright,
        ])
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The bundle's icon when there is one, otherwise the same artwork drawn in code.
    static var appIcon: NSImage {
        if Bundle.main.bundleURL.pathExtension == "app", let icon = NSApp.applicationIconImage { return icon }
        return BubblegumIcon.image(size: 512)
    }
}

/// The app icon (App icon artboard): pink rounded square, gradient #FF4D8D → #E30066, with a white
/// prompt chevron ">" blowing a gum bubble. Same geometry as scripts/make-icon.swift, on the 1024-point icon grid.
enum BubblegumIcon {
    static func image(size: CGFloat) -> NSImage {
        NSImage(size: NSSize(width: size, height: size), flipped: true) { rect in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            let s = rect.width / 1024
            ctx.scaleBy(x: s, y: s)
            let bg = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
            ctx.saveGState()
            ctx.addPath(bg)
            ctx.clip()
            let colors = [NSColor.hex(0xFF4D8D).cgColor, NSColor.hex(0xE30066).cgColor] as CFArray
            if let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB), colors: colors, locations: [0, 1]) {
                ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
            }
            ctx.restoreGState()

            // Prompt chevron: polyline 250,372 → 400,512 → 250,652, stroke 84, round caps/joins.
            ctx.setStrokeColor(NSColor.white.cgColor)
            ctx.setLineWidth(84)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.addLines(between: [CGPoint(x: 250, y: 372), CGPoint(x: 400, y: 512), CGPoint(x: 250, y: 652)])
            ctx.strokePath()

            // Bubble: circle at (640, 512), r 160.
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fillEllipse(in: CGRect(x: 480, y: 352, width: 320, height: 320))

            // Highlight: ellipse at (584, 446), 46×30, rotated −35°.
            ctx.saveGState()
            ctx.translateBy(x: 584, y: 446)
            ctx.rotate(by: -35 * .pi / 180)
            ctx.setFillColor(NSColor.hex(0xFFB8D1).cgColor)
            ctx.fillEllipse(in: CGRect(x: -46, y: -30, width: 92, height: 60))
            ctx.restoreGState()
            return true
        }
    }
}
