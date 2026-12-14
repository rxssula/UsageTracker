#!/usr/bin/env swift
// Generates Resources/AppIcon.icns for UsageTracker.
//
//   swift scripts/make-icon.swift                       # icon only
//   swift scripts/make-icon.swift --preview out.png     # icon + contact sheet
//
// The icon is drawn as vectors at every target size (not downscaled from one
// bitmap), so the small sizes stay crisp. Geometry is expressed in a 1024-unit
// canvas following Apple's macOS icon layout: an 824x824 body centred with
// 100-unit margins, a continuous-corner squircle with roughly 185 units of
// corner curvature, and a soft drop shadow that stays inside the canvas.
//
// The mark: a 280-degree gauge ring with an 80-degree gap centred at the
// bottom. The unfilled part is a solid slate segment, the value is filled to
// about two thirds in a mint-to-teal gradient, so the ring reads as a partly
// used meter rather than a spinner. Two tones, one gap, no text, and no provider
// branding: at 16 px it is still a dark square with a bright arc.

import AppKit
import CoreGraphics

// MARK: - Geometry and colour constants (1024-unit canvas)

let bodySide: CGFloat = 824
let bodyInset = (1024 - bodySide) / 2          // 100 units of margin
// Superellipse exponent: n = 3.6 puts the corner curvature at the diagonal
// within a few units of a 185-unit continuous-corner radius.
let cornerExponent: CGFloat = 3.6

let bodyTop: UInt32 = 0x4C5769
let bodyBottom: UInt32 = 0x191C23
let trackColor: UInt32 = 0x3E4A5F
let trackAlpha: CGFloat = 1.0
let arcStartDeg: CGFloat = 310                 // bottom-right, sweeps up and over
let arcSweepDeg: CGFloat = 280                 // 80-degree gap at the bottom
let arcFraction: CGFloat = 0.62
let arcRadius: CGFloat = 290
let arcWidth: CGFloat = 142
let arcFrom: UInt32 = 0x6BE8C4                        // mint
let arcTo: UInt32 = 0x14B39B                          // deep teal

func color(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha
    )
}

/// Continuous-corner rounded square (squircle) inscribed in `rect`.
func squircle(_ rect: CGRect, exponent n: CGFloat) -> CGPath {
    let path = CGMutablePath()
    let cx = rect.midX, cy = rect.midY
    let a = rect.width / 2, b = rect.height / 2
    let power = 2 / n
    let steps = 1440
    for i in 0...steps {
        let t = CGFloat(i) / CGFloat(steps) * 2 * .pi
        let ct = cos(t), st = sin(t)
        let x = cx + a * copysign(pow(abs(ct), power), ct)
        let y = cy + b * copysign(pow(abs(st), power), st)
        if i == 0 { path.move(to: CGPoint(x: x, y: y)) } else { path.addLine(to: CGPoint(x: x, y: y)) }
    }
    path.closeSubpath()
    return path
}

// MARK: - The artwork

