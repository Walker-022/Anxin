import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

struct SyncView: View {
    @Binding var receivedFile: URL?
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var phase
    @EnvironmentObject private var sync: FolderSync
    @State private var choosingFolder = false
    @State private var permission = false
    @State private var exporting = false
    @State private var document: DataFile?
    @State private var working = false
    // The presentation and its payload must change together, including on the first tap.
    private enum Review: Identifiable {
        case paste(UUID)
        case history([HistoryCandidate])
        case changes([JournalRecord], fromFolder: Bool)

        var id: String {
            switch self {
            case .paste(let token): return token.uuidString
            case .history: return "history"
            case .changes: return "changes"
            }
        }
    }
    @State private var review: Review?
    @State private var message = ""
    @State private var receipt = ""
    @State private var generation = UUID()

    var body: some View {
        List {
            if let file = receivedFile {
                Section("收到的文件") {
                    Text(file.lastPathComponent).lineLimit(2)
                    Button("核对收到的 JSON", systemImage: "doc.badge.checkmark") {
                        receivedFile = nil
                        Task { await load(.success(file)) }
                    }
                    Button("忽略", role: .cancel) { receivedFile = nil }
                }
            }
            Section {
                ImportButton(title: "导入安心 JSON", icon: "square.and.arrow.down", id: "sync.import") { result in
                    Task { await load(result) }
                }
                Button("粘贴 JSON", systemImage: "doc.on.clipboard") {
                    review = .paste(UUID())
                }.accessibilityIdentifier("sync.paste")
                if working { ProgressView("正在读取文件…") }
                if !receipt.isEmpty { Label(receipt, systemImage: "checkmark.circle.fill").foregroundStyle(.teal) }
            } header: { Text("导入饮食与训练") } footer: {
                Text("找不到文件？先在下载页点分享 → 存储到文件 → 我的 iPhone。再点上方导入，选「浏览」→「我的 iPhone」。如果只看到文字，可复制全文并粘贴。")
            }
            folderControls
            Section {
                Button("导出饮食与训练", systemImage: "square.and.arrow.up") {
                    do {
                        document = DataFile(try Exchange(records: Journal.snapshot(context)).encode())
                        exporting = true
                    } catch { report(error) }
                }
                ImportButton(title: "筛选 ChatGPT 历史", icon: "doc.text.magnifyingglass", id: "sync.history") { result in
                    Task { await load(result, history: true) }
                }
            } header: { Text("其他文件") } footer: {
                Text("从 ChatGPT 数据导出包解压 conversations.json（不超过 32 MB）。仅在本机按关键词筛选本人消息，逐条核对后保存。导出的安心文件为明文，请妥善保管。")
            }
            Section {
                NavigationLink { HealthReview() } label: { Label("核对 Apple 健康", systemImage: "heart.text.square.fill") }
            } footer: { Text("健康样本仅供单独核对，不进入同步文件夹。") }
        }
        .disabled(working)
        .navigationTitle("同步")
        .alert("允许读写所选文件夹？", isPresented: $permission) {
            Button("选择文件夹") { choosingFolder = true }
            Button("取消", role: .cancel) {}
        } message: {
            Text("连接后，每次回到前台会把全部饮食、已完成训练及之后的变更以明文写入文件夹，传入记录需核对后保存。删除会生成删除标记，旧文件仍保留。请勿选择共享目录。")
        }
        .fileImporter(isPresented: $choosingFolder, allowedContentTypes: [.folder]) { result in
            do {
                let file = try result.get()
                Task { await sync.run(context, connect: file) }
            } catch { report(error) }
        }
        .fileExporter(isPresented: $exporting, document: document, contentType: .json, defaultFilename: "Anxin-\(UUID().uuidString)") { result in
            document = nil
            if case .failure(let error) = result { report(error) }
        }
        .sheet(item: $review) { screen in
            switch screen {
            case .paste(let token):
                PasteForm { text in await reviewText(text, token: token) }
            case .history(let items):
                CandidateList(items: items)
            case .changes(let items, let fromFolder):
                ChangePreview(items: items) { try save($0, fromFolder: fromFolder) }
            }
        }
        .alert("记录提示", isPresented: Binding(get: { !message.isEmpty }, set: { if !$0 { message = "" } })) {
            Button("好") {}
        } message: { Text(message) }
        .onChange(of: phase) { _, next in
            if next == .background {
                generation = UUID()
                review = nil
            }
        }
    }

