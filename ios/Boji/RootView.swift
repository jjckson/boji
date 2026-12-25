import SwiftUI

struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var didLaunchPair = false
    @State private var gymSurface = false
    var body: some View {
        @Bindable var store = store
        Group {
            if store.showWelcome && store.pairingInvitation == nil && store.credentials == nil && store.openWorkoutSessions.isEmpty {
                BasicsFlow(firstRun: true)
            } else {
                tabs
            }
        }
        .modifier(ReplyOverlay())
        .tint(BojiStyle.ink).preferredColorScheme(gymSurface ? .dark : .light)
        .onPreferenceChange(GymSurfacePreference.self) { gymSurface = $0 }
        .onOpenURL { url in
            do { store.pairingInvitation = try PairingInvitation.parse(url.absoluteString) }
            catch { store.notice = error.localizedDescription }
        }
        .sheet(item: $store.pairingInvitation) { invitation in PairingConfirmationView(invitation: invitation) }
        // Mount only one primary surface, so initial setup cannot trigger training navigation.
        // Agent 请求连接时，无论在哪一页都浮出确认卡（点「稍后」的本次不再弹）。用覆盖层而不是 sheet：
        // 根视图上的 sheet 重新计算时会把下层已经打开的 sheet 关掉。
        .overlay(alignment: .bottom) {
            let approval = store.isAccountLoggedIn && !store.agentInvitationPresented ? store.nextAgentApproval : nil
            ZStack(alignment: .bottom) {
                if let approval {
                    BojiStyle.ink.opacity(0.35).ignoresSafeArea()
                        .accessibilityHidden(true).transition(reduceMotion ? .identity : .opacity)
                    AgentApprovalView(approval: approval) { store.deferredApprovals.insert(approval.id) }
                        .frame(maxHeight: 640)
                        .padding(.horizontal, 10).padding(.top, 44).padding(.bottom, 8)
                        .id(approval.id).transition(reduceMotion ? .identity : .move(edge: .bottom).combined(with: .opacity))
                }
            }.animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.88), value: approval?.id)
        }
        .alert("波吉", isPresented: Binding(get: { store.notice != nil }, set: { if !$0 { store.notice = nil } })) {
            Button("知道了") { store.notice = nil }
        } message: { Text(store.notice ?? "") }
        .task {
            if !didLaunchPair {
                didLaunchPair = true
                BojiHaptics.warmUp()
                let args = ProcessInfo.processInfo.arguments
                #if DEBUG
                #if targetEnvironment(simulator)
                if args.contains("-bojiResetSetReplyGuide") {
                    UserDefaults.standard.removeObject(forKey: "bojiSetReplyGuideSeen")
                }
                if let data = ProcessInfo.processInfo.environment["BOJI_TEST_SESSION"]?.data(using: .utf8),
                   let index = args.firstIndex(of: "-bojiServiceURL"), args.indices.contains(index + 1),
                   args[index + 1].hasPrefix("http://127.0.0.1:"), store.credentials == nil, store.records.isEmpty {
                    do {
                        let base = try API.validateBaseURL(args[index + 1])
                        let session = try JSONDecoder().decode(EmailSession.self, from: data)
                        try await store.adoptEmailSession(session, baseURL: base)
                    } catch { store.notice = "测试账号登录失败：\(error.localizedDescription)" }
                }
                if args.contains("-bojiDaySelectionValidation") {
                    do {
                        try store.prepareDaySelectionValidation(legacy: args.contains("-bojiLegacyDaySelection"))
                        if args.contains("-bojiReviewReportValidation") { try store.prepareReviewReportValidation() }
                        store.selectedTab = 1
                    }
                    catch { store.notice = error.localizedDescription }
                }
                #endif
                if args.contains("-bojiSessionValidation") {
                    do { try store.prepareSessionValidation(); store.finishInactiveWorkouts(); store.selectedTab = 4 }
                    catch { store.notice = error.localizedDescription }
                }
                if args.contains("-bojiShowNotes") { store.selectedTab = 4; store.recordFilter = "page" }
                if args.contains("-bojiShowAgent") { store.selectedTab = 3 }
                if args.contains("-bojiPreparePersonalAgent") {
                    do { try await store.preparePersonalAgent(); store.selectedTab = 3 }
                    catch { store.notice = error.localizedDescription }
                }
                if args.contains("-bojiShowProfile") { store.selectedTab = 4 }
                // 开发用：在已安装的手机上恢复到未连接状态（同 设置 › 断开资料服务，未同步时拒绝）。
                if args.contains("-bojiDisconnectService") {
                    do { try await store.disconnectService(); print("波吉已断开资料服务，本机副本已清空。") }
                    catch { print("波吉断开失败：" + error.localizedDescription); store.notice = "断开失败：" + error.localizedDescription }
                }
                if let index = args.firstIndex(of: "-bojiInvitationURL"), args.indices.contains(index + 1) {
                    do { store.pairingInvitation = try PairingInvitation.parse(args[index + 1]) }
                    catch { store.notice = error.localizedDescription }
                }
                #endif
                if let urlIndex = args.firstIndex(of: "-bojiServiceURL"), args.indices.contains(urlIndex + 1),
                   let codeIndex = args.firstIndex(of: "-bojiPairCode"), args.indices.contains(codeIndex + 1) {
                    do {
                        #if DEBUG
                        if args.contains("-bojiRestoreWorkspace") {
                            try await store.reconnectRestoredWorkspace(baseURL: args[urlIndex + 1], code: args[codeIndex + 1])
                        } else {
                            try await store.pair(baseURL: args[urlIndex + 1], code: args[codeIndex + 1])
                        }
                        #else
                        try await store.pair(baseURL: args[urlIndex + 1], code: args[codeIndex + 1])
                        #endif
                    }
                    catch { store.notice = "自动配对失败：\(error.localizedDescription)" }
                }
            }
            if ![1, 2, 3, 4].contains(store.selectedTab) { store.selectedTab = 1 }
        }
        .task(id: store.credentials?.id) {
            store.inbox.bind(store.credentials?.id)
            if store.credentials != nil && !store.syncBusy { try? await store.loadAccountIdentity() }
        }
        .task(id: store.isAccountLoggedIn) {
            if store.isAccountLoggedIn { await AgentBanner.prepare() }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            await store.refreshApprovals()
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                store.processWorkoutCommands()
                store.finishInactiveWorkouts()
                do { try await Task.sleep(for: .seconds(30)) } catch { return }
            }
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-bojiDisableSyncPolling") { return }
            #endif
            while !Task.isCancelled {
                await store.sync()
                try? await Task.sleep(for: .seconds(store.tasks.contains(where: \.running) ? 3 : 12))
            }
        }
        .task(id: "\(scenePhase)-\(store.api?.credentials.id ?? "")") {
            guard scenePhase == .active else { return }
            #if DEBUG
            if ProcessInfo.processInfo.arguments.contains("-bojiDisableSyncPolling") { return }
            #endif
            await store.listenForUpdates()
        }
    }
    private var tabs: some View {
        @Bindable var store = store
        return TabView(selection: $store.selectedTab) {
            NavigationStack { TrainingView() }
                .tabItem { Label("训练", systemImage: "dumbbell") }.tag(1)
            NavigationStack { DietView() }
                .tabItem { Label("饮食", systemImage: "fork.knife") }.tag(2)
            NavigationStack { AgentHome().id(store.isAccountLoggedIn ? store.credentials?.id : nil) }
                .tabItem { Label("Personal Agent", systemImage: "sparkles") }.badge(store.isAccountLoggedIn ? store.inbox.attention.count : 0).tag(3)
            NavigationStack { ProfileHome(presented: false) }
                .tabItem { Label("我的", systemImage: "person.crop.circle") }.tag(4)
        }
    }
}
struct TrainingView: View {
    var body: some View { TrainingHub() }
}
struct DietView: View {
    @Environment(AppStore.self) var store
    var body: some View {
        let meals = store.todayMeals.sorted { $0.date < $1.date }
        let eaten = meals.map(\.meal).filter { $0.status == "eaten" }
        let nutrition = DailyNutrition(meals: eaten)
        let targets = store.profile.nutritionTargets.flatMap { $0.hasValues ? $0 : nil }
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 24) {
                HStack {
                    Text("今日摄入").font(BojiType.caption.weight(.semibold))
                    Spacer()
                    Text(Date().formatted(.dateTime.month().day())).font(BojiType.caption.weight(.semibold))
                }.foregroundStyle(BojiStyle.graphite)
                let calorieProgress = TargetProgress(value: nutrition.calories.value, target: targets?.caloriesKcal, unit: "kcal")
                VStack(alignment: .leading, spacing: 10) {
                    DietProgressRow(progress: calorieProgress) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                DietProgressNumber(text: nutrition.calories.text, size: 48)
                                    .accessibilityIdentifier("dailyCalories")
                                Text("kcal").font(BojiType.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                            }
                            Text(nutrition.calories.partial ? "已记录热量 · 部分食物待补充" : "已吃餐食的已记录热量")
                                .font(.caption).foregroundStyle(BojiStyle.graphite)
                            if let target = targets?.caloriesKcal {
                                Text("目标 " + target.short + " kcal · " + calorieProgress.detail)
                                    .font(.caption).foregroundStyle(BojiStyle.graphite)
                                    .accessibilityElement(children: .combine)
                                    .accessibilityLabel("热量目标 " + target.short + " 千卡，" + calorieProgress.detail)
                                    .accessibilityIdentifier("dailyCaloriesTarget")
                            }
                            if eaten.contains(where: \.hasEstimate) { LabelPill(text: "含估算", color: BojiStyle.warn) }
                        }
                    }
                    nutrient("蛋白质", value: nutrition.protein, target: targets?.proteinG)
                    nutrient("碳水", value: nutrition.carbs, target: targets?.carbsG)
                    nutrient("脂肪", value: nutrition.fat, target: targets?.fatG)
                    VStack(alignment: .leading, spacing: 6) {
                        if let targets {
                            Text("每日营养目标已设置" + ((targets.basis ?? "").isEmpty ? "" : " · 依据：" + (targets.basis ?? "")))
                                .font(.caption).foregroundStyle(BojiStyle.graphite).fixedSize(horizontal: false, vertical: true)
                        } else {
                            Text("目标未设置，暂不计算达成率。").font(.caption).foregroundStyle(BojiStyle.graphite)
                        }
                        NavigationLink { ProfileEditor() } label: {
                            Text("调整目标与饮食偏好").font(.caption.weight(.semibold)).underline()
                        }.foregroundStyle(BojiStyle.ink).frame(minHeight: 44).accessibilityIdentifier("editNutritionTargets")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                CollaborationEntry(source: "meal", context: .init(recordIDs: meals.map(\.record.id) + (store.record("profile") == nil ? [] : ["profile"])),
                    title: "分析今天饮食", suggestion: "请核对今天已吃的营养与目标，单列估算和未知。")
                NavigationLink { NutritionPlanList() } label: { Label("饮食计划", systemImage: "calendar") }
                    .buttonStyle(BojiSecondaryButtonStyle()).accessibilityIdentifier("nutritionPlans")
                HStack { Text("餐食时间轴").font(.headline); Spacer(); Text("\(meals.count) 餐").font(.bojiLabel).foregroundStyle(BojiStyle.graphite) }
                if meals.isEmpty {
                    EmptyCard(icon: "fork.knife", title: "还没有饮食记录", detail: "记下食物和份量就可以，营养数值可稍后补充。")
                }
                LazyVStack(spacing: 0) {
                    ForEach(meals, id: \.record.id) { row in
                        timelineMealRow(row.meal, record: row.record)
                    }
                }
                Button("查看以前的饮食") { store.showRecords("meal") }
                    .font(.subheadline).foregroundStyle(BojiStyle.ink).frame(minHeight: 44).accessibilityIdentifier("showMealRecords")
            }.padding(.horizontal, 18).padding(.top, 18).padding(.bottom, 34)
        }.pageCanvas().navigationTitle("饮食").navigationBarTitleDisplayMode(.inline).refreshable { await store.sync() }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                HStack(spacing: 10) {
                    NavigationLink { MealEditor() } label: { Label("记录一餐", systemImage: "plus") }
                        .buttonStyle(BojiPrimaryButtonStyle()).accessibilityIdentifier("newMeal")
                    NavigationLink { MealEditor(startWithCamera: true) } label: {
                        Image(systemName: "camera").font(.title3).foregroundStyle(BojiStyle.ink)
                            .frame(width: 54, height: 54)
                            .bojiSurface(.card, in: Circle())
                            .contentShape(Circle())
                    }.buttonStyle(BojiPressStyle()).accessibilityLabel("拍照记录一餐").accessibilityIdentifier("newMealPhoto")
                }.foregroundStyle(BojiStyle.ink).bojiStickyDock()
            }
    }
    private func nutrient(_ title: String, value: NutritionTotal, target: Double?) -> some View {
        let progress = TargetProgress(value: value.value, target: target, unit: "g")
        return DietProgressRow(progress: progress) {
            VStack(alignment: .leading, spacing: 4) {
                ViewThatFits(in: .horizontal) {
                    HStack {
                        Text(title).font(.subheadline.weight(.semibold))
                        Spacer(minLength: 8)
                        nutrientValue(value, target: target)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        Text(title).font(.subheadline.weight(.semibold))
                        nutrientValue(value, target: target)
                    }
                }
                if target != nil { Text(progress.detail).font(.caption).foregroundStyle(BojiStyle.graphite) }
            }
        }.accessibilityElement(children: .combine)
            .accessibilityLabel(title + "，" + value.text + " 克，" + (value.partial ? "部分资料待补充，" : "")
                                + (target.map { "目标 " + $0.short + " 克，" + progress.detail } ?? "目标未设置"))
            .accessibilityIdentifier("dailyNutrient_" + title)
    }
    private func nutrientValue(_ value: NutritionTotal, target: Double?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            DietProgressNumber(text: value.text + " g" + (value.partial ? " · 部分" : ""), size: 20)
            Text("/ " + (target.map { $0.short } ?? "—")).font(.subheadline).foregroundStyle(BojiStyle.graphite)
        }
    }
    private func timelineMealRow(_ meal: Meal, record: LocalRecord) -> some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(spacing: 8) {
                Text(dateFromISO(meal.occurredAt).formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits).locale(Locale(identifier: "en_GB")))).font(.numeral(16, weight: .medium))
                    .foregroundStyle(BojiStyle.graphite).frame(width: 48)
                ZStack {
                    if meal.status == "eaten" { Circle().fill(BojiStyle.ink) }
                    else { Circle().strokeBorder(BojiStyle.graphite, style: StrokeStyle(lineWidth: 1.5, dash: meal.status == "candidate" ? [2, 2] : [])) }
                }.frame(width: 10, height: 10)
                Rectangle().fill(BojiStyle.line).frame(width: 1).frame(maxHeight: .infinity)
            }.accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 10) {
                NavigationLink { RecordDestination(id: record.id) } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top) {
                            Text(meal.title).font(.headline).foregroundStyle(BojiStyle.ink)
                            Spacer()
                            Text(["eaten": "已吃", "planned": "计划吃", "candidate": "备选"][meal.status] ?? meal.status)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(meal.status == "eaten" ? BojiStyle.graphite : BojiStyle.ink)
                        }
                        if !meal.foods.isEmpty {
                            Text(meal.foods.map { $0.name + ($0.quantity.isEmpty ? "" : " · " + $0.quantity) }.joined(separator: "\n"))
                                .font(.subheadline).foregroundStyle(BojiStyle.graphite).multilineTextAlignment(.leading)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("meal_" + record.id)

                HStack(spacing: 8) {
                    Text(meal.totalCalories.map { "\($0.short) kcal" } ?? "热量 —")
                        .font(.numeral(22, weight: .semibold))
                        .foregroundStyle(BojiStyle.ink)
                    if meal.hasEstimate { LabelPill(text: "含估算", color: BojiStyle.warn) }
                    Spacer(minLength: 4)
                    if meal.status != "eaten" {
                        BojiActionButton(
                            title: "确认已吃",
                            icon: "checkmark",
                            tone: .ink,
                            height: 34,
                            compact: true
                        ) {
                            var eaten = meal; eaten.status = "eaten"; eaten.occurredAt = isoDate()
                            do {
                                try store.save(eaten, id: record.id)
                            } catch { store.notice = error.localizedDescription }
                        }
                        .accessibilityIdentifier("eatMeal_" + record.id)
                    } else if record.conflict != nil {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(BojiStyle.warn)
                    } else if store.isPending(record.id) {
                        Image(systemName: "icloud.and.arrow.up").foregroundStyle(BojiStyle.graphite)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16)
            .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: BojiStyle.radiusControl))
            .overlay { RoundedRectangle(cornerRadius: BojiStyle.radiusControl).stroke(BojiStyle.line, style: StrokeStyle(lineWidth: 1, dash: meal.status == "candidate" ? [5, 4] : [])) }
            .padding(.bottom, 14)
        }.fixedSize(horizontal: false, vertical: true)
    }
}

