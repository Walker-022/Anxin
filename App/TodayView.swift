import SwiftUI
import SwiftData

struct TodayView: View {
    @EnvironmentObject private var health: HealthStore
    @State private var breathing = false
    @Binding var tab: Destination
    @Query private var meals: [Meal]
    @Query private var workouts: [WorkoutSession]
    let day: Date
    let report: Bool

    init(day: Date, tab: Binding<Destination>, report: Bool = false) {
        self.day = day
        self.report = report
        _tab = tab
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: day)
        let yesterday = calendar.date(byAdding: .day, value: -1, to: start) ?? start
        let week = calendar.date(byAdding: .day, value: -6, to: start) ?? start
        _meals = Query(filter: #Predicate<Meal> { $0.date >= yesterday })
        _workouts = Query(filter: #Predicate<WorkoutSession> { $0.date >= week })
    }

    var body: some View {
        let current = meals.filter { Calendar.current.isDateInToday($0.date) }.reduce(Nutrition()) { $0 + $1.total }
        let prior = meals.filter { Calendar.current.isDateInYesterday($0.date) }
        let brief = DailyBrief(sleepHours: health.today?.sleepHours,
                               yesterday: prior.isEmpty ? nil : prior.reduce(Nutrition()) { $0 + $1.total },
                               workouts: workouts.count,
                               trainedYesterday: workouts.contains { Calendar.current.isDateInYesterday($0.date) })
        List {
            Section {
                if report {
                    Text(brief.headline).font(.title2.bold())
                    ForEach(brief.details, id: \.self) { Text($0).lineSpacing(5).padding(.vertical, 6) }
                } else {
                    NavigationLink(value: Destination.brief) {
                        VStack(alignment: .leading, spacing: 14) {
                            Label("安心  ·  每日晨报", systemImage: "sunrise.fill").font(.headline)
                            Text(brief.headline).font(.title2.bold())
                            Text("查看睡眠、训练与饮食回顾").font(.subheadline)
                        }.foregroundStyle(.white).padding(.vertical, 14)
                    }.listRowBackground(LinearGradient(colors: [Color(red: 0.02, green: 0.38, blue: 0.38),
                        Color(red: 0.07, green: 0.48, blue: 0.46)], startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            } header: { Text(day, format: .dateTime.month().day().weekday(.wide)) }
            Section {
                NavigationLink(value: Destination.health) {
                    Label("健康与睡眠", systemImage: "heart.fill").foregroundStyle(.pink)
                }
                if health.enabled {
                    LabeledContent("睡眠（含小睡）", value: health.today?.sleepHours.map { String(format: "%.1f 小时", $0) } ?? "暂无")
                    LabeledContent("步数", value: health.today?.steps?.formatted() ?? "暂无")
                    if let kcal = health.today?.activeKcal { LabeledContent("活动能量", value: "\(kcal.formatted(.number.precision(.fractionLength(0)))) 千卡") }
                    if health.loading { ProgressView("更新中") }
                } else { Text("可选择连接 Apple 健康，数据只在本机读取。").foregroundStyle(.secondary) }
            }
            if !report {
                Section { Button("安心一分钟", systemImage: "leaf.fill") { breathing = true } }
                Section("日常记录") {
                    Button { tab = .training } label: {
                        LabeledContent("增肌训练", value: "近 7 天 \(workouts.count) 次")
                    }
                    Button { tab = .diet } label: {
                        LabeledContent("今日饮食", value: current == Nutrition() ? "暂无营养量" : "\(Int(current.kcal.rounded())) 千卡 · 蛋白质 \(Int(current.protein.rounded())) 克")
                    }
                    Button("同步与历史核对", systemImage: "arrow.triangle.2.circlepath") { tab = .sync }
                }
            } else { Text("根据当前记录在本机生成，仅作日常参考。").font(.footnote).foregroundStyle(.secondary) }
        }.navigationTitle(report ? "每日晨报" : "今天")
        .refreshable { await health.refresh() }
    }
}

private struct CalmMinute: View {
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var start: Date?
    @State private var elapsed: TimeInterval = 0
    @Environment(\.scenePhase) private var phase

    var body: some View {
        TimelineView(.periodic(from: .now, by: reduced || start == nil ? 1.0 : 0.05)) { clock in
            let seconds = min(60, elapsed + max(0, start.map { clock.date.timeIntervalSince($0) } ?? 0))
            let position = seconds.truncatingRemainder(dividingBy: 10)
            let scale = position < 4 ? position / 4 : (10 - position) / 6
            VStack(spacing: 24) {
                Text("安心一分钟").font(.title.bold())
                ZStack {
                    Circle().stroke(.teal.opacity(0.22), lineWidth: 1)
                    Circle().fill(RadialGradient(colors: [.mint.opacity(0.55), .teal.opacity(0.12)], center: .center, startRadius: 0, endRadius: 135))
                        .scaleEffect(reduced ? 1 : 0.68 + 0.32 * scale)
                    VStack(spacing: 10) {
                        Image(systemName: "leaf.fill").font(.largeTitle).foregroundStyle(.teal)
                        Text(seconds >= 60 ? "完成了" : start == nil ? "放松肩膀" : position < 4 ? "轻轻吸气" : "缓缓呼气")
                            .font(.title2.bold())
                        Text("\(Int(ceil(60 - seconds))) 秒").monospacedDigit()
                    }
                }.frame(maxWidth: 280, maxHeight: 280).aspectRatio(1, contentMode: .fit)
                Text("跟随自己的节奏，不舒服时随时停下。").font(.subheadline).foregroundStyle(.secondary)
                Button(seconds >= 60 ? "再来一次" : start == nil ? (elapsed > 0 ? "继续" : "开始") : "暂停") {
                    if seconds >= 60 { elapsed = 0; start = .now }
                    else if start == nil { start = .now }
                    else { elapsed = seconds; start = nil }
                }.buttonStyle(.borderedProminent).controlSize(.large)
            }
            .onChange(of: seconds >= 60) { _, done in if done { elapsed = 60; start = nil } }
        }
        .onChange(of: phase) { _, next in
            if next != .active, let began = start {
                elapsed = min(60, elapsed + max(0, Date.now.timeIntervalSince(began)))
                start = nil
            }
        }
        .padding().presentationDetents([.large]).presentationDragIndicator(.visible)
    }
}