    private var folderControls: some View {
        Section {
            Label(sync.connected ? "已连接私人文件夹" : "记录默认只存本机", systemImage: "lock.shield.fill")
                .font(.headline).foregroundStyle(.teal)
            if !sync.status.isEmpty { Text(sync.status).font(.subheadline) }
            if sync.busy { ProgressView("正在同步文件夹…") }
            if sync.connected {
                Button("立即同步", systemImage: "arrow.triangle.2.circlepath") { Task { await sync.run(context) } }
                if !sync.pending.isEmpty {
                    Button("核对 \(sync.pending.count) 条传入变更") {
                        review = .changes(sync.pending, fromFolder: true)
                    }
                }
                Button("断开连接", role: .destructive) { sync.disconnect() }
            } else {
                Button("连接同步文件夹", systemImage: "folder.badge.plus") { permission = true }
            }
        } header: { Text("文件同步") } footer: {
            Text("若要持续同步，请在「文件」中启用 Google Drive，选择含 Anxin-start.json 的未共享专用文件夹。单次导入无需连接。")
        }.disabled(sync.busy)
    }

    private func save(_ selected: [JournalRecord], fromFolder: Bool) throws {
        let changes = try Exchange.changes(from: selected, to: Journal.snapshot(context))
        guard Set(changes.map(\.id)) == Set(selected.map(\.id)) else { throw TransferError.stale }
        try Journal.apply(changes, to: context)
        if fromFolder {
            let keys = Set(changes.map(\.id))
            sync.pending.removeAll { keys.contains($0.id) }
            sync.status = "已保存 \(changes.count) 条变更。"
        }
        receipt = "已保存 \(changes.count) 条变更"
        review = nil
    }

    private func report(_ error: Error) {
        if (error as? CocoaError)?.code == .userCancelled { return }
        message = (error as? TransferError ?? .unavailable).localizedDescription
    }

    private func prepare(_ incoming: [JournalRecord]) throws -> String? {
        guard !incoming.isEmpty else { return "文件中没有记录。请选择含饮食与训练的安心 JSON，初始化文件仅用于连接文件夹。" }
        let preview = try Exchange.changes(from: incoming, to: Journal.snapshot(context))
        guard !preview.isEmpty else { return "没有新记录，已跳过重复或较旧版本。" }
        review = .changes(preview, fromFolder: false)
        return nil
    }

    @MainActor private func reviewText(_ text: String, token: UUID) async -> String? {
        do {
            let incoming = try await sync.io.readText(text)
            guard case .paste(let current) = review, token == current else { return nil }
            return try prepare(incoming)
        } catch { return (error as? TransferError ?? .unavailable).localizedDescription }
    }

    @MainActor private func load(_ result: Result<URL, Error>, history: Bool = false) async {
        let token = generation
        working = true
        receipt = ""
        defer { working = false }
        do {
            let file = try result.get()
            if history {
                let items = try await sync.io.history(file)
                guard generation == token else { return }
                if items.isEmpty { message = "没有可识别的训练或饮食消息，请检查导出格式。" }
                else { review = .history(items) }
            } else {
                let incoming = try await sync.io.readFile(file)
                guard generation == token else { return }
                if let hint = try prepare(incoming) { message = hint }
            }
        } catch { if generation == token { report(error) } }
    }
}

// Give each provider a stable picker configuration, independent of folder selection.
private struct ImportButton: View {
    let title: String
    let icon: String
    let id: String
    let completion: (Result<URL, Error>) -> Void
    @State private var showing = false

    var body: some View {
        Button { showing = true } label: { Label(title, systemImage: icon) }
            .accessibilityIdentifier(id)
            .fileImporter(isPresented: $showing, allowedContentTypes: [.data], onCompletion: completion)
    }
}

// Preserve ASCII JSON punctuation when text is typed or pasted.
private struct JSONEditor: UIViewRepresentable {
    @Binding var text: String

    final class Coordinator: NSObject, UITextViewDelegate {
        var binding: Binding<String>
        init(_ binding: Binding<String>) { self.binding = binding }
        func textViewDidChange(_ textView: UITextView) { binding.wrappedValue = textView.text }
    }

    func makeCoordinator() -> Coordinator { Coordinator($text) }

