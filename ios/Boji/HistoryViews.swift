import SwiftUI

struct HistoryView: View {
    @Environment(AppStore.self) var store
    var recordID: String?
    var taskID: String?
    @State var changes: [Change] = []
    @State var error: String?
    @State private var loading = true
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 11) {
                ErrorNotice(message: error)
                if loading {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("正在读取修改…").font(.subheadline).foregroundStyle(BojiStyle.graphite)
                    }
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.vertical, 28)
                }
                if !loading && error == nil && changes.isEmpty {
                    EmptyCard(
                        icon: "clock.arrow.circlepath",
                        title: "暂无修改历史",
                        detail: store.credentials == nil ? "连接资料服务后可查看同步修改的历史。" : "后续由你或 Agent 做出的修改都会按时间留在这里。"
                    )
                }
                ForEach(changes) { change in
                    let isOwner = change.actorRole == "owner"
                    NavigationLink { ChangeDetail(change: change) } label: {
                        HStack(spacing: 12) {
                            if isOwner {
                                Image(systemName: "person.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(BojiStyle.ink)
                                    .frame(width: 36, height: 36)
                                    .background(BojiStyle.sunk, in: Circle())
                            } else {
                                AgentBrandGlyph(name: change.actorName, size: 36, circular: true)
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(store.record(change.recordID)?.title ?? "资料")
                                    .font(.subheadline.weight(.bold))
                                    .foregroundStyle(BojiStyle.ink)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    Text(actorLabel(name: change.actorName, role: change.actorRole))
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(BojiStyle.graphite)
                                    Text("·").foregroundStyle(BojiStyle.graphite)
                                    Text(dateFromISO(change.createdAt).formatted(.dateTime.month().day().hour().minute()))
                                        .font(.caption)
                                        .foregroundStyle(BojiStyle.graphite)
                                }
                            }
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(BojiStyle.graphite)
                        }
                        .bojiCard(radius: 18, inset: 13)
                    }
                    .buttonStyle(BojiPressStyle())
                    .accessibilityIdentifier("historyChange_" + change.id)
                }
            }
            .padding(18)
        }
        .pageCanvas(.profile)
        .navigationTitle("修改历史")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
        .refreshable { await load() }
    }
    func load() async {
        loading = true; defer { loading = false }
        do {
            let all = try await store.loadChanges(taskID: taskID)
            changes = recordID.map { id in all.filter { $0.recordID == id } } ?? all
            error = nil
        } catch { self.error = error.localizedDescription }
    }
}
struct ReviewField: Identifiable {
    var id: String, title: String, before: String?, after: String?
    var changed: Bool
    static let names = ["goal": "目标", "trainingPreferences": "训练偏好", "dietPreferences": "饮食偏好", "notes": "备注", "nutritionTargets": "每日营养目标", "caloriesKcal": "热量", "proteinG": "蛋白质", "carbsG": "碳水", "fatG": "脂肪", "basis": "制定依据", "value": "数值", "source": "来源", "trainingProgram": "训练计划", "trainingTemplate": "训练模板", "nutritionPlan": "饮食计划", "days": "训练日", "meals": "餐次", "foods": "食物", "exercises": "动作", "sets": "训练组", "setCount": "工作组数", "targetReps": "目标次数", "targetWeightKg": "目标重量", "targetDurationSeconds": "目标时长", "targetDistanceKm": "目标距离", "title": "名称", "name": "名称", "body": "说明", "quantity": "份量", "schedule": "安排方式", "weekdays": "星期", "rest": "休息日", "weightKg": "重量", "bodyFatPercent": "体脂率", "occurredAt": "记录时间", "status": "状态", "completed": "完成", "reps": "次数", "durationSeconds": "时长", "distanceKm": "距离", "exertion": "力竭指数", "equipment": "设备", "bodyPart": "部位", "kind": "类型", "active": "执行中", "activeTrainingProgramID": "当前训练计划", "archived": "归档", "targets": "训练目标", "loadMode": "负重方式", "attachmentIDs": "照片", "linkedRecordIDs": "关联资料", "category": "资料类型", "template": "训练模板", "catalogID": "动作目录", "planID": "来源计划", "planDayID": "来源训练日", "planVersion": "计划版本", "startedAt": "开始时间", "endedAt": "结束时间", "lastInteractionAt": "最后记录时间", "sourcePageID": "来源记录", "sourceExerciseIndex": "来源动作位置", "replacesExerciseID": "替换的动作", "replacementNote": "替换原因", "useTargetValues": "采用目标值", "skipped": "已跳过", "firstCompletedAt": "首次完成时间"]
    static func rows(before: RecordEnvelope?, after: RecordEnvelope) -> [ReviewField] {
        let old = before.map { flatten($0.data) } ?? [:], new = flatten(after.data)
        var rows = Set(old.keys).union(new.keys).sorted().map { key in
            ReviewField(id: key, title: new[key]?.0 ?? old[key]?.0 ?? "资料", before: old[key]?.1, after: new[key]?.1, changed: old[key]?.2 != new[key]?.2)
        }
        if before?.archived != after.archived { rows.append(ReviewField(id: "archived", title: "归档", before: before.map { $0.archived ? "是" : "否" }, after: after.archived ? "是" : "否", changed: true)) }
        return rows.sorted { $0.changed != $1.changed ? $0.changed : $0.id < $1.id }
    }
    static func flatten(_ value: JSONValue, path: String = "", title: String = "") -> [String: (String, String, JSONValue)] {
        switch value {
        case .object(let fields):
            return fields.reduce(into: [:]) { result, pair in
                guard !["id", "healthKitUUID"].contains(pair.key) else { return }
                let name = names[pair.key] ?? pair.key
                result.merge(flatten(pair.value, path: path + "/" + pair.key, title: title.isEmpty ? name : title + " · " + name)) { _, next in next }
            }
        case .array(let values):
            if values.isEmpty { return [path: (title, "无", value)] }
            var result: [String: (String, String, JSONValue)] = [:]
            for (i, value) in values.enumerated() {
                var key = String(i), label = "第 \(i + 1) 项"
                if case .object(let fields) = value {
                    if case .string(let id)? = fields["id"] { key = id }
                    if case .string(let text)? = fields["title"] ?? fields["name"], !text.isEmpty { label = text }
                }
                result.merge(flatten(value, path: path + "/" + key, title: title + " · " + label)) { _, next in next }
            }
            // Order matters for training days, meals and exercise sequences.
            if values.count > 1, values.contains(where: { if case .object = $0 { return true }; return false }) {
                let labels = values.enumerated().map { i, item -> String in
                    if case .object(let fields) = item, case .string(let name)? = fields["title"] ?? fields["name"] { return name }
                    return "第 \(i + 1) 项"
                }
                let identities = values.enumerated().map { i, item -> JSONValue in
                    if case .object(let fields) = item, let id = fields["id"] { return id }
                    return .string(labels[i])
                }
                result[path + "/__order"] = (title + " · 顺序", labels.joined(separator: " → "), .array(identities))
            }
            return result
        case .string(let text):
            let labels = ["user": "手动填写", "agent": "Agent", "agent_estimate": "Agent 估算", "label": "包装标签", "healthkit": "Apple 健康", "cycle": "按顺序循环", "weekdays": "按星期安排", "planned": "计划", "eaten": "已吃", "candidate": "备选", "completed": "已完成", "in_progress": "进行中"]
            let semantic = ["source", "status", "schedule", "kind", "category", "loadMode"].contains(path.components(separatedBy: "/").last ?? "")
            return [path: (title, text.isEmpty ? "未填写" : (semantic ? labels[text] ?? text : text), value)]
        case .number(let n):
            let key = path.components(separatedBy: "/").last ?? ""
            let unitKey = key == "value" ? path.components(separatedBy: "/").dropLast().last ?? key : key
            let unit = ["caloriesKcal": " kcal", "proteinG": " g", "carbsG": " g", "fatG": " g", "weightKg": " kg", "targetWeightKg": " kg", "bodyFatPercent": "%", "durationSeconds": " 秒", "targetDurationSeconds": " 秒", "distanceKm": " km", "targetDistanceKm": " km"][unitKey] ?? ""
            return [path: (title, n.formatted(.number.precision(.fractionLength(0...6))) + unit, value)]
        case .bool(let value): return [path: (title, value ? "是" : "否", .bool(value))]
        case .null: return [path: (title, "未设置", value)]
        }
    }
}

