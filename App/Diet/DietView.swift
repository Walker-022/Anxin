import SwiftUI
import SwiftData
import Charts

@Model
final class Meal {
    var syncID: UUID?
    var revision: Int64?
    var date: Date
    var category: String
    var name: String
    var kcal: Double
    var protein: Double
    var carbs: Double
    var fat: Double
    var portionGrams: Double?

    var total: Nutrition { Nutrition(kcal: kcal, protein: protein, carbs: carbs, fat: fat) }

    init(date: Date, category: String, name: String, total: Nutrition, portionGrams: Double? = nil) {
        self.date = date
        self.category = category
        self.name = name
        self.kcal = total.kcal
        self.protein = total.protein
        self.carbs = total.carbs
        self.fat = total.fat
        self.portionGrams = portionGrams
    }
}

let mealCategories = JournalRecord.categories

struct DietView: View {
    private struct MealSheet: Identifiable {
        let id = UUID()
        let date: Date
        var meal: Meal? = nil
    }

    @Environment(\.scenePhase) private var phase
    @State private var day = MealDay()
    @Environment(\.modelContext) private var context
    @State private var draft: MealSheet?
    @State private var deletion: Meal?
    @State private var failed = false
    @State private var goals = false

    var body: some View {
        List {
            DatePicker("记录日期", selection: Binding(get: { day.date }, set: { day.select($0) }), in: ...Date.now, displayedComponents: .date)
            DietWeek(date: day.date, add: startMeal, edit: { meal in
                draft = MealSheet(date: meal.date, meal: meal)
            }, delete: { deletion = $0 })
        }
        .navigationTitle("饮食")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("饮食目标", systemImage: "scope") { goals = true }
                Button("记录饮食", systemImage: "plus") { startMeal() }
                    .accessibilityIdentifier("diet.add")
            }
        }
        // Keep presentation on the screen, independent of which list sections are visible.
        .sheet(item: $draft) { MealEditor(date: $0.date, meal: $0.meal) }
        .sheet(isPresented: $goals) { GoalEditor() }
        .alert("删除这条饮食记录？", isPresented: Binding(get: { deletion != nil }, set: { if !$0 { deletion = nil } }),
               presenting: deletion) { meal in
            Button("删除", role: .destructive) {
                if let key = meal.syncID { context.insert(RemovedRecord(key: key, revision: meal.revision)) }
                context.delete(meal)
                do { try context.save() } catch { context.rollback(); failed = true }
            }
            Button("取消", role: .cancel) {}
        }
        .alert("删除失败，记录已保留", isPresented: $failed) { Button("好") {} }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in day.refresh() }
        .onChange(of: phase, initial: true) { _, state in
            if state == .active { day.refresh() }
        }
    }

    private func startMeal() {
        day.refresh()
        draft = MealSheet(date: day.date)
    }
}

private struct DietWeek: View {
    let date: Date
    let add: () -> Void
    let edit: (Meal) -> Void
    let delete: (Meal) -> Void
    @Query private var meals: [Meal]
    @AppStorage("energyGoal") private var energy = 0
    @AppStorage("proteinGoal") private var protein = 0
    @State private var metric = 0

    init(date: Date, add: @escaping () -> Void,
         edit: @escaping (Meal) -> Void, delete: @escaping (Meal) -> Void) {
        self.date = date
        self.add = add
        self.edit = edit
        self.delete = delete
        let calendar = Calendar.current
        let day = calendar.startOfDay(for: date)
        let start = calendar.date(byAdding: .day, value: -6, to: day) ?? day
        let end = calendar.date(byAdding: .day, value: 1, to: day) ?? date
        _meals = Query(filter: #Predicate<Meal> { $0.date >= start && $0.date < end },
                       sort: \.date, order: .reverse)
    }

