import SwiftUI
import SwiftData

private struct ChatProposal: Identifiable {
    let id = UUID()
    let question: String
    let retryToken: UUID?
    let history: [ChatLogic.Turn]
}

@MainActor
struct ChatView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \ChatMessage.date) private var messages: [ChatMessage]
    @Query(sort: \ChatMemory.updated, order: .reverse) private var memories: [ChatMemory]
    @ObservedObject private var session = ChatSession.shared
    @AppStorage(ChatPrivacy.onlineKey) private var online = false
    @State private var settings = false
    @State private var memoryList = false
    @State private var memoryDraft: MemoryDraft?
    @State private var proposal: ChatProposal?
    @State private var clearHistory = false
    @State private var draft = ""
    @State private var scrollRequest = UUID()
    @State private var visibleCount = 40
    @FocusState private var focused: Bool

    var body: some View {
        conversation
            .safeAreaInset(edge: .bottom, spacing: 0) { composer }
            .navigationTitle("对话")
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button { memoryList = true } label: {
                        Label("长期记忆", systemImage: "bookmark")
                    }
                    Menu {
                        Button { settings = true } label: {
                            Label("对话设置", systemImage: "slider.horizontal.3")
                        }
                        Button(role: .destructive) { clearHistory = true } label: {
                            Label("清空对话", systemImage: "trash")
                        }
                        .disabled(messages.isEmpty)
                    } label: {
                        Label("对话选项", systemImage: "ellipsis.circle")
                    }
                }
            }
            .sheet(isPresented: $settings) { ChatSettingsView() }
            .sheet(isPresented: $memoryList) { ChatMemoriesView() }
            .sheet(item: $memoryDraft) { MemoryEditor(initial: $0) }
            .sheet(item: $proposal) { proposal in
                ConsentView(proposal: proposal, memories: memories) { request in
                    self.proposal = nil
                    let retry = messages.first { $0.token == proposal.retryToken }
                    if proposal.retryToken != nil && retry == nil { return }
                    submit(proposal.question, retry: retry, request: request)
                }
            }
            .confirmationDialog("清空所有本地对话？", isPresented: $clearHistory, titleVisibility: .visible) {
                Button("清空对话", role: .destructive) {
                    session.cancel()
                    for message in messages { context.delete(message) }
                    session.save(context)
                }
            } message: {
                Text("会停止当前请求，单独保存的记忆将保留。无法撤回已发给 OpenAI 的内容。")
            }
            .alert("未能完成操作", isPresented: Binding(
                get: { session.errorText != nil },
                set: { if !$0 { session.errorText = nil } }
            )) {
                Button("知道了", role: .cancel) {}
            } message: {
                Text(session.errorText ?? "")
            }
    }

    private var conversation: some View {
        ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 22) {
                    if messages.isEmpty {
                        welcome
                    } else {
                        if messages.count > visibleCount {
                            Button("显示更早的对话") { visibleCount += 40 }
                        }
                        ForEach(messages.suffix(visibleCount), id: \.token) { message in
                            exchange(message)
                        }
                    }
                    Color.clear.frame(height: 1).id("chatEnd")
                }
                .padding(.horizontal)
            }
            .scrollDismissesKeyboard(.interactively)
            .onAppear {
                if !messages.isEmpty { reader.scrollTo("chatEnd", anchor: .bottom) }
            }
            .onChange(of: scrollRequest) {
                withAnimation { reader.scrollTo("chatEnd", anchor: .bottom) }
            }
            .onChange(of: session.waitingFor) { previous, current in
                if current == nil, previous == messages.last?.token { scrollRequest = UUID() }
            }
        }
    }

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "bubble.left.and.bubble.right.fill")
                .font(.system(size: 44))
                .foregroundStyle(.teal.gradient)
                .accessibilityHidden(true)
            Text("今天想聊点什么？").font(.title2.bold())
            Text(online ? "每次发送前，你都可以检查要分享的内容。" : "当前使用离线建议。点下方模式按钮可设置在线 AI。")
                .font(.subheadline).foregroundStyle(.secondary)
            ForEach(["如何开始增肌？", "帮我搭配午餐", "如何改善睡眠？", "你记得什么？"], id: \.self) { question in
                Button {
                    draft = question
                    focused = true
                } label: {
                    HStack {
                        Text(question)
                        Spacer()
                        Image(systemName: "arrow.up.left")
                    }
                    .padding()
                    .background(.quaternary, in: RoundedRectangle(cornerRadius: 16))
                }
            }
        }
        .padding(.vertical)
    }

    private func exchange(_ message: ChatMessage) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(message.date, format: .dateTime.month().day().hour().minute())
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
            Text(verbatim: message.question)
                .textSelection(.enabled)
                .padding(12)
                .background(Color.teal.opacity(0.15), in: RoundedRectangle(cornerRadius: 18))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 24)
            Label(message.online ? "在线 AI" : "离线建议", systemImage: "sparkles")
                .font(.caption.bold()).foregroundStyle(.secondary)
            if let answer = message.answer {
                Text(verbatim: answer).textSelection(.enabled)
            } else if message.token == session.waitingFor {
                HStack {
                    ProgressView()
                    Text("等待回复…")
                    Button("停止") { session.cancel() }
                }
            } else {
                Text("未收到回复").foregroundStyle(.secondary)
                Button(online ? "重新确认并发送" : "使用离线建议") {
                    begin(message.question, retry: message)
                }
                .disabled(session.waitingFor != nil)
            }
        }
        .contextMenu {
            Button {
                memoryDraft = MemoryDraft(text: message.question)
            } label: {
                Label("将提问存为记忆", systemImage: "bookmark")
            }
            Button(role: .destructive) {
                if session.waitingFor == message.token { session.cancel() }
                context.delete(message)
                session.save(context)
            } label: {
                Label("删除此轮对话", systemImage: "trash")
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button { settings = true } label: {
                    Label(online ? "在线 AI · 发送前确认" : "离线建议 · 仅在本机",
                          systemImage: online ? "globe" : "iphone")
                }
                .font(.footnote)
                Spacer()
                if draft.count > ChatLogic.messageLimit - 100 {
                    Text("\(draft.count) / \(ChatLogic.messageLimit)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(draft.count > ChatLogic.messageLimit ? Color.red : Color.secondary)
                }
            }
            HStack(alignment: .bottom) {
                TextField("写下问题…", text: $draft, axis: .vertical)
                    .lineLimit(1...5)
                    .textFieldStyle(.roundedBorder)
                    .focused($focused)
                    .accessibilityIdentifier("chat.input")
                Button {
                    if let valid = ChatLogic.clean(draft, limit: ChatLogic.messageLimit) {
                        begin(valid, retry: nil)
                    }
                } label: {
                    Image(systemName: "arrow.up.circle.fill").font(.largeTitle)
                        .frame(minWidth: 44, minHeight: 44)
                }
                .accessibilityLabel("发送")
                .accessibilityIdentifier("chat.send")
                .disabled(session.waitingFor != nil || ChatLogic.clean(draft, limit: ChatLogic.messageLimit) == nil)
            }
        }
        .padding(.horizontal).padding(.vertical, 8)
        .background(.bar)
    }

    private func begin(_ question: String, retry: ChatMessage?) {
        focused = false
        if online {
            let turns = messages.reversed().lazy.compactMap { item -> ChatLogic.Turn? in
                ChatLogic.historyTurn(online: item.online, date: item.date, before: retry?.date,
                                      question: item.question, answer: item.answer)
            }.prefix(ChatLogic.historyLimit)
            proposal = ChatProposal(question: question, retryToken: retry?.token, history: Array(turns.reversed()))
        } else {
            submit(question, retry: retry, request: nil)
        }
    }

    private func submit(_ question: String, retry: ChatMessage?, request: ChatLogic.Request?) {
        if session.send(question, retry: retry, request: request, memory: memories.map(\.text), context: context) {
            if retry == nil {
                draft = ""
                scrollRequest = UUID()
            }
        }
    }
}