/// Draws the icon into `cg`, whose user space is 1024x1024 with the origin at
/// the bottom left. `pixelSize` only affects optical tweaks for tiny renders.
func drawArt(into cg: CGContext, pixelSize: CGFloat) {
    let bodyRect = CGRect(x: bodyInset, y: bodyInset, width: bodySide, height: bodySide)
    let body = squircle(bodyRect, exponent: cornerExponent)

    // Drop shadow, cast by the body itself and kept inside the canvas margin.
    cg.saveGState()
    let shadowBlur: CGFloat = pixelSize <= 32 ? 26 : 34
    cg.setShadow(offset: CGSize(width: 0, height: -16), blur: shadowBlur, color: color(0x000000, 0.42))
    cg.addPath(body)
    cg.setFillColor(color(bodyBottom))
    cg.fillPath()
    cg.restoreGState()

    // Body gradient.
    cg.saveGState()
    cg.addPath(body)
    cg.clip()
    if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                 colors: [color(bodyTop), color(bodyBottom)] as CFArray,
                                 locations: [0, 1]) {
        cg.drawLinearGradient(gradient,
                              start: CGPoint(x: 0, y: bodyInset),
                              end: CGPoint(x: 0, y: 1024 - bodyInset),
                              options: [])
    }
    cg.restoreGState()

    // Faint top rim, so the body reads as a raised surface at large sizes.
    cg.saveGState()
    cg.addPath(body)
    cg.clip()
    cg.setLineWidth(6)
    cg.addPath(squircle(bodyRect.insetBy(dx: 3, dy: 3), exponent: cornerExponent))
    cg.setStrokeColor(color(0xFFFFFF, 0.10))
    cg.strokePath()
    cg.restoreGState()

    let centre = CGPoint(x: 512, y: 512)
    // Tiny renders get a slightly heavier ring so it does not turn into haze.
    let width = pixelSize <= 32 ? arcWidth * 1.12 : arcWidth

    func arcPath(from: CGFloat, to: CGFloat) -> CGPath {
        let p = CGMutablePath()
        p.addArc(center: centre,
                 radius: arcRadius,
                 startAngle: from * .pi / 180,
                 endAngle: to * .pi / 180,
                 clockwise: false)
        return p
    }

    // Track: a recessed groove, darker than the body, so the filled part reads
    // as the meter rather than the ring reading as a spinner.
    cg.saveGState()
    cg.setLineCap(.butt)
    cg.setLineWidth(width)
    cg.addPath(arcPath(from: arcStartDeg, to: arcStartDeg + arcSweepDeg))
    cg.setStrokeColor(color(trackColor, trackAlpha))
    cg.strokePath()
    cg.restoreGState()

    // Value arc, filled with a gradient clipped to the stroke.
    let valueEnd = arcStartDeg + arcSweepDeg * arcFraction
    cg.saveGState()
    cg.setLineCap(.butt)
    cg.setLineWidth(width)
    cg.addPath(arcPath(from: arcStartDeg, to: valueEnd))
    cg.replacePathWithStrokedPath()
    cg.clip()
    if let gradient = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB),
                                 colors: [color(arcFrom), color(arcTo)] as CFArray,
                                 locations: [0, 1]) {
        cg.drawLinearGradient(gradient,
                              start: CGPoint(x: 512, y: 512 - arcRadius),
                              end: CGPoint(x: 512, y: 512 + arcRadius),
                              options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }
    cg.restoreGState()
}

// MARK: - Rendering

func renderBitmap(pixelSize: Int) -> NSBitmapImageRep {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                               pixelsWide: pixelSize, pixelsHigh: pixelSize,
                               bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: pixelSize, height: pixelSize)
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return rep }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext
    cg.setShouldAntialias(true)
    cg.interpolationQuality = .high
    let scale = CGFloat(pixelSize) / 1024
    cg.scaleBy(x: scale, y: scale)
    drawArt(into: cg, pixelSize: CGFloat(pixelSize))
    cg.flush()
    NSGraphicsContext.restoreGraphicsState()
    return rep
}

func pngData(_ rep: NSBitmapImageRep) -> Data {
    rep.representation(using: .png, properties: [:])!
}

// MARK: - Files

let scriptURL = URL(fileURLWithPath: CommandLine.arguments[0]).resolvingSymlinksInPath()
let root = scriptURL.deletingLastPathComponent().deletingLastPathComponent()
let outDir = root.appendingPathComponent("Resources")
let icnsURL = outDir.appendingPathComponent("AppIcon.icns")

@discardableResult
func run(_ tool: String, _ args: [String]) throws -> Int32 {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: tool)
    p.arguments = args
    try p.run()
    p.waitUntilExit()
    return p.terminationStatus
}

let iconsetEntries: [(String, Int)] = [
    ("icon_16x16.png", 16), ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32), ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128), ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256), ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512), ("icon_512x512@2x.png", 1024),
]