enum BojiRecordTab: String, CaseIterable, Identifiable {
    case workout, meal, page
    var id: String { rawValue }
    var title: String {
        switch self {
        case .workout: "训练"
        case .meal: "饮食"
        case .page: "笔记"
        }
    }
    var icon: String {
        switch self {
        case .workout: "dumbbell.fill"
        case .meal: "fork.knife"
        case .page: "doc.text"
        }
    }
}

/// 「我的」里的全部记录列表；本周肌群热图在「我的」页上。
struct RecordsView: View {
    @Environment(AppStore.self) var store
    private var filter: String { store.recordFilter }
    private var records: [LocalRecord] {
        store.visible(filter).filter { filter != "page" || $0.decoded(Page.self)?.category != "training_plan" }
    }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                BojiKineticSegmentControl(
                    options: BojiRecordTab.allCases,
                    selection: Binding(
                        get: { BojiRecordTab(rawValue: store.recordFilter) ?? .workout },
                        set: { store.recordFilter = $0.rawValue }
                    ),
                    title: \.title,
                    icon: \.icon
                )
                .accessibilityIdentifier("recordFilter")
                if records.isEmpty {
                    EmptyCard(icon: "clock", title: "暂时没有记录", detail: filter == "workout" ? "完成训练后，可以在这里回看。" : filter == "meal" ? "记录的每一餐都会留在这里。" : "可以写下想法或训练感受。")
                }
                ForEach(records) { record in
                    NavigationLink { RecordDestination(id: record.id) } label: {
                        if record.kind == "workout" { WorkoutSummaryCard(record: record) }
                        else { RecordRow(record: record, subtitle: record.kind == "meal" ? record.decoded(Meal.self).map(mealSubtitle) ?? "" : categoryName(record.decoded(Page.self)?.category ?? "note"), icon: record.kind == "meal" ? "fork.knife" : "doc.text") }
                    }.buttonStyle(.plain).accessibilityIdentifier("record_" + record.id)
                }
            }.padding(18)
        }.pageCanvas().navigationTitle("全部记录").navigationBarTitleDisplayMode(.inline)
            .refreshable { await store.sync() }
            .toolbar { if filter == "page" { ToolbarItem(placement: .topBarLeading) { NavigationLink("写笔记") { PageEditor() }.accessibilityIdentifier("newPage") } } }
    }
}

