import SwiftUI

/// 个人主页：参考 GitHub 个人主页，用每天完成的组数记录坚持。
/// 只显示真实记录；累计重量只计填写了重量和次数的组。
@MainActor
private final class ProfileActivityCache {
    struct Snapshot {
        let revision: UUID
        let dayStart: TimeInterval
        let activity: ProfileActivity
        let weeklySets: Int
        let eatenMeals: Int
    }
    private var cached: Snapshot?

    func resolve(store: AppStore, summaryDay: Date, visible: Bool) -> Snapshot {
        // TabView keeps inactive tabs mounted. Don't subscribe to each workout
        // write while the profile is off screen. Recheck the revision on return.
        if !visible, let cached { return cached }
        let rev = store.recordsRevision
        let dayStart = summaryDay.timeIntervalSinceReferenceDate
        if let cached, cached.revision == rev, cached.dayStart == dayStart {
            return cached
        }
        let workouts = store.recordIndex.workouts.map(\.workout)
        let meals = store.recordIndex.meals.map(\.meal)
        let activity = ProfileActivity(workouts: workouts, meals: meals)
        let week = activity.calendar.dateInterval(of: .weekOfYear, for: summaryDay)
        let weeklySets = activity.days.reduce(0) { count, entry in
            count + (week?.contains(entry.key) == true ? entry.value.sets : 0)
        }
        let snapshot = Snapshot(
            revision: rev,
            dayStart: dayStart,
            activity: activity,
            weeklySets: weeklySets,
            eatenMeals: meals.filter { $0.status == "eaten" }.count
        )
        cached = snapshot
        return snapshot
    }
}

struct ProfileHome: View {
    @Environment(AppStore.self) private var store
    var presented = true
    @State private var summaryDay = Calendar.current.startOfDay(for: Date())
    @State private var cache = ProfileActivityCache()

    var body: some View {
        let snapshot = cache.resolve(store: store, summaryDay: summaryDay, visible: presented || store.selectedTab == 4)
        ProfileHomeContent(presented: presented, activity: snapshot.activity, weeklySets: snapshot.weeklySets,
                           eatenMeals: snapshot.eatenMeals)
            .onAppear { refreshDay() }
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in refreshDay() }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willEnterForegroundNotification)) { _ in refreshDay() }
    }

    private func refreshDay() {
        let today = Calendar.current.startOfDay(for: Date())
        if summaryDay != today { summaryDay = today }
    }
}

