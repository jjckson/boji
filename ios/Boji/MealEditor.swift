import SwiftUI
import PhotosUI
import UIKit
import CryptoKit

struct MealEditor: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(AppStore.self) var store
    @Environment(\.dismiss) var dismiss
    @State var meal: Meal
    @State var recordID: String?
    @State var original: Data?
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var showCamera = false
    @State private var loadingPhotos = false
    @State private var didOpenCapture = false
    private var startWithCamera: Bool
    @State private var showDetails = false
    @State private var error: String?
    @State private var showSaveError = false
    init(record: LocalRecord? = nil, startWithCamera: Bool = false) {
        self.startWithCamera = startWithCamera
        _meal = State(initialValue: record?.decoded(Meal.self) ?? Meal(status: "eaten", foods: [Food()]))
        _recordID = State(initialValue: record?.id); _original = State(initialValue: record?.payload)
    }
    private var recentMeals: [Meal] {
        var seen: Set<String> = []
        var result: [Meal] = []
        for record in store.visible("meal") {
            guard let item = record.decoded(Meal.self) else { continue }
            let key = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty, !item.foods.isEmpty, seen.insert(key).inserted else { continue }
            result.append(item)
            if result.count >= 6 { break }
        }
        return result
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if recordID == nil && !recentMeals.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("最近常吃 · 一键复用")
                            .font(BojiType.caption.weight(.semibold))
                            .foregroundStyle(BojiStyle.graphite)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(Array(recentMeals.enumerated()), id: \.offset) { _, sample in
                                    Button {
                                        meal.title = sample.title
                                        meal.foods = sample.foods.map { food in
                                            var copy = food
                                            copy.id = newID()
                                            return copy
                                        }
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    } label: {
                                        HStack(spacing: 6) {
                                            Text(sample.title).font(.caption.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                                            if let kcal = sample.totalCalories {
                                                Text("\(kcal.short) kcal").font(.numeral(13, weight: .semibold)).foregroundStyle(BojiStyle.graphite)
                                            }
                                        }
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: 36)
                                        .background(BojiStyle.card, in: Capsule())
                                        .overlay { Capsule().stroke(BojiStyle.line, lineWidth: 1) }
                                    }
                                    .buttonStyle(BojiPressStyle())
                                }
                            }
                        }
                    }
                }

                BojiSectionCard(title: "餐食名称") {
                    VStack(alignment: .leading, spacing: 10) {
                        TextField("这一餐的名称，如 练后高蛋白晚餐", text: $meal.title)
                            .font(.title3.bold())
                            .bojiInputField()
                            .accessibilityIdentifier("mealTitle")
                        if let calories = meal.totalCalories {
                            HStack {
                                Text("合计 \(calories.short) kcal").font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                                Spacer()
                                if meal.hasEstimate { LabelPill(text: "含估算", color: BojiStyle.warn) }
                            }
                        }
                    }
                }

                ForEach($meal.foods) { $food in
                    BojiSectionCard {
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                TextField("食物名称", text: $food.name)
                                    .font(.headline)
                                    .bojiInputField()
                                    .accessibilityIdentifier("foodName")
                                Menu {
                                    Button("移除这项食物", role: .destructive) { meal.foods.removeAll { $0.id == food.id } }
                                } label: { Image(systemName: "ellipsis").foregroundStyle(BojiStyle.graphite).frame(width: 40, height: 40) }
                                    .accessibilityLabel("食物选项")
                            }
                            TextField("份量，例如一碗、150 g", text: $food.quantity)
                                .bojiInputField()
                                .accessibilityIdentifier("foodQuantity")
                            if let calories = food.caloriesKcal {
                                Text("\(calories.value.short) kcal" + (calories.source == "agent_estimate" ? " · 估算" : ""))
                                    .font(.caption).foregroundStyle(BojiStyle.graphite)
                            }
                        }
                    }
                }

                Button { meal.foods.append(Food()) } label: {
                    Label("添加食物", systemImage: "plus")
                }
                .buttonStyle(BojiSecondaryButtonStyle())
                .accessibilityIdentifier("addFood")

                BojiSectionCard {
                    Button { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.18)) { showDetails.toggle() } } label: {
                        HStack {
                            Label("补充信息（时间、营养与照片）", systemImage: "slider.horizontal.3")
                                .font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                            Spacer()
                            Image(systemName: showDetails ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(BojiStyle.graphite)
                        }.frame(minHeight: 36).contentShape(Rectangle())
                    }.buttonStyle(.plain).accessibilityIdentifier("mealDetailsToggle")
                }

                if showDetails {
                    BojiSectionCard(title: "时间与状态") {
                        VStack(alignment: .leading, spacing: 12) {
                            DatePicker("时间", selection: Binding(get: { dateFromISO(meal.occurredAt) }, set: { meal.occurredAt = isoDate($0) }))
                            Picker("状态", selection: $meal.status) {
                                Text("备选").tag("candidate"); Text("计划吃").tag("planned"); Text("已吃").tag("eaten")
                            }.pickerStyle(.segmented).accessibilityIdentifier("mealStatus")
                        }
                    }
                    ForEach($meal.foods) { $food in
                        BojiSectionCard(title: food.name.isEmpty ? "营养（选填）" : food.name + " · 营养", footer: "未知数值可以留空。估算保留来源和依据，之后仍可修正。") {
                            VStack(spacing: 8) {
                                NutritionField(title: "热量", unit: "kcal", nutrition: $food.caloriesKcal)
                                Divider()
                                NutritionField(title: "蛋白质", unit: "g", nutrition: $food.proteinG)
                                Divider()
                                NutritionField(title: "碳水", unit: "g", nutrition: $food.carbsG)
                                Divider()
                                NutritionField(title: "脂肪", unit: "g", nutrition: $food.fatG)
                            }
                        }
                    }
                    BojiSectionCard(title: "照片（选填）") {
                        VStack(alignment: .leading, spacing: 12) {
                            if !meal.attachmentIDs.isEmpty {
                                ScrollView(.horizontal, showsIndicators: false) {
                                    HStack(spacing: 12) {
                                        ForEach(meal.attachmentIDs, id: \.self) { id in
                                            VStack {
                                                AttachmentThumbnail(id: id).frame(width: 100, height: 100).clipShape(RoundedRectangle(cornerRadius: 12))
                                                Button("移除") { meal.attachmentIDs.removeAll { $0 == id } }.font(.caption).foregroundStyle(BojiStyle.danger)
                                            }
                                        }
                                    }
                                }
                            }
                            HStack(spacing: 16) {
                                PhotosPicker(selection: $pickerItems, maxSelectionCount: max(1, 20 - meal.attachmentIDs.count), matching: .images) {
                                    Label("选择照片", systemImage: "photo.on.rectangle")
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(BojiStyle.ink)
                                }.disabled(loadingPhotos || meal.attachmentIDs.count >= 20)
                                if UIImagePickerController.isSourceTypeAvailable(.camera) {
                                    Button { showCamera = true } label: {
                                        Label("拍照", systemImage: "camera")
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(BojiStyle.ink)
                                    }.disabled(meal.attachmentIDs.count >= 20)
                                }
                            }
                            if loadingPhotos { ProgressView("正在保存照片") }
                        }
                    }
                    BojiSectionCard(title: "备注（选填）") {
                        TextField("口味、饱腹感或其他感受", text: $meal.notes, axis: .vertical)
                            .lineLimit(3...8)
                            .bojiInputField()
                    }
                    if recordID != nil {
                        BojiSectionCard(title: "记录选项") {
                            VStack(alignment: .leading, spacing: 12) {
                                NavigationLink("查看修改历史") { HistoryView(recordID: recordID) }
                                    .font(.subheadline.weight(.medium)).foregroundStyle(BojiStyle.ink)
                                Divider()
                                Button("归档饮食记录", role: .destructive) {
                                    do { if let id = recordID, let record = store.record(id) { try store.archive(record); dismiss() } }
                                    catch { self.error = error.localizedDescription }
                                }.font(.subheadline.weight(.medium))
                            }
                        }
                    }
                }
                ErrorNotice(message: error)
            }
            .padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .pageCanvas().navigationTitle("饮食记录").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) {
                Button("保存") {
                    do { try persist(); dismiss() }
                    catch { self.error = error.localizedDescription; showSaveError = true }
                }.bold().disabled(loadingPhotos).accessibilityIdentifier("saveMeal")
            } }
            .alert("无法保存", isPresented: $showSaveError) {
                Button("知道了", role: .cancel) { }
            } message: { Text(error ?? "请检查这一餐的资料。") }
            .onAppear {
                guard startWithCamera, !didOpenCapture else { return }
                didOpenCapture = true; showDetails = true
                if UIImagePickerController.isSourceTypeAvailable(.camera) { showCamera = true }
                else { error = "当前设备不支持拍照，请在补充信息中选择照片。" }
            }
            .onChange(of: pickerItems) { _, items in Task { await loadPhotos(items) } }
            .sheet(isPresented: $showCamera) {
                CameraCapture { image in
                    if let data = jpegForWorkspace(image) {
                        do { meal.attachmentIDs.append(try store.addPhoto(data)) } catch { self.error = error.localizedDescription }
                    }
                }.ignoresSafeArea()
            }
    }
    @discardableResult func persist() throws -> String {
        guard !meal.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw APIError(message: "请填写这一餐的名称。") }
        // Normalize a copy so a failed save leaves the form and its inputs intact.
        var savedMeal = meal
        savedMeal.foods.removeAll { $0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && $0.quantity.isEmpty && $0.caloriesKcal == nil && $0.proteinG == nil && $0.carbsG == nil && $0.fatG == nil }
        guard !savedMeal.foods.isEmpty || !savedMeal.attachmentIDs.isEmpty || !savedMeal.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw APIError(message: "先填写食物、添加照片或写备注，再保存这一餐。")
        }
        guard savedMeal.foods.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) else { throw APIError(message: "请给填写了份量或营养的食物补上名称。") }
        guard savedMeal.foods.allSatisfy({ food in [food.caloriesKcal, food.proteinG, food.carbsG, food.fatG].compactMap { $0 }.allSatisfy { $0.value >= 0 && $0.value <= 100000 && $0.value.isFinite } }) else {
            throw APIError(message: "营养数值应为有效的非负数。")
        }
        try store.ensureUnchanged(id: recordID, original: original)
        let id = try store.save(savedMeal, id: recordID)
        meal = savedMeal
        recordID = id; original = store.record(id)?.payload; error = nil
        return id
    }
    func loadPhotos(_ items: [PhotosPickerItem]) async {
        guard !items.isEmpty else { return }
        loadingPhotos = true; defer { loadingPhotos = false; pickerItems = [] }
        for item in items {
            do {
                guard let data = try await item.loadTransferable(type: Data.self), let image = UIImage(data: data), let jpeg = jpegForWorkspace(image) else {
                    throw APIError(message: "这张照片暂时无法读取，请重新选择。")
                }
                meal.attachmentIDs.append(try store.addPhoto(jpeg))
            } catch { self.error = error.localizedDescription }
        }
    }
}
struct NutritionField: View {
    var title: String, unit: String
    @Binding var nutrition: NutritionValue?
    @State private var expanded = false
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(title)
                if let nutrition {
                    LabelPill(text: sourceName(nutrition.source), color: nutrition.source == "agent_estimate" ? BojiStyle.warn : BojiStyle.ink)
                        .onTapGesture { expanded.toggle() }
                }
                Spacer()
                TextField("未知", text: Binding(get: { nutrition?.value.short ?? "" }, set: {
                    if $0.isEmpty { nutrition = nil }
                    else if let number = Double($0.replacingOccurrences(of: ",", with: ".")) { nutrition = NutritionValue(value: number, source: "user") }
                })).keyboardType(.decimalPad).multilineTextAlignment(.trailing).frame(width: 70).accessibilityIdentifier("nutrition" + title)
                Text(unit).font(.caption).foregroundStyle(.secondary)
                if nutrition != nil {
                    Button { expanded.toggle() } label: { Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption) }
                        .buttonStyle(.borderless).accessibilityLabel(title + "的来源")
                }
            }
            if expanded, nutrition != nil {
                Picker("来源", selection: Binding(get: { nutrition?.source ?? "user" }, set: { nutrition?.source = $0 })) {
                    Text("手动填写").tag("user"); Text("包装标签").tag("label"); Text("估算").tag("agent_estimate")
                }.pickerStyle(.segmented)
                TextField("依据 / 份量假设", text: Binding(get: { nutrition?.basis ?? "" }, set: { nutrition?.basis = $0 }), axis: .vertical)
                    .font(.caption).lineLimit(2...4)
            } else if let basis = nutrition?.basis, !basis.isEmpty {
                Text(basis).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
        }.padding(.vertical, 3)
    }
    func sourceName(_ source: String) -> String { ["user": "手动", "label": "标签", "agent_estimate": "估算"][source] ?? source }
}
struct AttachmentThumbnail: View {
    @Environment(AppStore.self) var store
    var id: String
    @State private var data: Data?
    var body: some View {
        Group {
            if let data, let image = UIImage(data: data) { Image(uiImage: image).resizable().scaledToFill() }
            else { ZStack { BojiStyle.canvas; Image(systemName: "photo").foregroundStyle(BojiStyle.muted) } }
        }.clipped().task(id: id) { data = await store.photo(id) }
    }
}
func jpegForWorkspace(_ image: UIImage) -> Data? {
    let ratio = min(1, 2048 / max(image.size.width, image.size.height))
    let size = CGSize(width: max(1, image.size.width * ratio), height: max(1, image.size.height * ratio))
    let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
    return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }.jpegData(compressionQuality: 0.84)
}
struct CameraCapture: UIViewControllerRepresentable {
    @Environment(\.dismiss) var dismiss
    var onCapture: (UIImage) -> Void
    func makeCoordinator() -> Coordinator { Coordinator(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController(); picker.sourceType = .camera; picker.delegate = context.coordinator
        return picker
    }
    func updateUIViewController(_ uiViewController: UIImagePickerController, context: Context) {}
    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let parent: CameraCapture
        init(_ parent: CameraCapture) { self.parent = parent }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let image = info[.originalImage] as? UIImage { parent.onCapture(image) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}

struct NutritionPlanList: View {
    @Environment(AppStore.self) private var store
    private var plans: [LocalRecord] { store.records.filter { !$0.archived && $0.decoded(Page.self)?.category == "nutrition_plan" } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                PageHeading(eyebrow: "每天执行", title: "饮食计划", subtitle: "先安排餐食，吃完再确认。")
                NavigationLink { NutritionPlanEditor() } label: { Label("新建饮食计划", systemImage: "plus") }
                    .buttonStyle(BojiPrimaryButtonStyle()).accessibilityIdentifier("newNutritionPlan")
                ForEach(plans) { record in
                    NavigationLink { NutritionPlanDetail(recordID: record.id) } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(record.title).font(.headline)
                            Text(record.decoded(Page.self)?.nutritionPlan.map { "\($0.meals.count) 餐 · 可安排到今天" } ?? "文字计划 · 可编辑或补充餐食")
                                .font(.caption).foregroundStyle(BojiStyle.graphite)
                        }.frame(maxWidth: .infinity, alignment: .leading).bojiCard()
                    }.buttonStyle(.plain).accessibilityIdentifier("nutritionPlan_" + record.id)
                }
                if plans.isEmpty { Text("也可以让你的 Agent 保存一份饮食计划。").foregroundStyle(BojiStyle.graphite) }
            }.padding(20)
        }.pageCanvas().navigationTitle("饮食计划").navigationBarTitleDisplayMode(.inline)
    }
}
struct NutritionPlanEditor: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var page: Page
    @State private var recordID: String?
    @State private var original: Data?
    @State private var error: String?
    @State private var message: String?
    init(record: LocalRecord? = nil) {
        _page = State(initialValue: record?.decoded(Page.self) ?? Page(title: "我的饮食计划", category: "nutrition_plan", nutritionPlan: NutritionPlan(meals: [NutritionPlanMeal(title: "早餐")])))
        _recordID = State(initialValue: record?.id); _original = State(initialValue: record?.payload)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiSectionCard(title: "计划信息") {
                    VStack(spacing: 10) {
                        TextField("计划名称", text: $page.title)
                            .bojiInputField()
                            .accessibilityIdentifier("nutritionPlanTitle")
                        TextField("说明与注意事项", text: $page.body, axis: .vertical)
                            .lineLimit(3...8)
                            .bojiInputField()
                    }
                }
                if page.nutritionPlan != nil {
                    ForEach(Array(page.nutritionPlan!.meals.indices), id: \.self) { i in
                        BojiSectionCard(title: "第 \(i + 1) 餐") {
                            VStack(alignment: .leading, spacing: 12) {
                                TextField("餐次名称", text: planBinding.meals[i].title)
                                    .font(.headline)
                                    .bojiInputField()
                                ForEach(Array(page.nutritionPlan!.meals[i].foods.indices), id: \.self) { j in
                                    VStack(alignment: .leading, spacing: 8) {
                                        TextField("食物名称", text: planBinding.meals[i].foods[j].name)
                                            .bojiInputField()
                                            .accessibilityIdentifier("planFood_\(i)_\(j)")
                                        TextField("份量，如 1 碗 / 150g", text: planBinding.meals[i].foods[j].quantity)
                                            .bojiInputField()
                                        DisclosureGroup("营养（选填）") {
                                            VStack(spacing: 6) {
                                                NutritionField(title: "热量", unit: "kcal", nutrition: planBinding.meals[i].foods[j].caloriesKcal)
                                                NutritionField(title: "蛋白质", unit: "g", nutrition: planBinding.meals[i].foods[j].proteinG)
                                                NutritionField(title: "碳水", unit: "g", nutrition: planBinding.meals[i].foods[j].carbsG)
                                                NutritionField(title: "脂肪", unit: "g", nutrition: planBinding.meals[i].foods[j].fatG)
                                            }.padding(.top, 6)
                                        }.font(.subheadline)
                                        Button("移除食物", role: .destructive) { page.nutritionPlan!.meals[i].foods.remove(at: j) }
                                            .font(.caption.weight(.medium))
                                    }
                                    .padding(10)
                                    .background(BojiStyle.paper, in: RoundedRectangle(cornerRadius: 12))
                                }
                                HStack {
                                    Button("添加食物") { page.nutritionPlan!.meals[i].foods.append(Food()) }
                                        .font(.subheadline.weight(.semibold))
                                        .foregroundStyle(BojiStyle.ink)
                                        .disabled(page.nutritionPlan!.meals[i].foods.count >= 100)
                                    Spacer()
                                    Button("删除这一餐", role: .destructive) { page.nutritionPlan!.meals.remove(at: i) }
                                        .font(.caption.weight(.medium))
                                }
                                TextField("这一餐的备注", text: planBinding.meals[i].notes, axis: .vertical)
                                    .bojiInputField()
                            }
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    Button {
                        if page.nutritionPlan == nil { page.nutritionPlan = NutritionPlan() }
                        page.nutritionPlan!.meals.append(NutritionPlanMeal())
                    } label: { Label("添加一餐", systemImage: "plus") }
                        .buttonStyle(BojiSecondaryButtonStyle())
                        .disabled((page.nutritionPlan?.meals.count ?? 0) >= 12)
                    Button {
                        do {
                            let id = try save(); let count = try store.scheduleNutritionPlan(page, id: id)
                            message = count == 0 ? "今天已安排过，原记录保持不变。" : "已安排 \(count) 餐，吃完后在饮食页确认。"
                        } catch { self.error = error.localizedDescription }
                    } label: { Text("保存并安排到今天") }
                        .buttonStyle(BojiPrimaryButtonStyle(tone: .signal))
                        .disabled(page.nutritionPlan?.meals.isEmpty != false)
                        .accessibilityIdentifier("scheduleNutritionPlan")
                    Text("安排的餐食不会计入已吃摄入。重复安排不覆盖当天记录；修改计划只影响之后的安排。")
                        .font(.caption).foregroundStyle(BojiStyle.graphite)
                }
                if let message { Text(message).font(.subheadline).foregroundStyle(BojiStyle.ink).accessibilityIdentifier("nutritionPlanResult") }
                ErrorNotice(message: error)
            }
            .padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .pageCanvas().navigationTitle("编辑饮食计划").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("保存") { do { _ = try save(); dismiss() } catch { self.error = error.localizedDescription } }.accessibilityIdentifier("saveNutritionPlan") } }
    }
    private var planBinding: Binding<NutritionPlan> { Binding(get: { page.nutritionPlan ?? NutritionPlan() }, set: { page.nutritionPlan = $0 }) }
    private func save() throws -> String {
        guard !page.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw APIError(message: "请填写计划名称。") }
        guard page.title.count <= 300, page.body.count <= 40000 else { throw APIError(message: "计划名称或说明过长，请缩短后保存。") }
        if let plan = page.nutritionPlan {
            guard plan.meals.count <= 12, plan.meals.allSatisfy({ $0.title.count <= 300 && $0.notes.count <= 40000 && $0.foods.count <= 100 && $0.foods.allSatisfy { $0.name.count <= 300 && $0.quantity.count <= 500 && [$0.caloriesKcal, $0.proteinG, $0.carbsG, $0.fatG].compactMap { $0?.basis }.allSatisfy { $0.count <= 2000 } } }) else { throw APIError(message: "餐食内容过长，请缩短后保存。") }
            guard !plan.meals.isEmpty, plan.meals.allSatisfy({ !$0.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.foods.isEmpty && $0.foods.allSatisfy { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }) else { throw APIError(message: "请补上每餐和食物的名称。") }
            let values = plan.meals.flatMap(\.foods).flatMap { [$0.caloriesKcal, $0.proteinG, $0.carbsG, $0.fatG].compactMap { $0?.value } }
            guard values.allSatisfy({ $0.isFinite && $0 >= 0 && $0 <= 100000 }) else { throw APIError(message: "请检查营养数值。") }
        }
        try store.ensureUnchanged(id: recordID, original: original)
        let id = try store.save(page, id: recordID); recordID = id; original = store.record(id)?.payload; error = nil
        return id
    }
}
extension AppStore {
    func scheduleNutritionPlan(_ page: Page, id: String) throws -> Int {
        let date = Date(), calendar = Calendar.current
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        let day = "\(parts.year!)-\(parts.month!)-\(parts.day!)"
        var count = 0
        for item in page.nutritionPlan?.meals ?? [] {
            let key = id + "|" + day + "|" + item.id
            let mealID = "diet-" + SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
            // Include archived records: repeated scheduling must not resurrect a removed meal.
            if record(mealID) != nil { continue }
            var foods = item.foods
            for i in foods.indices { foods[i].id = newID() }
            _ = try save(Meal(title: item.title, occurredAt: isoDate(date), status: "planned", notes: item.notes, foods: foods), id: mealID)
            count += 1
        }
        return count
    }
}


