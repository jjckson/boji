import SwiftUI

/// Original half-profile paths, reflected about the spine. Coordinates are
/// local to the two crops so the same shape works at card and icon sizes.
struct MuscleDiagram: View {
    typealias Muscle = WorkoutPreFlightEstimate.SpecificMuscle
    let muscle: Muscle
    var small = false

    private enum Pose {
        case front, back, legs, posterior
        var lower: Bool { self == .legs || self == .posterior }
    }

    private var pose: Pose {
        switch muscle {
        case .quads: .legs
        case .hamstrings, .glutes, .abductors, .calves: .posterior
        case .chest, .upperChest, .abs, .biceps, .frontDelt, .forearm: .front
        default: .back
        }
    }

    private static func curve(_ data: String) -> Path {
        guard let commands = VectorPath.parse(data) else {
            assertionFailure("Invalid muscle diagram")
            return Path()
        }
        let half = VectorPath(commands: commands, stroke: "", fill: "", width: 1, opacity: 1).path(at: 0)
        var path = half
        path.addPath(half, transform: CGAffineTransform(scaleX: -1, y: 1))
        return path
    }

    private static let torso = curve("""
        M 15 4 C 14 23 28 23 52 31 C 73 34 80 51 79 72
        C 85 87 83 100 88 116 C 96 135 93 152 97 174
        M 77 174 C 73 145 63 134 64 118 C 58 104 53 97 52 78
        C 47 103 39 119 40 146 C 41 158 47 169 47 182
        M 52 78 C 53 72 52 66 50 62
        """)
    private static let shoulders = curve("""
        M 51 31 C 37 33 51 56 53 66 C 61 64 68 59 78 68
        M 64 118 C 65 106 72 106 75 86 M 88 116 C 78 126 78 145 79 152
        M 40 143 C 35 152 29 156 20 158
        """)
    private static let back = curve("""
        M 3 23 C 6 50 5 87 2 122 M 15 13 C 24 37 33 29 45 40
        C 26 46 20 68 4 81 M 43 43 C 49 56 44 64 30 70
        M 52 71 C 38 79 20 80 11 96 C 6 111 14 126 4 149
        M 43 112 C 28 126 28 140 7 164 M 3 170 L 2 182
        """)
    private static let front = curve("""
        M 4 44 C 19 37 36 39 49 33 M 4 44 L 3 77
        C 20 86 35 80 52 70 M 3 88 L 3 151
        M 21 86 C 28 116 24 131 19 147
        M 4 103 L 23 102 M 4 121 L 23 120 M 40 91 L 28 101 M 40 106 L 28 116
        M 60 67 C 57 88 64 105 69 107
        """)
    private static let legs = curve("""
        M 38 3 C 42 23 53 32 52 56 C 54 83 44 98 45 118
        C 53 141 41 165 40 194 M 21 194 C 23 166 9 150 16 123
        C 12 103 6 100 3 66 L 0 53
        M 17 121 C 22 115 34 111 44 118
        """)
    private static let posterior = curve("""
        M 0 26 L 0 52 C 8 65 30 72 49 53 M 4 20 C 21 23 36 32 43 49
        M 23 66 C 22 87 29 101 35 113 M 30 124 C 29 150 40 153 41 163
        """)
    private static let anterior = curve("""
        M 0 47 C 10 36 31 32 43 22 M 39 36 C 32 60 17 72 16 97
        M 44 60 C 39 88 22 94 28 110 M 19 105 C 28 122 35 112 40 108
        M 27 127 L 34 181
        """)
    private static let highlights: [Muscle: Path] = [
        .lats: curve("M 50 76 C 44 100 37 121 16 138 C 22 115 10 106 17 95 C 26 83 37 84 50 76 Z"),
        .upperBack: curve("M 5 16 C 13 30 27 31 40 39 C 22 49 19 62 6 74 Z"),
        .lowerBack: curve("M 6 92 C 17 116 14 134 23 145 L 6 168 Z"),
        .frontDelt: curve("M 53 34 C 64 36 74 43 71 58 L 55 62 C 53 53 44 41 53 34 Z"),
        .sideDelt: curve("M 56 34 C 73 40 76 48 77 67 L 66 59 Z"),
        .rearDelt: curve("M 50 35 C 62 40 65 49 68 57 L 55 63 Z"),
        .biceps: curve("M 64 64 C 78 63 81 85 69 105 C 62 97 56 75 64 64 Z"),
        .triceps: curve("M 56 68 C 64 60 72 64 77 70 C 74 89 71 99 65 108 C 60 98 54 79 56 68 Z"),
        .forearm: curve("M 67 118 C 74 117 77 112 84 118 L 80 155 C 73 143 67 131 67 118 Z"),
        .chest: curve("M 6 47 C 21 40 35 41 42 42 L 49 68 C 32 78 25 82 6 75 Z"),
        .upperChest: curve("M 6 46 L 42 39 L 46 55 L 6 60 Z"),
        .abs: curve("M 6 86 L 20 86 C 24 108 22 128 17 146 L 6 151 Z"),
        .quads: curve("M 42 32 C 59 68 37 100 33 108 C 18 103 12 94 17 76 Z"),
        .glutes: curve("M 4 31 C 25 20 46 36 46 53 C 32 67 13 61 4 52 Z"),
        .abductors: curve("M 19 20 L 40 16 C 47 27 49 32 50 45 Z"),
        .hamstrings: curve("M 11 63 C 24 69 35 66 46 60 L 37 109 C 28 104 19 105 17 111 Z"),
        .calves: curve("M 19 124 C 37 112 50 128 41 155 L 31 173 C 26 157 11 145 19 124 Z")
    ]

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / (pose.lower ? 112 : 200), size.height / 200)
            guard scale > 0 else { return }
            context.translateBy(x: size.width / 2, y: size.height / 2 - scale * (pose.lower ? 100 : 92))
            context.scaleBy(x: scale, y: scale)
            let line = small ? BojiStyle.ink : BojiStyle.chalk
            context.stroke(pose.lower ? Self.legs : Self.torso, with: .color(line),
                           style: StrokeStyle(lineWidth: (small ? 1 : 1.5) / scale, lineCap: .round))
            if !small {
                let details: Path
                switch pose {
                case .front: details = Self.front
                case .back: details = Self.back
                case .legs: details = Self.anterior
                case .posterior: details = Self.posterior
                }
                context.stroke(details, with: .color(BojiStyle.ash), lineWidth: 0.9 / scale)
                if !pose.lower {
                    context.stroke(Self.shoulders, with: .color(BojiStyle.ash), lineWidth: 0.9 / scale)
                }
            }
            if let region = Self.highlights[muscle] {
                context.fill(region, with: .color(small ? BojiStyle.graphite : BojiStyle.signal))
            }
        }.accessibilityHidden(true)
    }
}
