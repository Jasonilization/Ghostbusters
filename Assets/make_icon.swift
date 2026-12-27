// Draws the Ghostbusters app icon (1024x1024 PNG, alpha) — no external services.
import Foundation
import CoreGraphics
import ImageIO

let size = 1024
var pixels = [UInt8](repeating: 0, count: size * size * 4)
guard let ctx = CGContext(data: &pixels, width: size, height: size,
                          bitsPerComponent: 8, bytesPerRow: size * 4,
                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
else { fatalError("no context") }

// Squircle background with an indigo→purple gradient
ctx.saveGState()
let squircle = CGRect(x: 100, y: 100, width: 824, height: 824)
ctx.addPath(CGPath(roundedRect: squircle, cornerWidth: 185, cornerHeight: 185, transform: nil))
ctx.clip()
let colors = [CGColor(red: 0.36, green: 0.29, blue: 0.95, alpha: 1),
              CGColor(red: 0.66, green: 0.36, blue: 0.97, alpha: 1)] as CFArray
let grad = CGGradient(colorsSpace: nil, colors: colors, locations: [0, 1])!
ctx.drawLinearGradient(grad, start: CGPoint(x: 100, y: 924),
                       end: CGPoint(x: 924, y: 100), options: [])
ctx.restoreGState()

// Ghost body with a soft shadow
ctx.saveGState()
ctx.setShadow(offset: CGSize(width: 0, height: -16), blur: 40,
              color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.35))
let body = CGMutablePath()
body.move(to: CGPoint(x: 282, y: 360))
body.addLine(to: CGPoint(x: 282, y: 640))
body.addCurve(to: CGPoint(x: 742, y: 640),
              control1: CGPoint(x: 282, y: 950), control2: CGPoint(x: 742, y: 950))
body.addLine(to: CGPoint(x: 742, y: 360))
body.addQuadCurve(to: CGPoint(x: 589, y: 360), control: CGPoint(x: 665, y: 268))
body.addQuadCurve(to: CGPoint(x: 435, y: 360), control: CGPoint(x: 512, y: 268))
body.addQuadCurve(to: CGPoint(x: 282, y: 360), control: CGPoint(x: 358, y: 268))
body.closeSubpath()
ctx.addPath(body)
ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
ctx.fillPath()
ctx.restoreGState()

// Face
let ink = CGColor(red: 0.19, green: 0.16, blue: 0.45, alpha: 1)
func blob(_ cx: CGFloat, _ cy: CGFloat, _ w: CGFloat, _ h: CGFloat) {
    ctx.addPath(CGPath(ellipseIn: CGRect(x: cx - w / 2, y: cy - h / 2, width: w, height: h),
                       transform: nil))
    ctx.setFillColor(ink)
    ctx.fillPath()
}
blob(437, 620, 54, 88)    // left eye
blob(587, 620, 54, 88)    // right eye
blob(512, 505, 44, 58)    // mouth

// Write PNG
guard let img = ctx.makeImage() else { fatalError("no image") }
let out = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "AppIcon.png"
let dest = CGImageDestinationCreateWithURL(URL(fileURLWithPath: out) as CFURL,
                                           "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(dest, img, nil)
guard CGImageDestinationFinalize(dest) else { fatalError("write failed") }
print("wrote \(out)")