private struct ProfileHomeContent: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let presented: Bool
    let activity: ProfileActivity
    let weeklySets: Int
    let eatenMeals: Int
    @State private var pullProgress: CGFloat = 0
    @State private var summaryAtTop = true
    @State private var showCompactSummary = false
    @State private var summaryExpanded = false
    private var displayName: String {
        let name = store.accountIdentity?.displayName ?? ""
        return name.isEmpty ? "我的" : name
    }
    private var summaryAnimation: Animation? {
        reduceMotion ? nil : .spring(response: 0.38, dampingFraction: 0.84)
    }
    private var activePlan: LocalRecord? {
        store.profile.activeTrainingProgramID.flatMap { store.record($0) }.flatMap { $0.archived ? nil : $0 }
    }
    var body: some View {
        let profile = store.profile
        ScrollViewReader { proxy in
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 26) {
                ConnectPromptCard()
                VStack(alignment: .leading, spacing: 14) {
                    NavigationLink { AccountView() } label: {
                        HStack(spacing: 18) {
                            ProfileMonogram(size: 88)
                            VStack(alignment: .leading, spacing: 5) {
                                Text(displayName).font(.system(size: 26, weight: .bold)).foregroundStyle(BojiStyle.ink)
                                if let first = activity.firstDay {
                                    Text(sinceLabel(first)).font(.system(size: 15, weight: .semibold).width(.condensed)).tracking(1)
                                        .foregroundStyle(BojiStyle.graphite)
                                }
                                if store.isAccountLoggedIn || store.restoringAccount, let boundEmail = store.accountIdentity?.email {
                                    HStack(spacing: 4) {
                                        Text(boundEmail).font(.caption).foregroundStyle(BojiStyle.graphite).lineLimit(1)
                                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                                    }
                                } else {
                                    HStack(spacing: 6) {
                                        Image(systemName: "envelope.fill").font(.system(size: 11, weight: .semibold))
                                        Text("邮箱登录 · 同步资料与 Agent").font(.caption.weight(.semibold))
                                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold))
                                    }
                                    .foregroundStyle(BojiStyle.ink)
                                    .padding(.horizontal, 10).padding(.vertical, 5)
                                    .background(BojiStyle.signal, in: Capsule())
                                    .padding(.top, 2)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("profileHeaderAccount")
                    row("个人资料与单位", detail: BojiMass.current.rawValue, icon: "ruler") { BasicsFlow(firstRun: false) }
                        .accessibilityIdentifier("profileBasics")
                    profileGoals(profile)
                    HStack(spacing: 16) {
                        meta(activity.sessions, "次训练"); meta(activity.totalSets, "组"); meta(eatenMeals, "餐")
                    }
                }
                BodyWeightCard()
                profileResults(activity)
                ProfileActivityGrid(activity: activity)
                WeeklyVolumeCard()
                ProfileRecords().id("records")
                VStack(spacing: 0) {
                    row("账户设置", detail: store.accountIdentity?.email ?? "邮箱登录与个人资料", icon: "person.crop.circle") { AccountView() }
                        .accessibilityIdentifier("profileAccountSettings")
                    if let plan = activePlan, let page = plan.decoded(Page.self) {
                        row("当前计划", detail: page.title, icon: "square.stack.3d.up") { TrainingPlanView(recordID: plan.id) }
                    }
                    row("修改历史与撤销", detail: nil, icon: "clock.arrow.circlepath") { HistoryView() }
                    row("设置与同步", detail: store.conflicts.isEmpty ? store.syncLabel : "\(store.conflicts.count) 项修改需要处理",
                        icon: "arrow.triangle.2.circlepath", warn: !store.conflicts.isEmpty) { SettingsView() }
                        .accessibilityIdentifier("settings")
                }.overlay(alignment: .top) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
                Text("波吉 \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") · 今天比昨天更了解自己").font(.caption).foregroundStyle(BojiStyle.graphite)
                    .frame(maxWidth: .infinity, alignment: .center)
            }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 32)
        }.scrollBounceBehavior(.always)
            .safeAreaInset(edge: .top, spacing: 0) {
                if showCompactSummary {
                    compactSummary(activity)
                        .simultaneousGesture(summaryPullGesture(atTop: true), including: reduceMotion ? .none : .all)
                        .padding(.horizontal, 18).padding(.top, 4).padding(.bottom, 6)
                        .transition(reduceMotion ? .opacity : .move(edge: .top).combined(with: .opacity))
                } else if !reduceMotion && pullProgress > 0 {
                    GeometryReader { geometry in
                        Capsule().fill(BojiStyle.signal).frame(width: geometry.size.width * pullProgress)
                    }.frame(height: 3).padding(.horizontal, 20).allowsHitTesting(false).accessibilityHidden(true)
                }
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top <= 1
            } action: { _, atTop in
                summaryAtTop = atTop
            }
            .onScrollGeometryChange(for: Bool.self) { geometry in
                geometry.contentOffset.y + geometry.contentInsets.top > 96
            } action: { _, scrolled in
                guard showCompactSummary != scrolled else { return }
                withAnimation(summaryAnimation) { showCompactSummary = scrolled }
            }
            .onScrollGeometryChange(for: CGFloat.self) { geometry in
                let offset = geometry.contentOffset.y + geometry.contentInsets.top
                return reduceMotion ? 0 : Self.summaryPullProgress(-offset)
            } action: { _, progress in
                updateSummaryPull(progress)
            }
            .simultaneousGesture(summaryPullGesture(atTop: summaryAtTop), including: reduceMotion ? .none : .all)
            .scaleEffect(reduceMotion ? 1 : summaryExpanded ? 0.985 : 1 - pullProgress * 0.03, anchor: .top)
            .offset(y: reduceMotion ? 0 : pullProgress * 9)
            .allowsHitTesting(!summaryExpanded).accessibilityHidden(summaryExpanded)
            .overlay(alignment: .top) {
                if summaryExpanded {
                    GeometryReader { geometry in
                        ZStack(alignment: .top) {
                            BojiStyle.ink.opacity(0.14).ignoresSafeArea(edges: .bottom)
                                .contentShape(Rectangle()).onTapGesture { setSummaryExpanded(false) }.accessibilityHidden(true)
                            expandedSummary(profile, activity: activity, height: geometry.size.height * 0.82)
                                .padding(.horizontal, 14).padding(.top, 6)
                        }
                    }.transition(reduceMotion ? .identity : .move(edge: .top).combined(with: .opacity))
                }
            }
            .sensoryFeedback(.impact(weight: .light), trigger: summaryExpanded) { _, _ in !reduceMotion }
            .pageCanvas().navigationTitle("我的").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { NavigationLink { SettingsView() } label: { Image(systemName: "gearshape").frame(width: 44, height: 44) }.accessibilityLabel("设置") } }
            .task { try? await store.loadAccountIdentity() }
            .task { await HealthBridge.shared.refreshBodyMass() }
            .task(id: store.recordsFocus) {
                guard store.recordsFocus > 0 else { return }
                try? await Task.sleep(for: .milliseconds(250))
                guard !Task.isCancelled else { return }
                withAnimation(reduceMotion ? nil : .smooth(duration: 0.4)) { proxy.scrollTo("records", anchor: .top) }
            }
        }
            .toolbar { if presented { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() }.foregroundStyle(BojiStyle.ink) } } }
    }
    private static func summaryPullProgress(_ distance: CGFloat) -> CGFloat {
        min(1, floor(max(0, distance) / 34 * 10) / 10)
    }
    private func summaryPullGesture(atTop: Bool) -> some Gesture {
        DragGesture(minimumDistance: 8)
            .onChanged { value in
                let dy = value.translation.height
                guard atTop, dy > abs(value.translation.width) else { return }
                updateSummaryPull(Self.summaryPullProgress(dy))
            }
            .onEnded { _ in if pullProgress > 0 { updateSummaryPull(0) } }
    }
    private func updateSummaryPull(_ progress: CGFloat) {
        guard !summaryExpanded else { return }
        pullProgress = progress
        if progress >= 1 { setSummaryExpanded(true) }
    }
    private func setSummaryExpanded(_ expanded: Bool) {
        withAnimation(summaryAnimation) {
            pullProgress = 0
            summaryExpanded = expanded
        }
    }
    private func compactSummary(_ activity: ProfileActivity) -> some View {
        return Button { setSummaryExpanded(true) } label: {
            HStack(spacing: 10) {
                ProfileMonogram(size: 34).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(displayName).font(.subheadline.bold()).foregroundStyle(BojiStyle.ink)
                    Text("连续 \(activity.currentStreak) 天 · 本周 \(weeklySets) 组")
                        .font(.caption).foregroundStyle(BojiStyle.graphite)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Image(systemName: "chevron.down").font(.caption.bold()).foregroundStyle(BojiStyle.graphite)
            }.padding(.horizontal, 12).padding(.vertical, 6).frame(minHeight: 46)
                .bojiSurface(.card, in: Capsule())
                .contentShape(Capsule())
        }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("profileCompactSummary")
            .accessibilityHint(reduceMotion ? "点按展开个人概览" : "点按或从页面顶部向下拉动以展开个人概览")
    }
    private func expandedSummary(_ profile: Profile, activity: ProfileActivity, height: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                ProfileMonogram(size: 34).accessibilityHidden(true)
                Text(displayName).font(.headline).foregroundStyle(BojiStyle.ink)
                Spacer()
                Button { setSummaryExpanded(false) } label: {
                    Image(systemName: "chevron.up").foregroundStyle(BojiStyle.ink)
                        .frame(width: 44, height: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityLabel("收起个人概览").accessibilityIdentifier("profileSummaryClose")
            }.padding(.horizontal, 14).padding(.vertical, 4).contentShape(Rectangle())
                .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { value in
                    let dy = value.translation.height
                    if !reduceMotion && abs(dy) > 24 && abs(dy) > abs(value.translation.width) { setSummaryExpanded(false) }
                })
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    row("个人资料与单位", detail: BojiMass.current.rawValue, icon: "ruler") { BasicsFlow(firstRun: false) }
                        .accessibilityIdentifier("profileBasics")
                    profileGoals(profile)
                    profileResults(activity)
                }.padding(14)
            }.defaultScrollAnchor(.top).scrollBounceBehavior(.basedOnSize)
        }.frame(maxHeight: height)
            .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay { RoundedRectangle(cornerRadius: 20, style: .continuous).strokeBorder(BojiStyle.line, lineWidth: 1).allowsHitTesting(false) }
            .accessibilityAddTraits(.isModal)
    }
    @ViewBuilder private func profileGoals(_ profile: Profile) -> some View {
        let preference = PreferenceText(profile.goal, labels: ["目标标签"])
        let goal = preference.remainder.trimmingCharacters(in: .whitespacesAndNewlines)
        let tags = PreferenceText.tags(preference.fields["目标标签", default: ""])
        if !tags.isEmpty {
            TagFlowLayout {
                ForEach(tags, id: \.self) { tag in
                    Text(tag).font(.subheadline.weight(.medium)).padding(.horizontal, 10).padding(.vertical, 7)
                        .background(BojiStyle.sunk, in: RoundedRectangle(cornerRadius: 8))
                }
            }
        }
        Text(goal.isEmpty ? (tags.isEmpty ? "还没有写下目标。" : "") : goal).font(.body)
            .foregroundStyle(goal.isEmpty ? BojiStyle.graphite : BojiStyle.ink)
            .fixedSize(horizontal: false, vertical: true).accessibilityIdentifier("profileGoalSummary")
        NavigationLink { ProfileEditor() } label: { Text("编辑目标与偏好").frame(minHeight: 44) }
            .buttonStyle(BojiSecondaryButtonStyle()).foregroundStyle(BojiStyle.ink).accessibilityIdentifier("editProfile")
    }
    @ViewBuilder private func profileResults(_ activity: ProfileActivity) -> some View {
        NavigationLink { TrainingReportView() } label: { totalsCard(activity) }
            .buttonStyle(BojiPressStyle()).accessibilityIdentifier("openTrainingReport")
        HStack(spacing: 10) {
            streakCard(activity.currentStreak, "当前坚持").accessibilityIdentifier("profileCurrentStreak")
            streakCard(activity.longestStreak, "最长坚持")
        }
    }
    private func sinceLabel(_ first: Date) -> String {
        let weeks = (Calendar.current.dateComponents([.day], from: first, to: Date()).day ?? 0) / 7 + 1
        return "始于 " + first.formatted(.dateTime.year().month(.twoDigits)) + " · 第 \(weeks) 周"
    }
    private func meta(_ value: Int, _ unit: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 3) {
            Text("\(value)").font(.numeral(18, weight: .semibold)).foregroundStyle(BojiStyle.ink)
            Text(unit).font(.subheadline).foregroundStyle(BojiStyle.graphite)
        }
    }
    /// 墨色主卡：累计举起的总重量，配一个直观的换算。
    private func totalsCard(_ activity: ProfileActivity) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("累计举起重量").font(BojiType.caption.weight(.semibold)).foregroundStyle(BojiStyle.ash)
                Spacer(minLength: 8)
                Label("训练报告", systemImage: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.signal)
            }
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(activity.totalVolumeKg.displayMass.formatted(.number.precision(.fractionLength(0)))).font(.numeral(68))
                    .foregroundStyle(BojiStyle.chalk).minimumScaleFactor(0.6).lineLimit(1)
                Text(BojiMass.current.rawValue).font(.system(size: 18, weight: .semibold)).foregroundStyle(BojiStyle.ash)
            }.accessibilityIdentifier("profileTotalVolume")
            if let comparison = ProfileActivity.comparison(for: activity.totalVolumeKg) {
                Text(comparison).font(.headline).foregroundStyle(BojiStyle.signal).accessibilityIdentifier("profileVolumeComparison")
            } else {
                Text("完成填写了重量的组后，这里会累计你举起的总重量。").font(.subheadline).foregroundStyle(BojiStyle.ash)
            }
            Rectangle().fill(BojiStyle.ironLine).frame(height: 1)
            HStack(alignment: .top, spacing: 0) {
                totalStat(activity.totalSets, "组", "累计组数")
                totalStat(activity.totalReps, "次", "累计次数")
                totalStat(activity.days.count, "天", "训练日")
            }
        }.padding(18).frame(maxWidth: .infinity, alignment: .leading)
            .background(BojiStyle.ink, in: RoundedRectangle(cornerRadius: BojiStyle.radiusCard))
            .accessibilityElement(children: .combine)
    }
    private func totalStat(_ value: Int, _ unit: String, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .lastTextBaseline, spacing: 3) {
                Text(value.formatted()).font(.numeral(26)).foregroundStyle(BojiStyle.chalk)
                Text(unit).font(.caption).foregroundStyle(BojiStyle.ash)
            }
            Text(title).font(.caption).foregroundStyle(BojiStyle.ash)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
    private func streakCard(_ days: Int, _ title: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(alignment: .lastTextBaseline, spacing: 4) {
                Text("\(days)").font(.numeral(44)).foregroundStyle(BojiStyle.ink)
                Text("天").font(.subheadline).foregroundStyle(BojiStyle.graphite)
            }
            Text(title).font(.subheadline).foregroundStyle(BojiStyle.graphite)
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 14)
            .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(BojiStyle.line, lineWidth: 1) }
            .accessibilityElement(children: .combine)
    }
    private func row<Destination: View>(_ title: String, detail: String?, icon: String, warn: Bool = false,
                                        @ViewBuilder destination: @escaping () -> Destination) -> some View {
        NavigationLink(destination: destination) {
            HStack(spacing: 14) {
                Image(systemName: icon).font(.body).foregroundStyle(BojiStyle.ink).frame(width: 24)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.body).foregroundStyle(BojiStyle.ink)
                    if let detail { Text(detail).font(.caption).foregroundStyle(warn ? BojiStyle.warn : BojiStyle.graphite) }
                }
                Spacer()
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
            }.frame(minHeight: 56).contentShape(Rectangle())
        }.buttonStyle(.plain)
            .overlay(alignment: .bottom) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
    }
}

