// PlayerPulse App-Icon (Phase 12.8, E57; überarbeitet E60) – reproduzierbar als Vektorgrafik gezeichnet.
// Aufruf im Repo-Wurzelordner:  swift Branding/make_app_icons.swift
// Schreibt die 1024-px-PNGs direkt in die AppIcon-Sets von iPhone und Watch.
// Farben aus Shared/DesignTokens.swift: Marke Lime #C8F53C, Fläche dunkel #262B33 → #0B0D10.
// Motiv: Ring (Ball, Tracking) · Pulslinie von Rand zu Rand, deren Spitze oben aus dem Ring bricht (Herzfrequenz,
// Leistung, Bewegung). Ein Motiv, gleiche Strichstärken, kein Glow – optisch zentriert (siehe `opticalOffset`).

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let canvas = CGFloat(size)
let center = canvas / 2
let space = CGColorSpace(name: CGColorSpace.sRGB)!

func rgb(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor {
    CGColor(red: CGFloat((hex >> 16) & 255) / 255, green: CGFloat((hex >> 8) & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: alpha)
}

let lime = rgb(0xC8F53C)
let backgroundTop = rgb(0x262B33)
let backgroundBottom = rgb(0x0B0D10)

enum Variant: CaseIterable {
    /// iPhone Standard: dunkler Verlauf, Lime-Motiv.
    case light
    /// iPhone Dunkel: transparenter Grund (das System legt seinen dunklen Hintergrund darunter).
    case dark
    /// iPhone Getönt: Graustufen auf Schwarz, das System färbt ein.
    case tinted
    /// Watch: runde Maske – gleiche Form, etwas kräftigere Linien für die kleine Darstellung.
    case watch
}

/// Ringradius und Strichstärke in px (1024er Fläche).
let ringRadius: CGFloat = 300
func strokeWidth(_ variant: Variant) -> CGFloat { variant == .watch ? 65 : 58 }
/// Freistellung zwischen Spitze und Ring je Seite – eine echte Lücke statt einer dunklen Kontur.
let cutout: CGFloat = 22

/// Pulslinie in Ring-Einheiten (y nach oben): von der linken zur rechten Ring-Mittellinie; kleines Tal, Spitze über den
/// Ring hinaus, tiefes Tal, zurück zur Grundlinie.
let pulse: [CGPoint] = [
    CGPoint(x: -1, y: 0), CGPoint(x: -0.46, y: 0), CGPoint(x: -0.30, y: -0.24), CGPoint(x: -0.08, y: 1.16),
    CGPoint(x: 0.14, y: -0.52), CGPoint(x: 0.30, y: 0), CGPoint(x: 1, y: 0),
]

/// Zeichnet das Motiv um den Ursprung des (bereits verschobenen) Kontexts.
func drawMotif(_ variant: Variant, in ctx: CGContext, ring ringInk: CGColor, line ink: CGColor) {
    let stroke = strokeWidth(variant)
    let points = pulse.map { CGPoint(x: $0.x * ringRadius, y: $0.y * ringRadius) }
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(stroke)
    // Ring in eigener Ebene: Die Freistellung schneidet nur den Ring, nie den Hintergrund.
    ctx.beginTransparencyLayer(auxiliaryInfo: nil)
    ctx.setStrokeColor(ringInk)
    ctx.strokeEllipse(in: CGRect(x: -ringRadius, y: -ringRadius, width: 2 * ringRadius, height: 2 * ringRadius))
    ctx.setBlendMode(.clear)
    ctx.setLineWidth(stroke + 2 * cutout)
    ctx.addLines(between: Array(points[2...4])) // nur die Zacke, die den Ring kreuzt
    ctx.strokePath()
    ctx.setBlendMode(.normal)
    ctx.setLineWidth(stroke)
    ctx.endTransparencyLayer()
    ctx.setStrokeColor(ink)
    ctx.addLines(between: points)
    ctx.strokePath()
}

/// Optische Mitte: Mittel aus Rahmenmitte und Schwerpunkt der Motivpixel. Die Spitze oben zieht den Rahmen nach oben –
/// verschoben wird so, dass das Motiv weder kopflastig noch seitlich gekippt wirkt.
func opticalOffset(_ variant: Variant) -> CGPoint {
    var buffer = [UInt8](repeating: 0, count: size * size)
    let ctx = CGContext(data: &buffer, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size,
                        space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue)!
    ctx.translateBy(x: center, y: center)
    let white = CGColor(gray: 1, alpha: 1)
    drawMotif(variant, in: ctx, ring: white, line: white)
    var weight = 0.0, sumX = 0.0, sumY = 0.0, minX = size, maxX = 0, minY = size, maxY = 0
    for y in 0..<size {
        for x in 0..<size {
            let w = Double(buffer[y * size + x]) / 255
            guard w > 0.02 else { continue }
            weight += w
            sumX += w * Double(x)
            sumY += w * Double(y)
            if w > 0.5 { minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y) }
        }
    }
    // Pufferzeile 0 = oben; Kontext-y zeigt nach oben.
    let opticalX = 0.5 * (sumX / weight) + 0.5 * Double(minX + maxX) / 2
    let opticalY = 0.5 * (sumY / weight) + 0.5 * Double(minY + maxY) / 2
    return CGPoint(x: center - CGFloat(opticalX), y: CGFloat(opticalY) - center)
}

func render(_ variant: Variant, to url: URL) {
    // Ohne Alphakanal (App Store) – nur die dunkle Variante braucht Transparenz.
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        bitmapInfo: (variant == .dark ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
    let full = CGRect(x: 0, y: 0, width: canvas, height: canvas)
    switch variant {
    case .light, .watch:
        let gradient = CGGradient(colorsSpace: space, colors: [backgroundTop, backgroundBottom] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: center, y: canvas), end: CGPoint(x: center, y: 0), options: [])
    case .dark:
        ctx.clear(full)
    case .tinted:
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(full)
    }
    let offset = opticalOffset(variant)
    ctx.translateBy(x: center + offset.x, y: center + offset.y)
    let ink = variant == .tinted ? CGColor(gray: 1, alpha: 1) : lime
    drawMotif(variant, in: ctx, ring: variant == .tinted ? CGColor(gray: 0.62, alpha: 1) : ink, line: ink)

    let image = ctx.makeImage()!
    let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
    CGImageDestinationAddImage(dest, image, nil)
    CGImageDestinationFinalize(dest)
}

let root = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let ios = root.appendingPathComponent("PlayerPulse/Assets.xcassets/AppIcon.appiconset")
let watch = root.appendingPathComponent("PlayerPulse Watch App/Assets.xcassets/AppIcon.appiconset")
render(.light, to: ios.appendingPathComponent("AppIcon.png"))
render(.dark, to: ios.appendingPathComponent("AppIcon-Dark.png"))
render(.tinted, to: ios.appendingPathComponent("AppIcon-Tinted.png"))
render(.watch, to: watch.appendingPathComponent("AppIcon-Watch.png"))
print("Icons geschrieben")
