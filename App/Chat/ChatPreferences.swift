import SwiftData
import SwiftUI

@MainActor
struct ChatSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(ChatPrivacy.onlineKey) private var online = false
    @State private var key = ""
    @State private var hasKey = false
    @State private var useCloud = false
    @State private var confirmDelete = false
    @State private var errorText: String?

    private var validKey: String? {
        let value = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard (10...1024).contains(value.utf8.count),
              value.utf8.allSatisfy({ $0 >= 33 && $0 <= 126 }) else { return nil }
        return value
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("在线 AI", isOn: $useCloud)
                } footer: {
                    Text("关闭后使用本机预设的建议，可根据已存记忆调整部分训练和饮食示例。切换模式将停止正在等待的回复。")
                }
                if useCloud {
                    Section {
                        SecureField(hasKey ? "留空以保留现有密钥" : "OpenAI API 密钥", text: $key)
                            .autocorrectionDisabled()
                            .textInputAutocapitalization(.never)
                            .privacySensitive()
                        if !key.isEmpty && validKey == nil {
                            Text("请检查密钥是否完整，且不含空格或换行。").foregroundStyle(.red)
                        }
                        Text("使用 \(ChatLogic.model)，按个人 API 账户用量计费。密钥保存在本机钥匙串，仅用于向 OpenAI 发出请求。")
                        Text("每次发送都需确认。默认不附带对话历史或记忆，助手无法访问 Apple 健康。")
                        if let url = URL(string: "https://openai.com/policies/privacy-policy/") {
                            Link("OpenAI 隐私政策", destination: url)
                        }
                    } header: {
                        Text("OpenAI")
                    }
                }
                if hasKey {
                    Section {
                        Button("删除本机密钥并停用在线 AI", role: .destructive) { confirmDelete = true }
                    } footer: {
                        Text("关闭在线 AI 会保留已存密钥。卸载应用后钥匙串项目可能保留，建议先删除。")
                    }
                }
                Section("本地隐私") {
                    Text("提问和回复保存在本机。在对话中长按可删除单轮记录或把提问存为记忆。清空对话不会删除单独保存的记忆。")
                }
            }
            .navigationTitle("对话设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }
                        .disabled(useCloud && validKey == nil && (!hasKey || !key.isEmpty))
                }
            }
            .onAppear {
                do {
                    hasKey = try ChatKey.read() != nil
                    useCloud = online && hasKey
                } catch {
                    errorText = error.localizedDescription
                }
            }
            .confirmationDialog("删除本机密钥？", isPresented: $confirmDelete, titleVisibility: .visible) {
                Button("删除密钥", role: .destructive) {
                    do {
                        try ChatPrivacy.reset()
                        key = ""
                        dismiss()
                    } catch {
                        errorText = error.localizedDescription
                    }
                }
            }
            .chatError($errorText)
        }
    }

    private func save() {
        do {
            if useCloud {
                if let validKey {
                    try ChatKey.save(validKey)
                } else if try ChatKey.read() == nil {
                    throw ChatFailure.noKey
                }
            }
            if online != useCloud || !key.isEmpty { ChatSession.shared.cancel() }
            key = ""
            online = useCloud
            dismiss()
        } catch {
            errorText = error.localizedDescription
        }
    }
}

struct MemoryDraft: Identifiable {
    let id = UUID()
    var note: ChatMemory?
    var text: String
}

struct ChatMemoriesView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query(sort: \ChatMemory.updated, order: .reverse) private var memories: [ChatMemory]
    @State private var draft: MemoryDraft?
    @State private var clearAll = false
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if memories.isEmpty {
                        ContentUnavailableView("还没有记忆", systemImage: "bookmark",
                                               description: Text("点右上角添加，例如“我喜欢居家训练”。"))
                    } else {
                        ForEach(memories, id: \.token) { note in
                            Button {
                                draft = MemoryDraft(note: note, text: note.text)
                            } label: {
                                VStack(alignment: .leading, spacing: 6) {
                                    Text(verbatim: note.text).foregroundStyle(.primary)
                                    Text(note.updated, format: .dateTime.year().month().day())
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                        .onDelete { offsets in
                            remove(offsets.map { memories[$0] })
                        }
                    }
                } header: {
                    Text("已保存 \(memories.count) / \(ChatLogic.memoryCount)")
                } footer: {
                    Text("只保存你主动添加的内容，供本机离线建议使用。在线时仅分享每次选中的记忆。删除记忆不会删掉原始对话。")
                }
                if !memories.isEmpty {
                    Button("删除全部记忆", role: .destructive) { clearAll = true }
                }
            }
            .navigationTitle("长期记忆")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("完成") { dismiss() } }
                ToolbarItem(placement: .primaryAction) {
                    Button { draft = MemoryDraft(text: "") } label: {
                        Label("添加记忆", systemImage: "plus")
                    }
                    .disabled(memories.count >= ChatLogic.memoryCount)
                }
            }
            .sheet(item: $draft) { MemoryEditor(initial: $0) }
            .confirmationDialog("删除全部记忆？", isPresented: $clearAll, titleVisibility: .visible) {
                Button("删除全部", role: .destructive) { remove(memories) }
            }
            .chatError($errorText)
        }
    }

    private func remove(_ notes: [ChatMemory]) {
        for note in notes { context.delete(note) }
        do {
            try context.save()
        } catch {
            context.rollback()
            errorText = ChatFailure.storage.localizedDescription
        }
    }
}

struct MemoryEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @Query private var memories: [ChatMemory]
    @State private var text: String
    @State private var errorText: String?
    let initial: MemoryDraft

    init(initial: MemoryDraft) {
        self.initial = initial
        _text = State(initialValue: initial.text)
    }

    private var valid: String? { ChatLogic.clean(text, limit: ChatLogic.memoryLimit) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("写下偏好或长期目标", text: $text, axis: .vertical)
                        .lineLimit(4...12)
                } footer: {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("\(text.count) / \(ChatLogic.memoryLimit)")
                            .foregroundStyle(text.count > ChatLogic.memoryLimit ? Color.red : Color.secondary)
                        Text("建议只保存日常偏好，请勿记录密码、病历等敏感信息。")
                    }
                }
            }
            .navigationTitle(initial.note == nil ? "添加记忆" : "编辑记忆")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { save() }.disabled(valid == nil)
                }
            }
            .chatError($errorText)
        }
    }

    private func save() {
        guard let valid else { return }
        guard !memories.contains(where: { $0.token != initial.note?.token && $0.text == valid }) else {
            errorText = "已有相同记忆。"
            return
        }
        if let note = initial.note {
            note.text = valid
            note.updated = Date()
        } else if memories.count < ChatLogic.memoryCount {
            context.insert(ChatMemory(text: valid))
        } else {
            errorText = "记忆已满，请先删除不需要的内容。"
            return
        }
        do {
            try context.save()
            dismiss()
        } catch {
            context.rollback()
            errorText = ChatFailure.storage.localizedDescription
        }
    }
}

private extension View {
    func chatError(_ message: Binding<String?>) -> some View {
        alert("未能完成操作", isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