struct ChangeDetail: View {
    @Environment(AppStore.self) var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var change: Change
    @State var confirmUndo = false
    @State var error: String?
    @State var undone = false
    @State private var busy = false
    @State private var showUnchanged = false
    @State private var showReason = false
    private var rows: [ReviewField] { ReviewField.rows(before: change.before, after: change.after) }

    private func splitTitle(_ full: String) -> (context: String?, field: String) {
        let parts = full.components(separatedBy: " · ")
        guard parts.count > 1, let last = parts.last else { return (nil, full) }
        return (parts.dropLast().joined(separator: " › "), last)
    }

    var body: some View {
        let changedRows = rows.filter(\.changed)
        let displayed = showUnchanged ? rows : changedRows
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 12) {
                    if change.actorRole == "owner" {
                        Image(systemName: "person.fill")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(BojiStyle.ink)
                            .frame(width: 36, height: 36)
                            .background(BojiStyle.sunk, in: Circle())
                    } else {
                        AgentBrandGlyph(name: change.actorName, size: 36, circular: true)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(actorLabel(name: change.actorName, role: change.actorRole))
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(BojiStyle.ink)
                        Text(dateFromISO(change.createdAt).formatted(date: .abbreviated, time: .shortened))
                            .font(.caption)
                            .foregroundStyle(BojiStyle.graphite)
                    }
                    Spacer()
                    Text(undone ? "已撤销" : "已保存")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(undone ? BojiStyle.graphite : BojiStyle.iron)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(undone ? BojiStyle.sunk : BojiStyle.signal, in: Capsule())
                }
                .bojiFocusGlassCard(radius: 18, inset: 14, dark: false)