struct WeeklyMuscleHeatmap: View {
    var summary: WeeklyTrainingSummary
    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("本周肌群").font(.title2.bold())
                Spacer()
                Text(summary.start.formatted(.dateTime.month().day()) + " 起").font(.bojiLabel).foregroundStyle(BojiStyle.graphite)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 18) { maps; totals }
                VStack(alignment: .leading, spacing: 16) { totals; maps }
            }
            HStack(spacing: 8) {
                ForEach(0..<5) { level in
                    VStack(spacing: 6) {
                        RoundedRectangle(cornerRadius: 3).fill(BojiStyle.muscleHeat(level: level)).frame(height: 8)
                        Text(["0", "1–5", "6–9", "10–13", "14+"][level]).font(.caption2).foregroundStyle(BojiStyle.graphite)
                    }
                }
                Text("组").font(.caption2).foregroundStyle(BojiStyle.graphite)
            }.accessibilityElement(children: .combine)
            Text("按训练日期与动作主要肌群统计已完成组，含进行中的训练；休息日不计训练次数。")
                .font(.caption).foregroundStyle(BojiStyle.graphite).fixedSize(horizontal: false, vertical: true)
            if summary.unclassifiedSets > 0 {
                Text("另有 \(summary.unclassifiedSets) 组未归类或有氧，已计入总组数。").font(.caption).foregroundStyle(BojiStyle.graphite)
            }
        }.foregroundStyle(BojiStyle.ink).padding(18)
            .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: BojiStyle.radiusCard))
            .overlay { RoundedRectangle(cornerRadius: BojiStyle.radiusCard).stroke(BojiStyle.line, lineWidth: 1) }

    }
    private var maps: some View {
        HStack(alignment: .top, spacing: 12) {
            ForEach([false, true], id: \.self) { back in
                VStack(spacing: 6) {
                    Text(back ? "背面" : "正面").font(.caption).foregroundStyle(BojiStyle.graphite)
                    BodyMap(back: back, completedSets: summary.muscles) { _ in }.frame(width: 74, height: 164)
                }
            }
        }
    }
    private var totals: some View {
        VStack(alignment: .leading, spacing: 16) {
            VStack(alignment: .leading, spacing: 0) {
                Text("\(summary.totalSets)").font(.numeral(48)).accessibilityIdentifier("weeklyTotalSets")
                Text("已完成组数").font(.caption).foregroundStyle(BojiStyle.graphite)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text("\(summary.sessions)").font(.numeral(32)).accessibilityIdentifier("weeklySessions")
                Text("训练次数").font(.caption).foregroundStyle(BojiStyle.graphite)
            }
        }.fixedSize(horizontal: true, vertical: false)
    }
}

