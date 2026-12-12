import SwiftUI
import Charts

/// 「我的」页的体重卡（F-4）：最新体重、约 30 天变化、最近 90 天趋势。点开看全部记录，可手动记录。
struct BodyWeightCard: View {
    @Environment(AppStore.self) private var store
    @State private var adding = false
    private var measurements: [BodyMeasurement] { store.visible("body").compactMap { $0.decoded(BodyMeasurement.self) } }
    var body: some View {
        let trend = BodyTrend(measurements: measurements)
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                Text("体重").font(.headline).foregroundStyle(BojiStyle.ink)
                Spacer()
                Button { adding = true } label: { Label("记录", systemImage: "plus").font(.subheadline.weight(.semibold)) }
                    .foregroundStyle(BojiStyle.ink).frame(minHeight: 44).accessibilityIdentifier("bodyAdd")
            }
            if let latest = trend.latest {
                NavigationLink { BodyHistoryView() } label: { BodyTrendSummary(latest: latest, trend: trend) }
                    .buttonStyle(.plain).accessibilityElement(children: .combine)
                    .accessibilityLabel(BodyTrendSummary.spokenLabel(latest: latest, change: trend.change30Days))
                    .accessibilityIdentifier("bodyLatest")
            } else {
                Text(HealthBridge.shared.enabled ? "还没有体重记录。Apple 健康里最近 90 天的体重会自动导入。" : "还没有体重记录。可以手动记录，或在设置里打开 Apple 健康自动导入。")
                    .font(.subheadline).foregroundStyle(BojiStyle.graphite).fixedSize(horizontal: false, vertical: true)
            }
        }.padding(16).background(BojiStyle.card, in: RoundedRectangle(cornerRadius: 18))
            .overlay { RoundedRectangle(cornerRadius: 18).stroke(BojiStyle.line, lineWidth: 1) }
            .accessibilityElement(children: .contain).accessibilityIdentifier("bodyCard")
            .sheet(isPresented: $adding) { NavigationStack { BodyEntryView() }.paperSheet() }
            .task(id: store.lastSync) { await HealthBridge.shared.syncBodyMass(with: store) }
    }
}

private struct BodyTrendSummary: View {
    var latest: BodyTrend.Point
    var trend: BodyTrend
    static func kg(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) }
    static func changeText(_ change: Double) -> String { (change > 0 ? "+" : "") + kg(change) + " kg · 30 天" }
    static func spokenLabel(latest: BodyTrend.Point, change: Double?) -> String {
        let base = "最新体重 " + kg(latest.weightKg) + " 公斤"
        guard let change else { return base }
        return base + "，30 天变化 " + kg(change) + " 公斤"
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .lastTextBaseline, spacing: 6) {
                Text(Self.kg(latest.weightKg)).font(.numeral(44)).foregroundStyle(BojiStyle.ink)
                Text("KG").font(.bojiLabel).foregroundStyle(BojiStyle.graphite)
                Spacer()
                if let change = trend.change30Days {
                    Text(Self.changeText(change)).font(.subheadline).foregroundStyle(BojiStyle.graphite).accessibilityIdentifier("bodyChange")
                }
            }
            Text(latest.date.formatted(.dateTime.month().day()) + " · " + BodyHistoryView.sourceName(latest.source))
                .font(.caption).foregroundStyle(BojiStyle.graphite)
            if trend.points.count > 1 { chart }
        }.contentShape(Rectangle())
    }
    private var chart: some View {
        Chart(trend.points, id: \.date) { point in
            LineMark(x: .value("日期", point.date), y: .value("体重", point.weightKg)).foregroundStyle(BojiStyle.ink)
            PointMark(x: .value("日期", point.date), y: .value("体重", point.weightKg)).foregroundStyle(BojiStyle.ink).symbolSize(14)
        }
        .chartYScale(domain: .automatic(includesZero: false))
        .chartXAxis(.hidden).chartYAxis { AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) }
        .frame(height: 72).accessibilityHidden(true)
    }
}

