import SwiftUI
import Foundation

/// Small renderer for our authored SVG path subset; no network, web view or raster assets.
struct ExerciseVectorDrawing {
    var paths: [VectorPath]
    var period: Double
    /// 目标肌群收缩时所在的姿势：b 为先发力后回放（卧推、划船），a 为先下放后发力（深蹲、俯卧撑）。
    var contractedAtEnd = true
    /// 有氧器械用均匀往复；力量动作用发力快、回放慢的节奏。
    var evenTempo = false
    var primaryMuscles = "", secondaryMuscles = ""
    let loadTrail: Path?
    static let loadColor = "#C6E83A"
    var animated: Bool { paths.contains { $0.keyframes.count > 1 } }
    static func load(_ url: URL) -> ExerciseVectorDrawing? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return parse(data)
    }
    private static func parse(_ data: Data) -> ExerciseVectorDrawing? {
        let delegate = VectorSVGParser(), parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse(), !delegate.invalid, !delegate.paths.isEmpty else { return nil }
        let load = delegate.paths.first {
            $0.animated && ($0.stroke.uppercased() == loadColor || $0.fill.uppercased() == loadColor)
        }
        let trail = load.map { load in
            var path = Path()
            for step in 0...16 {
                let box = load.path(at: Double(step) / 16).boundingRect
                let point = CGPoint(x: box.midX, y: box.midY)
                if step == 0 { path.move(to: point) } else { path.addLine(to: point) }
            }
            return path
        }
        return ExerciseVectorDrawing(paths: delegate.paths, period: delegate.period, contractedAtEnd: delegate.contracted != "a",
                                     evenTempo: delegate.tempo == "even", primaryMuscles: delegate.primary, secondaryMuscles: delegate.secondary,
                                     loadTrail: trail)
    }
    private struct PackedDrawing: Decodable {
        let svg: Data
        let primaryMuscles: String
    }
    private static let bundled: [String: PackedDrawing] = {
        guard let url = Bundle.main.url(forResource: "ExerciseVectors", withExtension: "plist"),
              let bytes = try? Data(contentsOf: url, options: .mappedIfSafe),
              let entries = try? PropertyListDecoder().decode([String: PackedDrawing].self, from: bytes) else { return [:] }
        return entries
    }()
    private final class CachedDrawing {
        let value: ExerciseVectorDrawing
        init(_ value: ExerciseVectorDrawing) { self.value = value }
    }
    private static let cache: NSCache<NSString, CachedDrawing> = {
        let cache = NSCache<NSString, CachedDrawing>()
        cache.countLimit = 24
        return cache
    }()
    static func primaryMuscles(for id: String?) -> String? { id.flatMap { bundled[$0]?.primaryMuscles } }
    static func find(_ id: String?) -> ExerciseVectorDrawing? {
        guard let id else { return nil }
        if let cached = cache.object(forKey: id as NSString) { return cached.value }
        guard let packed = bundled[id],
              let data = try? (packed.svg as NSData).decompressed(using: .zlib),
              let drawing = parse(data as Data) else { return nil }
        cache.setObject(CachedDrawing(drawing), forKey: id as NSString)
        return drawing
    }
}

