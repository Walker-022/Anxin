import SwiftUI
import SwiftData

struct WorkoutLog: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @AppStorage("trainingLiveActivityEnabled") private var liveActivity = false
    let draft: WorkoutDraft
    let previous: [String: LiftingMove]
    @State private var moves: [LiftingMove]
    @State private var modal: Editor?
    @State private var abandoning = false
    @State private var errorMessage: String?
    @State private var timerMessage: String?

    private enum Editor: Identifiable {
        case movement
        case log(LiftingMove, LiftingSet?)
        case finish
        var id: String {
            switch self {
            case .movement: "movement"
            case .log(let move, let entry): entry?.id.uuidString ?? move.id.uuidString
            case .finish: "finish"
            }
        }
    }

    init(draft: WorkoutDraft, moves: [LiftingMove], previous: [String: LiftingMove]) {
        self.draft = draft
        self.previous = previous
        _moves = State(initialValue: moves)
    }

    private var setCount: Int { moves.reduce(0) { $0 + $1.sets.count } }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    LabeledContent("开始时间") {
                        Text(draft.date, format: .dateTime.month().day().hour().minute())
                    }
                    LabeledContent("已完成 \(setCount) 组",
                                   value: "\(trainingNumber(moves.reduce(0) { $0 + $1.volume })) kg")
                } footer: {
                    Text("每次完成一组会自动保存。点按组记录可更正，左滑可删除。")
                }
                ForEach(moves) { move in
                    movementSection(move)
                }
                Section {
                    if moves.count < 20 {
                        Button("临时添加动作", systemImage: "plus") { modal = .movement }
                    }
                    Button("放弃训练", role: .destructive) { abandoning = true }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if let end = draft.restUntil {
                    RestBanner(end: end) { seconds in changeRest(seconds: seconds) }
                }
            }
            .navigationTitle(draft.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("收起") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("结束训练") { modal = .finish }.disabled(setCount == 0)
                }
            }
            .sheet(item: $modal, onDismiss: {
                if let timerMessage {
                    errorMessage = timerMessage
                    self.timerMessage = nil
                }
            }) { editor in
                switch editor {
                case .movement:
                    MoveEditor(initial: LiftingMove(name: "")) { move in
                        let updated = moves + [move]
                        guard TrainingMath.valid(updated) else { throw WorkoutData.duplicate }
                        try persist(updated, rest: draft.activeRest)
                    }
                case .log(let move, let entry):
                    SetEditor(move: move, editing: entry, previous: previous[move.historyKey]?.sets.last) { newSet in
                        try record(newSet, for: move, replacing: entry)
                    }
                case .finish:
                    FinishWorkout(start: draft.date, count: setCount) { duration in
                        try finish(minutes: duration)
                    }
                }
            }
            .confirmationDialog("放弃训练将删除本次所有记录。", isPresented: $abandoning, titleVisibility: .visible) {
                Button("放弃训练", role: .destructive) {
                    do { try finish(minutes: nil) }
                    catch { errorMessage = error.localizedDescription }
                }
            }
            .trainingAlert($errorMessage)
        }
    }

    private func movementSection(_ move: LiftingMove) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 6) {
                Text(move.target).font(.subheadline.weight(.medium))
                if let last = previous[move.historyKey], let old = last.sets.last {
                    Text("上次末组 · \(trainingNumber(old.kilograms)) kg × \(old.reps) 次")
                        .font(.caption)
                    if let comparison = move.comparedWith(last) {
                        Text(comparison.advice).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            ForEach(move.sets) { entry in
                Button { modal = .log(move, entry) } label: {
                    LabeledContent("\(trainingNumber(entry.kilograms)) kg × \(entry.reps) 次",
                                   value: "余力 \(entry.reserve) 次")
                }
                .foregroundStyle(.primary)
                .swipeActions(allowsFullSwipe: false) {
                    Button("删除", role: .destructive) { remove(entry, from: move) }
                }
            }
            if move.sets.count < 30 {
                Button("记录一组", systemImage: "plus.circle.fill") { modal = .log(move, nil) }
                    .accessibilityHint(move.name)
            }
        } header: {
            HStack {
                Text(move.name)
                Spacer()
                if move.sets.count >= move.goal { Image(systemName: "checkmark.circle.fill").foregroundStyle(.teal) }
                Text("\(move.sets.count)/\(move.goal) 组")
            }
        }
    }

    private func persist(_ updated: [LiftingMove], rest: TrainingRest?) throws {
        draft.details = try WorkoutData.encode(updated)
        draft.activeRest = rest
        try WorkoutData.save(context)
        moves = updated
    }

    private func record(_ entry: LiftingSet, for move: LiftingMove, replacing old: LiftingSet?) throws {
        var updated = moves
        guard let i = updated.firstIndex(where: { $0.id == move.id }) else { throw WorkoutData.invalid }
        if let old {
            guard let j = updated[i].sets.firstIndex(where: { $0.id == old.id }) else { throw WorkoutData.invalid }
            updated[i].sets[j] = entry
            try persist(updated, rest: draft.activeRest)
        } else {
            updated[i].sets.append(entry)
            let end = move.rest == 0 ? nil : Date().addingTimeInterval(Double(move.rest))
            try persist(updated, rest: end.map { TrainingRest(until: $0, setID: entry.id) })
            do { try syncTimer(end) }
            catch { timerMessage = "实时活动未开启。\(error.localizedDescription)" }
        }
    }

    private func remove(_ entry: LiftingSet, from move: LiftingMove) {
        var updated = moves
        guard let index = updated.firstIndex(where: { $0.id == move.id }) else { return }
        updated[index].sets.removeAll { $0.id == entry.id }
        do {
            let remaining = draft.activeRest?.afterDeleting(entry.id, remaining: updated)
            try persist(updated, rest: remaining)
            if remaining == nil { RestTimer.cancel() }
        } catch { errorMessage = error.localizedDescription }
    }

    private func changeRest(seconds: Int) {
        let rest = draft.activeRest?.extended(by: seconds)
        do {
            draft.activeRest = rest
            try WorkoutData.save(context)
            try syncTimer(rest?.until)
        } catch { errorMessage = error.localizedDescription }
    }

    private func syncTimer(_ end: Date?) throws {
        guard let end, liveActivity else {
            RestTimer.cancel()
            return
        }
        try RestTimer.start(until: end)
    }

    private func finish(minutes: Int?) throws {
        if let minutes {
            let work = moves.filter { !$0.sets.isEmpty }
            let session = try WorkoutSession(date: .now, title: draft.title, durationMinutes: minutes, moves: work)
            context.insert(session)
        }
        context.delete(draft)
        try WorkoutData.save(context)
        RestTimer.cancel()
        dismiss()
    }
}

