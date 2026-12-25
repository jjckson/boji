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

/// 按压、切换和拖动共用的弹簧节奏。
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

private struct BojiTactileImpulse: ViewModifier {
    var pressed: Bool
    var strength: CGFloat = 1.0
    var haptic: Bool = true
    var hapticIntensity: CGFloat = 0.7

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
    func bojiSurface<S: InsettableShape>(_ surface: BojiSurface, in shape: S) -> some View {
        background(surface.fill, in: shape)
            .overlay {
                if let edge = surface.edge {
                    shape.strokeBorder(edge, lineWidth: 1).allowsHitTesting(false)
                }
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
    func bojiCard(radius: CGFloat = BojiStyle.radiusCard, inset: CGFloat = 16, surface: BojiSurface = .card) -> some View {
        padding(inset).bojiSurface(surface, in: RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
    func bojiInputField() -> some View {
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        return font(BojiType.body).padding(.horizontal, 12).padding(.vertical, 11)
            .background(BojiStyle.paper, in: shape)
            .overlay { shape.strokeBorder(BojiStyle.line, lineWidth: 1).allowsHitTesting(false) }
    }
    func bojiStickyDock() -> some View {
        padding(.horizontal, BojiSpace.pageHorizontal).padding(.vertical, 10)
            .frame(maxWidth: .infinity)
            .background(BojiStyle.paper)
            .overlay(alignment: .top) { BojiStyle.line.frame(height: 1).allowsHitTesting(false) }
    }
    func pageCanvas() -> some View {
        background(BojiStyle.paper).bojiSoftScrollEdges()
    }
    func ironCanvas() -> some View {
        environment(\.colorScheme, .dark)
            .background(BojiStyle.iron)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .toolbar(.hidden, for: .tabBar)
            .tint(BojiStyle.chalk)
            .bojiSoftScrollEdges()
    }
    /// 从铁面弹出的表单回到纸面。
    func paperSheet() -> some View {
        environment(\.colorScheme, .light).preferredColorScheme(.light).tint(BojiStyle.ink)
            .presentationBackground(BojiStyle.paper)
    }
}
struct BojiPrimaryButtonStyle: ButtonStyle {
    enum Tone { case ink, signal }
    var tone: Tone = .ink
    var height: CGFloat = 52
    var compact = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: compact ? 10 : BojiStyle.radiusControl, style: .continuous)
        return configuration.label
            .font(compact ? .caption.bold() : .headline)
            .padding(.horizontal, compact ? 12 : 8)
            .frame(maxWidth: compact ? nil : .infinity, minHeight: height)
            .foregroundStyle(tone == .ink ? BojiStyle.chalk : BojiStyle.iron)
            .bojiSurface(tone == .ink ? .ink : .signal, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.38)
            .modifier(BojiTactileImpulse(pressed: configuration.isPressed, strength: 1.05, hapticIntensity: 0.84))
    }
}

struct BojiActionButton: View {
    var title: String
    var icon: String
    var tone: BojiPrimaryButtonStyle.Tone = .ink
    var height: CGFloat = 52
    var compact = false
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: compact ? 5 : 8) {
                Image(systemName: icon)
                    .font(compact ? .caption2.bold() : .subheadline.bold())
                    .foregroundStyle(tone == .ink ? BojiStyle.signal : BojiStyle.iron)
                    .accessibilityHidden(true)
                Text(title).multilineTextAlignment(.center)
            }
        }
        .buttonStyle(BojiPrimaryButtonStyle(tone: tone, height: height, compact: compact))
        .accessibilityLabel(title)
    }
}

struct BojiSecondaryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.colorScheme) private var scheme
    func makeBody(configuration: Configuration) -> some View {
        let shape = RoundedRectangle(cornerRadius: BojiStyle.radiusControl, style: .continuous)
        return configuration.label
            .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 48)
            .bojiSurface(scheme == .dark ? .plate : .card, in: shape)
            .contentShape(shape)
            .opacity(isEnabled ? 1 : 0.38)
            .modifier(BojiTactileImpulse(pressed: configuration.isPressed, strength: 0.95, hapticIntensity: 0.62))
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

/// 点击和拖动共用一个实色选中块，保留原来的位移和弹性反馈。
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
        let highlightActive = (stretching || isDragging) && !reduceMotion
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
                            let highlightPill = Capsule()
                                .fill(darkSurface ? BojiStyle.signal : BojiStyle.card)
                                .scaleEffect(
                                    x: highlightActive ? 1.16 : 1,
                                    y: highlightActive ? (isDragging ? 1.12 : 0.88) : 1
                                )
                                .animation(reduceMotion ? nil : BojiMotion.jellyY, value: highlightActive)
                            if reduceMotion {
                                highlightPill
                            } else {
                                highlightPill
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
        .bojiSurface(darkSurface ? .plate : .sunk, in: Capsule())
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

/// 独立实色轨道和滑块，拖动时只改变位置、形变与进度。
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

            ZStack(alignment: .leading) {
                    Capsule()
                        .fill(darkSurface ? BojiStyle.plate : BojiStyle.ink)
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
                            .lineLimit(1).minimumScaleFactor(0.75)
                            .foregroundStyle(confirmed ? BojiStyle.iron : BojiStyle.chalk.opacity(max(0.22, 1 - progress * 1.15)))
                        if !confirmed {
                            Image(systemName: "chevron.right.2")
                                .font(.caption2.bold())
                                .foregroundStyle(BojiStyle.signal.opacity(max(0, 0.9 - progress * 1.4)))
                        }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.leading, confirmed ? 0 : thumbSize + inset)
                    .padding(.trailing, confirmed ? thumbSize + inset : 12)
                    .allowsHitTesting(false)

                    // 手势坐标不跟随滑块的缩放和位移。
                    Image(systemName: confirmed ? "checkmark" : icon)
                        .font(.subheadline.bold())
                        .foregroundStyle(BojiStyle.iron)
                        .contentTransition(.symbolEffect(.replace))
                        .frame(width: thumbSize, height: thumbSize)
                        .background(BojiStyle.signal, in: Circle())
                        .contentShape(Circle())
                        .scaleEffect(
                            x: 1 + velocityStretch * 0.28,
                            y: 1 - velocityStretch * 0.16
                        )
                        .offset(x: inset + (confirmed ? maxOffset : dragX))
                        .gesture(
                            DragGesture(minimumDistance: 4, coordinateSpace: .global)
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