struct VectorPath {
    struct Command { var type: String; var values: [Double] }
    var commands: [Command]
    /// 起始到结束姿势的骨骼关键帧（含首尾）；静止部件只有一帧。
    var keyframes: [[Command]] = []
    var stroke: String, fill: String, width: Double, opacity: Double
    var animated: Bool { keyframes.count > 1 }
    func path(at progress: Double) -> Path {
        var path = Path()
        let frames = keyframes.isEmpty ? [commands] : keyframes
        let position = min(max(progress, 0), 1) * Double(frames.count - 1)
        let lower = min(Int(position), frames.count - 1), upper = min(lower + 1, frames.count - 1), fraction = position - Double(lower)
        for (i, command) in frames[lower].enumerated() {
            func scalar(_ j: Int) -> Double {
                let value = command.values[j]
                return fraction == 0 ? value : value + (frames[upper][i].values[j] - value) * fraction
            }
            func point(_ offset: Int) -> CGPoint { CGPoint(x: scalar(offset), y: scalar(offset + 1)) }
            switch command.type {
            case "M": path.move(to: point(0))
            case "L": path.addLine(to: point(0))
            case "C": path.addCurve(to: point(4), control1: point(0), control2: point(2))
            case "Z": path.closeSubpath()
            default: break
            }
        }
        return path
    }
    private static let tokenPattern = try! NSRegularExpression(pattern: "[MLCZ]|-?[0-9]+(?:\\.[0-9]+)?")
    static func parse(_ text: String) -> [Command]? {
        let range = NSRange(text.startIndex..., in: text)
        let tokens = tokenPattern.matches(in: text, range: range).compactMap { Range($0.range, in: text).map { String(text[$0]) } }
        var result: [Command] = [], index = 0
        while index < tokens.count {
            let type = tokens[index], count = ["M": 2, "L": 2, "C": 6, "Z": 0][tokens[index]]
            guard let count, index + count < tokens.count else { return nil }
            let values = tokens[(index + 1)..<(index + 1 + count)].compactMap(Double.init)
            guard values.count == count, values.allSatisfy(\.isFinite) else { return nil }
            result.append(Command(type: type, values: values)); index += count + 1
        }
        return result
    }
}

private final class VectorSVGParser: NSObject, XMLParserDelegate {
    var paths: [VectorPath] = [], period = 3.6, invalid = false
    var contracted = "b", tempo = "lift", primary = "", secondary = ""
    private var currentPath: Int?
    func parser(_ parser: XMLParser, didStartElement element: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String]) {
        if element == "svg" {
            period = max(1, Double(a["data-period"] ?? "3.6") ?? 3.6)
            contracted = a["data-contracted"] ?? "b"; tempo = a["data-tempo"] ?? "lift"
            primary = a["data-primary"] ?? ""; secondary = a["data-secondary"] ?? ""
        }
        if element == "path" {
            guard let commands = VectorPath.parse(a["d"] ?? "") else { invalid = true; return }
            paths.append(VectorPath(commands: commands, stroke: a["stroke"] ?? "none", fill: a["fill"] ?? "none", width: Double(a["stroke-width"] ?? "1") ?? 1, opacity: Double(a["opacity"] ?? "1") ?? 1))
            currentPath = paths.count - 1
        }
        if element == "animate", a["attributeName"] == "d", let index = currentPath {
            // 往返对称的关键帧：只取前半段（起始 → 结束），节奏在 App 内控制。
            let values = (a["values"] ?? "").components(separatedBy: ";")
            guard values.count >= 3, values.count % 2 == 1 else { invalid = true; return }
            let frames = values[...(values.count / 2)].compactMap(VectorPath.parse)
            guard frames.count == values.count / 2 + 1, frames.allSatisfy({ frame in
                frame.count == paths[index].commands.count &&
                zip(frame, paths[index].commands).allSatisfy { $0.type == $1.type && $0.values.count == $1.values.count }
            }) else { invalid = true; return }
            paths[index].keyframes = frames
        }
    }
    func parser(_ parser: XMLParser, didEndElement element: String, namespaceURI: String?, qualifiedName: String?) {
        if element == "path" { currentPath = nil }
    }
}