struct NutritionPlanDetail: View {
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var recordID: String
    @State private var expanded: Set<String> = []
    @State private var message: String?
    @State private var error: String?
    private var record: LocalRecord? { store.record(recordID) }
    private var page: Page? { record?.decoded(Page.self) }
    var body: some View {
        ScrollView {
            if let page {
                VStack(alignment: .leading, spacing: 18) {
                    Text(page.title).font(.title2.weight(.semibold))
                    if let plan = page.nutritionPlan, !plan.meals.isEmpty {
                        summary(plan)
                        if let targets = store.profile.nutritionTargets {
                            VStack(alignment: .leading, spacing: 12) {
                                DisclosureGroup("每日营养目标") {
                                    VStack(alignment: .leading, spacing: 8) {
                                        if let n = targets.caloriesKcal { Text("热量 · " + n.short + " kcal") }
                                        if let n = targets.proteinG { Text("蛋白质 · " + n.short + " g") }
                                        if let n = targets.carbsG { Text("碳水 · " + n.short + " g") }
                                        if let n = targets.fatG { Text("脂肪 · " + n.short + " g") }
                                        if let basis = targets.basis, !basis.isEmpty { Text(basis).font(.footnote).foregroundStyle(BojiStyle.graphite) }
                                    }.padding(.top, 8)
                                }
                                Text("每日目标与本计划的餐食合计分别展示，安排计划不会改写目标。").font(.footnote).foregroundStyle(BojiStyle.graphite)
                            }.bojiCard()
                        }
                        HStack { Text("餐次安排").font(.headline); Spacer(); Text("\(plan.meals.count) 餐").foregroundStyle(BojiStyle.graphite) }
                        ForEach(plan.meals) { meal in mealCard(meal) }
                    } else {
                        EmptyCard(icon: "fork.knife", title: "文字饮食计划", detail: "这份计划暂未包含可安排的餐食，可以先阅读说明，或编辑补充餐次。")
                    }
                    if !page.body.isEmpty {
                        DisclosureGroup("计划说明与制定依据") { Text(page.body).font(.body).textSelection(.enabled).padding(.top, 8) }.bojiCard()
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        NavigationLink { ProfileEditor() } label: { HStack { Text("目标与饮食偏好"); Spacer(); Image(systemName: "chevron.right").font(.caption) } }
                        Text("制定计划时可参考你的目标、饮食喜好与训练安排。").font(.footnote).foregroundStyle(BojiStyle.graphite)
                    }.bojiCard()
                    NavigationLink { HistoryView(recordID: recordID) } label: { Label("修改历史与撤销", systemImage: "clock.arrow.circlepath") }.font(.subheadline)
                    if let message { Label(message, systemImage: "checkmark.circle").font(.subheadline).accessibilityIdentifier("nutritionPlanResult") }
                    ErrorNotice(message: error)
                }.padding(20)
            } else { ContentUnavailableView("计划不可用", systemImage: "archivebox") }
        }.pageCanvas().navigationTitle("饮食计划").navigationBarTitleDisplayMode(.inline)
            .toolbar(.hidden, for: .tabBar)
            .toolbar {
                if let record { ToolbarItem(placement: .topBarTrailing) { NavigationLink("编辑") { NutritionPlanEditor(record: record) }.accessibilityIdentifier("editNutritionPlan") } }
            }
            .safeAreaInset(edge: .bottom) {
                if let page, page.nutritionPlan?.meals.isEmpty == false {
                    VStack(spacing: 8) {
                        Button {
                            do { let count = try store.scheduleNutritionPlan(page, id: recordID); message = count == 0 ? "今天已安排过，原记录保持不变。" : "已安排 \(count) 餐，吃完后在饮食页确认。"; error = nil }
                            catch { self.error = error.localizedDescription }
                        } label: { Text("安排到今天").frame(maxWidth: .infinity) }
                            .buttonStyle(BojiPrimaryButtonStyle(tone: .signal)).accessibilityIdentifier("scheduleNutritionPlan")
                        Text("加入待吃餐食，吃完后再计入摄入。").font(.footnote).foregroundStyle(BojiStyle.graphite)
                    }.padding(.horizontal, 20).padding(.vertical, 12).background(BojiStyle.paper)
                }
            }
    }
    private func summary(_ plan: NutritionPlan) -> some View {
        let meals = plan.meals.map { Meal(title: $0.title, status: "eaten", foods: $0.foods) }
        let total = DailyNutrition(meals: meals)
        return VStack(alignment: .leading, spacing: 16) {
            Text("每日计划").font(.headline)
            HStack(alignment: .firstTextBaseline) { Text(total.calories.text + (total.calories.partial && total.calories.value != nil ? "+" : "")).font(.numeral(30)).accessibilityIdentifier("planCalories"); Text("kcal").foregroundStyle(BojiStyle.graphite) }
            HStack {
                nutrient("蛋白质", total.protein.text + (total.protein.partial && total.protein.value != nil ? "+" : "")); Spacer(); nutrient("碳水", total.carbs.text + (total.carbs.partial && total.carbs.value != nil ? "+" : "")); Spacer(); nutrient("脂肪", total.fat.text + (total.fat.partial && total.fat.value != nil ? "+" : ""))
            }
            Text((total.calories.partial || total.protein.partial || total.carbs.partial || total.fat.partial ? "计划合计 · 部分数值未填，+ 表示仅为已知部分" : "计划合计") + (meals.contains(where: \.hasEstimate) ? " · 含估算" : ""))
                .font(.footnote).foregroundStyle(BojiStyle.graphite)
        }.bojiCard()
    }
    private func nutrient(_ name: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) { Text(value + " g").font(.headline.monospacedDigit()); Text(name).font(.caption).foregroundStyle(BojiStyle.graphite) }
    }
    private func mealCard(_ meal: NutritionPlanMeal) -> some View {
        let open = expanded.contains(meal.id)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.22)) {
                    if open { expanded.remove(meal.id) } else { expanded.insert(meal.id) }
                }
            } label: {
                HStack {
                    Label(meal.title, systemImage: "fork.knife").font(.headline)
                    Spacer()
                    Text(Meal(foods: meal.foods).totalCalories.map { $0.short + " kcal" } ?? "热量未知").font(.subheadline)
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption)
                }.frame(minHeight: 36).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("planMeal_" + meal.id).accessibilityValue(open ? "展开" : "收起")
            if open {
                ForEach(meal.foods) { food in
                    Divider()
                    HStack(alignment: .firstTextBaseline) { Text(food.name.isEmpty ? "未命名食物" : food.name); Spacer(); Text(food.quantity.isEmpty ? "份量未填" : food.quantity).foregroundStyle(BojiStyle.graphite) }
                    if let value = food.caloriesKcal { Text(value.value.short + " kcal" + (value.source == "agent_estimate" ? " · 估算" : "")).font(.caption).foregroundStyle(BojiStyle.graphite) }
                    if let basis = food.caloriesKcal?.basis, !basis.isEmpty { Text(basis).font(.caption).foregroundStyle(BojiStyle.graphite) }
                }
                if !meal.notes.isEmpty { Text(meal.notes).font(.subheadline).foregroundStyle(BojiStyle.graphite) }
            } else { Text(meal.foods.map { $0.name }.filter { !$0.isEmpty }.joined(separator: "、")).font(.subheadline).foregroundStyle(BojiStyle.graphite).lineLimit(2) }
        }.bojiCard().clipped().accessibilityElement(children: .contain)
    }
}
