import SwiftUI
import UIKit

/// 薄肌设计系统「铁与粉笔」。
/// 纸面（paper）用于计划、饮食与记录；铁面（iron）只用于训练进行中。
/// 信号色 signal 只表示「正在进行 / 刚完成」，每屏最多一处大面积使用。
enum BojiStyle {
    // 纸面
    static let paper = Color(hex: 0xF3F1EB)
    static let card = Color(hex: 0xFBFAF6)
    static let sunk = Color(hex: 0xE7E4DB)
    static let sandProgress = Color(hex: 0xDDD8C9)
    static let line = Color(hex: 0xDCD8CD)
    static let ink = Color(hex: 0x121412)
    static let graphite = Color(hex: 0x5B5F58)
    // 铁面
    static let iron = Color(hex: 0x0D0E0C)
    static let plate = Color(hex: 0x191B18)
    static let restSurfaceTop = Color(hex: 0x252923)
    static let restSurfaceBottom = Color(hex: 0x1C1F1A)
    static let ironLine = Color(hex: 0x2A2D28)
    static let chalk = Color(hex: 0xF1F0EA)
    static let ash = Color(hex: 0x9B9E96)
    // 信号
    static let signal = Color(hex: 0xD2F53C)
    static let warn = Color(hex: 0xE2803A)
    static let danger = Color(hex: 0xE8453C)
    /// 动作示意中的目标肌群，只用于肌肉标注，不作为界面状态色。
    static let muscle = Color(hex: 0xFF6A3D)
    static let equipmentSurface = Color(hex: 0x23261F)
    static let equipmentFrame = Color(hex: 0x4A4F47)
    static let farLimb = Color(hex: 0x6E726A)
    static func muscleHeat(level: Int) -> Color {
        [sunk, line, ash, graphite, ink][min(4, max(0, level))]
    }
    // 统一连续圆角：标签 · 控件 · 卡片 · 浮层
    static let radiusTag: CGFloat = 8
    static let radiusControl: CGFloat = 14
    static let radiusCard: CGFloat = 20
    static let radiusSheet: CGFloat = 26
    // 旧名称兼容别名
    static var green: Color { ink }
    static var lime: Color { signal }
    static var canvas: Color { paper }
    static var muted: Color { graphite }
}

/// 统一排版层级（全站收敛为纯正 SF Pro / 苹方，数字保留等宽压缩张力）。
enum BojiType {
    static let heroTitle = Font.system(size: 30, weight: .bold)
    static let pageTitle = Font.system(size: 24, weight: .bold)
    static let sectionTitle = Font.system(size: 18, weight: .bold)
    static let cardTitle = Font.system(size: 16, weight: .semibold)
    static let body = Font.system(size: 15, weight: .regular)
    static let subbody = Font.system(size: 13.5, weight: .regular)
    static let caption = Font.system(size: 12, weight: .medium)
    static let eyebrow = Font.system(size: 12, weight: .semibold)
    static func numeral(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        Font.numeral(size, weight: weight)
    }
}

/// 全局预热触觉引擎：复用常驻 Taptic 实例并在每次触发后立即 prepare()，
/// 彻底消除临时创建 UIImpactFeedbackGenerator 带来的 15~45ms 主线程冷启动卡顿。
@MainActor
enum BojiHaptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let selection = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()

    static func warmUp() {
        light.prepare()
        medium.prepare()
        selection.prepare()
    }
    static func tap(intensity: CGFloat = 0.7) {
        light.impactOccurred(intensity: intensity)
        light.prepare()
    }
    static func pressDown(intensity: CGFloat = 0.65) {
        soft.impactOccurred(intensity: intensity)
        soft.prepare()
    }
    static func pop(intensity: CGFloat = 0.92) {
        medium.impactOccurred(intensity: intensity)
        medium.prepare()
    }
    static func crisp(intensity: CGFloat = 0.72) {
        rigid.impactOccurred(intensity: intensity)
        rigid.prepare()
    }
    static func tick() {
        selection.selectionChanged()
        selection.prepare()
    }
    static func success() {
        notification.notificationOccurred(.success)
        notification.prepare()
    }
}

/// 统一物理弹簧与动效节奏（120fps 纯 GPU 激进果冻冲量 + iOS 26 原生 Liquid Glass 物理体系）。
enum BojiMotion {
    static let pressDown = Animation.interactiveSpring(response: 0.13, dampingFraction: 0.68)
    static let press = Animation.spring(duration: 0.30, bounce: 0.42)
    static let jellyX = Animation.spring(duration: 0.36, bounce: 0.48)
    static let jellyY = Animation.spring(duration: 0.44, bounce: 0.58)
    static let droplet = Animation.spring(duration: 0.38, bounce: 0.50)
    static let segment = Animation.spring(duration: 0.38, bounce: 0.46)
    static let morph = Animation.spring(duration: 0.26, bounce: 0.24)
    static let accordion = Animation.spring(response: 0.34, dampingFraction: 0.74)
    static let sheet = Animation.spring(response: 0.34, dampingFraction: 0.76)
    static let drag = Animation.spring(response: 0.26, dampingFraction: 0.72)
    static let progress = Animation.spring(response: 0.42, dampingFraction: 0.80)
}

/// 动态状态氛围底光情绪：为 iOS 26 原生 Liquid Glass 提供柔和且有状态语义的折射光源。
enum BojiAmbientMood: Equatable {
    case neutral
    case trainingReady
    case trainingFatigued
    case diet
    case agent
    case profile
    case ironActive
    case ironRest
    case ironPaused

