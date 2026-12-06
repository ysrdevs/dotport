// Draws the Dotport app icon: the dark squircle its sister apps share, with two arrows of glowing dots on a dot display: down in the app's lime, up in silver.
//
// Usage: swift Scripts/make-icon.swift <out-dir> [--sheet <png>]
//   Writes <out-dir>/AppIcon.icns (16 to 512 points, each with its @2x, through an .iconset and iconutil) and,
//   beside <out-dir>, docs/icon.png (512 px).
//   --sheet writes the icon at 256, 64, 32 and 16 px on a light and a dark background instead, the small ones
//   enlarged, to judge it.
//
// Every size is drawn at that size from the same code. The small ones are not the large one shrunk: the dots
// sit on whole pixels, the display has fewer of them, and the smallest is two plain arrows.
import AppKit

let arguments = CommandLine.arguments
func option(_ name: String) -> String? {
    arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil }
}
guard arguments.count >= 2, !arguments[1].hasPrefix("--") else {
    print("usage: make-icon.swift <out-dir> [--sheet <png>]")
    exit(1)
}
let outDir = URL(fileURLWithPath: arguments[1])

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(srgbRed: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255, blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
}

/// A dot's colour, the deeper shade its glow falls off into, the pale middle of one burning hot and its rim.
struct Tone {
    let color: UInt32, glow: UInt32, pale: UInt32, rim: UInt32
}
/// Down is the app's colour; up is the silver the app draws it in.
let lime = Tone(color: 0xB4F03C, glow: 0x7FBF1E, pale: 0xF4FFD6, rim: 0x86C41F)
let silver = Tone(color: 0xE4E7EC, glow: 0x9AA3B5, pale: 0xFFFFFF, rim: 0xAEB5C2)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func drawBackground(_ ctx: CGContext, side s: CGFloat, rect: CGRect) {
    let radius = rect.width * 0.225
    let squircle = CGPath(roundedRect: rect, cornerWidth: radius, cornerHeight: radius, transform: nil)
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -s * 0.012), blur: s * 0.035, color: rgb(0x000000, 0.35))
    ctx.addPath(squircle)
    ctx.setFillColor(rgb(0x171A24))
    ctx.fillPath()
    ctx.restoreGState()

    ctx.saveGState()
    ctx.addPath(squircle)
    ctx.clip()
    let slate = CGGradient(colorsSpace: space, colors: [rgb(0x303850), rgb(0x131724)] as CFArray, locations: [0, 1])!
    ctx.drawLinearGradient(slate, start: CGPoint(x: rect.minX, y: rect.maxY), end: CGPoint(x: rect.maxX, y: rect.minY), options: [])
    let sheen = CGGradient(colorsSpace: space, colors: [rgb(0xFFFFFF, 0.10), rgb(0xFFFFFF, 0)] as CFArray, locations: [0, 1])!
    let top = CGPoint(x: rect.midX, y: rect.maxY)
    ctx.drawRadialGradient(sheen, startCenter: top, startRadius: 0, endCenter: top, endRadius: rect.width * 0.9, options: [])
    // The light the lit dots throw on the slate.
    let pool = CGGradient(colorsSpace: space, colors: [rgb(lime.glow, 0.16), rgb(lime.glow, 0.06), rgb(lime.glow, 0)] as CFArray, locations: [0, 0.45, 1])!
    let middle = CGPoint(x: rect.midX, y: rect.midY)
    ctx.drawRadialGradient(pool, startCenter: middle, startRadius: 0, endCenter: middle, endRadius: rect.width * 0.62, options: [])
    ctx.restoreGState()
}

/// A lit dot: a glow around it, and paler in the middle than at its rim.
func glowDot(_ ctx: CGContext, side s: CGFloat, center: CGPoint, radius: CGFloat, tone: Tone, glow: Bool = true) {
    let disc = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    let small = s <= 32
    ctx.saveGState()
    if glow {
        ctx.setShadow(offset: .zero, blur: s * (small ? 0.03 : 0.05), color: rgb(tone.glow, small ? 0.55 : 0.9))
    }
    ctx.setFillColor(rgb(tone.color))
    if radius <= 1 { ctx.fill(disc) } else { ctx.fillEllipse(in: disc) }
    ctx.restoreGState()
    guard !small else { return }
    ctx.saveGState()
    ctx.addEllipse(in: disc)
    ctx.clip()
    let shine = CGGradient(colorsSpace: space, colors: [rgb(tone.pale, 1), rgb(tone.pale, 0.6), rgb(tone.color, 0), rgb(tone.rim, 0.5)] as CFArray, locations: [0, 0.33, 0.78, 1])!
    ctx.drawRadialGradient(shine, startCenter: center, startRadius: 0, endCenter: center, endRadius: radius, options: [])
    ctx.restoreGState()
}

