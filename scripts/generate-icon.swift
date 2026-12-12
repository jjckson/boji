import Foundation
import CoreGraphics
import ImageIO
// 「铁与粉笔」图标：正面看的一片铁片带上对话尾巴，轴心信号色圆点表示 Agent 在线。
let destination = CommandLine.arguments[1]
let space = CGColorSpaceCreateDeviceRGB()
let context = CGContext(data: nil, width: 1024, height: 1024, bitsPerComponent: 8, bytesPerRow: 4096, space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
func color(_ hex: UInt32) -> CGColor {
    CGColor(colorSpace: space, components: [CGFloat((hex >> 16) & 255) / 255, CGFloat((hex >> 8) & 255) / 255, CGFloat(hex & 255) / 255, 1])!
}
let iron = color(0x0D0E0C), chalk = color(0xF1F0EA), signal = color(0xD2F53C)
// 使用左上角为原点的坐标，与设计稿 SVG 一致
context.translateBy(x: 0, y: 1024); context.scaleBy(x: 1, y: -1)
context.setFillColor(iron); context.fill(CGRect(x: 0, y: 0, width: 1024, height: 1024))
func circle(_ radius: CGFloat) -> CGRect {
    CGRect(x: 520 - radius, y: 492 - radius, width: radius * 2, height: radius * 2)
}
// 对话尾巴在铁片左下角
let tail = CGMutablePath()
tail.addLines(between: [CGPoint(x: 330, y: 620), CGPoint(x: 232, y: 836), CGPoint(x: 450, y: 730)])
tail.closeSubpath()
context.setFillColor(chalk); context.addPath(tail); context.fillPath()
context.fillEllipse(in: circle(300))
// 铁片边缘的凹槽与轴孔
context.setStrokeColor(iron); context.setLineWidth(20); context.strokeEllipse(in: circle(214))
context.setFillColor(iron); context.fillEllipse(in: circle(84))
context.setFillColor(signal); context.fillEllipse(in: circle(42))
let image = context.makeImage()!
let writer = CGImageDestinationCreateWithURL(URL(fileURLWithPath: destination) as CFURL, "public.png" as CFString, 1, nil)!
CGImageDestinationAddImage(writer, image, nil)
guard CGImageDestinationFinalize(writer) else { fatalError("无法保存图标") }