    var isDark: Bool {
        switch self {
        case .ironActive, .ironRest, .ironPaused: true
        default: false
        }
    }
}

/// 纯 GPU 径向氛围底光画布：零每帧循环重绘、零离屏模糊，让上下玻璃浮岛与焦点玻璃卡片折射出高级生命力。
struct BojiAmbientCanvas: View {
    var mood: BojiAmbientMood = .neutral
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            (mood.isDark ? BojiStyle.iron : BojiStyle.paper)

            // 顶部主光源（点亮顶部导航玻璃胶囊与焦点 Bento 卡片）
            RadialGradient(
                colors: [topOrbColor, .clear],
                center: UnitPoint(x: 0.82, y: 0.04),
                startRadius: 8,
                endRadius: mood.isDark ? 360 : 320
            )

            // 中部侧向补光（增加画布纵深层次，避免纯平感）
            RadialGradient(
                colors: [sideOrbColor, .clear],
                center: UnitPoint(x: 0.08, y: 0.44),
                startRadius: 10,
                endRadius: 280
            )

            // 底部浮岛底光（直接照亮底部悬浮 Liquid Glass 操作舱 / 休息岛）
            RadialGradient(
                colors: [bottomOrbColor, .clear],
                center: UnitPoint(x: 0.52, y: 0.96),
                startRadius: 12,
                endRadius: mood.isDark ? 340 : 290
            )
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6), value: mood)
    }

    private var topOrbColor: Color {
        switch mood {
        case .trainingReady: BojiStyle.signal.opacity(0.24)
        case .trainingFatigued: BojiStyle.warn.opacity(0.18)
        case .diet: Color(hex: 0x8ED8A0).opacity(0.22)
        case .agent: Color(hex: 0x6E8BFF).opacity(0.20)
        case .profile: Color(hex: 0xD8C79B).opacity(0.22)
        case .neutral: BojiStyle.signal.opacity(0.12)
        case .ironActive: BojiStyle.signal.opacity(0.16)
        case .ironRest: BojiStyle.signal.opacity(0.26)
        case .ironPaused: BojiStyle.warn.opacity(0.22)
        }
    }

    private var sideOrbColor: Color {
        switch mood {
        case .trainingReady: Color(hex: 0xC8D8B8).opacity(0.20)
        case .trainingFatigued: Color(hex: 0xF0C493).opacity(0.18)
        case .diet: Color(hex: 0xF2C98A).opacity(0.16)
        case .agent: Color(hex: 0xA88BFF).opacity(0.14)
        case .profile: BojiStyle.signal.opacity(0.12)
        case .neutral: Color(hex: 0xDDD8C9).opacity(0.22)
        case .ironActive: Color(hex: 0x2F4229).opacity(0.22)
        case .ironRest: Color(hex: 0x2E4A24).opacity(0.30)
        case .ironPaused: BojiStyle.warn.opacity(0.12)
        }
    }

    private var bottomOrbColor: Color {
        switch mood {
        case .trainingReady: BojiStyle.signal.opacity(0.22)
        case .trainingFatigued: BojiStyle.warn.opacity(0.16)
        case .diet: BojiStyle.signal.opacity(0.18)
        case .agent: Color(hex: 0x58B4FF).opacity(0.18)
        case .profile: Color(hex: 0xC9D8A2).opacity(0.18)
        case .neutral: BojiStyle.signal.opacity(0.10)
        case .ironActive: BojiStyle.signal.opacity(0.18)
        case .ironRest: BojiStyle.signal.opacity(0.32)
        case .ironPaused: BojiStyle.warn.opacity(0.24)
        }
    }
}

/// 跨版本原生 Liquid Glass 容器：iOS 26+ 启用 Metal 液态桥接（相邻玻璃靠近时自动拉丝融合），旧版透明透传。
struct BojiGlassContainer<Content: View>: View {
    var spacing: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                content()
            }
        } else {
            content()
        }
    }
}

/// Boji 液态玻璃材质谱系：全部基于 iOS 26 原生 Metal 折射，iOS 18-25 自动回退为高级毛玻璃 + 镜面边。
enum BojiGlassStyle {
    case clearLens(interactive: Bool = true)
    case frost(tint: Color? = nil, interactive: Bool = true)
    case inkTint(interactive: Bool = true)
    case signalTint(interactive: Bool = true)
    case obsidian(tint: Color? = nil, interactive: Bool = false)

    @available(iOS 26.0, *)
    var nativeGlass: Glass {
        switch self {
        case .clearLens(let interactive):
            return .clear.interactive(interactive)
        case .frost(let tint, let interactive):
            let base: Glass = tint.map { .regular.tint($0) } ?? .regular
            return base.interactive(interactive)
        case .inkTint(let interactive):
            return .regular.tint(BojiStyle.ink.opacity(0.84)).interactive(interactive)
        case .signalTint(let interactive):
            return .regular.tint(BojiStyle.signal.opacity(0.88)).interactive(interactive)
        case .obsidian(let tint, let interactive):
            return .regular.tint(tint ?? BojiStyle.plate.opacity(0.74)).interactive(interactive)
        }
    }

