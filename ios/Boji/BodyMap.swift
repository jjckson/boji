import SwiftUI

struct BodyMap: View {
    var back: Bool
    var completedSets: [BodyPart: Int]? = nil
    var onSelect: (BodyPart) -> Void
    var body: some View {
        ZStack {
            BodySilhouette().fill(BojiStyle.green.opacity(0.09))
            ForEach(BodyPart.allCases.filter { $0 != .cardio && (back ? $0 != .chest && $0 != .core : $0 != .back && $0 != .glutes) }) { part in
                if let completedSets {
                    BodyRegion(part: part, back: back)
                        .fill(BojiStyle.muscleHeat(level: WeeklyTrainingSummary.level(for: completedSets[part, default: 0])))
                        .overlay { BodyRegion(part: part, back: back).stroke(BojiStyle.card, lineWidth: 2) }
                        .accessibilityLabel(part.title + "，本周已完成 \(completedSets[part, default: 0]) 组")
                } else {
                    Button { onSelect(part) } label: {
                        BodyRegion(part: part, back: back)
                            .fill(BojiStyle.ink.opacity(0.22))
                            .overlay { BodyRegion(part: part, back: back).stroke(BojiStyle.card.opacity(0.9), lineWidth: 2) }
                            .contentShape(BodyRegion(part: part, back: back))
                    }.buttonStyle(.plain).accessibilityLabel(part.title + "动作")
                        .accessibilityIdentifier("bodyMap_" + part.rawValue)
                }
            }
            if completedSets == nil {
            GeometryReader { geometry in
                Text(back ? "背" : "胸").position(x: geometry.size.width / 2, y: geometry.size.height * (back ? 0.30 : 0.23))
                Text(back ? "臀" : "核心").position(x: geometry.size.width / 2, y: geometry.size.height * (back ? 0.51 : 0.365))
            }.font(.system(size: 12, weight: .semibold)).foregroundStyle(BojiStyle.green.opacity(0.7))
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }.aspectRatio(200.0 / 440, contentMode: .fit).frame(maxHeight: 340)
    }
}
private func scaled(_ path: Path, _ rect: CGRect) -> Path {
    path.applying(CGAffineTransform(scaleX: rect.width / 200, y: rect.height / 440))
}
struct BodySilhouette: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        p.addEllipse(in: CGRect(x: 82, y: 4, width: 36, height: 47))
        p.move(to: CGPoint(x: 92, y: 48))
        p.addLine(to: CGPoint(x: 92, y: 62))
        p.addQuadCurve(to: CGPoint(x: 58, y: 71), control: CGPoint(x: 67, y: 59))
        p.addQuadCurve(to: CGPoint(x: 44, y: 110), control: CGPoint(x: 44, y: 79))
        p.addLine(to: CGPoint(x: 24, y: 164))
        p.addLine(to: CGPoint(x: 16, y: 205))
        p.addQuadCurve(to: CGPoint(x: 22, y: 226), control: CGPoint(x: 9, y: 226))
        p.addLine(to: CGPoint(x: 33, y: 211))
        p.addLine(to: CGPoint(x: 43, y: 171))
        p.addLine(to: CGPoint(x: 61, y: 127))
        p.addQuadCurve(to: CGPoint(x: 66, y: 196), control: CGPoint(x: 64, y: 165))
        p.addQuadCurve(to: CGPoint(x: 62, y: 236), control: CGPoint(x: 59, y: 217))
        p.addLine(to: CGPoint(x: 70, y: 319))
        p.addLine(to: CGPoint(x: 74, y: 410))
        p.addQuadCurve(to: CGPoint(x: 67, y: 434), control: CGPoint(x: 60, y: 433))
        p.addLine(to: CGPoint(x: 87, y: 434))
        p.addLine(to: CGPoint(x: 91, y: 319))
        p.addLine(to: CGPoint(x: 100, y: 252))
        p.addLine(to: CGPoint(x: 109, y: 319))
        p.addLine(to: CGPoint(x: 113, y: 434))
        p.addLine(to: CGPoint(x: 133, y: 434))
        p.addQuadCurve(to: CGPoint(x: 126, y: 410), control: CGPoint(x: 140, y: 433))
        p.addLine(to: CGPoint(x: 130, y: 319))
        p.addLine(to: CGPoint(x: 138, y: 236))
        p.addQuadCurve(to: CGPoint(x: 134, y: 196), control: CGPoint(x: 141, y: 217))
        p.addQuadCurve(to: CGPoint(x: 139, y: 127), control: CGPoint(x: 136, y: 165))
        p.addLine(to: CGPoint(x: 157, y: 171))
        p.addLine(to: CGPoint(x: 167, y: 211))
        p.addLine(to: CGPoint(x: 178, y: 226))
        p.addQuadCurve(to: CGPoint(x: 184, y: 205), control: CGPoint(x: 191, y: 226))
        p.addLine(to: CGPoint(x: 176, y: 164))
        p.addLine(to: CGPoint(x: 156, y: 110))
        p.addQuadCurve(to: CGPoint(x: 142, y: 71), control: CGPoint(x: 156, y: 79))
        p.addQuadCurve(to: CGPoint(x: 108, y: 62), control: CGPoint(x: 133, y: 59))
        p.addLine(to: CGPoint(x: 108, y: 48)); p.closeSubpath()
        return scaled(p, rect)
    }
}
struct BodyRegion: Shape {
    var part: BodyPart, back: Bool
    func path(in rect: CGRect) -> Path {
        var p = Path()
        func polygon(_ points: [(CGFloat, CGFloat)]) {
            guard let first = points.first else { return }
            p.move(to: CGPoint(x: first.0, y: first.1))
            for point in points.dropFirst() { p.addLine(to: CGPoint(x: point.0, y: point.1)) }
            p.closeSubpath()
        }
        switch part {
        case .chest:
            p.addRoundedRect(in: CGRect(x: 65, y: 79, width: 33, height: 46), cornerSize: CGSize(width: 10, height: 10))
            p.addRoundedRect(in: CGRect(x: 102, y: 79, width: 33, height: 46), cornerSize: CGSize(width: 10, height: 10))
        case .back:
            polygon([(68,78),(100,68),(132,78),(134,126),(125,186),(103,194),(103,88),(97,88),(97,194),(75,186),(66,126)])
        case .shoulders:
            p.addEllipse(in: CGRect(x: 47, y: 72, width: 22, height: 34))
            p.addEllipse(in: CGRect(x: 131, y: 72, width: 22, height: 34))
        case .arms:
            polygon([(45,110),(61,112),(54,143),(40,177),(30,208),(19,205),(29,162)])
            polygon([(155,110),(139,112),(146,143),(160,177),(170,208),(181,205),(171,162)])
        case .core:
            p.addRoundedRect(in: CGRect(x: 76, y: 129, width: 48, height: 64), cornerSize: CGSize(width: 12, height: 12))
        case .glutes:
            p.addRoundedRect(in: CGRect(x: 64, y: 198, width: 34, height: 49), cornerSize: CGSize(width: 12, height: 12))
            p.addRoundedRect(in: CGRect(x: 102, y: 198, width: 34, height: 49), cornerSize: CGSize(width: 12, height: 12))
        case .legs:
            polygon([(64,back ? 249 : 218),(97,back ? 251 : 238),(90,313),(87,411),(75,411),(71,313)])
            polygon([(136,back ? 249 : 218),(103,back ? 251 : 238),(110,313),(113,411),(125,411),(129,313)])
        case .cardio: break
        }
        return scaled(p, rect)
    }
}