/// 「我的」里的记录：训练 / 饮食 / 笔记切换，训练下有本周肌群，列表显示最近 5 条。
struct ProfileRecords: View {
    @Environment(AppStore.self) private var store
    private var filter: String { store.recordFilter }
    private var records: [LocalRecord] {
        store.visible(filter).filter { filter != "page" || $0.decoded(Page.self)?.category != "training_plan" }
    }
    var body: some View {
        @Bindable var store = store
        let records = records
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("记录").font(.title3.bold()).foregroundStyle(BojiStyle.ink)
                Spacer()
                if filter == "page" {
                    NavigationLink { PageEditor() } label: { Label("写笔记", systemImage: "square.and.pencil").font(.subheadline) }
                        .foregroundStyle(BojiStyle.ink).accessibilityIdentifier("newPage")
                }
            }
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
            if filter == "workout" {
                DisclosureGroup("本周肌群分布") {
                    WeeklyMuscleHeatmap(summary: WeeklyTrainingSummary(workouts: store.recordIndex.workouts.map(\.workout)))
                        .padding(.top, 8)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BojiStyle.ink)
                .bojiCard(radius: 16, inset: 14)
            }
            if records.isEmpty {
                EmptyCard(icon: "clock", title: "暂时没有记录", detail: filter == "workout" ? "完成训练后，可以在这里回看。" : filter == "meal" ? "记录的每一餐都会留在这里。" : "可以写下想法或训练感受。")
            }
            ForEach(records.prefix(3)) { record in
                NavigationLink { RecordDestination(id: record.id) } label: {
                    if record.kind == "workout" { WorkoutSummaryCard(record: record) }
                    else { RecordRow(record: record, subtitle: record.kind == "meal" ? record.decoded(Meal.self).map(mealSubtitle) ?? "" : categoryName(record.decoded(Page.self)?.category ?? "note"), icon: record.kind == "meal" ? "fork.knife" : "doc.text") }
                }.buttonStyle(.plain).accessibilityIdentifier("record_" + record.id)
            }
            if records.count > 3 {
                NavigationLink { RecordsView() } label: {
                    HStack {
                        Text("查看全部 \(records.count) 条").font(.subheadline.weight(.semibold))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                    }.foregroundStyle(BojiStyle.ink).frame(minHeight: 48).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityIdentifier("allRecords")
            }
        }.accessibilityElement(children: .contain)
    }
}

