import Foundation

enum TransferError: LocalizedError {
    case invalid, conflict, size, folder, unavailable, stale, archive, chatExport, pasteLimit, blank
    var errorDescription: String? {
        switch self {
        case .invalid: "无法识别安心数据。请选择转换后的安心 JSON，或粘贴包含 version 和 records 的完整内容。"
        case .archive: "这是压缩包。请在「文件」App 轻点 ZIP 解压，再选择其中的安心 JSON。安装包和源码不含个人记录。"
        case .chatExport: "这是列表格式。若是 conversations.json，请返回并选择「筛选 ChatGPT 历史」。"
        case .pasteLimit: "粘贴内容超过 1 MB，请改用「导入安心 JSON」选择原文件。"
        case .blank: "内容为空，请选择有记录的安心文件或粘贴完整 JSON。"
        case .conflict: "同一编号的记录有冲突。请先核对源文件，未覆盖本机记录。"
        case .size: "文件或记录过多，请分批导入，或将旧文件移出同步目录。"
        case .folder: "请选择包含空白 Anxin-start.json 的私人文件夹。也可以手动导入单个文件。"
        case .unavailable: "无法访问文件，请检查网络、可用空间和「文件」权限并重试。"
        case .stale: "记录在预览期间有变化，请重新核对。"
        }
    }
}

struct JournalRecord: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case meal, workout, deleted }
    var id = UUID()
    var modified = stamp()
    var kind: Kind
    var date: Date?
    var title: String?
    var category: String?
    var nutrition: Nutrition?
    var grams: Double?
    var minutes: Int?
    var moves: [LiftingMove]?
    var recorded: RecordedWorkout?

    static func stamp(after old: Int64? = nil) -> Int64 {
        max((old ?? 0) + 1, Int64(Date().timeIntervalSince1970 * 1000))
    }

    var valid: Bool {
        guard modified > 0, modified <= Self.stamp() + 300_000 else { return false }
        if kind == .deleted {
            return date == nil && title == nil && category == nil && nutrition == nil && grams == nil
                && minutes == nil && moves == nil && recorded == nil
        }
        guard let date, date.timeIntervalSince1970 >= 0, date <= Date().addingTimeInterval(60),
              let title, (1...80).contains(title.trimmingCharacters(in: .whitespacesAndNewlines).count),
              title.count <= 80, title.utf8.count <= 2048 else { return false }
        if kind == .meal {
            return recorded == nil && moves == nil && minutes == nil && Self.categories.contains(category ?? "")
                && (nutrition?.valid ?? true) && (grams.map { (0.01...10000).contains($0) } ?? true)
        }
        guard category == nil, nutrition == nil, grams == nil,
              minutes.map({ (1...1440).contains($0) }) ?? true else { return false }
        if let recorded { return moves == nil && recorded.valid }
        guard let moves else { return true }
        return TrainingMath.valid(moves) && moves.contains { !$0.sets.isEmpty }
    }

    static let categories = ["早餐", "午餐", "晚餐", "加餐", "未分餐"]
}

struct Exchange: Codable {
    var version = 2
    var records: [JournalRecord]
    static let byteLimit = 16 * 1024 * 1024

    static let pasteLimit = 1024 * 1024

    // A manually selected document may have a generic UTI or a .txt suffix.
    // Trust the validated payload only. Cloud folders still use the strict filename filter.
    static func manualFile(_ data: Data) throws -> [JournalRecord] {
        guard data.count <= byteLimit else { throw TransferError.size }
        if data.starts(with: [0x50, 0x4b, 0x03, 0x04]) { throw TransferError.archive }
        let payload = data.starts(with: [0xef, 0xbb, 0xbf]) ? data.dropFirst(3) : data
        guard let first = payload.first(where: { ![9, 10, 13, 32].contains($0) }) else {
            throw TransferError.blank
        }
        if first == 0x5b { throw TransferError.chatExport }
        return try read(payload)
    }

    static func pasted(_ text: String) throws -> [JournalRecord] {
        guard text.utf8.count <= pasteLimit else { throw TransferError.pasteLimit }
        return try manualFile(Data(text.utf8))
    }

