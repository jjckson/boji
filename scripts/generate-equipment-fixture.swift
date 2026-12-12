import Foundation
import CoreGraphics
import CoreText
import ImageIO

let space = CGColorSpaceCreateDeviceRGB()
let context = CGContext(data: nil, width: 1000, height: 640, bitsPerComponent: 8, bytesPerRow: 4000,
                        space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 1000, height: 640))
context.setFillColor(CGColor(gray: 0.92, alpha: 1)); context.fill(CGRect(x: 40, y: 120, width: 920, height: 400))
func text(_ value: String, size: CGFloat, y: CGFloat) {
    let font = CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil)
    let line = CTLineCreateWithAttributedString(NSAttributedString(string: value, attributes: [
        .init(kCTFontAttributeName as String): font,
        .init(kCTForegroundColorAttributeName as String): CGColor(gray: 0.1, alpha: 1)
    ]))
    context.textPosition = CGPoint(x: 80, y: y); CTLineDraw(line, context)
}
text("CHEST PRESS", size: 76, y: 405)
text("SEATED CHEST PRESS", size: 46, y: 315)
text("Equipment label test fixture", size: 26, y: 215)
text("NOT A REAL GYM PHOTO", size: 24, y: 55)
let writer = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[1]) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(writer, context.makeImage()!, nil)
guard CGImageDestinationFinalize(writer) else { fatalError("无法生成测试铭牌") }