var cache: [Int: NSBitmapImageRep] = [:]

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
let iconset = FileManager.default.temporaryDirectory.appendingPathComponent("UsageTracker.iconset")
try? FileManager.default.removeItem(at: iconset)
try FileManager.default.createDirectory(at: iconset, withIntermediateDirectories: true)

for (name, size) in iconsetEntries {
    let rep = cache[size] ?? renderBitmap(pixelSize: size)
    cache[size] = rep
    try pngData(rep).write(to: iconset.appendingPathComponent(name))
}

try? FileManager.default.removeItem(at: icnsURL)
let status = try run("/usr/bin/iconutil", ["-c", "icns", iconset.path, "-o", icnsURL.path])
guard status == 0 else {
    FileHandle.standardError.write("iconutil failed with status \(status)\n".data(using: .utf8)!)
    exit(1)
}
try? FileManager.default.removeItem(at: iconset)
print("wrote \(icnsURL.path)")

// MARK: - Optional preview contact sheet

if let flag = CommandLine.arguments.firstIndex(of: "--preview"),
   CommandLine.arguments.count > flag + 1 {
    let previewURL = URL(fileURLWithPath: CommandLine.arguments[flag + 1])
    try? FileManager.default.createDirectory(at: previewURL.deletingLastPathComponent(),
                                             withIntermediateDirectories: true)

    let width = 1440, height = 900
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil,
                               pixelsWide: width, pixelsHigh: height,
                               bitsPerSample: 8, samplesPerPixel: 4,
                               hasAlpha: true, isPlanar: false,
                               colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = NSSize(width: width, height: height)
    let ctx = NSGraphicsContext(bitmapImageRep: rep)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    let rows: [(CGRect, CGColor, CGColor)] = [
        (CGRect(x: 0, y: 450, width: CGFloat(width), height: 450), color(0xF2F2F5), color(0x3C3C43, 0.85)),
        (CGRect(x: 0, y: 0, width: CGFloat(width), height: 450), color(0x1C1C1E), color(0xF2F2F5, 0.85)),
    ]

    for (rect, background, labelColor) in rows {
        cg.setFillColor(background)
        cg.fill(rect)

        let baseline = rect.midY - 160
        func icon(_ size: CGFloat, _ x: CGFloat) {
            cg.saveGState()
            cg.translateBy(x: x, y: baseline)
            cg.scaleBy(x: size / 1024, y: size / 1024)
            drawArt(into: cg, pixelSize: size)
            cg.restoreGState()
        }
        func label(_ text: String, _ x: CGFloat, _ y: CGFloat) {
            let attrs: [NSAttributedString.Key: Any] = [
                .font: NSFont.systemFont(ofSize: 20, weight: .medium),
                .foregroundColor: NSColor(cgColor: labelColor) ?? .labelColor,
            ]
            NSAttributedString(string: text, attributes: attrs).draw(at: NSPoint(x: x, y: y))
        }

        icon(320, 48)
        label("1024 (scaled)", 48, baseline - 36)

        icon(128, 424)
        label("128", 448, baseline - 36)

        icon(32, 632)
        label("32", 632, baseline - 36)

        icon(16, 748)
        label("16", 744, baseline - 36)

        // 16px nearest-neighbour blow-up, to judge small-size legibility.
        let tiny = cache[16] ?? renderBitmap(pixelSize: 16)
        cache[16] = tiny
        cg.saveGState()
        cg.interpolationQuality = .none
        cg.setShouldAntialias(false)
        if let cgImage = tiny.cgImage {
            cg.draw(cgImage, in: CGRect(x: 820, y: baseline, width: 160, height: 160))
        }
        cg.restoreGState()
        label("16 (6x)", 820, baseline - 36)
    }

    cg.flush()
    NSGraphicsContext.restoreGraphicsState()
    try pngData(rep).write(to: previewURL)
    print("wrote \(previewURL.path)")
}
