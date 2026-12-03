#!/usr/bin/env swift
// Draws Nook's app icon with CoreGraphics and writes Support/AppIcon.icns.
//
//   swift scripts/make-icon.swift              # writes Support/AppIcon.icns only
//   swift scripts/make-icon.swift <outdir>     # also keeps the iconset and a preview
//
// Produces <outdir>/AppIcon.iconset (every size macOS wants, 16...1024 at @1x/@2x),
// runs `iconutil -c icns` to make <outdir>/AppIcon.icns, and also writes
// <outdir>/AppIcon-1024.png as a preview. Run it from the repo root. Everything is drawn as vectors at each size,
// so the small sizes are rendered, not downscaled.
//
// Design: a Big Sur style rounded square (continuous corners, Apple's 824/1024 grid),
// dark charcoal gradient, and a glossy black "island" pill holding a tiny album-art tile
// and four equaliser bars. Original artwork.

import AppKit
import CoreGraphics
import Foundation

// MARK: - Helpers

func rgb(_ hex: UInt32, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(
        srgbRed: CGFloat((hex >> 16) & 0xFF) / 255,
        green: CGFloat((hex >> 8) & 0xFF) / 255,
        blue: CGFloat(hex & 0xFF) / 255,
        alpha: alpha)
}

func gradient(_ colors: [CGColor], _ locations: [CGFloat]) -> CGGradient {
    CGGradient(
        colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
        colors: colors as CFArray, locations: locations)!
}

/// A rounded rect whose corners follow a superellipse (|x|^n + |y|^n = 1), which is
/// what gives Apple's icon shape its "continuous" curvature instead of a circular arc.
func continuousRect(_ rect: CGRect, radius: CGFloat, exponent n: CGFloat = 2.9) -> CGPath {
    let path = CGMutablePath()
    let r = min(radius, rect.width / 2, rect.height / 2)
    let steps = 48
    // Corner centres, walked counter-clockwise starting bottom-right (CG coords).
    let corners: [(CGPoint, CGFloat)] = [
        (CGPoint(x: rect.maxX - r, y: rect.minY + r), -.pi / 2),
        (CGPoint(x: rect.maxX - r, y: rect.maxY - r), 0),
        (CGPoint(x: rect.minX + r, y: rect.maxY - r), .pi / 2),
        (CGPoint(x: rect.minX + r, y: rect.minY + r), .pi),
    ]
    var first = true
    for (c, start) in corners {
        for i in 0...steps {
            let t = start + (CGFloat(i) / CGFloat(steps)) * (.pi / 2)
            let ct = cos(t), st = sin(t)
            let x = c.x + r * copysign(pow(abs(ct), 2 / n), ct)
            let y = c.y + r * copysign(pow(abs(st), 2 / n), st)
            if first { path.move(to: CGPoint(x: x, y: y)); first = false }
            else { path.addLine(to: CGPoint(x: x, y: y)) }
        }
    }
    path.closeSubpath()
    return path
}

func capsule(_ rect: CGRect) -> CGPath {
    let r = min(rect.width, rect.height) / 2
    return CGPath(roundedRect: rect, cornerWidth: r, cornerHeight: r, transform: nil)
}

// MARK: - Drawing (in a 1024 x 1024 design space, origin bottom-left)