private struct RestBanner: View {
    let end: Date
    let change: (Int) -> Void

    var body: some View {
        // Text renders its own countdown. Only rebuild the banner at expiry.
        TimelineView(.explicit([Date.now, max(Date.now, end)])) { clock in
            HStack {
                if clock.date < end {
                    Label("休息", systemImage: "timer")
                    Text(timerInterval: clock.date...end, countsDown: true)
                        .monospacedDigit().font(.headline)
                } else {
                    Label("休息结束", systemImage: "checkmark.circle")
                }
                Spacer()
                Button("+30 秒") { change(30) }
                Button("结束") { change(0) }.buttonStyle(.borderedProminent)
            }
            .padding()
            .background(.regularMaterial)
        }
    }
}

private struct SetEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var load: String
    @State private var reps: Int
    @State private var reserve: Int
    @State private var errorMessage: String?
    let move: LiftingMove
    let editing: LiftingSet?
    let submit: (LiftingSet) throws -> Void

    init(move: LiftingMove, editing: LiftingSet?, previous: LiftingSet?, submit: @escaping (LiftingSet) throws -> Void) {
        self.move = move
        self.editing = editing
        self.submit = submit
        let example = editing ?? move.sets.last ?? previous
        _load = State(initialValue: example.map { String($0.kilograms) } ?? "")
        _reps = State(initialValue: example?.reps ?? move.lower)
        _reserve = State(initialValue: example?.reserve ?? 2)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("外加重量（kg）") {
                        TextField("自重填 0", text: $load)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                    }
                    if !load.isEmpty && TrainingMath.load(load) == nil {
                        Text("请输入 0 到 1000 之间的重量，最多两位小数。")
                            .font(.caption).foregroundStyle(.red)
                    }
                    Stepper("完成 \(reps) 次", value: $reps, in: 1...100)
                    Stepper("余力 \(reserve) 次", value: $reserve, in: 0...5)
                } header: {
                    Text(move.target)
                } footer: {
                    Text("使用两只哑铃时填总重量。余力指动作标准时估计还能做几次，5 表示 5 次及以上。")
                }
            }
            .navigationTitle(move.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存这组") {
                        guard let kg = TrainingMath.load(load) else { return }
                        do {
                            try submit(LiftingSet(id: editing?.id ?? UUID(), kilograms: kg, reps: reps, reserve: reserve))
                            dismiss()
                        } catch { errorMessage = error.localizedDescription }
                    }
                    .disabled(TrainingMath.load(load) == nil)
                }
            }
            .trainingAlert($errorMessage)
        }
        .interactiveDismissDisabled()
    }
}

private struct FinishWorkout: View {
    @Environment(\.dismiss) private var dismiss
    @State private var duration: Int
    @State private var errorMessage: String?
    let count: Int
    let submit: (Int) throws -> Void

    init(start: Date, count: Int, submit: @escaping (Int) throws -> Void) {
        _duration = State(initialValue: max(1, min(1440, Int(Date().timeIntervalSince(start) / 60))))
        self.count = count
        self.submit = submit
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("已记录", value: "\(count) 组")
                    Stepper("用时 \(duration) 分钟", value: $duration, in: 1...1440)
                } footer: {
                    Text("按当前完成时间归档。未记录的动作会被略过，请核对训练用时。")
                }
            }
            .navigationTitle("本次训练")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("返回") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存训练") {
                        do { try submit(duration) }
                        catch { errorMessage = error.localizedDescription }
                    }
                }
            }
            .trainingAlert($errorMessage)
        }
        .presentationDetents([.medium, .large])
    }
}
