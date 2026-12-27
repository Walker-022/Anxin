import SwiftUI
import SwiftData
import Charts

struct TrainingView: View {
    @Environment(\.modelContext) private var context
    @Query(sort: \WorkoutSession.date, order: .reverse) private var sessions: [WorkoutSession]
    @Query(sort: \WorkoutPlan.title) private var plans: [WorkoutPlan]
    @Query(sort: \WorkoutDraft.date, order: .reverse) private var drafts: [WorkoutDraft]
    @AppStorage("trainingLiveActivityEnabled") private var liveActivity = false
    @State private var modal: Screen?
    @State private var deletion: Deletion?
    @State private var errorMessage: String?

    private enum Screen: Identifiable {
        case plan(WorkoutPlan?, String, [LiftingMove])
        case train(WorkoutDraft, [LiftingMove], [String: LiftingMove])
        case review(WorkoutSession, [LiftingMove], RecordedWorkout?)

        var id: Int {
            switch self {
            case .plan: 0
            case .train: 1
            case .review: 2
            }
        }
    }

    private enum Deletion {
        case plan(WorkoutPlan), draft(WorkoutDraft), session(WorkoutSession)

        var title: String {
            switch self {
            case .plan: "删除这个计划？已完成的训练会保留。"
            case .draft: "放弃本次训练？已记录的组将被删除。"
            case .session: "删除这次训练和所有组记录？"
            }
        }
    }

    var body: some View {
        List {
            ForEach(drafts) { draft in
                Section("进行中") {
                    Button { perform { try resume(draft) } } label: {
                        HStack {
                            Image(systemName: "play.circle.fill").font(.title)
                            VStack(alignment: .leading, spacing: 4) {
                                Text(draft.title).font(.headline)
                                Text(draft.date, format: .dateTime.month().day().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            Text("继续")
                        }
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("放弃", role: .destructive) { deletion = .draft(draft) }
                    }
                }
            }
            TimelineView(.everyMinute) { clock in
                WeeklyTraining(sessions: sessions, now: clock.date)
            }
            if !plans.isEmpty {
                Section("我的计划") {
                    ForEach(plans) { plan in
                        Button {
                            perform { modal = .plan(plan, plan.title, try WorkoutData.decode(plan.details)) }
                        } label: {
                            Label(plan.title, systemImage: "list.bullet.rectangle")
                        }
                        .swipeActions(allowsFullSwipe: false) {
                            Button("删除", role: .destructive) { deletion = .plan(plan) }
                        }
                    }
                }
            }
            Section {
                ForEach(WorkoutTemplate.presets) { preset in
                    Button { modal = .plan(nil, preset.title, preset.moves) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(preset.title).font(.headline)
                            Text(preset.moves.map(\.name).joined(separator: " · "))
                                .foregroundStyle(.secondary).font(.subheadline)
                        }
                        .padding(.vertical, 5)
                    }
                }
            } header: {
                Text("增肌模板")
            } footer: {
                Text("点击预览并调整动作。训练前请热身，根据恢复情况安排休息。如有疼痛或不适，请停止训练。")
            }
            Section {
                Toggle("组间休息实时活动", isOn: $liveActivity)
                    .onChange(of: liveActivity) { _, enabled in
                        if !enabled { RestTimer.cancel() }
                    }
            } footer: {
                Text("开启后，下次记录一组时会在锁屏及支持灵动岛的机型上显示倒计时。仅显示计时信息。")
            }
            Section("训练历史") {
                if sessions.isEmpty {
                    Text("从上方选择一个模板，或点右上角新建计划。")
                        .foregroundStyle(.secondary)
                }
                ForEach(sessions) { session in
                    Button {
                        perform {
                            let history = try session.recordedHistory()
                            let moves: [LiftingMove] = session.setCount == 0 || history != nil ? [] : try WorkoutData.decode(session.details)
                            modal = .review(session, moves, history)
                        }
                    } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(session.title).font(.headline)
                            if session.isRecordedHistory { Text(session.date, style: .date) }
                            else { Text(session.date, format: .dateTime.year().month().day().hour().minute()) }
                            if session.setCount > 0 { Text("\(session.setCount) 组 · \(trainingNumber(session.volume)) kg") }
                            else { Text("未记录组数") }
                            if session.durationMinutes > 0 { Text("\(session.durationMinutes) 分钟") }
                        }
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    }
                    .swipeActions(allowsFullSwipe: false) {
                        Button("删除", role: .destructive) { deletion = .session(session) }
                    }
                }
            }
        }
        .navigationTitle("增肌训练")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("新建计划", systemImage: "plus") { modal = .plan(nil, "", []) }
            }
        }
        .sheet(item: $modal) { screen in
            switch screen {
            case .plan(let plan, let title, let moves):
                PlanEditor(plan: plan, title: title, moves: moves, canStart: drafts.isEmpty) { name, items in
                    let draft = try WorkoutDraft(title: name, moves: items)
                    context.insert(draft)
                    try WorkoutData.save(context)
                    try resume(draft)
                }
            case .train(let draft, let moves, let previous):
                WorkoutLog(draft: draft, moves: moves, previous: previous)
            case .review(let session, let moves, let history):
                WorkoutSummary(session: session, moves: moves, history: history)
            }
        }
        .confirmationDialog(deletion?.title ?? "", isPresented: Binding(
            get: { deletion != nil }, set: { if !$0 { deletion = nil } }
        ), titleVisibility: .visible, presenting: deletion) { item in
            Button("确认删除", role: .destructive) {
                perform {
                    switch item {
                    case .session(let session):
                        if let key = session.syncID { context.insert(RemovedRecord(key: key, revision: session.revision)) }
                        context.delete(session)
                    case .draft(let draft): context.delete(draft)
                    case .plan(let plan): context.delete(plan)
                    }
                    try WorkoutData.save(context)
                    if case .draft = item { RestTimer.cancel() }
                }
            }
            Button("取消", role: .cancel) {}
        }
        .trainingAlert($errorMessage)
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() }
        catch { errorMessage = error.localizedDescription }
    }

    private func resume(_ draft: WorkoutDraft) throws {
        let moves = try WorkoutData.decode(draft.details)
        var previous: [String: LiftingMove] = [:]
        // Decode a bounded history only when opening the log, never while scrolling.
        for session in sessions.lazy.filter({ !$0.isRecordedHistory }).prefix(20) {
            guard let prior = try? WorkoutData.decode(session.details) else { continue }
            for move in prior where !move.sets.isEmpty && previous[move.historyKey] == nil {
                previous[move.historyKey] = move
            }
        }
        modal = .train(draft, moves, previous)
    }
}

