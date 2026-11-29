#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-png-path>\n", stderr)
    exit(1)
}

let outputPath = CommandLine.arguments[1]
let size: CGFloat = 512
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

// Background rounded squircle
let inset: CGFloat = 24
let bgRect = CGRect(x: inset, y: inset, width: size - inset * 2, height: size - inset * 2)
let bgPath = CGPath(roundedRect: bgRect, cornerWidth: 108, cornerHeight: 108, transform: nil)

ctx.saveGState()
ctx.addPath(bgPath)
ctx.clip()

let gradientColors = [
    CGColor(red: 0.09, green: 0.11, blue: 0.22, alpha: 1.0),
    CGColor(red: 0.14, green: 0.20, blue: 0.42, alpha: 1.0),
    CGColor(red: 0.07, green: 0.34, blue: 0.56, alpha: 1.0),
] as CFArray
let locations: [CGFloat] = [0.0, 0.55, 1.0]
if let gradient = CGGradient(colorsSpace: colorSpace, colors: gradientColors, locations: locations) {
    ctx.drawLinearGradient(
        gradient,
        start: CGPoint(x: 0, y: size),
        end: CGPoint(x: size, y: 0),
        options: []
    )
}

// Subtle inner glow circle
let glowColors = [
    CGColor(red: 0.22, green: 0.78, blue: 0.98, alpha: 0.26),
    CGColor(red: 0.22, green: 0.78, blue: 0.98, alpha: 0.0),
] as CFArray
if let glow = CGGradient(colorsSpace: colorSpace, colors: glowColors, locations: [0.0, 1.0]) {
    ctx.drawRadialGradient(
        glow,
        startCenter: CGPoint(x: size * 0.5, y: size * 0.52),
        startRadius: 10,
        endCenter: CGPoint(x: size * 0.5, y: size * 0.52),
        endRadius: 210,
        options: []
    )
}
ctx.restoreGState()

// Crisp outer border
ctx.saveGState()
ctx.addPath(bgPath)
ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.16))
ctx.setLineWidth(4)
ctx.strokePath()
ctx.restoreGState()

// Dashed inner selection frame
let frameRect = CGRect(x: 132, y: 140, width: 248, height: 232)
ctx.saveGState()
ctx.setStrokeColor(CGColor(red: 0.35, green: 0.85, blue: 1.0, alpha: 0.55))
ctx.setLineWidth(5)
ctx.setLineDash(phase: 0, lengths: [14, 10])
let innerPath = CGPath(roundedRect: frameRect, cornerWidth: 16, cornerHeight: 16, transform: nil)
ctx.addPath(innerPath)
ctx.strokePath()
ctx.restoreGState()

// Subtle 3x3 mosaic preview block in bottom-right of viewfinder
let mosaicOrigin = CGPoint(x: 242, y: 168)
let cell: CGFloat = 24
let mosaicColors: [CGColor] = [
    CGColor(red: 0.22, green: 0.78, blue: 0.98, alpha: 0.85),
    CGColor(red: 0.44, green: 0.60, blue: 1.0, alpha: 0.72),
    CGColor(red: 0.18, green: 0.42, blue: 0.78, alpha: 0.80),
    CGColor(red: 0.56, green: 0.86, blue: 1.0, alpha: 0.65),
    CGColor(red: 0.30, green: 0.52, blue: 0.92, alpha: 0.88),
    CGColor(red: 0.20, green: 0.74, blue: 0.88, alpha: 0.75),
    CGColor(red: 0.38, green: 0.68, blue: 0.96, alpha: 0.78),
    CGColor(red: 0.16, green: 0.34, blue: 0.68, alpha: 0.86),
    CGColor(red: 0.62, green: 0.88, blue: 1.0, alpha: 0.90),
]
for row in 0..<3 {
    for col in 0..<3 {
        let r = CGRect(
            x: mosaicOrigin.x + CGFloat(col) * (cell + 4),
            y: mosaicOrigin.y + CGFloat(row) * (cell + 4),
            width: cell,
            height: cell
        )
        let p = CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil)
        ctx.addPath(p)
        ctx.setFillColor(mosaicColors[row * 3 + col])
        ctx.fillPath()
    }
}

// Four bright viewfinder corner brackets
let bracketRect = CGRect(x: 112, y: 120, width: 288, height: 272)
let arm: CGFloat = 54
ctx.saveGState()
ctx.setStrokeColor(CGColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 0.96))
ctx.setLineWidth(16)
ctx.setLineCap(.round)
ctx.setLineJoin(.round)

let corners: [(CGPoint, CGPoint, CGPoint)] = [
    // Bottom-left
    (CGPoint(x: bracketRect.minX, y: bracketRect.minY + arm), CGPoint(x: bracketRect.minX, y: bracketRect.minY), CGPoint(x: bracketRect.minX + arm, y: bracketRect.minY)),
    // Bottom-right
    (CGPoint(x: bracketRect.maxX - arm, y: bracketRect.minY), CGPoint(x: bracketRect.maxX, y: bracketRect.minY), CGPoint(x: bracketRect.maxX, y: bracketRect.minY + arm)),
    // Top-left
    (CGPoint(x: bracketRect.minX, y: bracketRect.maxY - arm), CGPoint(x: bracketRect.minX, y: bracketRect.maxY), CGPoint(x: bracketRect.minX + arm, y: bracketRect.maxY)),
    // Top-right
    (CGPoint(x: bracketRect.maxX - arm, y: bracketRect.maxY), CGPoint(x: bracketRect.maxX, y: bracketRect.maxY), CGPoint(x: bracketRect.maxX, y: bracketRect.maxY - arm)),
]
for (p1, p2, p3) in corners {
    ctx.beginPath()
    ctx.move(to: p1)
    ctx.addLine(to: p2)
    ctx.addLine(to: p3)
    ctx.strokePath()
}
ctx.restoreGState()

// Red recording dot accent at top-left inside frame
let dotCenter = CGPoint(x: 184, y: 322)
let dotRadius: CGFloat = 24
ctx.saveGState()
ctx.setFillColor(CGColor(red: 1.0, green: 0.27, blue: 0.30, alpha: 0.30))
ctx.fillEllipse(in: CGRect(x: dotCenter.x - dotRadius * 1.55, y: dotCenter.y - dotRadius * 1.55, width: dotRadius * 3.1, height: dotRadius * 3.1))
ctx.setFillColor(CGColor(red: 1.0, green: 0.27, blue: 0.30, alpha: 1.0))
ctx.fillEllipse(in: CGRect(x: dotCenter.x - dotRadius, y: dotCenter.y - dotRadius, width: dotRadius * 2, height: dotRadius * 2))
ctx.restoreGState()

guard let cgImage = ctx.makeImage() else {
    fputs("Failed to make CGImage\n", stderr)
    exit(1)
}

let rep = NSBitmapImageRep(cgImage: cgImage)
guard let pngData = rep.representation(using: .png, properties: [:]) else {
    fputs("Failed to encode PNG\n", stderr)
    exit(1)
}

let outputURL = URL(fileURLWithPath: outputPath)
try FileManager.default.createDirectory(at: outputURL.deletingLastPathComponent(), withIntermediateDirectories: true)
try pngData.write(to: outputURL)
print("Generated icon at \(outputPath)")
