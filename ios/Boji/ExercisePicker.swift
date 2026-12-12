import SwiftUI
import PhotosUI
import Vision
import UIKit

struct ExercisePicker: View {
    @Environment(\.dismiss) private var dismiss
    var dismissOnSelect = true
    var searchAtTop = false
    var onSelect: (Exercise) -> Void
    @State private var back = false
    @State private var query = ""
    @State private var selectedPart: BodyPart?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                if query.isEmpty {
                    Text("今天想练哪里？").font(.title2.bold())
                    Text("点身体部位或直接搜索动作。")
                        .font(.subheadline).foregroundStyle(BojiStyle.muted)
                    Picker("身体方向", selection: $back) { Text("正面").tag(false); Text("背面").tag(true) }
                        .pickerStyle(.segmented).accessibilityIdentifier("bodyDirection")
                    HStack(spacing: 28) {
                        BodyMap(back: back) { selectedPart = $0 }.frame(maxWidth: .infinity)
                        VStack(spacing: 12) {
                            ForEach(BodyPart.allCases.filter { $0 != .cardio && (back ? $0 != .chest && $0 != .core : $0 != .back && $0 != .glutes) }) { part in
                                Button { selectedPart = part } label: {
                                    HStack { Text(part.title); Spacer(); Image(systemName: "chevron.right").font(.caption) }
                                        .font(.subheadline.weight(.medium)).padding(12)
                                        .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: BojiStyle.radiusControl))
                                }.accessibilityIdentifier("bodyPart_" + part.rawValue)
                            }
                        }.frame(width: 112)
                    }.padding(.vertical, 6)
                    Button { selectedPart = .cardio } label: {
                        Label("有氧 · 跑步机 / 单车 / 划船", systemImage: "figure.run")
                            .font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity).padding(15)
                            .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: BojiStyle.radiusControl))
                    }.accessibilityIdentifier("bodyPart_cardio")
                    NavigationLink {
                        EquipmentPhotoPicker(onSelect: choose, startWithCamera: true)
                    } label: {
                        Label("拍铭牌找动作", systemImage: "camera")
                            .font(.headline).frame(maxWidth: .infinity).padding(17)
                            .foregroundStyle(BojiStyle.chalk).background(BojiStyle.green, in: RoundedRectangle(cornerRadius: 16))
                    }.accessibilityIdentifier("photographEquipment")
                    NavigationLink("查看全部动作") { ExerciseList(onSelect: choose) }
                    NavigationLink("找不到动作？手动添加") { CustomExerciseEditor(onSelect: choose) }
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    ExerciseChoices(entries: ExerciseCatalog.search(query), onSelect: choose)
                    if ExerciseCatalog.search(query).isEmpty { Text("没有匹配的动作，可以拍器械或手动添加。").foregroundStyle(.secondary) }
                    NavigationLink("手动添加动作") { CustomExerciseEditor(onSelect: choose) }
                }
            }.padding(20)
        }.pageCanvas().navigationTitle("选择动作").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: searchAtTop || !dismissOnSelect ? .navigationBarDrawer(displayMode: .always) : .automatic, prompt: "搜索动作或器械")
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .navigationDestination(item: $selectedPart) { part in ExerciseList(part: part, onSelect: choose) }
    }
    func choose(_ exercise: Exercise) { onSelect(exercise); if dismissOnSelect { dismiss() } }
}
struct ExerciseList: View {
    var part: BodyPart? = nil
    var onSelect: (Exercise) -> Void
    @State private var query = ""
    @State private var equipment = "全部"
    private var entries: [CatalogExercise] { ExerciseCatalog.search(query, part: part).filter { equipment == "全部" || $0.equipment == equipment } }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 15) {
                Text("选一个动作，组数和器械会自动填好。").font(.subheadline).foregroundStyle(.secondary)
                Picker("器械", selection: $equipment) {
                    Text("全部器械").tag("全部")
                    ForEach(Array(Set(ExerciseCatalog.search("", part: part).map(\.equipment))).sorted(), id: \.self) { Text($0).tag($0) }
                }
                ExerciseChoices(entries: entries, onSelect: onSelect)
            }.padding(20)
        }.pageCanvas().navigationTitle(part?.title ?? "全部动作").navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "动作 / 器械名称")
    }
}
struct ExerciseChoices: View {
    var entries: [CatalogExercise]
    var onSelect: (Exercise) -> Void
    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 145), spacing: 12)], spacing: 12) { ForEach(entries) { entry in
            Button { onSelect(entry.exercise) } label: {
                VStack(alignment: .leading, spacing: 9) {
                    ExerciseVisual(catalogID: entry.id, name: entry.name).frame(height: 112)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(entry.name).font(.headline)
                        Text(entry.equipment).font(.caption).foregroundStyle(BojiStyle.muted)
                    }
                    Label("选择动作", systemImage: "plus.circle").font(.caption.weight(.medium))
                }.foregroundStyle(BojiStyle.green).frame(maxWidth: .infinity, alignment: .leading).padding(12).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: BojiStyle.radiusCard)).overlay { RoundedRectangle(cornerRadius: BojiStyle.radiusCard).stroke(BojiStyle.line, lineWidth: 1) }
            }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("exercise_" + entry.id)
        } }
    }
}
struct CustomExerciseEditor: View {
    var onSelect: (Exercise) -> Void
    @State private var name = ""
    @State private var equipment = ""
    @State private var kind = "strength"
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiSectionCard(title: "自定义动作") {
                    VStack(spacing: 12) {
                        TextField("动作名称", text: $name)
                            .bojiInputField()
                            .accessibilityIdentifier("customExerciseName")
                        TextField("使用的器械（选填）", text: $equipment)
                            .bojiInputField()
                        Picker("类型", selection: $kind) {
                            Text("力量").tag("strength")
                            Text("有氧").tag("cardio")
                        }
                        .pickerStyle(.segmented)
                    }
                }
                Button("使用这个动作") {
                    onSelect(Exercise(name: name.trimmingCharacters(in: .whitespacesAndNewlines), kind: kind,
                                      sets: (0..<(kind == "strength" ? 3 : 1)).map { _ in TrainingSet() }, equipment: equipment))
                }
                .buttonStyle(BojiPrimaryButtonStyle())
                .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            .padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .pageCanvas()
        .navigationTitle("添加动作")
        .navigationBarTitleDisplayMode(.inline)
    }
}
struct EquipmentPhotoPicker: View {
    @Environment(AppStore.self) private var store
    var onSelect: (Exercise) -> Void
    var startWithCamera = false
    @State private var showCamera = false
    @State private var pickerItem: PhotosPickerItem?
    @State private var photo: Data?
    @State private var visibleText = ""
    @State private var query = ""
    @State private var localMatches: [CatalogExercise] = []
    @State private var busy = false
    @State private var error: String?
    @State private var openedCamera = false
    var matches: [CatalogExercise] {
        query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? localMatches : ExerciseCatalog.search(query)
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("拍清器械的铭牌").font(.title2.bold())
                Text("手机读取照片里的名称，再从内置动作中匹配。也可以直接输入名称。")
                    .font(.subheadline).foregroundStyle(.secondary)
                if let photo, let image = UIImage(data: photo) {
                    Image(uiImage: image).resizable().scaledToFit().frame(maxHeight: 250)
                        .clipShape(RoundedRectangle(cornerRadius: 18))
                }
                HStack(spacing: 20) {
                    if UIImagePickerController.isSourceTypeAvailable(.camera) {
                        Button { showCamera = true } label: { Label(photo == nil ? "拍照" : "重拍", systemImage: "camera") }
                    }
                    PhotosPicker(selection: $pickerItem, matching: .images) { Label("从相册选择", systemImage: "photo") }
                }.disabled(busy)
                TextField("器械或动作名称", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().textFieldStyle(.roundedBorder)
                    .accessibilityIdentifier("equipmentNameQuery")
                if busy { ProgressView("正在读取器械名称") }
                if !matches.isEmpty {
                    SectionTitle(title: "选择匹配的动作")
                    ForEach(matches) { entry in
                        Button { onSelect(entry.exercise) } label: {
                            HStack(spacing: 12) {
                                ExerciseVisual(catalogID: entry.id, name: entry.name).frame(width: 82, height: 76)
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(entry.name).font(.headline)
                                    Text(entry.equipment).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "plus.circle")
                            }.foregroundStyle(BojiStyle.green).frame(maxWidth: .infinity, alignment: .leading).bojiCard()
                        }.buttonStyle(BojiPressStyle()).accessibilityIdentifier("equipmentMatch_" + entry.id)
                    }
                } else if !busy && (photo != nil || !query.isEmpty) {
                    Text("没有匹配到动作。可以修改名称，或从动作库手动选择。")
                        .font(.subheadline).foregroundStyle(.secondary).accessibilityIdentifier("equipmentNoMatches")
                }
                NavigationLink("从动作库选择") { ExerciseList(onSelect: onSelect) }
                    .accessibilityIdentifier("equipmentManualSelection")
                if !visibleText.isEmpty {
                    DisclosureGroup("照片里的文字") {
                        Text(visibleText).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                    }
                }
                ErrorNotice(message: error)
            }.padding(20)
        }.pageCanvas().navigationTitle("找器械动作").navigationBarTitleDisplayMode(.inline)
            .sheet(isPresented: $showCamera) { CameraCapture { image in if let data = jpegForWorkspace(image) { Task { await receive(data) } } }.ignoresSafeArea() }
            .onChange(of: pickerItem) { _, item in
                guard let item else { return }
                Task {
                    do {
                        guard let bytes = try await item.loadTransferable(type: Data.self), let image = UIImage(data: bytes), let data = jpegForWorkspace(image) else {
                            throw APIError(message: "这张照片暂时无法读取，请重新选择。")
                        }
                        await receive(data)
                    } catch { self.error = error.localizedDescription }
                }
            }
            .onAppear {
                if !openedCamera {
                    openedCamera = true
                    #if DEBUG
                    let fixture = ProcessInfo.processInfo.arguments.contains("-bojiEquipmentFixtureID")
                    #else
                    let fixture = false
                    #endif
                    showCamera = startWithCamera && !fixture && UIImagePickerController.isSourceTypeAvailable(.camera)
                }
            }
            .task {
                #if DEBUG
                // The isolated UI fixture exercises the same local text-reading flow.
                let args = ProcessInfo.processInfo.arguments
                if photo == nil, let index = args.firstIndex(of: "-bojiEquipmentFixtureID"), args.indices.contains(index + 1),
                   let bytes = await store.photo(args[index + 1]), let image = UIImage(data: bytes),
                   let jpeg = jpegForWorkspace(image) { await receive(jpeg) }
                #endif
            }
    }
    func receive(_ data: Data) async {
        photo = data; visibleText = ""; query = ""; localMatches = []; error = nil; busy = true
        visibleText = await Task.detached(priority: .userInitiated) {
            let request = VNRecognizeTextRequest(); request.recognitionLevel = .accurate
            request.recognitionLanguages = ["zh-Hans", "en-US"]; request.usesLanguageCorrection = false
            do {
                try VNImageRequestHandler(data: data).perform([request])
                return request.results?.compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n") ?? ""
            } catch { return "" }
        }.value
        localMatches = ExerciseCatalog.matchVisibleText(visibleText)
        busy = false
    }
}