    @ViewBuilder
    func fallbackSurface<S: InsettableShape>(in shape: S) -> some View {
        switch self {
        case .clearLens:
            shape.fill(.ultraThinMaterial)
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.85), .white.opacity(0.15)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1.1
                    )
                }
        case .frost(let tint, _):
            shape.fill(.ultraThinMaterial)
                .overlay {
                    if let tint { shape.fill(tint.opacity(0.32)) }
                }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.7), .black.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1
                    )
                }
        case .inkTint:
            shape.fill(BojiStyle.ink.opacity(0.92))
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.28), .white.opacity(0.06)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 1
                    )
                }
        case .signalTint:
            shape.fill(BojiStyle.signal.opacity(0.95))
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.55), BojiStyle.iron.opacity(0.18)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 1
                    )
                }
        case .obsidian(let tint, _):
            shape.fill(.ultraThinMaterial)
                .overlay { shape.fill((tint ?? BojiStyle.plate).opacity(0.72)) }
                .overlay {
                    shape.strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.05)], startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.9
                    )
                }
        }
    }
}

/// 120fps 纯 GPU 激进冲量按压修饰器：
/// 按下时呈现「体积守恒压扁」（纵向压扁 + 横向微挤宽 + 微下沉）；
/// 松手瞬间（哪怕是 30ms 的极速轻点）也会触发清晰可见的弹性过冲回弹，搭配 iOS 26 原生触点光斑。
private struct BojiTactileImpulse: ViewModifier {
    var pressed: Bool
    var strength: CGFloat = 1.0
    var haptic: Bool = true
    var hapticIntensity: CGFloat = 0.7
    var lightSheen: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var rebounding = false
    @State private var reboundToken = 0

    private var scaleX: CGFloat {
        guard !reduceMotion else { return 1 }
        if pressed { return 1 + 0.040 * strength }
        if rebounding { return 1 - 0.028 * strength }
        return 1
    }

    private var scaleY: CGFloat {
        guard !reduceMotion else { return 1 }
        if pressed { return 1 - 0.130 * strength }
        if rebounding { return 1 + 0.072 * strength }
        return 1
    }

    private var offsetY: CGFloat {
        guard !reduceMotion else { return 0 }
        if pressed { return 1.8 * strength }
        if rebounding { return -1.1 * strength }
        return 0
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                if lightSheen && !reduceMotion {
                    LinearGradient(
                        colors: [.white.opacity(pressed ? 0.22 : 0), .clear],
                        startPoint: .top,
                        endPoint: .center
                    )
                    .allowsHitTesting(false)
                }
            }
            .scaleEffect(x: scaleX, y: scaleY)
            .offset(y: offsetY)
            .animation(reduceMotion ? nil : (pressed ? BojiMotion.pressDown : BojiMotion.jellyY), value: pressed)
            .animation(reduceMotion ? nil : BojiMotion.jellyY, value: rebounding)
            .onChange(of: pressed) { _, isDown in
                guard !reduceMotion else { return }
                if isDown {
                    rebounding = false
                    if haptic { BojiHaptics.tap(intensity: hapticIntensity) }
                } else {
                    reboundToken &+= 1
                    let token = reboundToken
                    rebounding = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.065) {
                        guard reboundToken == token else { return }
                        rebounding = false
                    }
                }
            }
    }
}

/// 统一间距尺度（4pt 基准）。
enum BojiSpace {
    static let pageHorizontal: CGFloat = 18
    static let ironHorizontal: CGFloat = 14
    static let sectionGap: CGFloat = 20
    static let cardInset: CGFloat = 16
}
struct BojiPulse: UIViewRepresentable {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var color = BojiStyle.signal
    var size: CGFloat = 9
    var pulsing = true

    func makeUIView(context: Context) -> UIView {
        let dot = UIView()
        dot.isUserInteractionEnabled = false
        dot.accessibilityElementsHidden = true
        return dot
    }

    func sizeThatFits(_ proposal: ProposedViewSize, uiView: UIView, context: Context) -> CGSize? {
        CGSize(width: size, height: size)
    }

    func updateUIView(_ dot: UIView, context: Context) {
        dot.backgroundColor = UIColor(color)
        dot.layer.cornerRadius = size / 2
        if reduceMotion || !pulsing {
            dot.layer.removeAnimation(forKey: "bojiPulse")
            return
        }
        guard dot.layer.animation(forKey: "bojiPulse") == nil else { return }
        // Keep the loop in Core Animation so the training view can settle between taps.
        let opacity = CABasicAnimation(keyPath: "opacity")
        opacity.fromValue = 1.0
        opacity.toValue = 0.48
        opacity.duration = 1
        let scale = CABasicAnimation(keyPath: "transform.scale")
        scale.fromValue = 1.0
        scale.toValue = 0.86
        scale.duration = 1
        let pulse = CAAnimationGroup()
        pulse.animations = [opacity, scale]
        pulse.duration = 1
        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        pulse.autoreverses = true
        pulse.repeatCount = .infinity
        dot.layer.add(pulse, forKey: "bojiPulse")
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(red: Double((hex >> 16) & 255) / 255, green: Double((hex >> 8) & 255) / 255, blue: Double(hex & 255) / 255)
    }
}
extension Font {
    /// 训练数字：压缩字宽 + 等宽数字，重量、次数、计时都用它。
    static func numeral(_ size: CGFloat, weight: Font.Weight = .bold) -> Font {
        .system(size: size, weight: weight).width(.compressed).monospacedDigit()
    }
    /// 小号大写标签，例如「SET 3 OF 4」。
    static let bojiLabel = Font.system(size: 13, weight: .semibold).width(.condensed)
}
struct GymSurfacePreference: PreferenceKey {
    static var defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}
