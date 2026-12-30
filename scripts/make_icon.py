#!/usr/bin/env python3
"""Generate an Apple Liquid Glass Color macOS AppIcon.icns for UpMac."""

import os
import shutil
import struct
import subprocess
import sys
import tempfile

SWIFT_CODE = r"""
import AppKit
import CoreGraphics

let outDir = CommandLine.arguments[1]

func renderIcon(pixels: Int, outPath: String) throws {
    let s = CGFloat(pixels)
    let colorSpace = CGColorSpaceCreateDeviceRGB()
    guard let ctx = CGContext(
        data: nil,
        width: pixels,
        height: pixels,
        bitsPerComponent: 8,
        bytesPerRow: pixels * 4,
        space: colorSpace,
        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
    ) else {
        fatalError("CGContext failed")
    }

    let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: false)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = nsCtx

    let scale = s / 1024.0
    ctx.scaleBy(x: scale, y: scale)

    // macOS Big Sur..Tahoe squircle canvas (inset 92, radius 194)
    let rect = NSRect(x: 92, y: 92, width: 840, height: 840)
    let squircle = NSBezierPath(roundedRect: rect, xRadius: 194, yRadius: 194)

    // Soft ambient drop shadow
    let shadow = NSShadow()
    shadow.shadowColor = NSColor(calibratedWhite: 0.0, alpha: 0.26)
    shadow.shadowOffset = NSSize(width: 0, height: -18 * scale)
    shadow.shadowBlurRadius = 30 * scale
    shadow.set()
    NSColor.white.setFill()
    squircle.fill()
    NSShadow().set()

    // Base rich Liquid Glass Color gradient (sky cyan -> Apple blue -> deep indigo)
    ctx.saveGState()
    squircle.addClip()

    let baseGrad = NSGradient(colors: [
        NSColor(calibratedRed: 0.22, green: 0.72, blue: 1.00, alpha: 1.0),
        NSColor(calibratedRed: 0.08, green: 0.46, blue: 0.96, alpha: 1.0),
        NSColor(calibratedRed: 0.14, green: 0.25, blue: 0.78, alpha: 1.0)
    ])!
    baseGrad.draw(in: rect, angle: -72)

    // Subtle atmospheric radial light behind center glass disc
    let aura = NSGradient(
        starting: NSColor(calibratedRed: 0.65, green: 0.90, blue: 1.0, alpha: 0.36),
        ending: NSColor(calibratedRed: 0.20, green: 0.55, blue: 1.0, alpha: 0.0)
    )!
    aura.draw(fromCenter: NSPoint(x: 512, y: 610), radius: 20, toCenter: NSPoint(x: 512, y: 540), radius: 430, options: [])

    // Delicate top rim specular highlight inside squircle
    let rimPath = NSBezierPath(roundedRect: rect.insetBy(dx: 6, dy: 6), xRadius: 188, yRadius: 188)
    rimPath.lineWidth = 10
    NSColor(calibratedWhite: 1.0, alpha: 0.34).setStroke()
    rimPath.stroke()

    // Layered translucent Liquid Glass lens disc in center
    let discRect = NSRect(x: 242, y: 242, width: 540, height: 540)
    let discPath = NSBezierPath(ovalIn: discRect)

    let discShadow = NSShadow()
    discShadow.shadowColor = NSColor(calibratedRed: 0.02, green: 0.08, blue: 0.30, alpha: 0.30)
    discShadow.shadowOffset = NSSize(width: 0, height: -14 * scale)
    discShadow.shadowBlurRadius = 26 * scale
    discShadow.set()
    NSColor(calibratedWhite: 1.0, alpha: 0.18).setFill()
    discPath.fill()
    NSShadow().set()

    ctx.saveGState()
    discPath.addClip()
    let glassDiscGrad = NSGradient(
        starting: NSColor(calibratedWhite: 1.0, alpha: 0.38),
        ending: NSColor(calibratedWhite: 1.0, alpha: 0.12)
    )!
    glassDiscGrad.draw(in: discRect, angle: -90)

    // Soft top crescent sheen on glass lens
    let topSheen = NSBezierPath(ovalIn: NSRect(x: 256, y: 500, width: 512, height: 340))
    NSColor(calibratedWhite: 1.0, alpha: 0.16).setFill()
    topSheen.fill()
    ctx.restoreGState()

    // Delicate glass bezel around lens
    discPath.lineWidth = 12
    NSColor(calibratedWhite: 1.0, alpha: 0.52).setStroke()
    discPath.stroke()

    // High-contrast crisp downward update arrow (legible even at 16x16)
    let arrowShadow = NSShadow()
    arrowShadow.shadowColor = NSColor(calibratedRed: 0.02, green: 0.12, blue: 0.38, alpha: 0.35)
    arrowShadow.shadowOffset = NSSize(width: 0, height: -8 * scale)
    arrowShadow.shadowBlurRadius = 14 * scale
    arrowShadow.set()

    let arrow = NSBezierPath()
    arrow.lineCapStyle = .round
    arrow.lineJoinStyle = .round
    arrow.lineWidth = 64
    arrow.move(to: NSPoint(x: 512, y: 656))
    arrow.line(to: NSPoint(x: 512, y: 386))
    arrow.move(to: NSPoint(x: 384, y: 502))
    arrow.line(to: NSPoint(x: 512, y: 374))
    arrow.line(to: NSPoint(x: 640, y: 502))
    NSColor(calibratedWhite: 1.0, alpha: 0.99).setStroke()
    arrow.stroke()
    NSShadow().set()

    ctx.restoreGState()
    NSGraphicsContext.restoreGraphicsState()

    guard let cgImg = ctx.makeImage() else { fatalError("makeImage failed") }
    let rep = NSBitmapImageRep(cgImage: cgImg)
    rep.size = NSSize(width: pixels, height: pixels)
    guard let png = rep.representation(using: .png, properties: [:]) else {
        fatalError("PNG encode failed")
    }
    try png.write(to: URL(fileURLWithPath: outPath))
}

for px in [32, 64, 128, 256, 512, 1024] {
    try renderIcon(pixels: px, outPath: "\(outDir)/\(px).png")
}
"""

ICNS_TYPES = [
    (b"icp5", 32),
    (b"ic11", 32),
    (b"ic12", 64),
    (b"ic07", 128),
    (b"ic08", 256),
    (b"ic13", 256),
    (b"ic09", 512),
    (b"ic14", 512),
    (b"ic10", 1024),
]


def main():
    if len(sys.argv) < 2:
        sys.exit(1)
    out_icns = sys.argv[1]
    tmp = tempfile.mkdtemp(prefix="upmac-icon-")
    try:
        swift_file = os.path.join(tmp, "gen.swift")
        with open(swift_file, "w") as f:
            f.write(SWIFT_CODE)
        subprocess.run(["swift", swift_file, tmp], check=True)

        chunks = bytearray()
        for ostype, px in ICNS_TYPES:
            with open(os.path.join(tmp, f"{px}.png"), "rb") as f:
                data = f.read()
            chunks += ostype
            chunks += struct.pack(">I", 8 + len(data))
            chunks += data

        header = b"icns" + struct.pack(">I", 8 + len(chunks))
        with open(out_icns, "wb") as f:
            f.write(header)
            f.write(chunks)
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


if __name__ == "__main__":
    main()
