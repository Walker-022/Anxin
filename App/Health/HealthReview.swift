import SwiftUI
import HealthKit
import UniformTypeIdentifiers

private struct ReviewRow: Identifiable, Sendable {
    let id: UUID
    let start: Date
    let end: Date
    let source: String
    let type: String
    let value: Double
    let unit: String
    let workout: Bool
}

// Intentionally separate from Journal and FolderIO. This query never writes to SwiftData.
private actor ReviewReader {
    private let store = HKHealthStore()
    private let metrics: [(HKQuantityType, String, HKUnit, String)] = [
        (HKQuantityType(.dietaryEnergyConsumed), "膳食能量", .kilocalorie(), "千卡"),
        (HKQuantityType(.dietaryProtein), "蛋白质", .gram(), "克"),
        (HKQuantityType(.dietaryCarbohydrates), "碳水化合物", .gram(), "克"),
        (HKQuantityType(.dietaryFatTotal), "脂肪", .gram(), "克")
    ]

    func read(from date: Date, through end: Date) async throws -> [ReviewRow] {
        guard HKHealthStore.isHealthDataAvailable() else { throw TransferError.unavailable }
        var types: Set<HKObjectType> = [HKObjectType.workoutType()]
        for metric in metrics { types.insert(metric.0) }
        try await store.requestAuthorization(toShare: [], read: types)
        try Task.checkCancellation()
        let predicate = HKQuery.predicateForSamples(withStart: date, end: end, options: .strictStartDate)
        let query = HKSampleQueryDescriptor(predicates: [.workout(predicate: predicate)], sortDescriptors: [], limit: 20001)
        let sessions = try await query.result(for: store)
        guard sessions.count <= 20000 else { throw TransferError.size }
        var result = sessions.map { item in
            ReviewRow(id: item.uuid, start: item.startDate, end: item.endDate,
                      source: item.sourceRevision.source.name, type: Self.label(item.workoutActivityType),
                      value: item.duration, unit: "秒", workout: true)
        }
        for (type, label, unit, symbol) in metrics {
            try Task.checkCancellation()
            let descriptor = HKSampleQueryDescriptor(predicates: [.quantitySample(type: type, predicate: predicate)],
                                                     sortDescriptors: [], limit: 20001 - result.count)
            let rows = try await descriptor.result(for: store)
            guard result.count + rows.count <= 20000 else { throw TransferError.size }
            result += rows.map { item in
                ReviewRow(id: item.uuid, start: item.startDate, end: item.endDate,
                          source: item.sourceRevision.source.name, type: label,
                          value: item.quantity.doubleValue(for: unit), unit: symbol, workout: false)
            }
        }
        return result.sorted { $0.start > $1.start }
    }

    private static func label(_ type: HKWorkoutActivityType) -> String {
        switch type {
        case .walking: "步行"
        case .running: "跑步"
        case .cycling: "骑行"
        case .traditionalStrengthTraining: "传统力量训练"
        case .functionalStrengthTraining: "功能性力量训练"
        case .swimming: "游泳"
        case .highIntensityIntervalTraining: "高强度间歇训练"
        case .yoga: "瑜伽"
        case .hiking: "徒步"
        default: "训练（HealthKit 编号 \(type.rawValue)）"
        }
    }

    func csv(_ rows: [ReviewRow]) -> Data {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = .current
        let header = ["样本编号", "开始时间", "结束时间", "来源", "类型", "数值", "单位"]
        return ReviewCSV.data([header] + rows.map { row in
            [row.id.uuidString, formatter.string(from: row.start), formatter.string(from: row.end),
             row.source, row.type, String(row.value), row.unit]
        })
    }
}

struct HealthReview: View {
    @Environment(\.scenePhase) private var phase
    @State private var start = Date(timeIntervalSince1970: 0)
    @State private var end = Date()
    @State private var rows: [ReviewRow] = []
    @State private var message = ""
    @State private var file: DataFile?
    @State private var exporting = false
    @State private var operation: Task<Void, Never>?
    @State private var reader = ReviewReader()

    var body: some View {
        List {
            Section {
                DatePicker("从", selection: $start, in: ...end, displayedComponents: .date)
                DatePicker("至", selection: $end, in: start...Date.now, displayedComponents: .date)
                if operation != nil { ProgressView("准备中…") }
                else { Button("授权并读取样本", action: read) }
                if !message.isEmpty { Text(message) }
            } footer: {
                Text("仅在这里查看原始样本，未合并重复来源。营养条目可能来自同一餐。每次最多 2 万条，超过请缩小日期范围。")
            }.disabled(operation != nil)
            if !rows.isEmpty {
                Section {
                    Button("导出核对表 CSV") {
                        operation = Task {
                            let data = await reader.csv(rows)
                            guard !Task.isCancelled else { return }
                            file = DataFile(data)
                            exporting = true
                            operation = nil
                        }
                    }.disabled(operation != nil)
                } footer: { Text("文件包含私人健康信息，保存时请选择「我的 iPhone」。存到云盘可能触发上传。") }
                ForEach(rows) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        LabeledContent(item.type, value: "\(item.value.formatted()) \(item.unit)")
                        Text(item.start.formatted(date: .abbreviated, time: .standard) + " · " + item.source)
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("健康样本核对")
        .onChange(of: start) { _, _ in reset() }
        .onChange(of: end) { _, _ in reset() }
        .onChange(of: phase) { _, state in if state == .background { reset() } }
        .onDisappear { reset() }
        .fileExporter(isPresented: $exporting, document: file, contentType: .commaSeparatedText,
                      defaultFilename: "Apple-Health-Review") { result in
            file = nil
            if case .failure = result { message = "导出失败，请检查存储空间并重试。" }
        }
    }

    private func reset() {
        operation?.cancel()
        operation = nil
        rows = []
        file = nil
        message = ""
    }

    private func read() {
        reset()
        let calendar = Calendar.current
        let last = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: end)) ?? .now
        operation = Task {
            do {
                let values = try await reader.read(from: calendar.startOfDay(for: start), through: min(last, .now))
                guard !Task.isCancelled else { return }
                rows = values
                let count = values.filter(\.workout).count
                message = values.isEmpty ? "没有可见样本，请检查日期与读取权限。" : "训练 \(count) 条 · 营养 \(rows.count - count) 条"
            } catch {
                guard !Task.isCancelled else { return }
                message = (error as? TransferError) == .size ? "样本过多，请缩小日期范围。" : "读取失败，请检查设备、授权与锁定状态。"
            }
            operation = nil
        }
    }
}
