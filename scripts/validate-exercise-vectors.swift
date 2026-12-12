import AppKit
import SwiftUI
let root = URL(fileURLWithPath: CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "ios/Boji/ExerciseVectors")
let output = URL(fileURLWithPath: CommandLine.arguments.count > 2 ? CommandLine.arguments[2] : "validation/exercise-vector-previews")
let entries = try! JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("manifest.json"))) as! [String: Any]
let assets = entries["entries"] as! [[String: String]]
func color(_ item: VectorPath) -> CGColor {
 let role = ExerciseVectorCanvas.role(item)
 return NSColor(role.color).withAlphaComponent(CGFloat(role.opacity * item.opacity)).cgColor
}
/// 每张总览图画同一姿势：0 起始、0.5 中途、1 结束，用来人工检查中途关节是否变形。
let pose = CommandLine.arguments.count > 3 ? Double(CommandLine.arguments[3]) ?? 0.5 : 0.5
@MainActor func validate() {
try! FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
for page in 0..<(assets.count + 15) / 16 {
 let width=1440, height=1240
 let ctx=CGContext(data:nil,width:width,height:height,bitsPerComponent:8,bytesPerRow:0,space:CGColorSpaceCreateDeviceRGB(),bitmapInfo:CGImageAlphaInfo.premultipliedLast.rawValue)!
 ctx.setFillColor(NSColor(BojiStyle.iron).cgColor);ctx.fill(CGRect(x:0,y:0,width:width,height:height))
 for i in 0..<16 {
  let index=page*16+i; if index>=assets.count {break};let entry=assets[index]
  guard let drawing=ExerciseVectorDrawing.load(root.appendingPathComponent(entry["file"]!)) else { fatalError("Invalid SVG: \(entry)") }
  ctx.saveGState();ctx.translateBy(x:CGFloat(i%4*360),y:CGFloat(height-i/4*310));ctx.scaleBy(x:1,y:-1)
  for progress in stride(from: 0.0, through: 1.0, by: 0.1) {
   for path in drawing.paths {
    let box=path.path(at:progress).boundingRect
    assert(box.minX >= -1 && box.maxX <= 361 && box.minY >= -1 && box.maxY <= 251,"Clipped: \(entry["file"]!) \(box)")
   }
  }
  for item in drawing.paths {
   let path=item.path(at:pose).cgPath;ctx.addPath(path)
   if item.fill != "none" {ctx.setFillColor(color(item));ctx.fillPath()}
   if item.stroke != "none" {ctx.addPath(path);ctx.setStrokeColor(color(item));ctx.setLineWidth(item.width);ctx.setLineCap(.round);ctx.setLineJoin(.round);ctx.strokePath()}
  }
  ctx.restoreGState()
  let ns=NSGraphicsContext(cgContext:ctx,flipped:false);NSGraphicsContext.saveGraphicsState();NSGraphicsContext.current=ns
  (entry["name"]! as NSString).draw(at:CGPoint(x:i%4*360+12,y:height-i/4*310-276),withAttributes:[.font:NSFont.systemFont(ofSize:20),.foregroundColor:NSColor.lightGray])
  NSGraphicsContext.restoreGraphicsState()
 }
 let rep=NSBitmapImageRep(cgImage:ctx.makeImage()!);try! rep.representation(using:.png,properties:[:])!.write(to:output.appendingPathComponent("contact-\(page).png"))
}
print("All \(assets.count) SVG files parsed; all interpolation bounds passed")
}
@main struct VectorValidation { @MainActor static func main() { validate() } }
