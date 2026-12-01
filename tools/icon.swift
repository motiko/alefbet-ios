// Draws alefbet's app icon: an aleph as the prompt, a teal block cursor after it, on a dark tile.
//   swift tools/icon.swift Assets.xcassets/AppIcon.appiconset/icon.png
import AppKit
import CoreText

let size: CGFloat = 1024
let out = CommandLine.arguments[1]
let cs = CGColorSpace(name: CGColorSpace.sRGB)!
let ctx = CGContext(data: nil, width: Int(size), height: Int(size), bitsPerComponent: 8, bytesPerRow: 0,
                    space: cs, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!

func rgb(_ v: UInt32) -> CGColor {
    CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
}

// Background: deep navy to near black, top to bottom.
let bg = CGGradient(colorsSpace: cs, colors: [rgb(0x1C2A44), rgb(0x0B111C)] as CFArray, locations: [0, 1])!
ctx.drawLinearGradient(bg, start: CGPoint(x: 0, y: size), end: CGPoint(x: 0, y: 0), options: [])

// The aleph.
let font = CTFontCreateWithName("SF Hebrew" as CFString, 560, nil)
let bold = CTFontCreateCopyWithSymbolicTraits(font, 560, nil, .traitBold, .traitBold) ?? font
let text = NSAttributedString(string: "א", attributes: [
    NSAttributedString.Key(kCTFontAttributeName as String): bold,
    NSAttributedString.Key(kCTForegroundColorAttributeName as String): rgb(0xE8EEF7),
])
let line = CTLineCreateWithAttributedString(text)
let b = CTLineGetBoundsWithOptions(line, .useGlyphPathBounds)
let cursorW: CGFloat = 190, gap: CGFloat = 40
let total = b.width + gap + cursorW
let x0 = (size - total) / 2 - b.minX
let baseline: CGFloat = 250
ctx.textPosition = CGPoint(x: x0, y: baseline)
CTLineDraw(line, ctx)

// The cursor: a teal underscore on the baseline.
let cx = x0 + b.maxX + gap
ctx.setFillColor(rgb(0x5EC7D4))
let cursor = CGRect(x: cx, y: baseline + b.minY, width: cursorW, height: 64)
ctx.addPath(CGPath(roundedRect: cursor, cornerWidth: 8, cornerHeight: 8, transform: nil))
ctx.fillPath()

// Faint lines of earlier output above the prompt.
ctx.setFillColor(rgb(0x2A3A58))
for (i, w) in [0.46, 0.30, 0.38].enumerated() {
    ctx.fill(CGRect(x: x0 + b.minX, y: 760 - CGFloat(i) * 62, width: size * w, height: 22))
}

let img = ctx.makeImage()!
let rep = NSBitmapImageRep(cgImage: img)
try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