    func makeUIView(context: Context) -> UITextView {
        let view = UITextView()
        view.delegate = context.coordinator
        view.accessibilityIdentifier = "sync.text"
        view.accessibilityLabel = "安心 JSON 全文"
        view.smartQuotesType = .no
        view.smartDashesType = .no
        view.smartInsertDeleteType = .no
        view.autocorrectionType = .no
        view.spellCheckingType = .no
        view.autocapitalizationType = .none
        view.font = .monospacedSystemFont(ofSize: 14, weight: .regular)
        view.adjustsFontForContentSizeCategory = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: UITextView, context: Context) {
        context.coordinator.binding = $text
        if view.text != text { view.text = text }
    }
}

private struct PasteForm: View {
    @Environment(\.dismiss) private var dismiss
    let review: (String) async -> String?
    @State private var raw = ""
    @State private var failure: String?
    @State private var reading = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    JSONEditor(text: $raw)
                        .frame(height: 180)
                    HStack {
                        PasteButton(payloadType: String.self) { strings in
                            if let first = strings.first { raw = first; failure = nil }
                        }
                        Spacer()
                        Button("清空") { raw = ""; failure = nil }.disabled(raw.isEmpty)
                    }.buttonStyle(.borderless)
                } header: { Text("粘贴完整 JSON 内容") } footer: {
                    Text("请复制文件里的文字，不要复制下载链接。仅在本机解析，核对后才会保存。超过 1 MB 请使用文件导入。")
                }
                if let failure {
                    Text(failure).foregroundStyle(.red).accessibilityIdentifier("sync.paste.error")
                }
            }
            .disabled(reading)
            .navigationTitle("粘贴 JSON").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("核对") {
                        reading = true
                        Task {
                            failure = await review(raw)
                            reading = false
                        }
                    }.disabled(reading || raw.isEmpty).accessibilityIdentifier("sync.review")
                }
            }
        }
    }
}

private struct RecordedPreview: View {
    let history: RecordedWorkout

    var body: some View {
        ForEach(history.exercises.indices, id: \.self) { i in
            let move = history.exercises[i]
            Text(move.name + " · " + move.basis).font(.subheadline.bold())
            Text(move.sets.map(\.label).joined(separator: "、")).font(.caption)
        }
    }
}

private struct ChangePreview: View {
    @Environment(\.dismiss) private var dismiss
    let items: [JournalRecord]
    let save: ([JournalRecord]) throws -> Void
    @Environment(\.modelContext) private var context
    @State private var previous: [UUID: JournalRecord] = [:]
    @State private var selection = Set<UUID>()
    @State private var failure = ""
    @State private var confirm = false

    var body: some View {
        NavigationStack {
            List {
                Text("同一编号以较新版本为准，勾选会新增或替换本机记录。删除项需单独勾选。")
                Button("选择全部非删除项") { selection = Set(items.filter { $0.kind != .deleted }.map(\.id)) }
                Button("取消全选") { selection.removeAll() }
                ForEach(items) { row in
                    Button {
                        if !selection.insert(row.id).inserted { selection.remove(row.id) }
                    } label: {
                        HStack {
                            Image(systemName: selection.contains(row.id) ? "checkmark.circle.fill" : "circle")
                            VStack(alignment: .leading) {
                                if let old = previous[row.id], let title = old.title {
                                    Text(row.kind == .deleted ? "将删除 · " + title : "将替换 · " + title).font(.caption)
                                    if let date = old.date { Text(date, style: .date).font(.caption) }
                                }
                                Text(row.title ?? "删除标记").font(.headline)
                                if let day = row.date { Text(day, style: .date) }
                                if let n = row.nutrition {
                                    Text("\(row.category ?? "") · \(n.kcal.formatted()) 千卡 · 蛋白质 \(n.protein.formatted()) 克")
                                    Text("碳水 \(n.carbs.formatted()) 克 · 脂肪 \(n.fat.formatted()) 克")
                                }
                                if row.kind == .workout {
                                    Text(row.minutes.map { "\($0) 分钟" } ?? "未记录时长")
                                    if let history = row.recorded { RecordedPreview(history: history) }
                                    if let moves = row.moves {
                                        ForEach(moves) { move in
                                            Text(move.name + " · " + move.sets.map {
                                                "\(trainingNumber($0.kilograms)) kg × \($0.reps)"
                                            }.joined(separator: "、"))
                                        }
                                    }
                                }
                                Text(row.id.uuidString).font(.caption2).foregroundStyle(.secondary)
                            }.foregroundStyle(row.kind == .deleted ? Color.red : Color.primary)
                        }
                    }
                }
            }
            .navigationTitle("核对变更")
            .task {
                do { previous = try Exchange.latest(Journal.snapshot(context)) }
                catch { failure = "读取已有记录失败，请重试。" }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存 \(selection.count) 条") { confirm = true }.disabled(selection.isEmpty)
                }
            }
            .confirmationDialog("确认应用所选变更？", isPresented: $confirm, titleVisibility: .visible) {
                Button("确认保存") {
                    do { try save(items.filter { selection.contains($0.id) }) }
                    catch { failure = "无法保存，请重新核对文件及本机记录。" }
                }
            }
            .alert("保存失败", isPresented: Binding(get: { !failure.isEmpty }, set: { if !$0 { failure = "" } })) {
                Button("好") {}
            } message: { Text(failure) }
        }
    }
}