private struct WeeklyTraining: View {
    let sessions: [WorkoutSession]
    let now: Date

    var body: some View {
        let start = Calendar.current.date(byAdding: .day, value: -7, to: now) ?? .distantPast
        let recent = sessions.prefix { $0.date >= start }
        let days = TrainingMath.week(recent.map { (date: $0.date, volume: $0.volume) }, through: now)
        let sets = recent.filter { $0.date >= (days.first?.date ?? now) && $0.date <= now }
            .reduce(0) { $0 + $1.setCount }
        VStack(alignment: .leading, spacing: 8) {
            Label("近 7 天 · \(sets) 组", systemImage: "dumbbell.fill")
                .font(.subheadline.weight(.medium)).foregroundStyle(.secondary)
            Text("\(trainingNumber(days.reduce(0) { $0 + $1.volume })) kg")
                .font(.title.bold()).monospacedDigit()
            Chart(days, id: \.date) { day in
                BarMark(x: .value("日期", day.date, unit: .day), y: .value("训练量（kg）", day.volume))
                    .foregroundStyle(Color.teal.gradient).cornerRadius(4)
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.day())
                }
            }
            .frame(height: 115)
            Text("训练量按每组外加重量 × 次数累计，自重组只计组数。")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.vertical, 8)
    }
}

private struct WorkoutSummary: View {
    @Environment(\.dismiss) private var dismiss
    let session: WorkoutSession
    let moves: [LiftingMove]
    let history: RecordedWorkout?

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if history?.dateOnly == true { Text(session.date, style: .date) }
                    else { Text(session.date, format: .dateTime.year().month().day().hour().minute()) }
                    LabeledContent("用时", value: session.durationMinutes > 0 ? "\(session.durationMinutes) 分钟" : "未记录")
                    LabeledContent("总训练量", value: session.setCount == 0 ? "未记录" : "\(trainingNumber(session.volume)) kg")
                }
                if let history {
                    Section {
                        Text("按原始重量和次数统计，不自动翻倍。自重与计时组只计组数。导入的历史组不参与加重建议。")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(history.exercises.indices, id: \.self) { index in
                        let move = history.exercises[index]
                        Section(move.name) {
                            Text(move.basis).font(.caption).foregroundStyle(.secondary)
                            ForEach(move.sets.indices, id: \.self) { i in
                                LabeledContent("第 \(i + 1) 组", value: move.sets[i].label)
                            }
                        }
                    }
                }
                ForEach(moves) { move in
                    Section(move.name) {
                        ForEach(move.sets) { entry in
                            LabeledContent("\(trainingNumber(entry.kilograms)) kg × \(entry.reps) 次",
                                           value: "余力 \(entry.reserve) 次")
                        }
                        Label(move.advice, systemImage: "lightbulb")
                            .font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle(session.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

extension View {
    func trainingAlert(_ message: Binding<String?>) -> some View {
        alert("训练提示", isPresented: Binding(
            get: { message.wrappedValue != nil },
            set: { if !$0 { message.wrappedValue = nil } }
        )) {
            Button("知道了", role: .cancel) {}
        } message: {
            Text(message.wrappedValue ?? "")
        }
    }
}