    static func read(_ data: Data) throws -> [JournalRecord] {
        guard data.count <= byteLimit else { throw TransferError.size }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let file = try? decoder.decode(Self.self, from: data), file.version == 2,
              file.records.count <= 25000, file.records.allSatisfy(\.valid) else { throw TransferError.invalid }
        return file.records
    }

    func encode() throws -> Data {
        guard records.count <= 25000, records.allSatisfy(\.valid) else { throw TransferError.invalid }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let result = try encoder.encode(self)
        guard result.count <= Self.byteLimit else { throw TransferError.size }
        return result
    }

    static func latest(_ records: [JournalRecord]) throws -> [UUID: JournalRecord] {
        var result = [UUID: JournalRecord]()
        for row in records {
            guard row.valid else { throw TransferError.invalid }
            if let old = result[row.id] {
                if old.modified == row.modified && old != row {
                    // 2.0 clients can re-export only the summary of an imported session.
                    var lhs = old
                    var rhs = row
                    lhs.recorded = nil
                    rhs.recorded = nil
                    guard lhs == rhs, old.recorded == nil || row.recorded == nil else {
                        throw TransferError.conflict
                    }
                    if old.recorded == nil { result[row.id] = row }
                    continue
                }
                if old.kind != row.kind && old.kind != .deleted && row.kind != .deleted { throw TransferError.conflict }
                if old.modified >= row.modified { continue }
            }
            result[row.id] = row
        }
        return result
    }

    static func changes(from source: [JournalRecord], to target: [JournalRecord]) throws -> [JournalRecord] {
        let known = try latest(target)
        let all = try latest(target + source)
        return all.values.filter { known[$0.id] != $0 }.sorted { $0.modified < $1.modified }
    }
}

// A private export can contain unrelated conversations and generated plans.
// Only surface text from the user's active branch for explicit review.
struct HistoryCandidate: Identifiable {
    let id: UUID
    let date: Date
    let text: String

    static func scan(_ data: Data) throws -> [Self] {
        guard data.count <= 32 * 1024 * 1024 else { throw TransferError.size }
        guard let chats = try JSONSerialization.jsonObject(with: data) as? [[String: Any]] else {
            throw TransferError.invalid
        }
        var result = [Self]()
        var seen = Set<UUID>()
        for chat in chats {
            guard let mapping = chat["mapping"] as? [String: Any] else { continue }
            var key = chat["current_node"] as? String
            var visited = Set<String>()
            while let nodeID = key, visited.insert(nodeID).inserted,
                  let node = mapping[nodeID] as? [String: Any] {
                key = node["parent"] as? String
                guard let msg = node["message"] as? [String: Any],
                      (msg["author"] as? [String: Any])?["role"] as? String == "user",
                      let id = UUID(uuidString: msg["id"] as? String ?? nodeID),
                      let seconds = msg["create_time"] as? Double, seconds > 0,
                      seconds <= Date().timeIntervalSince1970,
                      let content = msg["content"] as? [String: Any],
                      let parts = content["parts"] as? [Any] else { continue }
                let text = parts.compactMap { $0 as? String }.joined(separator: "\n")
                let terms = ["餐","吃","喝","饭","千卡","大卡","蛋白","碳水","脂肪","练","卧推","跑","深蹲","硬拉","组","运动","kg","kcal","workout","meal"]
                if terms.contains(where: { text.localizedCaseInsensitiveContains($0) }), seen.insert(id).inserted {
                    result.append(Self(id: id, date: Date(timeIntervalSince1970: seconds), text: text))
                }
            }
        }
        return result.sorted { $0.date > $1.date }
    }
}

enum ReviewCSV {
    static func field(_ value: String) -> String {
        // Treat device and app names as text even when opened in a spreadsheet.
        let clean = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = clean.first.map { "=+-@".contains($0) } == true ? "'" : ""
        return "\"" + prefix + clean.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    static func data(_ rows: [[String]]) -> Data {
        Data(("\u{feff}" + rows.map { $0.map(field).joined(separator: ",") }.joined(separator: "\r\n")).utf8)
    }
}
