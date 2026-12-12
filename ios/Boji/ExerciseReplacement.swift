import SwiftUI

/// 换动作：一个搜索栏 + 按部位筛选。默认「推荐」只列同部位动作，按目标肌群相近程度排序：
/// 同一动作模式（练的肌肉和发力方式最接近）→ 主要肌群有重叠 → 同部位其他动作；同一档里不同器械排前面（原器械常常是被占了）。
/// 不问换的原因。选中后就地预览，再确认。
struct ExerciseReplacementPicker: View {
    @Environment(\.dismiss) private var dismiss
    var exercise: Exercise
    var excluded: Set<String> = []
    var onChoose: (Exercise, String) -> Void
    @State private var part: BodyPart?
    @State private var query = ""
    @State private var selectedID: String?

    private var source: CatalogExercise? { exercise.catalogEntry }
    private var remaining: Int { exercise.sets.filter { !$0.completed && $0.skipped != true }.count }
    private var doneCount: Int { exercise.sets.filter(\.completed).count }
    private var sourceParts: Set<String> { Set(source?.bodyParts ?? [exercise.bodyPart].compactMap { $0 }) }
    private static func muscles(_ id: String?) -> Set<String> {
        let text = ExerciseVectorDrawing.primaryMuscles(for: id) ?? ""
        return Set(text.split(whereSeparator: { "、，, /".contains($0) }).map { String($0) }.filter { !$0.isEmpty })
    }
    private func allowed(_ entry: CatalogExercise) -> Bool {
        entry.id != source?.id && entry.id != exercise.catalogID && !excluded.contains(entry.id) && entry.kind == exercise.kind
    }
    /// 0 同模式 · 1 主要肌群重叠 · 2 同部位 · 3 其他
    private func rank(_ entry: CatalogExercise) -> Int {
        if let movement = source?.movement, entry.movement == movement { return 0 }
        if !Self.muscles(source?.id).isDisjoint(with: Self.muscles(entry.id)) { return 1 }
        if !sourceParts.isDisjoint(with: entry.bodyParts) { return 2 }
        return 3
    }
    private func ordered(_ entries: [CatalogExercise]) -> [CatalogExercise] {
        entries.sorted { a, b in
            let key = { (e: CatalogExercise) in (self.rank(e), e.equipment == self.source?.equipment ? 1 : 0, e.name) }
            return key(a) < key(b)
        }
    }
    private var candidates: [CatalogExercise] {
        let pool = ExerciseCatalog.search(query, part: part).filter(allowed)
        // 没搜索、没选部位时只看同部位；有搜索词或选了部位就按条件列出全部。
        let scoped = query.trimmingCharacters(in: .whitespaces).isEmpty && part == nil ? pool.filter { rank($0) <= 2 } : pool
        return ordered(scoped)
    }
    private var selected: CatalogExercise? { selectedID.flatMap { id in ExerciseCatalog.entries.first { $0.id == id } } }
    private var partChoices: [BodyPart] { BodyPart.allCases.filter { exercise.kind == "cardio" ? $0 == .cardio : $0 != .cardio } }

