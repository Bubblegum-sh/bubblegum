// Renders the app icon (pink rounded square, white prompt chevron ">" blowing a gum bubble)
// from the App icon artboard's SVG geometry into an AppIcon.appiconset (16–1024 px).
// Keep in sync with BubblegumIcon in Sources/Bubblegum/App/About.swift.
// Usage: swift scripts/make-icon.swift <output .appiconset dir>
import AppKit
import CoreGraphics

let out = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "Resources/Assets.xcassets/AppIcon.appiconset")
try FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)

func color(_ hex: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}

/// Draws the artboard on the 1024 grid, in SVG coordinates (y down):
///   <rect x="100" y="100" width="824" height="824" rx="185" fill="url(#bg)"/>   #FF4D8D → #E30066, top to bottom
///   <polyline points="250,372 400,512 250,652" stroke="#FFFFFF" stroke-width="84" round caps/joins/>
///   <circle cx="640" cy="512" r="160" fill="#FFFFFF"/>
///   <ellipse cx="584" cy="446" rx="46" ry="30" transform="rotate(-35 584 446)" fill="#FFB8D1"/>
func draw(in ctx: CGContext) {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let bg = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 185, cornerHeight: 185, transform: nil)
    ctx.saveGState()
    ctx.addPath(bg)
    ctx.clip()
    let gradient = CGGradient(colorsSpace: cs, colors: [color(0xFF4D8D), color(0xE30066)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: 100), end: CGPoint(x: 0, y: 924), options: [])
    ctx.restoreGState()

    let white = CGColor(gray: 1, alpha: 1)
    ctx.setStrokeColor(white)
    ctx.setLineWidth(84)
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.addLines(between: [CGPoint(x: 250, y: 372), CGPoint(x: 400, y: 512), CGPoint(x: 250, y: 652)])
    ctx.strokePath()

    ctx.setFillColor(white)
    ctx.fillEllipse(in: CGRect(x: 640 - 160, y: 512 - 160, width: 320, height: 320))

    ctx.saveGState()
    ctx.translateBy(x: 584, y: 446)
    ctx.rotate(by: -35 * .pi / 180)
    ctx.setFillColor(color(0xFFB8D1))
    ctx.fillEllipse(in: CGRect(x: -46, y: -30, width: 92, height: 60))
    ctx.restoreGState()
}

func render(_ px: Int) -> Data {
    let cs = CGColorSpace(name: CGColorSpace.sRGB)!
    let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let s = CGFloat(px) / 1024
    // Flip to SVG coordinates (y down).
    ctx.translateBy(x: 0, y: CGFloat(px))
    ctx.scaleBy(x: s, y: -s)
    draw(in: ctx)
    let rep = NSBitmapImageRep(cgImage: ctx.makeImage()!)
    return rep.representation(using: .png, properties: [:])!
}

var images: [[String: String]] = []
for base in [16, 32, 128, 256, 512] {
    for scale in [1, 2] {
        let px = base * scale
        let name = "icon_\(base)x\(base)\(scale == 2 ? "@2x" : "").png"
        try render(px).write(to: out.appendingPathComponent(name))
        images.append(["idiom": "mac", "size": "\(base)x\(base)", "scale": "\(scale)x", "filename": name])
    }
}
let contents: [String: Any] = ["images": images, "info": ["author": "xcode", "version": 1]]
let json = try JSONSerialization.data(withJSONObject: contents, options: [.prettyPrinted, .sortedKeys])
try json.write(to: out.appendingPathComponent("Contents.json"))
print("Wrote \(images.count) icons to \(out.path)")
