#!/usr/bin/env swift
import AppKit
import CoreGraphics
import Foundation

guard CommandLine.arguments.count >= 2 else {
    fputs("Usage: generate-icon.swift <output-dir-for-iconset>\n", stderr)
    exit(1)
}

let iconsetDir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: iconsetDir, withIntermediateDirectories: true)

func renderIcon(size: Int) -> Data? {
    let s = CGFloat(size)
    guard let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: size,
        pixelsHigh: size,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    ) else { return nil }

    NSGraphicsContext.saveGraphicsState()
    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
    NSGraphicsContext.current = ctx
    let cg = ctx.cgContext

    cg.setAllowsAntialiasing(true)
    cg.setShouldAntialias(true)

    // macOS squircle-like rounded background
    let inset = s * 0.08
    let rect = CGRect(x: inset, y: inset, width: s - inset * 2, height: s - inset * 2)
    let cornerRadius = rect.width * 0.225
    let bgPath = CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil)

    cg.saveGState()
    cg.addPath(bgPath)
    cg.clip()

    // Gradient: #2563EB -> #1D4ED8
    let colors = [
        CGColor(red: 0.23, green: 0.51, blue: 0.98, alpha: 1.0),
        CGColor(red: 0.145, green: 0.388, blue: 0.922, alpha: 1.0),
        CGColor(red: 0.114, green: 0.306, blue: 0.847, alpha: 1.0)
    ] as CFArray
    let space = CGColorSpaceCreateDeviceRGB()
    if let gradient = CGGradient(colorsSpace: space, colors: colors, locations: [0.0, 0.5, 1.0]) {
        cg.drawLinearGradient(
            gradient,
            start: CGPoint(x: rect.minX, y: rect.maxY),
            end: CGPoint(x: rect.maxX, y: rect.minY),
            options: []
        )
    }
    cg.restoreGState()

    // Subtle inner highlight border
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.22))
    cg.setLineWidth(max(1.0, s * 0.015))
    cg.addPath(bgPath)
    cg.strokePath()

    // Draw crisp geometric "PortScope" emblem: radar rings + 3 listening port nodes
    let center = CGPoint(x: s * 0.5, y: s * 0.5)
    let outerR = rect.width * 0.34
    let innerR = rect.width * 0.19

    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.35))
    cg.setLineWidth(max(1.0, s * 0.025))
    cg.strokeEllipse(in: CGRect(x: center.x - outerR, y: center.y - outerR, width: outerR * 2, height: outerR * 2))

    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.65))
    cg.setLineWidth(max(1.0, s * 0.03))
    cg.strokeEllipse(in: CGRect(x: center.x - innerR, y: center.y - innerR, width: innerR * 2, height: innerR * 2))

    // Connecting spokes
    let angles: [CGFloat] = [.pi * 0.22, .pi * 0.88, .pi * 1.55]
    let radii: [CGFloat] = [outerR, outerR * 0.92, outerR]
    cg.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
    cg.setLineWidth(max(1.0, s * 0.038))
    cg.setLineCap(.round)
    for (angle, radius) in zip(angles, radii) {
        let pt = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        cg.move(to: center)
        cg.addLine(to: pt)
        cg.strokePath()
    }

    // Center hub dot
    let hubR = rect.width * 0.085
    cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1.0))
    cg.fillEllipse(in: CGRect(x: center.x - hubR, y: center.y - hubR, width: hubR * 2, height: hubR * 2))

    // Port endpoint nodes
    let nodeR = rect.width * 0.068
    for (idx, (angle, radius)) in zip(angles, radii).enumerated() {
        let pt = CGPoint(x: center.x + cos(angle) * radius, y: center.y + sin(angle) * radius)
        if idx == 0 {
            // Active green port indicator
            cg.setFillColor(CGColor(red: 0.30, green: 0.92, blue: 0.58, alpha: 1.0))
        } else {
            cg.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.96))
        }
        cg.fillEllipse(in: CGRect(x: pt.x - nodeR, y: pt.y - nodeR, width: nodeR * 2, height: nodeR * 2))
    }

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
}

let specs: [(String, Int)] = [
    ("icon_16x16.png", 16),
    ("icon_16x16@2x.png", 32),
    ("icon_32x32.png", 32),
    ("icon_32x32@2x.png", 64),
    ("icon_128x128.png", 128),
    ("icon_128x128@2x.png", 256),
    ("icon_256x256.png", 256),
    ("icon_256x256@2x.png", 512),
    ("icon_512x512.png", 512),
    ("icon_512x512@2x.png", 1024)
]

for (filename, px) in specs {
    guard let data = renderIcon(size: px) else {
        fputs("Failed to render \(filename)\n", stderr)
        exit(1)
    }
    try data.write(to: iconsetDir.appendingPathComponent(filename))
}
print("Generated iconset at \(iconsetDir.path)")