    var body: some View {
        let entries = candidates
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                current
                searchField
                partFilter
                LazyVStack(spacing: 10) {
                    ForEach(entries) { entry in candidate(entry, tag: rank(entry) <= 1 ? "同肌群" : nil) }
                }
                if entries.isEmpty {
                    Text(query.isEmpty ? "这个部位没有可换的动作，试试别的部位或搜索。" : "没有找到「\(query)」。试试器械名称，比如「哑铃」「龙门架」。")
                        .font(.subheadline).foregroundStyle(BojiStyle.graphite)
                }
            }.padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 24)
        }.pageCanvas().navigationTitle("换个动作").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
            .safeAreaInset(edge: .bottom, spacing: 0) { confirmBar }
    }

    // MARK: 正在换的动作

    private var current: some View {
        HStack(spacing: 12) {
            ExerciseVisual(catalogID: exercise.catalogID, name: exercise.name).frame(width: 48, height: 48)
            VStack(alignment: .leading, spacing: 2) {
                Text("换掉 " + exercise.name).font(.headline).foregroundStyle(BojiStyle.ink)
                Text("剩 \(remaining) 组" + (doneCount > 0 ? " · 已完成 \(doneCount) 组保留" : "")).font(.caption).foregroundStyle(BojiStyle.graphite)
            }
            Spacer(minLength: 0)
        }.accessibilityElement(children: .combine).accessibilityIdentifier("replacementCurrent")
    }

    // MARK: 搜索与部位

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(BojiStyle.graphite)
            TextField("搜索动作或器械", text: $query).textInputAutocapitalization(.never).autocorrectionDisabled()
                .accessibilityIdentifier("replacementSearch")
            if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(BojiStyle.graphite) }.accessibilityLabel("清除搜索")
            }
        }.padding(.horizontal, 14).frame(minHeight: 44).background(BojiStyle.sunk, in: RoundedRectangle(cornerRadius: BojiStyle.radiusControl))
    }
    private var partFilter: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip("推荐", selected: part == nil) { part = nil }.accessibilityIdentifier("replacementPart_recommended")
                ForEach(partChoices) { item in
                    chip(item.title, selected: part == item) { part = item }.accessibilityIdentifier("replacementPart_" + item.rawValue)
                }
            }
        }
    }
    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(selected ? .semibold : .regular)).padding(.horizontal, 14).frame(minHeight: 36)
                .foregroundStyle(selected ? BojiStyle.paper : BojiStyle.ink)
                .background(selected ? BojiStyle.ink : BojiStyle.card, in: Capsule())
                .overlay { Capsule().stroke(selected ? Color.clear : BojiStyle.line, lineWidth: 1) }
        }.buttonStyle(BojiPressStyle()).accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 候选

    @ViewBuilder private func section(_ title: String, detail: String?, entries: [CatalogExercise], tag: String?) -> some View {
        if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .firstTextBaseline) {
                    Text(title).font(.headline).foregroundStyle(BojiStyle.ink)
                    Spacer()
                    if let detail { Text(detail).font(.caption).foregroundStyle(BojiStyle.graphite) }
                }
                VStack(spacing: 10) {
                    ForEach(entries) { entry in candidate(entry, tag: tag) }
                }
            }
        }
    }
    private func candidate(_ entry: CatalogExercise, tag: String?) -> some View {
        let isSelected = selectedID == entry.id
        let primary = ExerciseVectorDrawing.primaryMuscles(for: entry.id)
        return VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.smooth(duration: 0.3)) { selectedID = isSelected ? nil : entry.id }
            } label: {
                HStack(spacing: 12) {
                    ExerciseVisual(catalogID: entry.id, name: entry.name).frame(width: 52, height: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(entry.name).font(.headline).foregroundStyle(BojiStyle.ink)
                            if let tag { LabelPill(text: tag, color: BojiStyle.graphite) }
                        }
                        Text(entry.equipment + (entry.equipment == source?.equipment ? " · 和原动作同器械" : "")).font(.caption).foregroundStyle(BojiStyle.graphite)
                        if let primary, !primary.isEmpty {
                            HStack(spacing: 5) {
                                Capsule().fill(BojiStyle.muscle).frame(width: 10, height: 6)
                                Text(primary).font(.caption).foregroundStyle(BojiStyle.ink)
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle").font(.title2)
                        .foregroundStyle(isSelected ? BojiStyle.ink : BojiStyle.line)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityIdentifier("exercise_" + entry.id).accessibilityAddTraits(isSelected ? .isSelected : [])
            if isSelected {
                // 选中后就地预览动作，确认前能看清怎么做。
                ExerciseVisual(catalogID: entry.id, name: entry.name, playing: true).frame(height: 170)
                Text(entry.setupTip).font(.subheadline).foregroundStyle(BojiStyle.graphite).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(12)
            .background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(isSelected ? BojiStyle.ink : BojiStyle.line, lineWidth: isSelected ? 2 : 1) }
    }

    // MARK: 确认

    private var confirmBar: some View {
        VStack(spacing: 6) {
            if let selected {
                Button { onChoose(selected.exercise, ""); dismiss() } label: {
                    Label("换成\(selected.name) · \(remaining) 组", systemImage: "arrow.left.arrow.right")
                }.buttonStyle(BojiPrimaryButtonStyle()).accessibilityIdentifier("confirmReplacement")
                Text("只改这次训练。").font(.caption2).foregroundStyle(BojiStyle.graphite)
            } else {
                Text("选一个动作，先看示范再确认。").font(.subheadline).foregroundStyle(BojiStyle.graphite).frame(maxWidth: .infinity, minHeight: 48)
            }
        }.padding(.horizontal, 20).padding(.vertical, 12).background(BojiStyle.paper)
            .overlay(alignment: .top) { Rectangle().fill(BojiStyle.line).frame(height: 1) }
    }
}