func drawIcon(_ ctx: CGContext, pixels: Int) {
    let s = CGFloat(pixels) / 1024
    ctx.scaleBy(x: s, y: s)
    // Small renders get slightly bolder details so they survive at 16/32 px.
    let small = pixels <= 64

    // Apple's macOS grid: 824 x 824 body centred on 1024, ~185 corner radius.
    let body = CGRect(x: 100, y: 100, width: 824, height: 824)
    let shape = continuousRect(body, radius: 220, exponent: 2.9)

    // Drop shadow under the whole tile (the grid's margin is room for this).
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 28, color: rgb(0x000000, 0.45))
    ctx.addPath(shape)
    ctx.setFillColor(rgb(0x101216))
    ctx.fillPath()
    ctx.restoreGState()

    // Background: charcoal with a faint cool tint, darkening towards the bottom.
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([rgb(0x353A45), rgb(0x1B1E25), rgb(0x0A0B0E)], [0, 0.55, 1]),
        start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    // Cool glow behind the island.
    ctx.drawRadialGradient(
        gradient([rgb(0x6F8CFF, 0.22), rgb(0x6F8CFF, 0)], [0, 1]),
        startCenter: CGPoint(x: 512, y: 600), startRadius: 0,
        endCenter: CGPoint(x: 512, y: 600), endRadius: 420, options: [])
    // Warm bounce of light from the island's EQ bars, very faint.
    ctx.drawRadialGradient(
        gradient([rgb(0xFF9A4D, 0.10), rgb(0xFF9A4D, 0)], [0, 1]),
        startCenter: CGPoint(x: 700, y: 560), startRadius: 0,
        endCenter: CGPoint(x: 700, y: 560), endRadius: 300, options: [])
    // Soft floor reflection of the island.
    ctx.drawRadialGradient(
        gradient([rgb(0xFFFFFF, 0.05), rgb(0xFFFFFF, 0)], [0, 1]),
        startCenter: CGPoint(x: 512, y: 230), startRadius: 0,
        endCenter: CGPoint(x: 512, y: 230), endRadius: 360, options: [])
    ctx.restoreGState()

    // Rim: bright hairline at the top edge fading out, so the tile reads on dark docks.
    ctx.saveGState()
    ctx.addPath(shape)
    ctx.setLineWidth(small ? 10 : 5)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([rgb(0xFFFFFF, 0.28), rgb(0xFFFFFF, 0.04), rgb(0xFFFFFF, 0.08)], [0, 0.5, 1]),
        start: CGPoint(x: 512, y: 924), end: CGPoint(x: 512, y: 100), options: [])
    ctx.restoreGState()

    // The island pill.
    let pillH: CGFloat = small ? 270 : 212
    let pillW: CGFloat = small ? 744 : 690
    let pill = CGRect(x: 512 - pillW / 2, y: 588 - pillH / 2, width: pillW, height: pillH)
    let pillPath = capsule(pill)

    // Glow around the pill: cool halo plus a darker contact shadow below.
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 70, color: rgb(0x8FA6FF, 0.55))
    ctx.addPath(pillPath)
    ctx.setFillColor(rgb(0x000000))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 30, color: rgb(0x000000, 0.8))
    ctx.addPath(pillPath)
    ctx.setFillColor(rgb(0x000000))
    ctx.fillPath()
    ctx.restoreGState()

    // Pill body: glossy black.
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([rgb(0x24262C), rgb(0x050506), rgb(0x000000)], [0, 0.5, 1]),
        start: CGPoint(x: 512, y: pill.maxY), end: CGPoint(x: 512, y: pill.minY), options: [])
    // Gloss: a soft highlight band across the upper half.
    let gloss = capsule(pill.insetBy(dx: 24, dy: 10).offsetBy(dx: 0, dy: pillH * 0.22))
    ctx.addPath(gloss)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([rgb(0xFFFFFF, 0.16), rgb(0xFFFFFF, 0)], [0, 1]),
        start: CGPoint(x: 512, y: pill.maxY), end: CGPoint(x: 512, y: pill.midY), options: [])
    ctx.restoreGState()

    // Pill rim highlight.
    ctx.saveGState()
    ctx.addPath(pillPath)
    ctx.setLineWidth(small ? 6 : 3)
    ctx.replacePathWithStrokedPath()
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([rgb(0xFFFFFF, 0.30), rgb(0xFFFFFF, 0.02)], [0, 1]),
        start: CGPoint(x: 512, y: pill.maxY), end: CGPoint(x: 512, y: pill.minY), options: [])
    ctx.restoreGState()

    // Album art tile at the left end.
    let art: CGFloat = pillH - (small ? 64 : 70)
    let artRect = CGRect(x: pill.minX + (pillH - art) / 2 + 6, y: pill.midY - art / 2,
                         width: art, height: art)
    let artPath = continuousRect(artRect, radius: art * 0.26)
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 26, color: rgb(0xFF4F9A, 0.55))
    ctx.addPath(artPath)
    ctx.setFillColor(rgb(0xC0408F))
    ctx.fillPath()
    ctx.restoreGState()
    ctx.saveGState()
    ctx.addPath(artPath)
    ctx.clip()
    ctx.drawLinearGradient(
        gradient([rgb(0xFF8A70), rgb(0xFF4F9A), rgb(0x8B4DFF)], [0, 0.45, 1]),
        start: CGPoint(x: artRect.minX, y: artRect.maxY),
        end: CGPoint(x: artRect.maxX, y: artRect.minY), options: [])
    if !small {
        // A soft "sun" in the artwork so it reads as a picture, not a swatch.
        ctx.drawRadialGradient(
            gradient([rgb(0xFFE3A3, 0.85), rgb(0xFFE3A3, 0)], [0, 1]),
            startCenter: CGPoint(x: artRect.minX + art * 0.68, y: artRect.minY + art * 0.66),
            startRadius: 0,
            endCenter: CGPoint(x: artRect.minX + art * 0.68, y: artRect.minY + art * 0.66),
            endRadius: art * 0.32, options: [])
        // Gloss on the tile.
        ctx.drawLinearGradient(
            gradient([rgb(0xFFFFFF, 0.25), rgb(0xFFFFFF, 0)], [0, 1]),
            start: CGPoint(x: artRect.midX, y: artRect.maxY),
            end: CGPoint(x: artRect.midX, y: artRect.midY), options: [])
    }
    ctx.restoreGState()

    // Equaliser bars at the right end, warm accent.
    let barCount = 4
    let barW: CGFloat = small ? 44 : 30
    let gap: CGFloat = small ? 22 : 20
    let heights: [CGFloat] = small ? [0.55, 1.0, 0.7, 0.85] : [0.5, 1.0, 0.68, 0.84]
    let maxH = pillH - (small ? 90 : 92)
    let totalW = CGFloat(barCount) * barW + CGFloat(barCount - 1) * gap
    let barsRight = pill.maxX - (pillH - maxH) / 2 - 14
    var x = barsRight - totalW
    ctx.saveGState()
    ctx.setShadow(offset: .zero, blur: 22, color: rgb(0xFF9A3D, 0.6))
    for h in heights {
        let bh = maxH * h
        let bar = CGRect(x: x, y: pill.midY - bh / 2, width: barW, height: bh)
        ctx.addPath(capsule(CGRect(x: bar.minX, y: bar.minY, width: barW, height: bh)
            .insetBy(dx: 0, dy: 0)))
        x += barW + gap
    }
    ctx.clip()
    ctx.setShadow(offset: .zero, blur: 0, color: nil)
    ctx.drawLinearGradient(
        gradient([rgb(0xFFD36B), rgb(0xFF8A3D)], [0, 1]),
        start: CGPoint(x: 0, y: pill.midY + maxH / 2),
        end: CGPoint(x: 0, y: pill.midY - maxH / 2), options: [])
    ctx.restoreGState()
    // Bar glow (drawn separately because clipping drops the shadow).
    ctx.saveGState()
    ctx.setBlendMode(.screen)
    ctx.drawRadialGradient(
        gradient([rgb(0xFF9A3D, 0.10), rgb(0xFF9A3D, 0)], [0, 1]),
        startCenter: CGPoint(x: barsRight - totalW / 2, y: pill.midY), startRadius: 0,
        endCenter: CGPoint(x: barsRight - totalW / 2, y: pill.midY), endRadius: totalW,
        options: [])
    ctx.restoreGState()
}

