#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate_icon.swift <output_png_1024>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size: CGFloat = 1024

let colorSpace = CGColorSpaceCreateDeviceRGB()
guard let ctx = CGContext(
    data: nil,
    width: Int(size),
    height: Int(size),
    bitsPerComponent: 8,
    bytesPerRow: 0,
    space: colorSpace,
    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
) else {
    fputs("Failed to create CGContext\n", stderr)
    exit(1)
}

ctx.setAllowsAntialiasing(true)
ctx.setShouldAntialias(true)
ctx.interpolationQuality = .high

// macOS Big Sur / Sonoma icon proportions (~824x824 centered inside 1024x1024 with subtle shadow)
let inset: CGFloat = 96
let iconRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let cornerRadius: CGFloat = iconRect.width * 0.225
let squirclePath = CGPath(roundedRect: iconRect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

// Outer ambient shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -18), blur: 36, color: CGColor(red: 0.04, green: 0.08, blue: 0.20, alpha: 0.35))
ctx.addPath(squirclePath)
ctx.setFillColor(CGColor(red: 0.08, green: 0.13, blue: 0.32, alpha: 1.0))
ctx.fillPath()
ctx.restoreGState()

// Clip to squircle for rich layered backdrop
ctx.saveGState()
ctx.addPath(squirclePath)
ctx.clip()

// Main diagonal deep indigo -> electric sapphire -> cyan gradient
let bgColors = [
    CGColor(red: 0.06, green: 0.09, blue: 0.24, alpha: 1.0),
    CGColor(red: 0.12, green: 0.28, blue: 0.72, alpha: 1.0),
    CGColor(red: 0.04, green: 0.66, blue: 0.84, alpha: 1.0)
] as CFArray
let bgGradient = CGGradient(colorsSpace: colorSpace, colors: bgColors, locations: [0.0, 0.56, 1.0])!
ctx.drawLinearGradient(
    bgGradient,
    start: CGPoint(x: iconRect.minX, y: iconRect.maxY),
    end: CGPoint(x: iconRect.maxX, y: iconRect.minY),
    options: []
)

// Subtle top-left specular radial glow
let glowColors = [
    CGColor(red: 0.45, green: 0.78, blue: 1.0, alpha: 0.38),
    CGColor(red: 0.45, green: 0.78, blue: 1.0, alpha: 0.0)
] as CFArray
let glowGradient = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0])!
ctx.drawRadialGradient(
    glowGradient,
    startCenter: CGPoint(x: iconRect.minX + iconRect.width * 0.25, y: iconRect.maxY - iconRect.height * 0.18),
    startRadius: 10,
    endCenter: CGPoint(x: iconRect.minX + iconRect.width * 0.25, y: iconRect.maxY - iconRect.height * 0.18),
    endRadius: iconRect.width * 0.72,
    options: []
)

// Translucent frosted shield emblem in center
let cx = size / 2
let cy = size / 2
let shield = CGMutablePath()
shield.move(to: CGPoint(x: cx, y: cy + 258))
shield.addCurve(
    to: CGPoint(x: cx + 225, y: cy + 168),
    control1: CGPoint(x: cx + 92, y: cy + 250),
    control2: CGPoint(x: cx + 178, y: cy + 215)
)
shield.addLine(to: CGPoint(x: cx + 225, y: cy + 12))
shield.addCurve(
    to: CGPoint(x: cx, y: cy - 266),
    control1: CGPoint(x: cx + 225, y: cy - 135),
    control2: CGPoint(x: cx + 122, y: cy - 224)
)
shield.addCurve(
    to: CGPoint(x: cx - 225, y: cy + 12),
    control1: CGPoint(x: cx - 122, y: cy - 224),
    control2: CGPoint(x: cx - 225, y: cy - 135)
)
shield.addLine(to: CGPoint(x: cx - 225, y: cy + 168))
shield.addCurve(
    to: CGPoint(x: cx, y: cy + 258),
    control1: CGPoint(x: cx - 178, y: cy + 215),
    control2: CGPoint(x: cx - 92, y: cy + 250)
)
shield.closeSubpath()

ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -10), blur: 24, color: CGColor(red: 0.02, green: 0.06, blue: 0.18, alpha: 0.35))
ctx.addPath(shield)
ctx.setFillColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16))
ctx.fillPath()
ctx.restoreGState()

ctx.addPath(shield)
ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.42))
ctx.setLineWidth(6)
ctx.strokePath()

// Three-branch per-app routing paths inside shield
let sourcePt = CGPoint(x: cx, y: cy - 148)
let splitPt = CGPoint(x: cx, y: cy - 32)
let leftNode = CGPoint(x: cx - 122, y: cy + 108)
let midNode = CGPoint(x: cx, y: cy + 136)
let rightNode = CGPoint(x: cx + 122, y: cy + 108)

func strokeCurve(_ build: (CGMutablePath) -> Void, width: CGFloat, color: CGColor) {
    let p = CGMutablePath()
    build(p)
    ctx.saveGState()
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(width)
    ctx.setStrokeColor(color)
    ctx.setShadow(offset: .zero, blur: 14, color: CGColor(red: 0.4, green: 0.85, blue: 1.0, alpha: 0.55))
    ctx.addPath(p)
    ctx.strokePath()
    ctx.restoreGState()
}

let whiteStroke = CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.96)
strokeCurve({ p in
    p.move(to: sourcePt)
    p.addLine(to: midNode)
}, width: 22, color: whiteStroke)

strokeCurve({ p in
    p.move(to: splitPt)
    p.addCurve(to: leftNode, control1: CGPoint(x: cx, y: cy + 36), control2: CGPoint(x: cx - 122, y: cy + 18))
}, width: 20, color: whiteStroke)

strokeCurve({ p in
    p.move(to: splitPt)
    p.addCurve(to: rightNode, control1: CGPoint(x: cx, y: cy + 36), control2: CGPoint(x: cx + 122, y: cy + 18))
}, width: 20, color: whiteStroke)

func drawNode(center: CGPoint, radius: CGFloat, fill: CGColor) {
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -4), blur: 16, color: fill)
    let r = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
    ctx.setFillColor(fill)
    ctx.fillEllipse(in: r)
    ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.95))
    ctx.setLineWidth(8)
    ctx.strokeEllipse(in: r)
    ctx.restoreGState()
}

// Source hub + 3 colorful region endpoint nodes
drawNode(center: sourcePt, radius: 26, fill: CGColor(red: 0.95, green: 0.98, blue: 1.0, alpha: 1.0))
drawNode(center: leftNode, radius: 30, fill: CGColor(red: 1.0, green: 0.42, blue: 0.42, alpha: 1.0))     // Coral
drawNode(center: midNode, radius: 32, fill: CGColor(red: 0.16, green: 0.84, blue: 0.54, alpha: 1.0))     // Emerald
drawNode(center: rightNode, radius: 30, fill: CGColor(red: 0.25, green: 0.72, blue: 1.0, alpha: 1.0))    // Sky Blue

// Inner squircle specular border
ctx.addPath(squirclePath)
ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.28))
ctx.setLineWidth(5)
ctx.strokePath()
ctx.restoreGState()

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to render image\n", stderr)
    exit(1)
}

let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}

let outURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try pngData.write(to: outURL)
print("Generated icon PNG: \(outputPath)")
