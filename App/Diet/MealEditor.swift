import SwiftUI
import SwiftData

struct MealEditor: View {
    let date: Date
    let meal: Meal?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var category: String
    @State private var name: String
    @State private var input: MealInput
    @State private var conversionFailed = false
    @State private var saveFailed = false
    private let labels = ["能量（千卡）", "蛋白质（克）", "碳水化合物（克）", "脂肪（克）"]

    init(date: Date, meal: Meal? = nil) {
        self.date = date
        self.meal = meal
        let hour = Calendar.current.component(.hour, from: .now)
        _category = State(initialValue: meal?.category ?? (hour < 11 ? "早餐" : hour < 16 ? "午餐" : "晚餐"))
        _name = State(initialValue: meal?.name ?? "")
        _input = State(initialValue: MealInput(total: meal?.total, weight: meal?.portionGrams))
    }

    private var total: Nutrition? { input.total }

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("餐次", selection: $category) {
                        ForEach(mealCategories, id: \.self) { Text($0) }
                    }.pickerStyle(.segmented)
                    TextField("食物或餐点名称", text: $name).accessibilityIdentifier("meal.name")
                    Menu("从常用食物填入", systemImage: "list.bullet") {
                        ForEach(FoodPortion.examples) { item in
                            Button(item.name) {
                                name = item.name
                                input = MealInput(total: item.perHundred, weight: 100)
                            }
                        }
                    }
                } header: { Text(date, format: .dateTime.year().month().day()) }
                footer: { Text("常用食物为估算值，可按标签修正。切换填写方式会自动换算。按每 100 克保存时会同时记录份量。") }
                Section {
                    Picker("填写方式", selection: Binding(
                        get: { input.perHundred },
                        set: { if !input.switchMode($0) { conversionFailed = true } }
                    )) {
                        Text("整份").tag(false)
                        Text("每 100 克").tag(true)
                    }.pickerStyle(.segmented)
                    if input.perHundred {
                        LabeledContent("实际份量（克）") { TextField("100", text: $input.grams) }
                    }
                    ForEach(labels.indices, id: \.self) { index in
                        LabeledContent(labels[index]) {
                            TextField("0", text: $input.values[index])
                                .accessibilityLabel(labels[index]).accessibilityIdentifier("meal.\(index)")
                        }
                    }
                } footer: {
                    if input.perHundred && input.weight == nil {
                        Text("实际份量应在 0.01 至 10000 克之间。").foregroundStyle(.red)
                    } else if let total {
                        Text("整份合计 \(total.kcal, specifier: "%.0f") 千卡 · 蛋白质 \(total.protein, specifier: "%.1f") 克")
                    } else {
                        Text("至少填写一项正数。请检查小数点、份量和单位，未填项目按 0 计算。")
                    }
                }.keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                if trimmed.count > 80 { Text("名称最多 80 个字符").foregroundStyle(.red) }
            }
            .navigationTitle(meal == nil ? "记一餐" : "修改饮食").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存", action: save).accessibilityIdentifier("meal.save")
                        .disabled(trimmed.isEmpty || trimmed.count > 80 || total == nil)
                }
            }
            .alert("请先检查份量和营养数值，再切换填写方式", isPresented: $conversionFailed) { Button("好") {} }
            .alert("未能保存，请检查可用空间后重试", isPresented: $saveFailed) { Button("好") {} }
        }
    }

    private func save() {
        guard let total else { return }
        let weight = input.perHundred ? input.weight : nil
        if let meal {
            meal.revision = JournalRecord.stamp(after: meal.revision)
            meal.name = trimmed
            meal.category = category
            meal.kcal = total.kcal
            meal.protein = total.protein
            meal.carbs = total.carbs
            meal.fat = total.fat
            meal.portionGrams = weight
        } else {
            context.insert(Meal(date: date, category: category, name: trimmed, total: total, portionGrams: weight))
        }
        do { try context.save(); dismiss() }
        catch { context.rollback(); saveFailed = true }
    }
}