private struct CandidateList: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let items: [HistoryCandidate]
    @State private var saved = Set<UUID>()
    @State private var search = ""

    var body: some View {
        NavigationStack {
            List {
                Text("仅选择实际发生的记录，排除计划、提问与重复内容。消息时间可能与实际日期不同。")
                ForEach(items.filter { search.isEmpty || $0.text.localizedCaseInsensitiveContains(search) }) { item in
                    NavigationLink {
                        CandidateEditor(item: item) { saved.insert(item.id) }
                    } label: {
                        VStack(alignment: .leading) {
                            Text(item.date, style: .date).foregroundStyle(.secondary)
                            Text(item.text).lineLimit(3)
                            if saved.contains(item.id) { Label("已处理", systemImage: "checkmark") }
                        }
                    }.disabled(saved.contains(item.id))
                }
            }
            .navigationTitle("候选记录")
            .searchable(text: $search)
            .toolbar { Button("完成") { dismiss() } }
            .task {
                if let records = try? Journal.snapshot(context) { saved = Set(records.map(\.id)) }
            }
        }
    }
}

private struct CandidateEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @EnvironmentObject private var sync: FolderSync
    let item: HistoryCandidate
    let onSave: () -> Void
    @State private var meal = true
    @State private var title = ""
    @State private var date = Date()
    @State private var category = "未分餐"
    @State private var minutes = ""
    @State private var input = MealInput()
    @State private var failure = false

    var body: some View {
        Form {
            Text(item.text).textSelection(.enabled)
            Picker("类型", selection: $meal) { Text("饮食").tag(true); Text("训练").tag(false) }
            DatePicker("实际时间", selection: $date, in: ...Date.now)
            TextField("只填写要保存的内容，最多 80 字", text: $title, axis: .vertical)
            if meal {
                Picker("餐次", selection: $category) { ForEach(mealCategories, id: \.self) { Text($0) } }
                ForEach(0..<4, id: \.self) { i in
                    TextField(["千卡", "蛋白质（克）", "碳水（克）", "脂肪（克）"][i], text: $input.values[i]).keyboardType(.decimalPad)
                }
            } else { TextField("分钟（可选）", text: $minutes).keyboardType(.numberPad) }
            Text("一条消息保存一条记录。未填写的项目不计入总量。原消息不保存。")
            if sync.connected { Text("已开启文件夹同步，保存后的记录将随下次同步导出。").foregroundStyle(.orange) }
            Button("确认已发生并保存") { save() }.disabled(title.isEmpty || title.count > 80)
        }
        .navigationTitle("核对实际记录")
        .onAppear { date = item.date }
        .alert("请检查日期和数值，或确认此消息尚未导入", isPresented: $failure) { Button("好") {} }
    }

    private func save() {
        do {
            if meal && !input.values.allSatisfy(\.isEmpty) && input.total == nil { throw TransferError.invalid }
            if !meal && !minutes.isEmpty && Int(minutes) == nil { throw TransferError.invalid }
            let record = JournalRecord(id: item.id, kind: meal ? .meal : .workout,
                date: date, title: title, category: meal ? category : nil, nutrition: meal ? input.total : nil,
                minutes: meal ? nil : Int(minutes))
            guard try !Journal.snapshot(context).contains(where: { $0.id == item.id }) else { throw TransferError.conflict }
            try Journal.apply([record], to: context)
            dismiss()
            onSave()
        } catch { failure = true }
    }
}