extension View {
    @ViewBuilder
    func bojiLiquidGlass<S: InsettableShape>(_ style: BojiGlassStyle = .frost(), in shape: S) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffect(style.nativeGlass, in: shape)
        } else {
            self.background { style.fallbackSurface(in: shape) }
        }
    }
    @ViewBuilder
    func bojiGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26.0, *) {
            self.glassEffectID(id, in: namespace)
        } else {
            self
        }
    }
    @ViewBuilder
    func bojiSoftScrollEdges() -> some View {
        if #available(iOS 26.0, *) {
            self.scrollEdgeEffectStyle(.soft, for: .all)
        } else {
            self
        }
    }
    /// 焦点轻通透玻璃卡片：用于战前 Bento、肌群恢复圆盘、训练中计时条与当前展开组，柔和承接底层动态状态光晕。
    func bojiFocusGlassCard(radius: CGFloat = BojiStyle.radiusCard, inset: CGFloat = 14, dark: Bool = false, tint: Color? = nil, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return padding(inset)
            .bojiLiquidGlass(
                dark
                    ? .obsidian(tint: tint ?? BojiStyle.plate.opacity(0.68), interactive: interactive)
                    : .frost(tint: tint ?? BojiStyle.card.opacity(0.56), interactive: interactive),
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: dark
                            ? [Color.white.opacity(0.20), Color.white.opacity(0.04)]
                            : [Color.white.opacity(0.75), BojiStyle.line.opacity(0.55)],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.9
                )
                .allowsHitTesting(false)
            }
    }
    func bojiCard(radius: CGFloat = BojiStyle.radiusCard, inset: CGFloat = 16) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return padding(inset).background(BojiStyle.card.opacity(0.92), in: shape).overlay {
            shape.strokeBorder(BojiStyle.line.opacity(0.9), lineWidth: 1).allowsHitTesting(false)
        }
    }
    func bojiInputField() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return font(BojiType.body).padding(.horizontal, 12).padding(.vertical, 11)
            .background(BojiStyle.paper, in: shape)
            .overlay { shape.strokeBorder(BojiStyle.line, lineWidth: 1).allowsHitTesting(false) }
    }
    /// 彻底移除实色遮挡条：让底部玻璃浮岛直接悬浮在滚动内容之上，文字和卡片滚入下方实时折射。
    func bojiStickyDock() -> some View {
        padding(.horizontal, BojiSpace.pageHorizontal).padding(.top, 6).padding(.bottom, 10)
    }
    func pageCanvas(_ mood: BojiAmbientMood = .neutral) -> some View {
        background { BojiAmbientCanvas(mood: mood) }
            .bojiSoftScrollEdges()
    }
    /// 训练进行中的铁面：暗石墨氛围底光、深色导航栏、隐藏底栏，内容区按深色模式渲染。
    func ironCanvas(_ mood: BojiAmbientMood = .ironActive) -> some View {
        environment(\.colorScheme, .dark)
            .background { BojiAmbientCanvas(mood: mood) }
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .tint(BojiStyle.chalk)
            .bojiSoftScrollEdges()
    }
    /// 从铁面弹出的表单回到纸面。
    func paperSheet() -> some View {
        environment(\.colorScheme, .light).preferredColorScheme(.light).tint(BojiStyle.ink)
    }
}
/// 每屏唯一的主按钮。iOS 26 原生 Liquid Glass 染色交互玻璃 + 120fps 体积守恒压扁与松手弹性过冲。
struct BojiPrimaryButtonStyle: ButtonStyle {
    enum Tone { case ink, signal }
    var tone: Tone = .ink
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = Capsule()
        return configuration.label
            .font(.headline).frame(maxWidth: .infinity, minHeight: 54)
            .foregroundStyle(tone == .ink ? BojiStyle.chalk : BojiStyle.iron)
            .bojiLiquidGlass(tone == .ink ? .inkTint(interactive: true) : .signalTint(interactive: true), in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.38)
            .modifier(BojiTactileImpulse(pressed: pressed, strength: 1.05, haptic: true, hapticIntensity: 0.84, lightSheen: false))
    }
}
/// 次要悬浮液态玻璃按钮：透明磨砂交互玻璃，纸面与铁面通用，自动折射下方内容与光影。
struct BojiSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let shape = Capsule()
        return configuration.label
            .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
            .bojiLiquidGlass(.frost(interactive: true), in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.38)
            .modifier(BojiTactileImpulse(pressed: pressed, strength: 0.95, haptic: true, hapticIntensity: 0.62))
    }
}
/// 分段刻度：每一格代表一组，比平滑进度条更容易读出「第几组」。
struct SetTicks: View {
    var completed: Int, total: Int
    var current: Int? = nil
    var done: Color = BojiStyle.ink, empty: Color = BojiStyle.line
    var body: some View {
        HStack(spacing: total > 24 ? 2 : 3) {
            ForEach(0..<max(total, 1), id: \.self) { index in
                Capsule().fill(index < completed ? done : index == current ? BojiStyle.signal : empty).frame(height: 4)
            }
        }.accessibilityElement(children: .ignore).accessibilityLabel("已完成 \(completed) / \(total) 组")
    }
}
struct PageHeading: View {
    var eyebrow: String, title: String, subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(eyebrow).font(.bojiLabel).tracking(2).foregroundStyle(BojiStyle.graphite)
            Text(title).font(.system(size: 34, weight: .bold)).foregroundStyle(BojiStyle.ink)
            Text(subtitle).font(.subheadline).foregroundStyle(BojiStyle.muted).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 10)
    }
}
struct EmptyCard: View {
    var icon: String, title: String, detail: String
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Image(systemName: icon).font(.title2).foregroundStyle(BojiStyle.green)
            Text(title).font(.headline).foregroundStyle(BojiStyle.ink)
            Text(detail).font(.subheadline).foregroundStyle(BojiStyle.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).bojiCard()
    }
}
struct LabelPill: View {
    var text: String, color: Color = BojiStyle.green
    var body: some View {
        Text(text).font(.caption.weight(.medium)).padding(.horizontal, 9).padding(.vertical, 5)
            .foregroundStyle(color)
            .overlay { RoundedRectangle(cornerRadius: BojiStyle.radiusTag).stroke(color.opacity(0.45), lineWidth: 1) }
    }
}
struct RecordRow: View {
    @Environment(AppStore.self) var store
    var record: LocalRecord
    var subtitle: String
    var icon: String
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.title3).foregroundStyle(BojiStyle.green)
                .frame(width: 42, height: 42).background(BojiStyle.sunk, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 5) {
                Text(record.title).font(.headline).foregroundStyle(BojiStyle.ink)
                Text(subtitle).font(.caption).foregroundStyle(BojiStyle.muted)
            }
            Spacer()
            if record.conflict != nil { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.orange) }
            else if store.isPending(record.id) { Image(systemName: "icloud.and.arrow.up").font(.caption).foregroundStyle(BojiStyle.muted) }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.muted)
        }.frame(maxWidth: .infinity, alignment: .leading).bojiCard()
    }
}
struct SectionTitle: View {
    var title: String
    var detail: String? = nil
    var body: some View {
        HStack {
            Text(title).font(.title3.bold()).foregroundStyle(BojiStyle.ink)
            Spacer()
            if let detail { Text(detail).font(.caption).foregroundStyle(BojiStyle.muted) }
        }.padding(.top, 6)
    }
}
struct ErrorNotice: View {
    var message: String?
    var body: some View {
        if let message {
            Label(message, systemImage: "exclamationmark.circle").font(.subheadline).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
        }
    }
}
struct RecordDestination: View {
    @Environment(AppStore.self) var store
    var id: String
    @State private var openedClosedWorkout: Bool?
    var body: some View {
        if let record = store.record(id), !record.archived {
            switch record.kind {
            case "workout":
                let closed = openedClosedWorkout ?? (record.decoded(Workout.self)?.sessionIsClosed == true)
                Group {
                    if closed { WorkoutReviewView(recordID: id) }
                    else { WorkoutEditor(record: record) }
                }.onAppear {
                    // 保存结束状态时保留当前编辑器，直到它完成自身的结算与退出。
                    if openedClosedWorkout == nil { openedClosedWorkout = closed }
                }
            case "meal": MealEditor(record: record)
            case "page":
                if record.decoded(Page.self)?.category == "training_plan" { TrainingPlanView(recordID: record.id) }
                else if record.decoded(Page.self)?.category == "nutrition_plan" { NutritionPlanDetail(recordID: record.id) }
                else { PageEditor(record: record) }
            default: ProfileEditor()
            }
        } else { ContentUnavailableView("资料已归档", systemImage: "archivebox", description: Text("可以在修改历史中查看之前的内容。")) }
    }
}
extension Double {
    var short: String { formatted(.number.precision(.fractionLength(0...1))) }
}
func workoutSubtitle(_ workout: Workout) -> String {
    let status = ["planned": "计划", "in_progress": "进行中", "completed": "已完成"][workout.status] ?? workout.status
    return "\(status) · \(workout.completedSets)/\(workout.totalSets) 组 · " + dateFromISO(workout.occurredAt).formatted(.dateTime.month().day())
}
func mealSubtitle(_ meal: Meal) -> String {
    let status = ["candidate": "备选", "planned": "计划吃", "eaten": "已吃"][meal.status] ?? meal.status
    let energy = meal.totalCalories.map { " · \($0.short) kcal" } ?? " · 热量待补充"
    return status + energy + (meal.hasEstimate ? " · 含估算" : "")
}
func categoryName(_ category: String) -> String {
    ["note": "笔记", "training_plan": "训练计划", "nutrition_plan": "饮食计划", "review": "复盘"][category] ?? category
}
struct OptionalNumberField: View {
    var title: String, suffix: String = ""
    @Binding var value: Double?
    var body: some View {
        HStack {
            Text(title)
            Spacer()
            TextField("未填", text: Binding(get: { value?.short ?? "" }, set: {
                value = $0.isEmpty ? nil : Double($0.replacingOccurrences(of: ",", with: "."))
            })).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 95)
                .accessibilityIdentifier(title)
            if !suffix.isEmpty { Text(suffix).foregroundStyle(.secondary).font(.caption) }
        }
    }
}
/// 纸面表单分组卡：统一替代原生系统 Form 的 Section。
struct BojiSectionCard<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title, !title.isEmpty {
                Text(title).font(BojiType.eyebrow).foregroundStyle(BojiStyle.graphite).padding(.horizontal, 4)
            }
            VStack(alignment: .leading, spacing: 12) {
                content()
            }.frame(maxWidth: .infinity, alignment: .leading).bojiCard()
            if let footer, !footer.isEmpty {
                Text(footer).font(BojiType.caption).foregroundStyle(BojiStyle.graphite)
                    .fixedSize(horizontal: false, vertical: true).padding(.horizontal, 4)
            }
        }
    }
}

