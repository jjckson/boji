import SwiftUI
import UniformTypeIdentifiers

struct ImportBody: Encodable { var source: String, csv: String, dryRun: Bool }
struct ImportSummary: Decodable {
    struct Item: Decodable { var id: String, title: String, occurredAt: String }
    var source: String, workouts: Int, imported: Int, skipped: Int, unmatchedExercises: [String], dryRun: Bool, records: [Item]
}

/// 导入 Strong / Hevy 的 CSV，导出全部资料。两者都经由资料服务完成，需要先配对或登录。
struct DataPortabilityView: View {
    @Environment(AppStore.self) private var store
    @State private var source = "strong"
    @State private var picking = false
    @State private var csv: String?
    @State private var fileName = ""
    @State private var preview: ImportSummary?
    @State private var result: ImportSummary?
    @State private var busy = false
    @State private var error: String?
    @State private var exportURL: URL?
    @State private var exporting: String?
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                BojiSectionCard(
                    title: "导入训练记录",
                    footer: store.credentials == nil ? "导入需要先连接资料服务。" : "在 Strong 或 Hevy 的设置里导出 CSV，再在这里选择该文件。磅与英里会换算为公斤和公里。"
                ) {
                    VStack(alignment: .leading, spacing: 12) {
                        Picker("来源", selection: $source) {
                            Text("Strong").tag("strong"); Text("Hevy").tag("hevy"); Text("波吉 CSV").tag("boji")
                        }.pickerStyle(.segmented).accessibilityIdentifier("importSource")
                        Button { picking = true } label: { Label("选择 CSV 文件", systemImage: "doc.badge.plus") }
                            .buttonStyle(BojiSecondaryButtonStyle())
                            .disabled(store.credentials == nil || busy)
                            .accessibilityIdentifier("importPick")
                        if !fileName.isEmpty { Text(fileName).font(.caption).foregroundStyle(BojiStyle.graphite) }
                        if let preview {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("将导入 \(preview.imported) 次训练" + (preview.skipped > 0 ? "，\(preview.skipped) 次已存在会跳过" : "")).font(.subheadline.weight(.semibold))
                                if !preview.unmatchedExercises.isEmpty {
                                    Text("以下动作不在动作库，按原名称保留：" + preview.unmatchedExercises.prefix(12).joined(separator: "、") + (preview.unmatchedExercises.count > 12 ? " 等" : ""))
                                        .font(.caption).foregroundStyle(BojiStyle.graphite)
                                }
                                Text("导入的训练标记为已完成，不会改动计划；重复导入同一文件不会产生重复记录。").font(.caption).foregroundStyle(BojiStyle.graphite)
                            }
                            Button { Task { await runImport(dryRun: false) } } label: {
                                if busy { ProgressView() } else { Text("确认导入") }
                            }
                            .buttonStyle(BojiPrimaryButtonStyle())
                            .disabled(busy || preview.imported == 0)
                            .accessibilityIdentifier("importConfirm")
                        }
                        if let result {
                            Label("已导入 \(result.imported) 次训练，跳过 \(result.skipped) 次。", systemImage: "checkmark.circle")
                                .font(.subheadline.weight(.medium)).foregroundStyle(BojiStyle.ink)
                                .accessibilityIdentifier("importResult")
                        }
                    }
                }

                BojiSectionCard(
                    title: "导出资料",
                    footer: "JSON 包含全部记录与版本，可供自己的 Agent 读取或日后迁移；CSV 可在表格软件打开。导出内容来自资料服务，手机上尚未同步的修改不包含在内。"
                ) {
                    VStack(spacing: 10) {
                        exportButton("导出全部资料（JSON）", format: "json", id: "exportJSON")
                        Divider()
                        exportButton("导出训练（CSV）", format: "workouts.csv", id: "exportWorkoutsCSV")
                        Divider()
                        exportButton("导出饮食（CSV）", format: "meals.csv", id: "exportMealsCSV")
                        if let exportURL {
                            Divider()
                            ShareLink(item: exportURL) {
                                Label("分享 " + exportURL.lastPathComponent, systemImage: "square.and.arrow.up")
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(BojiStyle.ink)
                                    .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                            }
                            .accessibilityIdentifier("exportShare")
                        }
                    }
                }
                ErrorNotice(message: error)
            }
            .padding(18)
        }
        .pageCanvas().navigationTitle("导入与导出").navigationBarTitleDisplayMode(.inline)
            .fileImporter(isPresented: $picking, allowedContentTypes: [.commaSeparatedText, .plainText, .text, UTType(filenameExtension: "csv") ?? .data], allowsMultipleSelection: false) { selection in
                do {
                    guard let url = try selection.get().first else { return }
                    let access = url.startAccessingSecurityScopedResource()
                    defer { if access { url.stopAccessingSecurityScopedResource() } }
                    let data = try Data(contentsOf: url)
                    guard data.count <= 50 * 1024 * 1024 else { throw APIError(message: "文件超过 50 MB。") }
                    guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .utf16) else { throw APIError(message: "无法读取文件编码，请导出为 UTF-8 的 CSV。") }
                    csv = text; fileName = url.lastPathComponent; result = nil; preview = nil; error = nil
                    Task { await runImport(dryRun: true) }
                } catch { self.error = error.localizedDescription }
            }
    }
    private func exportButton(_ title: String, format: String, id: String) -> some View {
        Button {
            Task { await export(format: format) }
        } label: {
            HStack { Text(title); Spacer(); if exporting == format { ProgressView() } }
        }.disabled(store.credentials == nil || exporting != nil).accessibilityIdentifier(id)
    }
    private func runImport(dryRun: Bool) async {
        guard let api = store.api, let csv else { return }
        busy = true; defer { busy = false }
        do {
            let summary = try await api.send("/v1/import", body: ImportBody(source: source, csv: csv, dryRun: dryRun), as: ImportSummary.self)
            if dryRun { preview = summary } else { result = summary; preview = nil; await store.sync() }
            error = nil
        } catch { self.error = error.localizedDescription }
    }
    private func export(format: String) async {
        guard let api = store.api else { return }
        exporting = format; defer { exporting = nil }
        do {
            let data = try await api.raw("/v1/export?format=" + format)
            let stamp = Date().formatted(.iso8601.year().month().day().dateSeparator(.dash))
            let name = format == "json" ? "boji-\(stamp).json" : "boji-\(format.replacingOccurrences(of: ".csv", with: ""))-\(stamp).csv"
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
            try data.write(to: url, options: [.atomic, .completeFileProtection])
            exportURL = url; error = nil
        } catch { self.error = error.localizedDescription }
    }
}