func renderPNG(pixels: Int, to url: URL) throws {
    let ctx = CGContext(
        data: nil, width: pixels, height: pixels, bitsPerComponent: 8, bytesPerRow: 0,
        space: CGColorSpace(name: CGColorSpace.sRGB)!,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.interpolationQuality = .high
    ctx.setShouldAntialias(true)
    drawIcon(ctx, pixels: pixels)
    let image = ctx.makeImage()!
    let rep = NSBitmapImageRep(cgImage: image)
    guard let data = rep.representation(using: .png, properties: [:]) else {
        throw NSError(domain: "make-icon", code: 1)
    }
    try data.write(to: url)
}

// MARK: - Main

// With no argument the icon goes straight into Support/ and the intermediates (iconset,
// preview PNG) are removed afterwards, so the repo only gains AppIcon.icns.
let explicitOut = CommandLine.arguments.count > 1
let outDir = URL(fileURLWithPath: explicitOut ? CommandLine.arguments[1] : "Support",
                 isDirectory: true)
let iconset = outDir.appendingPathComponent("AppIcon.iconset", isDirectory: true)
let fm = FileManager.default
try? fm.removeItem(at: iconset)
try fm.createDirectory(at: iconset, withIntermediateDirectories: true)

for base in [16, 32, 128, 256, 512] {
    try renderPNG(pixels: base, to: iconset.appendingPathComponent("icon_\(base)x\(base).png"))
    try renderPNG(pixels: base * 2,
                  to: iconset.appendingPathComponent("icon_\(base)x\(base)@2x.png"))
}
try renderPNG(pixels: 1024, to: outDir.appendingPathComponent("AppIcon-1024.png"))

let icns = outDir.appendingPathComponent("AppIcon.icns")
let task = Process()
task.executableURL = URL(fileURLWithPath: "/usr/bin/iconutil")
task.arguments = ["-c", "icns", iconset.path, "-o", icns.path]
try task.run()
task.waitUntilExit()
guard task.terminationStatus == 0 else {
    FileHandle.standardError.write("iconutil failed\n".data(using: .utf8)!)
    exit(1)
}
if !explicitOut {
    try? fm.removeItem(at: iconset)
    try? fm.removeItem(at: outDir.appendingPathComponent("AppIcon-1024.png"))
}
print("Wrote \(icns.path)")