private struct ConsentView: View {
    @Environment(\.dismiss) private var dismiss
    let proposal: ChatProposal
    let memories: [ChatMemory]
    let send: (ChatLogic.Request) -> Void
    @State private var includeHistory = false
    @State private var selected: Set<UUID> = []

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(verbatim: proposal.question)
                } header: {
                    Text("本次提问")
                } footer: {
                    Text("将向 OpenAI 发送提问、你勾选的内容和助手说明，使用你的 API 密钥计费。请勿发送健康数据或敏感信息。")
                }
                if !proposal.history.isEmpty {
                    Section {
                        Toggle("附上最近 \(proposal.history.count) 轮在线对话", isOn: $includeHistory)
                        DisclosureGroup("检查在线对话内容") {
                            ForEach(proposal.history.indices, id: \.self) { index in
                                let turn = proposal.history[index]
                                VStack(alignment: .leading, spacing: 8) {
                                    Text(verbatim: turn.question).bold()
                                    Text(verbatim: turn.answer)
                                }
                            }
                        }
                    }
                }
                if !memories.isEmpty {
                    Section("本次附上的记忆") {
                        ForEach(memories, id: \.token) { note in
                            Toggle(isOn: Binding(
                                get: { selected.contains(note.token) },
                                set: { if $0 { selected.insert(note.token) } else { selected.remove(note.token) } }
                            )) { Text(verbatim: note.text) }
                        }
                    }
                }
                Section {
                    Text("模型为 \(ChatLogic.model)。服务商可能按政策保留数据。已发送的内容无法通过清除本机记录撤回。AI 回复可能有误，不能代替医疗建议。")
                        .font(.footnote).foregroundStyle(.secondary)
                    if let policy = URL(string: "https://openai.com/policies/privacy-policy/") {
                        Link("OpenAI 隐私政策", destination: policy)
                    }
                    Button("同意并发送给 OpenAI") {
                        let notes = memories.filter { selected.contains($0.token) }.map(\.text)
                        send(ChatLogic.request(question: proposal.question,
                                               history: includeHistory ? proposal.history : [],
                                               memories: notes))
                    }
                }
            }
            .navigationTitle("确认本次分享")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}