/// 近 20 周每天完成组数的格子，周一在最上面。点一格查看那天的记录。
private struct ProfileActivityGrid: View {
    let activity: ProfileActivity
    @State private var selectedDay = Calendar.current.startOfDay(for: Date())
    private let weeks = 20
    private static let fills: [Color] = [BojiStyle.sunk, Color(hex: 0xB9B5A9), Color(hex: 0x8A8D85), Color(hex: 0x3A3D38), BojiStyle.ink]
    private var columns: [[Date]] {
        let calendar = activity.calendar, today = calendar.startOfDay(for: Date())
        let thisWeek = calendar.dateInterval(of: .weekOfYear, for: today)!.start
        let first = calendar.date(byAdding: .weekOfYear, value: -(weeks - 1), to: thisWeek)!
        return (0..<weeks).map { week in
            (0..<7).map { calendar.date(byAdding: .day, value: week * 7 + $0, to: first)! }
        }
    }
    var body: some View {
        let columns = columns, today = activity.calendar.startOfDay(for: Date())
        let activeDays = columns.joined().filter { activity.days[$0] != nil }.count
        VStack(alignment: .leading, spacing: 10) {
            Text("近 \(weeks) 周有 \(activeDays) 天在坚持").font(.headline).foregroundStyle(BojiStyle.ink)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .top, spacing: 3) {
                    VStack(spacing: 3) {
                        ForEach(0..<7, id: \.self) { index in
                            Text(["一", "", "三", "", "五", "", "日"][index]).font(.system(size: 9)).foregroundStyle(BojiStyle.graphite)
                                .frame(width: 12).frame(maxHeight: .infinity)
                        }
                    }
                    grid(columns, today: today)
                }.fixedSize(horizontal: false, vertical: true)
                HStack {
                    Text(detail(for: selectedDay)).font(.caption).foregroundStyle(BojiStyle.graphite)
                        .accessibilityIdentifier("profileSelectedDay")
                    Spacer()
                    HStack(spacing: 3) {
                        Text("少").font(.caption2).foregroundStyle(BojiStyle.graphite)
                        ForEach(0..<5, id: \.self) { level in
                            RoundedRectangle(cornerRadius: 2).fill(Self.fills[level]).frame(width: 10, height: 10)
                        }
                        Text("多").font(.caption2).foregroundStyle(BojiStyle.graphite)
                    }.accessibilityHidden(true)
                }
            }.padding(14).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 18))
                .overlay { RoundedRectangle(cornerRadius: 18).stroke(BojiStyle.line, lineWidth: 1) }
        }.accessibilityElement(children: .contain).accessibilityIdentifier("profileActivityGrid")
    }
    // One drawing and one hit region for the same 20 x 7 calendar.
    private func grid(_ columns: [[Date]], today: Date) -> some View {
        let gap: CGFloat = 3
        return Color.clear.aspectRatio(CGFloat(weeks) / 7, contentMode: .fit)
            .overlay {
                GeometryReader { geometry in
                    let step = (geometry.size.width + gap) / CGFloat(weeks)
                    let side = max(0, step - gap)
                    Canvas { context, _ in
                        for (x, days) in columns.enumerated() {
                            for (y, date) in days.enumerated() where date <= today {
                                let rect = CGRect(x: CGFloat(x) * step, y: CGFloat(y) * step, width: side, height: side)
                                let level = ProfileActivity.level(for: activity.days[date])
                                context.fill(Path(roundedRect: rect, cornerRadius: 3), with: .color(Self.fills[level]))
                                if date == selectedDay || date == today {
                                    let edge = Path(roundedRect: rect.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 2.25)
                                    context.stroke(edge, with: .color(date == selectedDay ? BojiStyle.ink : BojiStyle.signal), lineWidth: 1.5)
                                }
                            }
                        }
                    }
                    .contentShape(Rectangle())
                    .onTapGesture { point in
                        let x = Int(point.x / step), y = Int(point.y / step)
                        guard columns.indices.contains(x), columns[x].indices.contains(y),
                              point.x.truncatingRemainder(dividingBy: step) < side,
                              point.y.truncatingRemainder(dividingBy: step) < side,
                              columns[x][y] <= today else { return }
                        selectedDay = columns[x][y]
                    }
                }
            }.accessibilityHidden(true)
    }
    private func detail(for date: Date) -> String {
        let label = date.formatted(.dateTime.month().day())
        guard let day = activity.day(date) else { return label + " · 没有训练记录" }
        if day.sets == 0 { return label + " · 完成休息日" }
        let volume = day.volumeKg > 0 ? " · \(day.volumeKg.displayMass.formatted(.number.precision(.fractionLength(0)))) \(BojiMass.current.rawValue)" : ""
        return label + " · \(day.sets) 组" + volume
    }
}

/// 个人主页的品牌标记。
struct ProfileMonogram: View {
    @Environment(AppStore.self) private var store
    var size: CGFloat
    var body: some View {
        AccountAvatar(name: store.accountIdentity?.displayName ?? "", avatar: store.accountIdentity?.avatar, size: size)
            .overlay(alignment: .bottomTrailing) {
                Circle().fill(BojiStyle.signal).frame(width: size * 0.26, height: size * 0.26)
                    .overlay { Circle().stroke(BojiStyle.paper, lineWidth: max(1.5, size * 0.04)) }
            }
    }
}