/// The display at 64 pixels and up: "d" is a dot of the arrow down, "u" one of the arrow up, "." an unlit one.
let large = [
    ".........",
    "..d...u..",
    "..d..uuu.",
    "..d.u.u.u",
    "..d...u..",
    "d.d.d.u..",
    ".ddd..u..",
    "..d...u..",
    ".........",
]
/// Two arrows of dots on a dot display, one down and one up.
func draw(_ ctx: CGContext, side s: CGFloat) {
    let inset = max((s * 0.098).rounded(.down), 1)
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    drawBackground(ctx, side: s, rect: rect)
    if s <= 32 {
        // No room for dots: two plain arrows, a pixel wide at 16 pixels and two at 32.
        let k: CGFloat = s <= 16 ? 1 : 2
        func arrow(x: CGFloat, tone: Tone, down: Bool) {
            func fill(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ alpha: CGFloat) {
                ctx.setFillColor(rgb(tone.color, alpha))
                ctx.fill(CGRect(x: x * k, y: y * k, width: w * k, height: h * k))
            }
            fill(x, 4, 1, 8, 1)
            let y: CGFloat = down ? 5 : 10
            fill(x - 1, y, 3, 1, 0.9)
            fill(x - 2, down ? y + 1 : y - 1, 1, 1, 0.55)
            fill(x + 2, down ? y + 1 : y - 1, 1, 1, 0.55)
        }
        arrow(x: 5, tone: lime, down: true)
        arrow(x: 10, tone: silver, down: false)
        return
    }
    let rows = large
    let count = CGFloat(rows[0].count)
    var pitch = rect.width / (count + 2.2)
    if s <= 128 { pitch = pitch.rounded(.down) }
    let radius = max(pitch * 0.36, 1.5)
    let span = pitch * (count - 1)
    var left = rect.midX - span / 2
    var topY = rect.midY + pitch * CGFloat(rows.count - 1) / 2
    if s <= 128 {
        // Whole pixels, so every dot is as sharp as the next.
        left = (left - radius).rounded() + radius
        topY = (topY - radius).rounded() + radius
    }
    for (r, row) in rows.enumerated() {
        for (c, mark) in row.enumerated() {
            let centre = CGPoint(x: left + CGFloat(c) * pitch, y: topY - CGFloat(r) * pitch)
            switch mark {
            case "d": glowDot(ctx, side: s, center: centre, radius: radius, tone: lime)
            case "u": glowDot(ctx, side: s, center: centre, radius: radius, tone: silver)
            default:
                ctx.setFillColor(rgb(0xFFFFFF, 0.075))
                ctx.fillEllipse(in: CGRect(x: centre.x - radius, y: centre.y - radius, width: radius * 2, height: radius * 2))
            }
        }
    }
}

func render(pixels: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    draw(ctx, side: CGFloat(pixels))
    return ctx.makeImage()!
}

func write(_ image: CGImage, to url: URL) {
    let rep = NSBitmapImageRep(cgImage: image)
    guard let png = rep.representation(using: .png, properties: [:]) else { return }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
    do { try png.write(to: url) } catch { print("could not write \(url.path): \(error.localizedDescription)"); exit(1) }
}

if let sheet = option("--sheet") {
    let sizes = [(256, 1), (64, 2), (32, 4), (16, 6)]
    let gap = 28, pad = 30
    let cell = sizes.reduce(0) { $0 + $1.0 * $1.1 } + gap * (sizes.count - 1)
    let panel = cell + pad * 2
    let height = 256 + pad * 2
    let ctx = CGContext(data: nil, width: panel * 2, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .none
    for (half, hex) in [UInt32(0xE9ECF2), UInt32(0x1E1F22)].enumerated() {
        ctx.setFillColor(rgb(hex))
        ctx.fill(CGRect(x: half * panel, y: 0, width: panel, height: height))
        var x = half * panel + pad
        for (size, zoom) in sizes {
            ctx.draw(render(pixels: size), in: CGRect(x: x, y: pad, width: size * zoom, height: size * zoom))
            x += size * zoom + gap
        }
    }
    write(ctx.makeImage()!, to: URL(fileURLWithPath: sheet))
    print("wrote \(sheet)")
    exit(0)
}

let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("AppIcon-\(ProcessInfo.processInfo.processIdentifier).iconset")
try? FileManager.default.removeItem(at: iconset)
let sizes: [(String, Int)] = [
    ("icon_16x16", 16), ("icon_16x16@2x", 32), ("icon_32x32", 32), ("icon_32x32@2x", 64),
    ("icon_128x128", 128), ("icon_128x128@2x", 256), ("icon_256x256", 256), ("icon_256x256@2x", 512),
    ("icon_512x512", 512), ("icon_512x512@2x", 1024),
]
for (name, size) in sizes {
    write(render(pixels: size), to: iconset.appendingPathComponent("\(name).png"))
}
try? FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let icns = outDir.appendingPathComponent("AppIcon.icns")
let iconutil = Process()
iconutil.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
iconutil.arguments = ["-c", "icns", "-o", icns.path, iconset.path]
do { try iconutil.run() } catch { print("could not run iconutil: \(error.localizedDescription)"); exit(1) }
iconutil.waitUntilExit()
try? FileManager.default.removeItem(at: iconset)
guard iconutil.terminationStatus == 0 else {
    print("iconutil failed")
    exit(1)
}
let preview = outDir.deletingLastPathComponent().appendingPathComponent("docs/icon.png")
write(render(pixels: 512), to: preview)
print("wrote \(icns.path) and \(preview.path)")