/// 裁切后的底色填充，避免进度影响卡片尺寸与点击区域。
struct BojiProgressFill: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var fraction: Double
    var color: Color
    var radius: CGFloat
    var motion: Animation = .spring(response: 0.45, dampingFraction: 0.84)

    var body: some View {
        let clamped = min(max(fraction, 0), 1)
        GeometryReader { geometry in
            let width = geometry.size.width * clamped
            Group {
                if clamped > 0 && clamped < 1 {
                    LinearGradient(stops: [
                        .init(color: color, location: 0),
                        .init(color: color, location: 0.86),
                        .init(color: color.opacity(0), location: 1)
                    ], startPoint: .leading, endPoint: .trailing)
                } else {
                    Rectangle().fill(color)
                }
            }.frame(width: width).frame(maxWidth: .infinity, alignment: .leading)
        }.clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
            .animation(reduceMotion ? nil : motion, value: fraction)
            .animation(reduceMotion ? nil : motion, value: color)
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct DietProgressNumber: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let text: String
    let size: CGFloat

    var body: some View {
        Text(text).font(.numeral(size, weight: .semibold)).minimumScaleFactor(0.6)
            .contentTransition(reduceMotion ? .identity : .numericText())
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.84), value: text)
    }
}

private struct DietProgressRow<Content: View>: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize
    let progress: TargetProgress
    @ViewBuilder var content: () -> Content
    private var reached: Bool { progress.fraction == 1 }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)
        let layout = typeSize.isAccessibilitySize
            ? AnyLayout(VStackLayout(alignment: .leading, spacing: 5))
            : AnyLayout(HStackLayout(spacing: 8))
        layout {
            content().frame(maxWidth: .infinity, alignment: .leading)
            if reached {
                Label("已达标", systemImage: "checkmark").font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .foregroundStyle(BojiStyle.signal).background(BojiStyle.ink, in: Capsule())
                    .transition(reduceMotion ? .identity : .scale(scale: 0.85).combined(with: .opacity))
            }
        }.foregroundStyle(BojiStyle.ink).padding(.horizontal, 12).padding(.vertical, 9)
            .frame(minHeight: 54)
            .background(alignment: .leading) {
                BojiProgressFill(fraction: progress.fraction ?? 0,
                                 color: reached ? BojiStyle.signal.opacity(0.32) : BojiStyle.sandProgress,
                                 radius: 16)
            }
            .background(BojiStyle.card, in: shape)
            .clipShape(shape).overlay { shape.strokeBorder(reached ? BojiStyle.ink.opacity(0.28) : BojiStyle.line).allowsHitTesting(false) }
            .animation(reduceMotion ? nil : .spring(response: 0.45, dampingFraction: 0.84), value: reached)
            .sensoryFeedback(.success, trigger: reached) { previous, current in !reduceMotion && !previous && current }
    }
}
