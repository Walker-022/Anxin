import SwiftUI
import Charts

struct HealthView: View {
    @EnvironmentObject private var health: HealthStore
    @State private var confirming = false

    var body: some View {
        List {
            if health.loading {
                ProgressView("正在读取健康数据…")
            }
            if let message = health.message {
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.secondary)
            }
            if !health.available {
                ContentUnavailableView(
                    "无法访问 Apple 健康", systemImage: "heart.slash",
                    description: Text("请在支持「健康」的设备上使用，或检查系统限制。")
                )
            } else if !health.enabled {
                introduction
            } else if health.days.contains(where: { $0.hasValues }) {
                HealthTrends(days: health.days)
                    .privacySensitive()
            } else if !health.loading {
                ContentUnavailableView {
                    Label("暂无可读记录", systemImage: "heart.text.square")
                } description: {
                    Text("近 14 天没有记录或未允许读取。请在「健康」App 中轻点头像，找到「App 与服务」中的「安心」并检查权限。")
                } actions: {
                    Button("重新读取") { Task { await health.refresh() } }
                }
            }
            if health.enabled {
                Section {
                    Button("停止读取并清除缓存", role: .destructive) { confirming = true }
                        .confirmationDialog("停止读取 Apple 健康？", isPresented: $confirming, titleVisibility: .visible) {
                            Button("停止读取", role: .destructive) { health.reset() }
                            Button("取消", role: .cancel) {}
                        } message: {
                            Text("不会删除「健康」中的记录。如需撤销系统权限，请在「健康」App 中关闭授权。")
                        }
                } footer: {
                    Text("仅在内存中处理。可在「健康」App 的个人头像 → App 与服务 → 安心中调整各项权限。")
                }
            }
        }
        .navigationTitle("健康与睡眠")
        .refreshable { await health.refresh() }
        .task { if health.days.isEmpty { await health.refresh() } }
    }

    private var introduction: some View {
        Section {
            VStack(alignment: .leading, spacing: 16) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 50))
                    .foregroundStyle(.pink)
                    .accessibilityHidden(true)
                Text("从睡眠看日常节奏").font(.title2.bold())
                Text("连接 Apple 健康，查看近 14 天的睡眠阶段、步数、活动能量和体重趋势。晨报也会显示可用的健康数据。")
                Label("可单独选择允许读取的项目", systemImage: "checklist")
                Label("只读记录，保留在本机内存中", systemImage: "lock.shield")
                Button {
                    Task { await health.connect() }
                } label: {
                    Text("选择健康数据").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(health.loading)
            }
            .padding(.vertical, 8)
        } footer: {
            Text("连接为可选功能。睡眠分析仅用于了解生活规律，无法判断疾病或替代医疗建议。")
        }
    }
}

private enum HealthMetric: String, CaseIterable, Identifiable {
    case sleep = "睡眠", steps = "步数", energy = "活动能量", weight = "体重"

    var id: Self { self }

    var color: Color {
        switch self {
        case .sleep: .indigo
        case .steps: .green
        case .energy: .orange
        case .weight: .teal
        }
    }

    var symbol: String {
        switch self {
        case .sleep: "bed.double.fill"
        case .steps: "figure.walk"
        case .energy: "flame.fill"
        case .weight: "scalemass.fill"
        }
    }

    func value(_ day: HealthDay) -> Double? {
        switch self {
        case .sleep: day.sleepHours
        case .steps: day.steps.map { Double($0) }
        case .energy: day.activeKcal
        case .weight: day.weightKg
        }
    }

    func formatted(_ value: Double) -> String {
        switch self {
        case .sleep: durationText(value * 3600)
        case .steps: value.formatted(.number.precision(.fractionLength(0))) + " 步"
        case .energy: value.formatted(.number.precision(.fractionLength(0))) + " 千卡"
        case .weight: value.formatted(.number.precision(.fractionLength(1))) + " 千克"
        }
    }
}

private func durationText(_ seconds: TimeInterval) -> String {
    let minutes = Int((seconds / 60).rounded())
    if seconds == 0 { return "0 分钟" }
    if minutes < 1 { return "不足 1 分钟" }
    if minutes < 60 { return "\(minutes) 分钟" }
    let tail = minutes % 60
    return "\(minutes / 60) 小时" + (tail > 0 ? " \(tail) 分钟" : "")
}

private struct HealthTrends: View {
    let days: [HealthDay]
    @State private var metric: HealthMetric = .sleep
    @State private var selection: Date?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var selected: HealthDay? {
        guard let selection else { return days.last }
        return days.first { Calendar.current.isDate($0.date, inSameDayAs: selection) } ?? days.last
    }

