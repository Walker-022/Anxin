import SwiftUI
import SwiftData

struct PlanEditor: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    let plan: WorkoutPlan?
    let canStart: Bool
    let start: (String, [LiftingMove]) throws -> Void
    @State private var title: String
    @State private var moves: [LiftingMove]
    @State private var editing: LiftingMove?
    @State private var errorMessage: String?

    init(plan: WorkoutPlan?, title: String, moves: [LiftingMove], canStart: Bool,
         start: @escaping (String, [LiftingMove]) throws -> Void) {
        self.plan = plan
        self.canStart = canStart
        self.start = start
        _title = State(initialValue: title)
        _moves = State(initialValue: moves)
    }

    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var valid: Bool { (1...40).contains(name.count) && TrainingMath.valid(moves) }

    var body: some View {
        NavigationStack {
            Form {
                Section("计划名称") {
                    TextField("例如：全身力量 A", text: $title)
                    if name.count > 40 { Text("最多 40 个字").foregroundStyle(.red) }
                }
                Section {
                    ForEach(moves) { move in
                        Button { editing = move } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(move.name)
                                Text(move.target).font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .foregroundStyle(.primary)
                    }
                    .onDelete { moves.remove(atOffsets: $0) }
                    .onMove { moves.move(fromOffsets: $0, toOffset: $1) }
                    if moves.count < 20 {
                        Button("添加动作", systemImage: "plus.circle") {
                            editing = LiftingMove(name: "")
                        }
                    }
                } header: {
                    HStack {
                        Text("动作 · \(moves.reduce(0) { $0 + $1.goal }) 组")
                        Spacer()
                        if !moves.isEmpty { EditButton() }
                    }
                } footer: {
                    Text("点按动作调整目标和休息时间，左滑可删除。最多添加 20 个动作。")
                }
                Section {
                    Button { run() } label: {
                        Label("开始训练", systemImage: "play.fill")
                            .font(.headline).frame(maxWidth: .infinity)
                    }
                    .disabled(!canStart || !valid)
                } footer: {
                    if canStart {
                        Text("直接开始仅用于本次训练。若要保留计划，请先在右上角保存。")
                    } else {
                        Text("请先完成或放弃进行中的训练，再开始新训练。")
                    }
                }
            }
            .navigationTitle(plan == nil ? "训练计划" : "编辑计划")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(plan == nil ? "保存计划" : "保存") { save() }.disabled(!valid)
                }
            }
            .sheet(item: $editing) { item in
                MoveEditor(initial: item) { updated in
                    var changes = moves
                    if let index = changes.firstIndex(where: { $0.id == updated.id }) {
                        changes[index] = updated
                    } else {
                        changes.append(updated)
                    }
                    guard TrainingMath.valid(changes) else { throw WorkoutData.duplicate }
                    moves = changes
                }
            }
            .trainingAlert($errorMessage)
        }
        .interactiveDismissDisabled()
    }

    private func run() {
        guard canStart && valid else { return }
        do { try start(name, moves) }
        catch { errorMessage = error.localizedDescription }
    }

    private func save() {
        guard valid else { return }
        do {
            if let plan {
                plan.details = try WorkoutData.encode(moves)
                plan.title = name
            } else {
                context.insert(try WorkoutPlan(title: name, moves: moves))
            }
            try WorkoutData.save(context)
            dismiss()
        } catch { errorMessage = error.localizedDescription }
    }
}

struct MoveEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State private var move: LiftingMove
    @State private var errorMessage: String?
    let submit: (LiftingMove) throws -> Void

    init(initial: LiftingMove, submit: @escaping (LiftingMove) throws -> Void) {
        _move = State(initialValue: initial)
        self.submit = submit
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("动作名称") {
                    TextField("例如：杠铃卧推", text: $move.name)
                    if move.name.count > 30 { Text("最多 30 个字").foregroundStyle(.red) }
                }
                Section("训练目标") {
                    Stepper("工作组 \(move.goal) 组", value: $move.goal, in: 1...10)
                    Stepper("每组至少 \(move.lower) 次", value: $move.lower, in: 1...move.upper)
                    Stepper("每组至多 \(move.upper) 次", value: $move.upper, in: move.lower...30)
                }
                Section {
                    Stepper(move.rest == 0 ? "不计时" : "组间休息 \(move.rest) 秒",
                            value: $move.rest, in: 0...600, step: 15)
                } footer: {
                    Text("记录一组后自动开始倒计时。设为 0 秒可关闭。")
                }
            }
            .navigationTitle("动作设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        move.name = move.name.trimmingCharacters(in: .whitespacesAndNewlines)
                        do {
                            try submit(move)
                            dismiss()
                        } catch { errorMessage = error.localizedDescription }
                    }
                    .disabled(!move.valid)
                }
            }
            .trainingAlert($errorMessage)
        }
        .interactiveDismissDisabled()
    }
}