/// 120fps 体积守恒冲量压感：按下即压扁微挤宽，哪怕极速轻点也会触发干脆利落的弹性过冲回弹。
struct BojiPressStyle: ButtonStyle {
    var haptic: Bool = true
    var intensity: CGFloat = 0.62
    var strength: CGFloat = 0.85
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.9 : 1)
            .modifier(BojiTactileImpulse(
                pressed: configuration.isPressed,
                strength: strength,
                haptic: haptic,
                hapticIntensity: intensity
            ))
    }
}

/// 柔焦状态文字切换：文字或数值切换时平滑滚动过渡。
struct BojiMorphText: View {
    var text: String
    var font: Font = .subheadline.weight(.bold)
    var color: Color = BojiStyle.ink
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        Text(text)
            .font(font)
            .foregroundStyle(color)
            .contentTransition(reduceMotion ? .identity : .numericText())
            .id(text)
            .transition(reduceMotion ? .opacity : .asymmetric(
                insertion: .opacity.combined(with: .scale(scale: 0.90)).combined(with: .offset(y: 4)),
                removal: .opacity.combined(with: .scale(scale: 1.05)).combined(with: .offset(y: -4))
            ))
            .animation(reduceMotion ? nil : BojiMotion.morph, value: text)
    }
}

/// 真 · 原生 GlassEffectContainer 水银拉丝液滴按钮（120fps 零延迟）：
/// 主胶囊与右侧独立图标圆滴同处一个 GlassEffectContainer；按下时圆滴向主胶囊磁吸滑移，
/// 触发 iOS 26 Metal 实时液态水银桥接融合 + 触点爆闪高光；松手立即触发 action() 并弹开扩散信号光环。
struct BojiDropletActionButton: View {
    enum Tone { case ink, signal, inkOnDark }
    var title: String
    var icon: String
    var tone: Tone = .ink
    var height: CGFloat = 54
    var compact: Bool = false
    var action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var haloVisible = false
    @State private var haloExpanded = false
    @State private var haloToken = 0

