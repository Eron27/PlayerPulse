// PlayerPulse App-Icon (Phase 12.8, E57) – reproduzierbar als Vektorgrafik gezeichnet.
// Aufruf im Repo-Wurzelordner:  swift Branding/make_app_icons.swift
// Schreibt die 1024-px-PNGs direkt in die AppIcon-Sets von iPhone und Watch.
// Farben aus Shared/DesignTokens.swift: Marke Lime #C8F53C, Fläche dunkel #0B0D10 / #262B33.
// Motiv: Ring (Ball, Tracking) · Pulslinie, deren Spitze aus dem Ring bricht (Herzfrequenz, Leistung) ·
// auslaufende Spur links (Bewegung, Geschwindigkeit).

import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

let size = 1024
let lime = CGColor(red: 0xC8 / 255, green: 0xF5 / 255, blue: 0x3C / 255, alpha: 1)
let space = CGColorSpace(name: CGColorSpace.sRGB)!

enum Variant {
    /// iPhone Standard: dunkler Verlauf, Lime-Motiv.
    case light
    /// iPhone Dunkel: transparenter Grund (System legt den dunklen Hintergrund darunter), Lime-Motiv.
    case dark
    /// iPhone Getönt: Graustufen auf Schwarz, das System färbt ein.
    case tinted
    /// Watch: runde Maske – Motiv enger gefasst, Linien kräftiger.
    case watch
}

struct Geometry {
    let ring: CGFloat
    let stroke: CGFloat
    let tail: CGFloat
    let peak: CGFloat
    /// Motiv nach rechts versetzt – die Spur links bekommt Raum, das Ganze bleibt optisch mittig.
    let shift: CGFloat

    static func `for`(_ variant: Variant) -> Geometry {
        // Watch: kleinere Darstellung und Kreismaske → kürzere Spur, dickere Linien, alles innerhalb des Kreises.
        variant == .watch ? Geometry(ring: 255, stroke: 64, tail: 410, peak: 320, shift: 40)
                          : Geometry(ring: 285, stroke: 56, tail: 470, peak: 345, shift: 48)
    }
}

func render(_ variant: Variant, to url: URL) {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                        // Ohne Alphakanal (App Store) – nur die dunkle Variante braucht Transparenz.
                        bitmapInfo: (variant == .dark ? CGImageAlphaInfo.premultipliedLast : .noneSkipLast).rawValue)!
    let full = CGRect(x: 0, y: 0, width: size, height: size)
    let g = Geometry.for(variant)
    let c = CGFloat(size) / 2
    let cx = c + g.shift

    // Hintergrund
    switch variant {
    case .light, .watch:
        let top = CGColor(red: 0x26 / 255, green: 0x2B / 255, blue: 0x33 / 255, alpha: 1)
        let bottom = CGColor(red: 0x0B / 255, green: 0x0D / 255, blue: 0x10 / 255, alpha: 1)
        let gradient = CGGradient(colorsSpace: space, colors: [top, bottom] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: c, y: CGFloat(size)), end: CGPoint(x: c, y: 0), options: [])
        // Leichter Lime-Schein hinter dem Ring – Tiefe ohne Detail.
        let glow = CGGradient(colorsSpace: space, colors: [lime.copy(alpha: 0.18)!, lime.copy(alpha: 0)!] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(glow, startCenter: CGPoint(x: cx, y: c), startRadius: 0, endCenter: CGPoint(x: cx, y: c), endRadius: g.ring * 1.5, options: [])
    case .dark:
        ctx.clear(full)
    case .tinted:
        ctx.setFillColor(CGColor(gray: 0, alpha: 1))
        ctx.fill(full)
    }

    let ink: CGColor = variant == .tinted ? CGColor(gray: 1, alpha: 1) : lime
    ctx.setLineCap(.round)
    ctx.setLineJoin(.round)
    ctx.setLineWidth(g.stroke)

    // Bewegungsspur links: läuft nach außen aus (Geschwindigkeit). Zuerst gezeichnet – das Linienende deckt den Übergang.
    ctx.saveGState()
    let tailRect = CGRect(x: cx - g.tail, y: c - g.stroke / 2, width: g.tail - g.ring + g.stroke, height: g.stroke)
    ctx.addPath(CGPath(roundedRect: tailRect, cornerWidth: g.stroke / 2, cornerHeight: g.stroke / 2, transform: nil))
    ctx.clip()
    let fade = CGGradient(colorsSpace: space, colors: [ink.copy(alpha: 0.05)!, ink] as CFArray, locations: [0, 0.85])!
    ctx.drawLinearGradient(fade, start: CGPoint(x: cx - g.tail, y: c), end: CGPoint(x: cx - g.ring, y: c), options: [])
    ctx.restoreGState()

    // Ring – Ball / Tracking.
    ctx.setStrokeColor(variant == .tinted ? CGColor(gray: 0.55, alpha: 1) : ink)
    ctx.strokeEllipse(in: CGRect(x: cx - g.ring, y: c - g.ring, width: g.ring * 2, height: g.ring * 2))

    // Pulslinie: flach – kleine Welle – Tal – hohe Spitze (bricht oben aus dem Ring) – zurück – flach bis zum Ring.
    let s = g.ring / 290
    let points: [CGPoint] = [
        CGPoint(x: -g.ring, y: 0), CGPoint(x: -150 * s, y: 0), CGPoint(x: -100 * s, y: 70 * s),
        CGPoint(x: -45 * s, y: -150 * s), CGPoint(x: 25 * s, y: g.peak), CGPoint(x: 100 * s, y: -60 * s),
        CGPoint(x: 150 * s, y: 0), CGPoint(x: g.ring, y: 0),
    ].map { CGPoint(x: cx + $0.x, y: c + $0.y) }

    // Dunkle Kontur unter der Linie: trennt Pulslinie und Ring dort, wo sie sich kreuzen.
    // Dunkle Variante: Lücke transparent ausgestanzt – das System legt seinen dunklen Grund darunter.
    let gap = variant == .tinted ? CGColor(gray: 0, alpha: 1) : CGColor(red: 0x14 / 255, green: 0x17 / 255, blue: 0x1C / 255, alpha: 1)
    ctx.setBlendMode(variant == .dark ? .clear : .normal)
    ctx.setStrokeColor(gap)
    ctx.setLineWidth(g.stroke + 36)
    ctx.addLines(between: Array(points[2...5]))
    ctx.strokePath()
    ctx.setBlendMode(.normal)
    ctx.setLineWidth(g.stroke)
    ctx.setStrokeColor(ink)
    ctx.addLines(between: points)
    ctx.strokePath()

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
