// Draws the background of the direct download's disk image window
// (scripts/make-dmg.sh): an arrow from the app to the Applications folder,
// and what to do. Finder draws the two icons and their names over it, where
// layout.json puts them.
//
//   xcrun swift scripts/dmg/background.swift <layout.json> <out dir> [<app>]
//
// Writes background.png and background@2x.png, which dmgbuild joins into one
// TIFF for Finder to pick from by the screen's scale. Given an app, it also
// writes preview@2x.png: the window as Finder shows it, the icons and their
// names drawn in, for looking at without mounting anything.
//
// A custom background keeps Finder's labels dark in Dark Mode too, so the
// background stays light. The caption is in English alone: Finder shows the
// one picture whatever the Mac's language. The app says the same in the
// user's language if it is opened from the disk image
// (App/Sources/UI/MoveToApplications.swift).
import AppKit
import CoreText

struct Layout: Decodable {
    let window: [CGFloat]
    let title_bar: CGFloat
    let icon_size: CGFloat
    let text_size: CGFloat
    let app: [CGFloat]
    let applications: [CGFloat]
}

let caption = "Drag Spora onto the Applications folder, then open it from there."

// The design system's colours (SporaDesign's tokens).
func rgb(_ hex: UInt32) -> NSColor {
    NSColor(srgbRed: CGFloat(hex >> 16 & 0xFF) / 255, green: CGFloat(hex >> 8 & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
}
let surface = rgb(0xF6F8F4) // sage-100
let ink = rgb(0x1D211D) // ink-900
let action = rgb(0xDB5F3D) // ember-500: the one thing to do

let args = CommandLine.arguments
guard args.count == 3 || args.count == 4 else {
    FileHandle.standardError.write("usage: background.swift <layout.json> <out dir> [<app>]\n".data(using: .utf8)!)
    exit(2)
}
let layoutURL = URL(fileURLWithPath: args[1])
let outDir = URL(fileURLWithPath: args[2], isDirectory: true)
let layout = try JSONDecoder().decode(Layout.self, from: Data(contentsOf: layoutURL))
// The whole window's height: below the content, the plain colour (layout.json).
let W = layout.window[0], H = layout.window[1] + layout.title_bar
let half = layout.icon_size / 2

// IBM Plex Sans, the app's own copy: the fonts sit in App/Resources/Fonts.
let fonts = layoutURL.deletingLastPathComponent().appendingPathComponent("../../App/Resources/Fonts")
for name in ["IBMPlexSans-Regular"] {
    let url = fonts.appendingPathComponent("\(name).ttf")
    var error: Unmanaged<CFError>?
    guard CTFontManagerRegisterFontsForURL(url as CFURL, .process, &error) else {
        FileHandle.standardError.write("cannot load \(url.path)\n".data(using: .utf8)!)
        exit(1)
    }
}
guard let captionFont = NSFont(name: "IBMPlexSans", size: 13) else {
    FileHandle.standardError.write("IBM Plex Sans did not load\n".data(using: .utf8)!)
    exit(1)
}

/// Draws `height` points of the window at `scale` pixels a point, y down from
/// the top left of its content.
func render(scale: CGFloat, height: CGFloat = H, _ draw: () -> Void) -> NSBitmapImageRep {
    let cg = CGContext(data: nil, width: Int(W * scale), height: Int(height * scale), bitsPerComponent: 8,
                       bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                       bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    cg.scaleBy(x: scale, y: scale)
    cg.translateBy(x: 0, y: height)
    cg.scaleBy(x: 1, y: -1)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: cg, flipped: true)
    draw()
    NSGraphicsContext.current = nil
    let rep = NSBitmapImageRep(cgImage: cg.makeImage()!)
    rep.size = NSSize(width: W, height: height) // 72 dpi at 1x, 144 at 2x
    return rep
}

func drawBackground() {
    surface.setFill()
    NSRect(x: 0, y: 0, width: W, height: H).fill()

    // The arrow, between the icons' edges.
    let y = layout.app[1]
    let from = layout.app[0] + half + 26, to = layout.applications[0] - half - 26
    let arrow = NSBezierPath()
    arrow.move(to: NSPoint(x: from, y: y))
    arrow.line(to: NSPoint(x: to, y: y))
    arrow.move(to: NSPoint(x: to - 10, y: y - 10))
    arrow.line(to: NSPoint(x: to, y: y))
    arrow.line(to: NSPoint(x: to - 10, y: y + 10))
    arrow.lineWidth = 3
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    action.setStroke()
    arrow.stroke()

    // The caption, centred below the icons' names.
    let text = NSAttributedString(string: caption, attributes: [.font: captionFont, .foregroundColor: ink])
    text.draw(at: NSPoint(x: ((W - text.size().width) / 2).rounded(), y: y + half + 62))
}

/// Finder's part, roughly: the icons, and their names in the system font.
func drawFinder(app: String) {
    let label: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: layout.text_size), .foregroundColor: NSColor.black,
    ]
    for (path, name, at) in [(app, "Spora", layout.app), ("/Applications", "Applications", layout.applications)] {
        let icon = NSWorkspace.shared.icon(forFile: URL(fileURLWithPath: path).standardizedFileURL.path)
        icon.draw(in: NSRect(x: at[0] - half, y: at[1] - half, width: layout.icon_size, height: layout.icon_size),
                  from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
        let text = NSAttributedString(string: name, attributes: label)
        text.draw(at: NSPoint(x: at[0] - text.size().width / 2, y: at[1] + half + 4))
    }
}

func write(_ rep: NSBitmapImageRep, _ name: String) throws {
    try rep.representation(using: .png, properties: [:])!.write(to: outDir.appendingPathComponent(name))
}

try write(render(scale: 1, drawBackground), "background.png")
try write(render(scale: 2, drawBackground), "background@2x.png")
if args.count == 4 {
    // As much as macOS 26 shows, under its 32-point title bar.
    try write(render(scale: 2, height: layout.window[1]) { drawBackground(); drawFinder(app: args[3]) },
              "preview@2x.png")
}