    private var mainGlass: BojiGlassStyle {
        switch tone {
        case .ink: .inkTint(interactive: true)
        case .signal: .signalTint(interactive: true)
        case .inkOnDark: .obsidian(tint: BojiStyle.plate.opacity(0.82), interactive: true)
        }
    }

    private var dropletGlass: BojiGlassStyle {
        switch tone {
        case .ink: .signalTint(interactive: true)
        case .signal: .obsidian(tint: BojiStyle.iron.opacity(0.85), interactive: true)
        case .inkOnDark: .signalTint(interactive: true)
        }
    }

    private var labelColor: Color {
        tone == .signal ? BojiStyle.iron : BojiStyle.chalk
    }

    private var dropletIconColor: Color {
        tone == .signal ? BojiStyle.signal : BojiStyle.iron
    }

    var body: some View {
        Button {
            if !reduceMotion {
                BojiHaptics.pop()
                haloToken &+= 1
                let token = haloToken
                haloVisible = true
                haloExpanded = false
                withAnimation(.easeOut(duration: 0.38)) {
                    haloExpanded = true
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.40) {
                    guard haloToken == token else { return }
                    haloVisible = false
                    haloExpanded = false
                }
            }
            action()
        } label: {
            EmptyView()
        }
        .buttonStyle(DropletStyle(
            title: title,
            icon: icon,
            mainGlass: mainGlass,
            dropletGlass: dropletGlass,
            labelColor: labelColor,
            dropletIconColor: dropletIconColor,
            height: height,
            compact: compact,
            haloVisible: haloVisible,
            haloExpanded: haloExpanded
        ))
    }

    private struct DropletStyle: ButtonStyle {
        let title: String
        let icon: String
        let mainGlass: BojiGlassStyle
        let dropletGlass: BojiGlassStyle
        let labelColor: Color
        let dropletIconColor: Color
        let height: CGFloat
        let compact: Bool
        let haloVisible: Bool
        let haloExpanded: Bool

        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        func makeBody(configuration: Configuration) -> some View {
            let pressed = configuration.isPressed
            let dropletSize = compact ? height - 2 : height
            let glide: CGFloat = (pressed && !reduceMotion) ? (compact ? -10 : -18) : 0

            BojiGlassContainer(spacing: compact ? 22 : 30) {
                HStack(spacing: compact ? 8 : 10) {
                    Text(title)
                        .font(compact ? .caption.weight(.bold) : .headline)
                        .foregroundStyle(labelColor)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .padding(.horizontal, compact ? 15 : 22)
                        .frame(maxWidth: compact ? nil : .infinity, minHeight: height)
                        .bojiLiquidGlass(mainGlass, in: Capsule())
                        .overlay {
                            if haloVisible && !reduceMotion {
                                Capsule()
                                    .stroke(BojiStyle.signal, lineWidth: haloExpanded ? 0.5 : 2.8)
                                    .scaleEffect(x: haloExpanded ? 1.09 : 0.99, y: haloExpanded ? 1.32 : 0.98)
                                    .opacity(haloExpanded ? 0 : 0.8)
                                    .allowsHitTesting(false)
                            }
                        }

                    Image(systemName: icon)
                        .font((compact ? Font.caption2 : Font.subheadline).weight(.bold))
                        .foregroundStyle(dropletIconColor)
                        .frame(width: dropletSize, height: dropletSize)
                        .bojiLiquidGlass(dropletGlass, in: Circle())
                        .scaleEffect(pressed && !reduceMotion ? 0.88 : 1.0)
                        .offset(x: glide)
                        .animation(reduceMotion ? nil : BojiMotion.droplet, value: pressed)
                }
            }
            .contentShape(Rectangle())
            .modifier(BojiTactileImpulse(pressed: pressed, strength: compact ? 1.0 : 1.12, haptic: false, lightSheen: false))
        }
    }
}