    var body: some View {
        let entries = meals.filter { Calendar.current.isDate($0.date, inSameDayAs: date) }
        let total = entries.reduce(Nutrition()) { $0 + $1.total }
        let week = Nutrition.week(ending: date, entries: meals.map { ($0.date, $0.total) })
        Section("已记录") {
            VStack(alignment: .leading, spacing: 16) {
                intake("能量", total.kcal, energy, "千卡", .orange)
                intake("蛋白质", total.protein, protein, "克", .teal)
                Text("碳水 \(total.carbs, specifier: "%.1f") 克 · 脂肪 \(total.fat, specifier: "%.1f") 克")
                    .font(.subheadline).foregroundStyle(.secondary)
                if entries.contains(where: { !$0.total.valid }) { Text("合计仅含已填写营养量的餐点。").font(.caption) }
            }.padding(.vertical, 6)
        }
        Section {
            if entries.isEmpty {
                ContentUnavailableView("这一天还没有记录", systemImage: "fork.knife",
                                       description: Text("选择常用食物，或按包装标签填写。"))
            }
            ForEach(entries) { meal in
                Button { edit(meal) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("\(meal.category) · \(meal.name)").foregroundStyle(.primary)
                        if let grams = meal.portionGrams {
                            Text("\(grams.formatted()) 克").font(.caption).foregroundStyle(.secondary)
                        }
                        if !meal.total.valid { Text("未记录营养量").font(.caption).foregroundStyle(.secondary) }
                        else { Text("\(meal.kcal, specifier: "%.0f") 千卡 · 蛋白质 \(meal.protein, specifier: "%.1f") 克")
                            .font(.subheadline).foregroundStyle(.secondary) }
                    }
                }.buttonStyle(.plain)
                 .accessibilityIdentifier("diet.mealRow")
                 .swipeActions {
                     Button("删除", role: .destructive) { delete(meal) }
                 }
            }
            Button("记一餐", systemImage: "plus.circle.fill") { add() }
        }
        Section {
            Picker("营养素", selection: $metric) {
                Text("能量（千卡）").tag(0)
                Text("蛋白质（克）").tag(1)
            }.pickerStyle(.segmented)
            Chart(week, id: \.day) { item in
                BarMark(x: .value("日期", item.day, unit: .day),
                        y: .value(metric == 0 ? "千卡" : "克", metric == 0 ? item.total.kcal : item.total.protein))
                    .foregroundStyle(metric == 0 ? Color.orange : Color.teal)
                    .cornerRadius(5)
            }.chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.day()) }
            }.frame(height: 145)
        } header: { Text("截至所选日期的 7 天") } footer: { Text("图表统计已记录的总量，空白不代表没有进食。") }

    }

    private func intake(_ name: String, _ amount: Double, _ goal: Int, _ unit: String, _ color: Color) -> some View {
        VStack(spacing: 5) {
            LabeledContent(name, value: "\(amount.formatted(.number.precision(.fractionLength(0...1))))\(goal > 0 ? " / \(goal)" : "") \(unit)")
            if goal > 0 {
                ProgressView(value: min(amount / Double(goal), 1)).tint(color)
                    .accessibilityLabel(name)
            }
        }
    }
}

private struct GoalEditor: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("energyGoal") private var energy = 0
    @AppStorage("proteinGoal") private var protein = 0
    @State private var kcal = ""
    @State private var grams = ""

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("能量（千卡）") { TextField("未设", text: $kcal) }
                    LabeledContent("蛋白质（克）") { TextField("未设", text: $grams) }
                } footer: { Text("填写个人每日目标，留空即可关闭。请输入整数，能量上限 20000，蛋白质上限 2000。这里的上限仅用于校验输入。") }
            }.keyboardType(.numberPad).multilineTextAlignment(.trailing)
            .navigationTitle("饮食目标").navigationBarTitleDisplayMode(.inline)
            .onAppear {
                kcal = energy == 0 ? "" : String(energy)
                grams = protein == 0 ? "" : String(protein)
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    let e = kcal.isEmpty ? 0 : Int(kcal) ?? -1
                    let p = grams.isEmpty ? 0 : Int(grams) ?? -1
                    Button("保存") { energy = e; protein = p; dismiss() }
                        .disabled(!(0...20000).contains(e) || !(0...2000).contains(p))
                }
            }
        }
    }
}