/// 手动记录一次体重 / 体脂。保存后与其他记录一样进入同步队列；打开 Apple 健康时写回「健康」。
struct BodyEntryView: View {
    @Environment(AppStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @State private var weight: Double?
    @State private var bodyFat: Double?
    @State private var date = Date()
    @State private var notes = ""
    @State private var error: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiSectionCard(title: "体测数据", footer: "体重与体脂至少填一项。会同步到你的资料服务，你自己的 Agent 可以读取。") {
                    VStack(spacing: 12) {
                        OptionalNumberField(title: "体重", suffix: "kg", value: $weight)
                        Divider()
                        OptionalNumberField(title: "体脂", suffix: "%", value: $bodyFat)
                        Divider()
                        DatePicker("测量时间", selection: $date, in: ...Date()).accessibilityIdentifier("bodyDate")
                        TextField("备注（选填）", text: $notes, axis: .vertical)
                            .lineLimit(1...4)
                            .bojiInputField()
                    }
                }
                ErrorNotice(message: error)
            }
            .padding(18)
        }
        .scrollDismissesKeyboard(.interactively)
        .pageCanvas().navigationTitle("记录体重").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save() }.bold().accessibilityIdentifier("bodySave") }
            }
    }
    private func save() {
        do {
            guard weight != nil || bodyFat != nil else { throw APIError(message: "体重与体脂至少填写一项。") }
            if let weight, !(weight > 0 && weight <= 500) { throw APIError(message: "体重需要在 0 到 500 kg 之间。") }
            if let bodyFat, !(bodyFat >= 1 && bodyFat <= 75) { throw APIError(message: "体脂需要在 1% 到 75% 之间。") }
            try store.save(BodyMeasurement(occurredAt: isoDate(date), weightKg: weight, bodyFatPercent: bodyFat, source: "user",
                                           notes: String(notes.trimmingCharacters(in: .whitespacesAndNewlines).prefix(2000))))
            dismiss()
        } catch { self.error = error.localizedDescription }
    }
}

/// 全部体重记录，新的在前，标注来源；左滑归档（服务端保留历史，可在修改历史中撤销）。
struct BodyHistoryView: View {
    @Environment(AppStore.self) private var store
    @State private var error: String?
    static func sourceName(_ source: String) -> String {
        ["user": "手动记录", "healthkit": "Apple 健康", "agent": "Agent 写入"][source] ?? source
    }
    private var rows: [(LocalRecord, BodyMeasurement)] {
        store.visible("body").compactMap { record in record.decoded(BodyMeasurement.self).map { (record, $0) } }
            .sorted { dateFromISO($0.1.occurredAt) > dateFromISO($1.1.occurredAt) }
    }
    var body: some View {
        List {
            ErrorNotice(message: error)
            if rows.isEmpty { Text("还没有体重记录。").foregroundStyle(.secondary) }
            ForEach(rows, id: \.0.id) { record, m in
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text([m.weightKg.map { $0.formatted(.number.precision(.fractionLength(1))) + " kg" }, m.bodyFatPercent.map { "体脂 " + $0.short + "%" }]
                            .compactMap { $0 }.joined(separator: " · ")).font(.body.weight(.semibold))
                        Text(dateFromISO(m.occurredAt).formatted(date: .abbreviated, time: .shortened) + " · " + Self.sourceName(m.source))
                            .font(.caption).foregroundStyle(.secondary)
                        if !m.notes.isEmpty { Text(m.notes).font(.caption).foregroundStyle(.secondary) }
                    }
                    Spacer()
                    if store.isPending(record.id) { Image(systemName: "icloud.and.arrow.up").foregroundStyle(.secondary) }
                }.accessibilityElement(children: .combine).accessibilityIdentifier("bodyRow_" + record.id)
                    .swipeActions {
                        Button("归档", role: .destructive) {
                            do { try store.archive(record) } catch { self.error = error.localizedDescription }
                        }
                    }
            }
        }.scrollContentBackground(.hidden).pageCanvas().navigationTitle("体重记录").navigationBarTitleDisplayMode(.inline)
    }
}