    var body: some View {
        Section {
            if typeSize.isAccessibilitySize {
                metricPicker.pickerStyle(.menu)
            } else {
                metricPicker.pickerStyle(.segmented)
            }
            let values = days.compactMap { metric.value($0) }
            if values.isEmpty {
                Text("没有可读取的\(metric.rawValue)记录").foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Text("日均 · 有记录的 \(values.count) 天").font(.subheadline).foregroundStyle(.secondary)
                    Text(metric.formatted(values.reduce(0, +) / Double(values.count)))
                        .font(.title.bold()).monospacedDigit()
                    trendChart
                }
                .padding(.vertical, 8)
            }
        } header: {
            Text("近 14 天")
        } footer: {
            Text("轻点图表或选择日期查看详情。缺失记录不参与平均，体重取每天最后一条。")
        }

        if metric == .sleep, let week = SleepWeek(dailySeconds: days.map { $0.sleep?.asleepSeconds }) {
            Section("近 7 天 · 有记录的 \(week.count) 天") {
                LabeledContent("平均睡眠", value: durationText(week.mean))
                if let delta = week.change {
                    let direction = delta > 0 ? "增加 " : "减少 "
                    let comparison = abs(delta) < 60 ? "基本持平" : direction + durationText(abs(delta))
                    LabeledContent("与前 7 天平均相比", value: comparison)
                }
                if let spread = week.spread {
                    LabeledContent("最长与最短相差", value: durationText(spread))
                }
            }
        }
        if let day = selected {
            Section("每日详情") {
                Picker("日期", selection: Binding(
                    get: { day.date }, set: { selection = $0 }
                )) {
                    ForEach(days.reversed()) { item in
                        Text(item.date, format: .dateTime.month().day().weekday()).tag(item.date)
                    }
                }
                .pickerStyle(.menu)
                ForEach(HealthMetric.allCases) { item in
                    LabeledContent {
                        Text(item.value(day).map { item.formatted($0) } ?? "暂无")
                            .monospacedDigit()
                    } label: {
                        Label(item.rawValue, systemImage: item.symbol).foregroundStyle(item.color)
                    }
                }
            }
            if let sleep = day.sleep {
                SleepBreakdown(summary: sleep)
            }
        }
    }

    private var metricPicker: some View {
        Picker("指标", selection: $metric) {
            ForEach(HealthMetric.allCases) { item in Text(item.rawValue).tag(item) }
        }
    }

    @ViewBuilder private var trendChart: some View {
        if let start = days.first?.date, let last = days.last?.date,
           let end = Calendar.current.date(byAdding: .day, value: 1, to: last) {
            Chart(days) { day in
                if let value = metric.value(day) {
                    BarMark(
                        x: .value("日期", day.date, unit: .day),
                        y: .value(metric.rawValue, value)
                    )
                    .foregroundStyle(metric.color)
                    .opacity(day.date == selected?.date ? 1 : 0.5)
                    .cornerRadius(4)
                    .accessibilityLabel(day.date.formatted(.dateTime.month().day()))
                    .accessibilityValue(metric.formatted(value))
                }
            }
            .chartXScale(domain: start...end)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: 3)) {
                    AxisValueLabel(format: .dateTime.month(.defaultDigits).day())
                }
            }
            .chartXSelection(value: Binding(
                get: { selection },
                set: { if let date = $0 { selection = date } }
            ))
            .frame(height: 180)
        }
    }
}

private struct SleepBreakdown: View {
    let summary: SleepSummary

    var body: some View {
        Section {
            ForEach(SleepPhase.allCases, id: \.self) { phase in
                if let value = summary.seconds[phase] {
                    LabeledContent {
                        Text(durationText(value)).monospacedDigit()
                    } label: {
                        Label {
                            Text(phase.title)
                        } icon: {
                            Circle().fill(phase.color).frame(width: 12, height: 12)
                        }
                    }
                    if phase != .awake {
                        ProgressView(value: min(1, value / max(1, summary.asleepSeconds)))
                            .tint(phase.color)
                            .accessibilityLabel(phase.title + "占比")
                    }
                }
            }
        } header: {
            Text("睡眠阶段")
        } footer: {
            Text("统计前一天 18:00 到当天 18:00，含小睡。重叠时段只计一次，清醒优先且不计入睡眠。阶段冲突或缺失时归入未分期。仅供生活参考。")
        }
    }
}

private extension SleepPhase {
    var title: String {
        switch self {
        case .core: "核心睡眠"
        case .deep: "深度睡眠"
        case .rem: "快速眼动"
        case .unspecified: "未分期睡眠"
        case .awake: "清醒"
        }
    }

    var color: Color {
        switch self {
        case .core: .blue
        case .deep: .indigo
        case .rem: .cyan
        case .unspecified: .gray
        case .awake: .orange
        }
    }
}
