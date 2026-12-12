import SwiftUI

struct HistoryView: View {
    @Environment(AppStore.self) var store
    var recordID: String?
    var taskID: String?
    @State var changes: [Change] = []
    @State var error: String?
    @State private var loading = true
    var body: some View {
        List {
            ErrorNotice(message: error)
            if loading { ProgressView("正在读取修改…") }
            if !loading && error == nil && changes.isEmpty { Text(store.credentials == nil ? "连接资料服务后可查看同步修改的历史。" : "暂无修改历史。").foregroundStyle(.secondary) }
            ForEach(changes) { change in
                NavigationLink { ChangeDetail(change: change) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(store.record(change.recordID)?.title ?? "资料").font(.headline)
                        Text(actorLabel(name: change.actorName, role: change.actorRole) + (change.actorRole == "owner" ? "修改了资料" : " 修改了资料")).font(.subheadline)
                        Text(dateFromISO(change.createdAt).formatted(.dateTime.month().day().hour().minute())).font(.caption).foregroundStyle(.secondary)
                    }.padding(.vertical, 4)
                }.accessibilityIdentifier("historyChange_" + change.id)
            }
        }.scrollContentBackground(.hidden).pageCanvas().navigationTitle("修改历史")
            .task { await load() }.refreshable { await load() }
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
    private var rows: [ReviewField] { ReviewField.rows(before: change.before, after: change.after) }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: change.actorRole == "owner" ? "person.crop.circle" : "sparkles").font(.title3)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(actorLabel(name: change.actorName, role: change.actorRole)).font(.headline)
                        Text(dateFromISO(change.createdAt).formatted(date: .abbreviated, time: .shortened)).font(.caption).foregroundStyle(BojiStyle.graphite)
                    }
                    Spacer()
                    Text(undone ? "已撤销" : "已保存").font(.caption.weight(.medium)).padding(8).background(BojiStyle.signal.opacity(0.3), in: Capsule())
                }.bojiCard()
                Text("\(rows.filter(\.changed).count) 项内容变化，可逐项查看。").font(.subheadline).foregroundStyle(BojiStyle.graphite)
                if !change.reason.isEmpty { DisclosureGroup("调整依据") { Text(change.reason).font(.subheadline).padding(.top, 8) }.bojiCard() }
                VStack(alignment: .leading, spacing: 12) {
                    Text(store.record(change.recordID)?.title ?? "资料修改").font(.headline)
                    HStack { Text("修改前"); Spacer(); Text("修改后") }.font(.caption).foregroundStyle(BojiStyle.graphite)
                    ForEach(rows.filter { $0.changed || showUnchanged }) { row in
                        Divider()
                        VStack(alignment: .leading, spacing: 9) {
                            Text(row.title).font(.subheadline.weight(.medium))
                            HStack(alignment: .top, spacing: 12) {
                                Text(row.before ?? "未设置").foregroundStyle(BojiStyle.graphite).frame(maxWidth: .infinity, alignment: .leading)
                                Image(systemName: "arrow.right").font(.caption).foregroundStyle(BojiStyle.graphite)
                                Text(row.after ?? "已移除").frame(maxWidth: .infinity, alignment: .leading).padding(8)
                                    .background(row.changed ? BojiStyle.signal.opacity(0.22) : .clear, in: RoundedRectangle(cornerRadius: 8))
                            }.font(.body).textSelection(.enabled)
                        }.accessibilityElement(children: .combine).accessibilityIdentifier("reviewField_" + row.id)
                    }
                    if rows.contains(where: { !$0.changed }) {
                        Button(showUnchanged ? "收起未变内容" : "查看未变内容") { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) { showUnchanged.toggle() } }.font(.subheadline)
                    }
                }.bojiCard()
                Text("撤销会保留记录；若已有后续修改，会先提示。").font(.footnote).foregroundStyle(BojiStyle.graphite)
                if !undone {
                    Button { confirmUndo = true } label: { if busy { ProgressView() } else { Text("撤销本次修改") } }
                        .buttonStyle(BojiSecondaryButtonStyle()).disabled(busy).accessibilityIdentifier("undoReviewedChange")
                }
                ErrorNotice(message: error)
            }.padding(20)
        }.pageCanvas().navigationTitle("修改审阅").navigationBarTitleDisplayMode(.inline).toolbar(.hidden, for: .tabBar)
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
        VStack(alignment: .leading, spacing: 12) {
            if record.archived { LabelPill(text: "已归档", color: .orange) }
            switch record.kind {
            case "profile":
                if let value = record.data.decoded(Profile.self) {
                    Text("目标：\(value.goal)"); Text("训练偏好：\(value.trainingPreferences)")
                    Text("饮食偏好：\(value.dietPreferences)"); Text(value.notes)
                    if let targets = value.nutritionTargets {
                        Text("每日营养目标").font(.headline)
                        if let n = targets.caloriesKcal { Text("热量：" + n.short + " kcal") }
                        if let n = targets.proteinG { Text("蛋白质：" + n.short + " g") }
                        if let n = targets.carbsG { Text("碳水：" + n.short + " g") }
                        if let n = targets.fatG { Text("脂肪：" + n.short + " g") }
                        if let basis = targets.basis { Text(basis).font(.caption) }
                    }
                }
            case "body":
                if let value = record.data.decoded(BodyMeasurement.self) {
                    if let n = value.weightKg { Text("体重：" + n.short + " kg") }
                    if let n = value.bodyFatPercent { Text("体脂率：" + n.short + "%") }
                    Text(value.notes)
                }
            case "page":
                if let value = record.data.decoded(Page.self) {
                    Text(value.title).font(.headline); LabelPill(text: categoryName(value.category) + (value.active ? " · 执行中" : ""))
                    Text(value.body).textSelection(.enabled)
                    if let program = value.trainingProgram {
                        ForEach(program.days) { day in
                            Text(day.title + (day.rest ? " · 休息日" : "")).font(.headline)
                            ForEach(Array(day.template.exercises.enumerated()), id: \.offset) { _, item in Text(templateSummary(item)) }
                        }
                    }
                    if let plan = value.nutritionPlan {
                        ForEach(plan.meals) { meal in
                            Text(meal.title).font(.headline)
                            ForEach(meal.foods) { food in Text(food.name + " · " + food.quantity) }
                            Text(meal.notes)
                        }
                    }
                    if let template = value.trainingTemplate {
                        Text("训练模板").font(.subheadline.bold())
                        ForEach(Array(template.exercises.enumerated()), id: \.offset) { _, item in
                            Text(templateSummary(item))
                        }
                    }
                }
            case "workout":
                if let value = record.data.decoded(Workout.self) {
                    Text(value.title).font(.headline); Text(workoutSubtitle(value)).foregroundStyle(.secondary)
                    ForEach(value.exercises) { exercise in
                        Text(exercise.name).font(.subheadline.bold())
                        Text(exercise.equipmentLabel).font(.caption).foregroundStyle(.secondary)
                        if let targets = exercise.targets { Text("目标 · " + targetsSummary(targets, kind: exercise.kind, load: exercise.loadMode)).font(.caption) }
                        ForEach(Array(exercise.sets.enumerated()), id: \.element.id) { index, set in
                            Text(setSummary(set, number: index + 1)).font(.caption)
                            if let notes = set.notes, !notes.isEmpty { Text(notes).font(.caption).foregroundStyle(.secondary) }
                        }
                    }; Text(value.notes)
                }
            case "meal":
                if let value = record.data.decoded(Meal.self) {
                    Text(value.title).font(.headline); Text(mealSubtitle(value)).foregroundStyle(.secondary)
                    ForEach(value.foods) { food in
                        Text(food.name + (food.quantity.isEmpty ? "" : " · " + food.quantity)).font(.subheadline.bold())
                        nutrient("热量", food.caloriesKcal, "kcal"); nutrient("蛋白质", food.proteinG, "g")
                        nutrient("碳水", food.carbsG, "g"); nutrient("脂肪", food.fatG, "g")
                    }
                    if !value.attachmentIDs.isEmpty { Text("\(value.attachmentIDs.count) 张关联照片").font(.caption).foregroundStyle(.secondary) }
                    Text(value.notes)
                }
            default: EmptyView()
            }
        }.frame(maxWidth: .infinity, alignment: .leading).font(.subheadline).textSelection(.enabled)
    }
    func templateSummary(_ item: TemplateExercise) -> String {
        var parts = [item.name, "\(item.setCount) 组"]
        if let value = item.targetWeightKg { parts.append("\(value.short) kg") }
        if let value = item.targetReps { parts.append("\(value) 次") }
        if let value = item.targetDurationSeconds { parts.append("\((value / 60).short) 分钟") }
        if let value = item.targetDistanceKm { parts.append("\(value.short) km") }
        return parts.joined(separator: " · ")
    }
    func setSummary(_ set: TrainingSet, number: Int) -> String {
        var parts = ["第 \(number) 组", set.completed ? "已完成" : "未完成"]
        if let value = set.weightKg { parts.append("\(value.short) kg") }
        if let value = set.reps { parts.append("\(value) 次") }
        if let value = set.durationSeconds { parts.append("\((value / 60).short) 分钟") }
        if let value = set.distanceKm { parts.append("\(value.short) km") }
        if let value = set.exertion { parts.append("力竭指数 \(value.short)/10") }
        return parts.joined(separator: " · ")
    }
    @ViewBuilder func nutrient(_ name: String, _ value: NutritionValue?, _ unit: String) -> some View {
        if let value {
            Text("\(name)：\(value.value.short) \(unit) · " + (value.source == "agent_estimate" ? "估算" : value.source == "label" ? "包装标签" : "手动填写")).font(.caption)
            if let basis = value.basis, !basis.isEmpty { Text(basis).font(.caption).foregroundStyle(.secondary) }
        }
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
            VStack(alignment: .leading, spacing: 16) {
                Text("两端都修改了这条资料").font(.title2.bold())
                Text("查看内容后选择保留哪个版本。系统会记录这次处理。").font(.subheadline).foregroundStyle(.secondary)
                SectionTitle(title: "本机内容")
                SnapshotView(record: RecordEnvelope(id: record.id, kind: record.kind, data: record.value, version: record.serverVersion, archived: record.archived, createdAt: record.createdAt, updatedAt: record.updatedAt)).bojiCard()
                SectionTitle(title: "在线内容")
                if let remote { SnapshotView(record: remote).bojiCard() }
                Button("保留本机内容") { resolve(true) }.buttonStyle(.borderedProminent)
                Button("使用在线内容") { resolve(false) }.buttonStyle(.bordered)
                ErrorNotice(message: error)
            }.padding(20)
        }.pageCanvas().navigationTitle("处理修改冲突").navigationBarTitleDisplayMode(.inline)
    }
    func resolve(_ local: Bool) { do { try store.resolveConflict(record, keepLocal: local); dismiss() } catch { self.error = error.localizedDescription } }
}