                if !change.reason.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            BojiHaptics.tap()
                            withAnimation(reduceMotion ? nil : BojiMotion.accordion) { showReason.toggle() }
                        } label: {
                            HStack {
                                Label("调整依据", systemImage: "sparkles")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiStyle.ink)
                                Spacer()
                                Image(systemName: showReason ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(BojiStyle.graphite)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        if showReason {
                            Text(change.reason)
                                .font(.subheadline)
                                .foregroundStyle(BojiStyle.graphite)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .bojiCard(radius: 16, inset: 13)
                }

                VStack(alignment: .leading, spacing: 11) {
                    HStack {
                        Text(store.record(change.recordID)?.title ?? "资料修改")
                            .font(.headline)
                            .foregroundStyle(BojiStyle.ink)
                        Spacer()
                        Text("\(changedRows.count) 项变化")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BojiStyle.iron)
                            .padding(.horizontal, 8).padding(.vertical, 3)
                            .background(BojiStyle.signal.opacity(0.65), in: Capsule())
                    }

                    ForEach(displayed) { row in
                        let split = splitTitle(row.title)
                        VStack(alignment: .leading, spacing: 7) {
                            VStack(alignment: .leading, spacing: 1) {
                                if let ctx = split.context {
                                    Text(ctx)
                                        .font(.system(size: 10.5, weight: .medium))
                                        .foregroundStyle(BojiStyle.graphite)
                                }
                                Text(split.field)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(BojiStyle.ink)
                            }
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("修改前").font(.system(size: 10, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                                    Text(row.before ?? "未设置")
                                        .font(.subheadline)
                                        .foregroundStyle(BojiStyle.graphite)
                                        .textSelection(.enabled)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(9)
                                .background(BojiStyle.sunk.opacity(0.5), in: RoundedRectangle(cornerRadius: 11, style: .continuous))

                                VStack(alignment: .leading, spacing: 2) {
                                    Text("修改后").font(.system(size: 10, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                                    Text(row.after ?? "已移除")
                                        .font(.subheadline.weight(row.changed ? .semibold : .regular))
                                        .foregroundStyle(BojiStyle.ink)
                                        .textSelection(.enabled)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.leading, row.changed ? 12 : 9)
                                .padding(.trailing, 9)
                                .padding(.vertical, 9)
                                .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                                .overlay(alignment: .leading) {
                                    if row.changed {
                                        Capsule().fill(BojiStyle.signal).frame(width: 3).padding(.vertical, 6).padding(.leading, 3)
                                    }
                                }
                                .overlay {
                                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                                        .strokeBorder(BojiStyle.line.opacity(0.85), lineWidth: 0.8)
                                }
                            }
                        }
                        .padding(11)
                        .background(BojiStyle.paper.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .accessibilityElement(children: .combine)
                        .accessibilityIdentifier("reviewField_" + row.id)
                    }

                    if rows.contains(where: { !$0.changed }) {
                        Button {
                            BojiHaptics.tap()
                            withAnimation(reduceMotion ? nil : BojiMotion.accordion) { showUnchanged.toggle() }
                        } label: {
                            HStack {
                                Text(showUnchanged ? "收起未变内容" : "查看未变内容（\(rows.count - changedRows.count) 项）")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BojiStyle.graphite)
                                Spacer()
                                Image(systemName: showUnchanged ? "chevron.up" : "chevron.down")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(BojiStyle.graphite)
                            }
                            .padding(.top, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .bojiFocusGlassCard(radius: 20, inset: 14, dark: false)

                HStack(spacing: 6) {
                    Image(systemName: "checkmark.shield").font(.caption2).foregroundStyle(BojiStyle.graphite)
                    Text("撤销会保留历史记录；若已有后续修改会先提示。")
                        .font(.caption2).foregroundStyle(BojiStyle.graphite)
                }
                ErrorNotice(message: error)
            }
            .padding(.horizontal, 18).padding(.top, 14).padding(.bottom, 32)
        }
        .pageCanvas(.profile)
        .navigationTitle("修改审阅")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .tabBar)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if !undone {
                Button { confirmUndo = true } label: {
                    if busy { ProgressView() } else { Label("撤销本次修改", systemImage: "arrow.uturn.backward") }
                }
                .buttonStyle(BojiSecondaryButtonStyle())
                .disabled(busy)
                .accessibilityIdentifier("undoReviewedChange")
                .bojiStickyDock()
            }
        }
        .confirmationDialog("撤销这项修改？如果内容已有后续修改，会先提示你。", isPresented: $confirmUndo) {
            Button("撤销", role: .destructive) {
                guard !busy else { return }; busy = true
                Task { defer { busy = false }; do { try await store.undo([change.id]); undone = true; error = nil } catch { self.error = error.localizedDescription } }
            }
        }
    }
}
struct SnapshotView: View {
    var record: RecordEnvelope
    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            if record.archived { LabelPill(text: "已归档", color: BojiStyle.warn) }
            switch record.kind {
            case "profile":
                if let value = record.data.decoded(Profile.self) {
                    if !value.goal.isEmpty { snapshotRow("目标", value.goal) }
                    if !value.trainingPreferences.isEmpty { snapshotRow("训练偏好", value.trainingPreferences) }
                    if !value.dietPreferences.isEmpty { snapshotRow("饮食偏好", value.dietPreferences) }
                    if !value.notes.isEmpty { snapshotRow("备注", value.notes) }
                    if let targets = value.nutritionTargets {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("每日营养目标").font(.caption.weight(.bold)).foregroundStyle(BojiStyle.graphite)
                            TagFlowLayout(spacing: 6) {
                                if let n = targets.caloriesKcal { metricChip("热量", n.short + " kcal") }
                                if let n = targets.proteinG { metricChip("蛋白质", n.short + " g") }
                                if let n = targets.carbsG { metricChip("碳水", n.short + " g") }
                                if let n = targets.fatG { metricChip("脂肪", n.short + " g") }
                            }
                            if let basis = targets.basis, !basis.isEmpty {
                                Text(basis).font(.caption2).foregroundStyle(BojiStyle.graphite)
                            }
                        }
                    }
                }
            case "body":
                if let value = record.data.decoded(BodyMeasurement.self) {
                    HStack(spacing: 12) {
                        if let n = value.weightKg {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("体重").font(.caption2).foregroundStyle(BojiStyle.graphite)
                                Text(n.short + " kg").font(.numeral(26, weight: .bold))
                            }
                        }
                        if let n = value.bodyFatPercent {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("体脂率").font(.caption2).foregroundStyle(BojiStyle.graphite)
                                Text(n.short + "%").font(.numeral(26, weight: .bold))
                            }
                        }
                    }
                    if !value.notes.isEmpty { Text(value.notes).font(.caption).foregroundStyle(BojiStyle.graphite) }
                }
            case "page":
                if let value = record.data.decoded(Page.self) {
                    HStack {
                        Text(value.title).font(.headline)
                        Spacer()
                        LabelPill(text: categoryName(value.category) + (value.active ? " · 执行中" : ""))
                    }
                    if !value.body.isEmpty {
                        Text(value.body).font(.subheadline).foregroundStyle(BojiStyle.graphite).lineLimit(5)
                    }
                    if let program = value.trainingProgram {
                        ForEach(program.days) { day in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(day.title).font(.subheadline.weight(.bold))
                                    Spacer()
                                    Text(day.rest ? "休息日" : "\(day.template.exercises.count) 动作")
                                        .font(.caption2).foregroundStyle(BojiStyle.graphite)
                                }
                                ForEach(Array(day.template.exercises.enumerated()), id: \.offset) { _, item in
                                    HStack {
                                        Text(item.name).font(.caption.weight(.medium))
                                        Spacer()
                                        Text(templateSummary(item)).font(.caption2).foregroundStyle(BojiStyle.graphite)
                                    }
                                }
                            }
                            .padding(10)
                            .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    if let plan = value.nutritionPlan {
                        ForEach(plan.meals) { meal in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(meal.title).font(.subheadline.weight(.bold))
                                ForEach(meal.foods) { food in
                                    Text(food.name + (food.quantity.isEmpty ? "" : " · " + food.quantity))
                                        .font(.caption).foregroundStyle(BojiStyle.graphite)
                                }
                                if !meal.notes.isEmpty { Text(meal.notes).font(.caption2).foregroundStyle(BojiStyle.graphite) }
                            }
                            .padding(10)
                            .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    if let template = value.trainingTemplate {
                        VStack(alignment: .leading, spacing: 5) {
                            Text("训练模板").font(.caption.weight(.bold)).foregroundStyle(BojiStyle.graphite)
                            ForEach(Array(template.exercises.enumerated()), id: \.offset) { _, item in
                                HStack {
                                    Text(item.name).font(.caption.weight(.medium))
                                    Spacer()
                                    Text(templateSummary(item)).font(.caption2).foregroundStyle(BojiStyle.graphite)
                                }
                            }
                        }
                    }
                }
            case "workout":
                if let value = record.data.decoded(Workout.self) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(value.title).font(.headline)
                        Text(workoutSubtitle(value)).font(.caption).foregroundStyle(BojiStyle.graphite)
                    }
                    ForEach(value.exercises) { exercise in
                        let active = exercise.sets.filter { $0.skipped != true }
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(exercise.name).font(.subheadline.weight(.semibold))
                                Spacer()
                                Text("\(active.count) 组").font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                            }
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 5) {
                                    ForEach(Array(active.enumerated()), id: \.element.id) { index, set in
                                        Text(setSummary(set, number: index + 1))
                                            .font(.system(size: 10.5, weight: .medium))
                                            .foregroundStyle(set.completed ? BojiStyle.ink : BojiStyle.graphite)
                                            .padding(.horizontal, 8).padding(.vertical, 5)
                                            .background(set.completed ? BojiStyle.signal.opacity(0.28) : BojiStyle.sunk.opacity(0.6), in: Capsule())
                                    }
                                }
                            }
                        }
                        .padding(10)
                        .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if !value.notes.isEmpty { Text(value.notes).font(.caption).foregroundStyle(BojiStyle.graphite) }
                }
            case "meal":
                if let value = record.data.decoded(Meal.self) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(value.title).font(.headline)
                        Text(mealSubtitle(value)).font(.caption).foregroundStyle(BojiStyle.graphite)
                    }
                    ForEach(value.foods) { food in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(food.name + (food.quantity.isEmpty ? "" : " · " + food.quantity)).font(.subheadline.weight(.semibold))
                            TagFlowLayout(spacing: 5) {
                                if let v = food.caloriesKcal { metricChip("热量", v.value.short + " kcal") }
                                if let v = food.proteinG { metricChip("蛋白", v.value.short + " g") }
                                if let v = food.carbsG { metricChip("碳水", v.value.short + " g") }
                                if let v = food.fatG { metricChip("脂肪", v.value.short + " g") }
                            }
                        }
                        .padding(10)
                        .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    if !value.attachmentIDs.isEmpty {
                        Label("\(value.attachmentIDs.count) 张关联照片", systemImage: "photo")
                            .font(.caption).foregroundStyle(BojiStyle.graphite)
                    }
                    if !value.notes.isEmpty { Text(value.notes).font(.caption).foregroundStyle(BojiStyle.graphite) }
                }
            default: EmptyView()
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .font(.subheadline)
        .textSelection(.enabled)
    }

    private func snapshotRow(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
            Text(value).font(.subheadline).foregroundStyle(BojiStyle.ink)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func metricChip(_ label: String, _ value: String) -> some View {
        HStack(spacing: 3) {
            Text(label).foregroundStyle(BojiStyle.graphite)
            Text(value).fontWeight(.semibold).foregroundStyle(BojiStyle.ink)
        }
        .font(.system(size: 11))
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(BojiStyle.sunk.opacity(0.75), in: Capsule())
    }

    func templateSummary(_ item: TemplateExercise) -> String {
        var parts = ["\(item.setCount) 组"]
        if let value = item.targetWeightKg { parts.append("\(value.short) kg") }
        if let value = item.targetReps { parts.append("\(value) 次") }
        if let value = item.targetDurationSeconds { parts.append("\((value / 60).short) 分") }
        if let value = item.targetDistanceKm { parts.append("\(value.short) km") }
        return parts.joined(separator: " · ")
    }
    func setSummary(_ set: TrainingSet, number: Int) -> String {
        var parts = ["#\(number)"]
        if let value = set.weightKg, let reps = set.reps { parts.append("\(value.short)kg×\(reps)") }
        else {
            if let value = set.weightKg { parts.append("\(value.short)kg") }
            if let value = set.reps { parts.append("\(value)次") }
        }
        if let value = set.durationSeconds { parts.append("\((value / 60).short)分") }
        if let value = set.distanceKm { parts.append("\(value.short)km") }
        if let value = set.exertion { parts.append("RPE \(value.short)") }
        if parts.count == 1 { parts.append(set.completed ? "已完成" : "待练") }
        return parts.joined(separator: " ")
    }
}
struct ConflictView: View {
    @Environment(AppStore.self) var store
    @Environment(\.dismiss) var dismiss
    var record: LocalRecord
    @State var error: String?
    var remote: RecordEnvelope? { record.conflict.flatMap { try? JSONDecoder().decode(RecordEnvelope.self, from: $0) } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 5) {
                    Label("版本冲突", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(BojiStyle.warn)
                    Text("两端都修改了这条资料").font(BojiType.pageTitle)
                    Text("对比本机与云端内容后选择保留哪一版，处理结果会记入历史。")
                        .font(.subheadline).foregroundStyle(BojiStyle.graphite)
                }

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("本机内容", systemImage: "iphone").font(.subheadline.weight(.bold))
                        Spacer()
                        Text("待上传").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.graphite)
                            .padding(.horizontal, 8).padding(.vertical, 3).background(BojiStyle.sunk, in: Capsule())
                    }
                    SnapshotView(record: RecordEnvelope(id: record.id, kind: record.kind, data: record.value, version: record.serverVersion, archived: record.archived, createdAt: record.createdAt, updatedAt: record.updatedAt))
                }
                .bojiFocusGlassCard(radius: 20, inset: 14, dark: false)

                if let remote {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Label("在线内容", systemImage: "icloud").font(.subheadline.weight(.bold))
                            Spacer()
                            Text("v\(remote.version)").font(.caption2.weight(.semibold)).foregroundStyle(BojiStyle.iron)
                                .padding(.horizontal, 8).padding(.vertical, 3).background(BojiStyle.signal, in: Capsule())
                        }
                        SnapshotView(record: remote)
                    }
                    .bojiFocusGlassCard(radius: 20, inset: 14, dark: false, tint: BojiStyle.signal.opacity(0.08))
                }
                ErrorNotice(message: error)
            }
            .padding(.horizontal, 18).padding(.top, 12).padding(.bottom, 32)
        }
        .pageCanvas(.trainingFatigued)
        .navigationTitle("处理修改冲突")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BojiGlassContainer(spacing: 10) {
                HStack(spacing: 8) {
                    Button("保留本机") { resolve(true) }
                        .buttonStyle(BojiPrimaryButtonStyle(tone: .ink))
                    Button("使用在线") { resolve(false) }
                        .buttonStyle(BojiSecondaryButtonStyle())
                }
            }
            .bojiStickyDock()
        }
    }
    func resolve(_ local: Bool) { do { try store.resolveConflict(record, keepLocal: local); dismiss() } catch { self.error = error.localizedDescription } }
}
