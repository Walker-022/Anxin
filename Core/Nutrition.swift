import Foundation

struct Nutrition: Equatable, Codable {
    var kcal = 0.0
    var protein = 0.0
    var carbs = 0.0
    var fat = 0.0

    static func + (l: Self, r: Self) -> Self {
        Self(kcal: l.kcal + r.kcal, protein: l.protein + r.protein,
             carbs: l.carbs + r.carbs, fat: l.fat + r.fat)
    }

    func scaled(by factor: Double) -> Self {
        Self(kcal: kcal * factor, protein: protein * factor, carbs: carbs * factor, fat: fat * factor)
    }

    var valid: Bool {
        (0...20000).contains(kcal) && [protein, carbs, fat].allSatisfy { (0...2000).contains($0) }
            && (kcal + protein + carbs + fat > 0)
    }

    static func parse(_ text: String) -> Double? {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: ",", with: ".")
        guard !value.isEmpty else { return 0 }
        guard value.allSatisfy({ "0123456789.".contains($0) }),
              let number = Double(value), number.isFinite else { return nil }
        return number
    }

    static func week(ending date: Date, entries: [(Date, Self)], calendar: Calendar = .current) -> [(day: Date, total: Self)] {
        let end = calendar.startOfDay(for: date)
        let sums = entries.reduce(into: [Date: Self]()) { result, pair in
            let day = calendar.startOfDay(for: pair.0)
            result[day] = (result[day] ?? Self()) + pair.1
        }
        return (-6...0).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: end) else { return nil }
            return (day, sums[day] ?? Self())
        }
    }
}

struct FoodPortion: Identifiable {
    var id: String { name }
    let name: String
    let perHundred: Nutrition
    // Rounded reference values, edible portions only. Users can override using labels.
    static let examples = [
        FoodPortion(name: "白米饭（熟）", perHundred: Nutrition(kcal: 116, protein: 2.6, carbs: 25.9, fat: 0.3)),
        FoodPortion(name: "鸡胸肉（熟）", perHundred: Nutrition(kcal: 165, protein: 31, carbs: 0, fat: 3.6)),
        FoodPortion(name: "水煮蛋", perHundred: Nutrition(kcal: 155, protein: 12.6, carbs: 1.1, fat: 10.6)),
        FoodPortion(name: "全脂牛奶", perHundred: Nutrition(kcal: 61, protein: 3.2, carbs: 4.8, fat: 3.3)),
        FoodPortion(name: "燕麦片（干）", perHundred: Nutrition(kcal: 379, protein: 13.2, carbs: 67.7, fat: 6.5)),
        FoodPortion(name: "香蕉", perHundred: Nutrition(kcal: 89, protein: 1.1, carbs: 22.8, fat: 0.3)),
        FoodPortion(name: "北豆腐", perHundred: Nutrition(kcal: 116, protein: 9.2, carbs: 3, fat: 8.1)),
        FoodPortion(name: "西兰花（熟）", perHundred: Nutrition(kcal: 35, protein: 2.4, carbs: 7.2, fat: 0.4))
    ]
}

/// Follow the local day by default, but leave a deliberately selected past day alone.
struct MealDay {
    private(set) var date: Date
    private var followsToday = true

    init(now: Date = .now) { date = now }

    mutating func select(_ day: Date, now: Date = .now, calendar: Calendar = .current) {
        followsToday = day >= calendar.startOfDay(for: now)
        date = followsToday ? now : day
    }

    mutating func refresh(now: Date = .now, calendar: Calendar = .current) {
        if followsToday || date >= calendar.startOfDay(for: now) {
            date = now
            followsToday = true
        }
    }
}

/// The database always stores serving totals. A weight enables editing the original label.
struct MealInput {
    var values: [String] { didSet { if values != oldValue { original = nil } } }
    var grams: String { didSet { if grams != oldValue { original = nil } } }
    private(set) var perHundred: Bool
    // Keep exact stored totals across display-only toggles and name edits.
    private var original: Nutrition?

    init(total: Nutrition? = nil, weight: Double? = nil) {
        values = total.map(Self.fields) ?? Array(repeating: "", count: 4)
        grams = "100"
        perHundred = false
        original = total
        if let weight, Self.validWeight(weight) {
            grams = Self.decimal(weight)
            _ = switchMode(true)
        }
    }

    private static func decimal(_ value: Double) -> String {
        value.formatted(.number.locale(Locale(identifier: "en_US_POSIX"))
            .grouping(.never).precision(.fractionLength(0...10)))
    }

    private static func fields(_ value: Nutrition) -> [String] {
        [value.kcal, value.protein, value.carbs, value.fat].map(decimal)
    }

    private static func validWeight(_ value: Double) -> Bool {
        (0.01...10000).contains(value)
    }

    var weight: Double? {
        guard let value = Nutrition.parse(grams), Self.validWeight(value) else { return nil }
        return value
    }

    private var entered: Nutrition? {
        let numbers = values.compactMap(Nutrition.parse)
        guard numbers.count == 4 else { return nil }
        return Nutrition(kcal: numbers[0], protein: numbers[1], carbs: numbers[2], fat: numbers[3])
    }

    var total: Nutrition? {
        if let original { return original.valid ? original : nil }
        guard var result = entered else { return nil }
        if perHundred {
            guard let weight else { return nil }
            result = result.scaled(by: weight / 100)
        }
        return result.valid ? result : nil
    }

    mutating func switchMode(_ requested: Bool) -> Bool {
        guard requested != perHundred else { return true }
        guard let weight, let entered else { return false }
        let preserved = total
        if weight != 100 {
            let converted = entered.scaled(by: requested ? 100 / weight : weight / 100)
            let fields = Self.fields(converted)
            guard fields.allSatisfy({ Nutrition.parse($0) != nil }) else { return false }
            values = zip(values, fields).map { $0.isEmpty ? "" : $1 }
        }
        perHundred = requested
        original = preserved
        return true
    }
}