/// 铁与粉笔棚拍立体渲染：径向暗棚灯光 + 体积明暗人体 + 肌群发力辉光 + 信号绿负重轨道。
/// SVG 中的源色只表示角色，在这里统一换成设计系统色值与质感渐变。
struct ExerciseVectorCanvas: View {
    var drawing: ExerciseVectorDrawing
    var progress: Double
    /// 大图示范时画出负重的运动轨迹与棚拍地平线；缩略图保持简洁。
    var showsRange = false
    var body: some View {
        Canvas { context, size in
            // 1. 棚拍径向柔光背景，消除死板纯黑平涂感
            let bgCenter = CGPoint(x: size.width * 0.5, y: size.height * 0.44)
            let bgRadius = max(size.width, size.height) * 0.68
            context.fill(
                Path(CGRect(origin: .zero, size: size)),
                with: .radialGradient(
                    Gradient(colors: [
                        Color(red: 34 / 255, green: 37 / 255, blue: 33 / 255),
                        BojiStyle.iron
                    ]),
                    center: bgCenter,
                    startRadius: 4,
                    endRadius: bgRadius
                )
            )

            let scale = min(size.width / 360, size.height / 250)
            context.translateBy(x: (size.width - 360 * scale) / 2, y: (size.height - 250 * scale) / 2)
            context.scaleBy(x: scale, y: scale)

            // 2. 大图模式下绘制柔和地平线与地面接触阴影
            if showsRange {
                var horizon = Path()
                horizon.move(to: CGPoint(x: 18, y: 224))
                horizon.addLine(to: CGPoint(x: 342, y: 224))
                context.stroke(horizon, with: .color(BojiStyle.chalk.opacity(0.08)), style: StrokeStyle(lineWidth: 1))
                let floorShadow = Path(ellipseIn: CGRect(x: 84, y: 218, width: 192, height: 14))
                context.fill(floorShadow, with: .color(Color.black.opacity(0.38)))
            }

            // 肌肉越接近收缩位越亮，读得出「哪里在用力」。
            let contraction = drawing.contractedAtEnd ? progress : 1 - progress
            if showsRange, let trail = drawing.loadTrail {
                context.stroke(trail, with: .color(BojiStyle.signal.opacity(0.42)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, dash: [2, 6]))
                let bounds = trail.boundingRect
                if bounds.width > 2 || bounds.height > 2 {
                    var startPt: CGPoint?
                    var endPt: CGPoint?
                    trail.forEach { element in
                        switch element {
                        case .move(let p): if startPt == nil { startPt = p }; endPt = p
                        case .line(let p): endPt = p
                        default: break
                        }
                    }
                    if let p = startPt {
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 3, y: p.y - 3, width: 6, height: 6)), with: .color(BojiStyle.signal.opacity(0.55)))
                    }
                    if let p = endPt {
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)), with: .color(BojiStyle.signal.opacity(0.95)))
                    }
                }
            }

            // 肌肉只画在身体轮廓内，不会溢出到背景上。
            var body = Path()
            let geometry = drawing.paths.map { $0.path(at: progress) }
            for (item, path) in zip(drawing.paths, geometry) where Self.bodyColors.contains(item.fill.uppercased()) { body.addPath(path) }

            for (item, path) in zip(drawing.paths, geometry) {
                let role = Self.role(item, contraction: contraction)
                guard role.opacity > 0 else { continue }
                let fillKey = item.fill.uppercased()
                let isMuscle = Self.muscleColors.contains(fillKey)
                let isNearBody = fillKey == "#243C32" || fillKey == "#D9BFA5"
                let isFarBody = fillKey == "#B8C8BD"
                let isLoad = fillKey == ExerciseVectorDrawing.loadColor || item.stroke.uppercased() == ExerciseVectorDrawing.loadColor

                var layer = context
                layer.opacity = item.opacity * role.opacity
                if isMuscle { layer.clip(to: body) }

                if item.fill != "none" {
                    let rect = path.boundingRect
                    if isNearBody && rect.width > 1 && rect.height > 1 {
                        // 左上棚拍主光 -> 右下柔和阴影，打造雕塑体积感
                        let shading = GraphicsContext.Shading.linearGradient(
                            Gradient(colors: [
                                BojiStyle.chalk,
                                Color(red: 204 / 255, green: 202 / 255, blue: 193 / 255)
                            ]),
                            startPoint: CGPoint(x: rect.minX, y: rect.minY),
                            endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
                        )
                        layer.fill(path, with: shading)
                        if showsRange {
                            layer.stroke(path, with: .color(BojiStyle.iron.opacity(0.28)), style: StrokeStyle(lineWidth: 0.9, lineJoin: .round))
                        }
                    } else if isFarBody && rect.width > 1 && rect.height > 1 {
                        // 远侧肢体压暗营造 3/4 空间纵深
                        let shading = GraphicsContext.Shading.linearGradient(
                            Gradient(colors: [
                                BojiStyle.farLimb.opacity(0.95),
                                Color(red: 112 / 255, green: 116 / 255, blue: 109 / 255)
                            ]),
                            startPoint: CGPoint(x: rect.minX, y: rect.minY),
                            endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
                        )
                        layer.fill(path, with: shading)
                    } else if isMuscle {
                        // 肌群动态收缩辉光：先铺外晕再填充高饱和肌腹
                        if showsRange && (fillKey == "#E4572E" || fillKey == "#F0A07E") {
                            var glowLayer = layer
                            glowLayer.addFilter(.blur(radius: 4.5 + 3.5 * contraction))
                            glowLayer.opacity = (0.28 + 0.42 * contraction) * item.opacity
                            glowLayer.fill(path, with: .color(BojiStyle.muscle))
                        }
                        let muscleShading = GraphicsContext.Shading.linearGradient(
                            Gradient(colors: [
                                Color(red: 1.0, green: 118 / 255, blue: 64 / 255),
                                BojiStyle.muscle
                            ]),
                            startPoint: CGPoint(x: rect.minX, y: rect.minY),
                            endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
                        )
                        layer.fill(path, with: muscleShading)
                    } else if isLoad && rect.width > 1 && rect.height > 1 {
                        let loadShading = GraphicsContext.Shading.linearGradient(
                            Gradient(colors: [
                                Color(red: 230 / 255, green: 1.0, blue: 92 / 255),
                                BojiStyle.signal
                            ]),
                            startPoint: CGPoint(x: rect.minX, y: rect.minY),
                            endPoint: CGPoint(x: rect.maxX, y: rect.maxY)
                        )
                        layer.fill(path, with: loadShading)
                    } else {
                        layer.fill(path, with: .color(role.color))
                    }
                }
                if item.stroke != "none", item.width > 0 {
                    layer.stroke(path, with: .color(role.color), style: StrokeStyle(lineWidth: item.width, lineCap: .round, lineJoin: .round))
                }
            }
        }
    }
    static let bodyColors: Set<String> = ["#243C32", "#D9BFA5", "#B8C8BD"]
    static let muscleColors: Set<String> = ["#E4572E", "#F0A07E", "#9E3F24", "#A87560"]
    static func role(_ item: VectorPath, contraction: Double = 0.5) -> (color: Color, opacity: Double) {
        let moving = item.animated
        switch (item.fill != "none" ? item.fill : item.stroke).uppercased() {
        case "#E4572E": return (BojiStyle.muscle, 0.62 + 0.38 * contraction)                       // 主要肌群
        case "#F0A07E": return (BojiStyle.muscle, 0.3 + 0.16 * contraction)                         // 辅助肌群
        case "#9E3F24": return (BojiStyle.muscle, 0.3 + 0.2 * contraction)                          // 远侧主要肌群
        case "#A87560": return (BojiStyle.muscle, 0.16 + 0.08 * contraction)                        // 远侧辅助肌群
        case ExerciseVectorDrawing.loadColor: return (BojiStyle.signal, 1)                         // 哑铃、杠铃、配重片
        case "#0D0E0C": return (BojiStyle.iron, 1)                                                 // 杠铃片中孔
        case "#E1E9E3": return item.fill != "none" ? (BojiStyle.equipmentSurface, 1) : (BojiStyle.ironLine, 1) // 地面、踏板、飞轮
        case "#96ADA3": return moving ? (BojiStyle.ash, 0.7) : (BojiStyle.equipmentFrame, 1)       // 器械；移动的拉索与滑台稍亮
        case "#B8C8BD": return (BojiStyle.farLimb, 1)                                              // 远侧肢体
        case "#BCD984": return (BojiStyle.ironLine, 1)                                             // 训练垫
        default: return (BojiStyle.chalk, 1)                                                       // 身体、头、手
        }
    }
}