/// 悬浮透明光学镜片分段控制器：
/// 选中滑块为 iOS 26 原生 .clear 液态玻璃凸透镜，支持点击与手指直接左右拖滑，
/// 拖动/切换时镜片真实放大浮起滑过文字上方，带来强烈的光学折射与果冻落位反馈。
struct BojiKineticSegmentControl<Option: Identifiable & Hashable>: View {
    let options: [Option]
    @Binding var selection: Option
    var title: (Option) -> String
    var icon: ((Option) -> String?)? = nil
    var identifier: ((Option) -> String)? = nil
    var darkSurface: Bool = false

    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var stretching = false
    @State private var isDragging = false
    @State private var stretchToken = 0
    @State private var barWidth: CGFloat = 0

    var body: some View {
        let lensActive = (stretching || isDragging) && !reduceMotion
        BojiGlassContainer(spacing: 12) {
            HStack(spacing: 3) {
                ForEach(options) { item in
                    let selected = item == selection
                    Button {
                        select(item)
                    } label: {
                        HStack(spacing: 5) {
                            if let iconName = icon?(item) {
                                Image(systemName: iconName)
                                    .font(.system(size: 11.5, weight: .semibold))
                            }
                            Text(title(item))
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(
                            selected
                                ? (darkSurface ? BojiStyle.iron : BojiStyle.ink)
                                : (darkSurface ? BojiStyle.ash : BojiStyle.graphite)
                        )
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if selected {
                                let lens = Capsule()
                                    .fill(darkSurface ? BojiStyle.signal.opacity(0.88) : Color.white.opacity(lensActive ? 0.28 : 0.56))
                                    .bojiLiquidGlass(
                                        darkSurface ? .signalTint(interactive: true) : .clearLens(interactive: true),
                                        in: Capsule()
                                    )
                                    .scaleEffect(
                                        x: lensActive ? 1.16 : 1,
                                        y: lensActive ? (isDragging ? 1.12 : 0.88) : 1
                                    )
                                    .animation(reduceMotion ? nil : BojiMotion.jellyY, value: lensActive)
                                if reduceMotion {
                                    lens
                                } else {
                                    lens
                                        .bojiGlassID("bojiKineticSegment", in: highlight)
                                        .matchedGeometryEffect(id: "bojiKineticSegment", in: highlight)
                                }
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier(identifier?(item) ?? "")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(4)
            .bojiLiquidGlass(
                darkSurface
                    ? .obsidian(tint: BojiStyle.plate.opacity(0.55), interactive: false)
                    : .frost(tint: BojiStyle.sunk.opacity(0.45), interactive: false),
                in: Capsule()
            )
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { barWidth = $0 }
        .simultaneousGesture(
            DragGesture(minimumDistance: 8)
                .onChanged { value in
                    guard barWidth > 0, !options.isEmpty, abs(value.translation.width) > abs(value.translation.height) else { return }
                    if !isDragging { isDragging = true }
                    let segW = barWidth / CGFloat(options.count)
                    let idx = min(options.count - 1, max(0, Int(value.location.x / segW)))
                    let target = options[idx]
                    if target != selection {
                        select(target)
                    }
                }
                .onEnded { _ in
                    isDragging = false
                }
        )
    }

    private func select(_ item: Option) {
        guard item != selection else { return }
        if !reduceMotion {
            BojiHaptics.tick()
            stretchToken &+= 1
            let token = stretchToken
            stretching = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.13) {
                guard stretchToken == token else { return }
                stretching = false
            }
        }
        withAnimation(reduceMotion ? nil : BojiMotion.segment) {
            selection = item
        }
    }
}

/// 120fps 通透液态玻璃滑动确认轨道：
/// 外槽为黑曜石半透玻璃管（底层内容与状态光晕实时透出），滑块为晶莹荧光绿玻璃珠，
/// 拖拽时呈现明显速度形变 + 荧光液态充能尾迹 + 甩手确认与预热触感。
struct BojiSlideToConfirm: View {
    var title: String
    var confirmedTitle: String = "出发！"
    var icon: String = "play.fill"
    var darkSurface: Bool = false
    var onConfirm: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dragX: CGFloat = 0
    @State private var velocityStretch: CGFloat = 0
    @State private var confirmed = false
    @State private var crossedMid = false

    private let trackHeight: CGFloat = 56
    private let inset: CGFloat = 4
    private var thumbSize: CGFloat { trackHeight - inset * 2 }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width
            let maxOffset = max(1, width - thumbSize - inset * 2)
            let progress = confirmed ? 1.0 : min(1, max(0, dragX / maxOffset))

            BojiGlassContainer(spacing: 18) {
                ZStack(alignment: .leading) {
                    // 通透深色玻璃轨道（让滚动内容与底光穿透）
                    Capsule()
                        .fill(Color.clear)
                        .bojiLiquidGlass(
                            .obsidian(tint: (darkSurface ? BojiStyle.plate : BojiStyle.ink).opacity(confirmed ? 0.25 : 0.72), interactive: false),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule().strokeBorder(BojiStyle.signal.opacity(confirmed ? 0.9 : 0.28 + 0.35 * progress), lineWidth: 1)
                        }

                    // 纯 GPU 荧光充能液流
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [BojiStyle.signal.opacity(confirmed ? 0.96 : 0.28 + 0.45 * progress), BojiStyle.signal.opacity(confirmed ? 0.85 : 0.14 + 0.30 * progress)],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .scaleEffect(
                            x: max((thumbSize + inset * 2) / max(1, width), confirmed ? 1 : (dragX + thumbSize + inset * 2) / max(1, width)),
                            y: 1,
                            anchor: .leading
                        )
                        .clipShape(Capsule())

                    // 轨道引导文字
                    HStack(spacing: 6) {
                        Text(confirmed ? confirmedTitle : title)
                            .font(.subheadline.bold())
                            .foregroundStyle(confirmed ? BojiStyle.iron : BojiStyle.chalk.opacity(max(0.22, 1 - progress * 1.15)))
                        if !confirmed {
                            Image(systemName: "chevron.right.2")
                                .font(.caption2.bold())
                                .foregroundStyle(BojiStyle.signal.opacity(max(0, 0.9 - progress * 1.4)))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.leading, confirmed ? 0 : thumbSize * 0.6)
                    .allowsHitTesting(false)

                    // 晶莹荧光绿液态玻璃滑块珠（纯 GPU scaleEffect 速度拉伸，零 120Hz 布局重排）
                    Image(systemName: confirmed ? "checkmark" : icon)
                        .font(.subheadline.bold())
                        .foregroundStyle(BojiStyle.iron)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: thumbSize, height: thumbSize)
                        .bojiLiquidGlass(.signalTint(interactive: true), in: Capsule())
                        .scaleEffect(
                            x: 1 + velocityStretch * 0.28,
                            y: 1 - velocityStretch * 0.16
                        )
                        .offset(x: inset + (confirmed ? maxOffset : dragX))
                        .gesture(
                            DragGesture(minimumDistance: 4)
                                .onChanged { value in
                                    guard !confirmed else { return }
                                    let raw = value.translation.width
                                    let clamped: CGFloat
                                    if raw < 0 {
                                        clamped = raw * 0.16
                                    } else if raw > maxOffset {
                                        clamped = maxOffset + (raw - maxOffset) * 0.18
                                    } else {
                                        clamped = raw
                                    }
                                    dragX = clamped
                                    let speed = min(1, abs(value.velocity.width) / 700)
                                    velocityStretch = reduceMotion ? 0 : speed
                                    let pct = clamped / maxOffset
                                    if pct >= 0.5 && !crossedMid {
                                        crossedMid = true
                                        if !reduceMotion { BojiHaptics.tick() }
                                    } else if pct < 0.45 {
                                        crossedMid = false
                                    }
                                    if pct >= 0.95 {
                                        completeSlide()
                                    }
                                }
                                .onEnded { value in
                                    guard !confirmed else { return }
                                    let pct = dragX / maxOffset
                                    let flick = value.predictedEndTranslation.width / maxOffset >= 0.90 && pct >= 0.36
                                    if pct >= 0.70 || flick {
                                        completeSlide()
                                    } else {
                                        withAnimation(reduceMotion ? nil : BojiMotion.jellyY) {
                                            dragX = 0
                                            velocityStretch = 0
                                        }
                                        crossedMid = false
                                    }
                                }
                        )
                }
            }
            .scaleEffect(x: confirmed && !reduceMotion ? 1.03 : 1, y: confirmed && !reduceMotion ? 0.95 : 1)
            .contentShape(Capsule())
            .onTapGesture {
                guard !confirmed else { return }
                completeSlide()
            }
        }
        .frame(height: trackHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { completeSlide() }
    }

    private func completeSlide() {
        guard !confirmed else { return }
        if !reduceMotion { BojiHaptics.success() }
        withAnimation(reduceMotion ? nil : BojiMotion.droplet) {
            confirmed = true
            velocityStretch = 0
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + (reduceMotion ? 0.02 : 0.11)) {
            onConfirm()
        }
    }
}

/// Opaque surfaces keep content underneath a dock or card out of its render path.
enum BojiSurface {
    case card, sunk, ink, signal, plate, iron, raised, accent, caution, destructive, activeSet, overtime, warning

    var fill: Color {
        switch self {
        case .card: BojiStyle.card
        case .sunk: BojiStyle.sunk
        case .ink: BojiStyle.ink
        case .signal: BojiStyle.signal
        case .plate: BojiStyle.plate
        case .iron: BojiStyle.iron
        case .raised: BojiStyle.restSurfaceTop
        case .accent: Color(hex: 0xEFF4D6)
        case .caution: Color(hex: 0xF9EADC)
        case .destructive: Color(hex: 0xF9E6E1)
        case .activeSet: Color(hex: 0x333B1C)
        case .overtime: Color(hex: 0x432F20)
        case .warning: BojiStyle.warn
        }
    }

    var edge: Color? {
        switch self {
        case .card, .sunk, .accent, .caution, .destructive: BojiStyle.line
        case .plate, .iron, .raised: BojiStyle.ironLine
        case .overtime: BojiStyle.warn.opacity(0.45)
        case .activeSet: BojiStyle.signal.opacity(0.38)
        case .ink, .signal, .warning: nil
        }
    }
}

extension View {
    func bojiSurface<S: InsettableShape>(_ surface: BojiSurface, in shape: S) -> some View {
        background(surface.fill, in: shape)
            .overlay {
                if let edge = surface.edge {
                    shape.strokeBorder(edge, lineWidth: 1).allowsHitTesting(false)
                }
            }
    }
    func bojiCard(radius: CGFloat = BojiStyle.radiusCard, inset: CGFloat = 16, surface: BojiSurface) -> some View {
        padding(inset).bojiSurface(surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}
