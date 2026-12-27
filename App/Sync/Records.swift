import Foundation
import Security
import SwiftData
import SwiftUI

@Model
final class ChatMessage {
    var token: UUID
    var date: Date
    var question: String
    var answer: String?
    var online: Bool

    init(question: String, online: Bool) {
        token = UUID()
        date = Date()
        self.question = question
        self.online = online
    }
}

@Model
final class ChatMemory {
    var token: UUID
    var updated: Date
    var text: String

    init(text: String) {
        token = UUID()
        updated = Date()
        self.text = text
    }
}

// Legacy models above allow in-place upgrades. No component reads their contents.
enum LegacyPrivacy {
    static func removeKey() throws {
        UserDefaults.standard.removeObject(forKey: "chat.useOnline")
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "Anxin") + ".chat",
            kSecAttrAccount as String: "openai"
        ]
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw TransferError.unavailable }
    }
}

@Model
final class RemovedRecord {
    var key: UUID
    var revision: Int64
    init(key: UUID, revision: Int64?) {
        self.key = key
        self.revision = JournalRecord.stamp(after: revision)
    }
}

@MainActor
enum Journal {
    static func snapshot(_ context: ModelContext) throws -> [JournalRecord] {
        var result = [JournalRecord]()
        do {
            for meal in try context.fetch(FetchDescriptor<Meal>()) {
                if meal.syncID == nil { meal.syncID = UUID() }
                if meal.revision == nil { meal.revision = JournalRecord.stamp() }
                guard let id = meal.syncID, let rev = meal.revision else { throw TransferError.invalid }
                result.append(JournalRecord(id: id, modified: rev, kind: .meal,
                    date: wholeSeconds(meal.date), title: meal.name, category: meal.category,
                    nutrition: meal.total.valid ? meal.total : nil, grams: meal.portionGrams))
            }
            for workout in try context.fetch(FetchDescriptor<WorkoutSession>()) {
                if workout.syncID == nil { workout.syncID = UUID() }
                if workout.revision == nil { workout.revision = JournalRecord.stamp() }
                guard let id = workout.syncID, let rev = workout.revision else { throw TransferError.invalid }
                result.append(JournalRecord(id: id, modified: rev, kind: .workout,
                    date: wholeSeconds(workout.date), title: workout.title,
                    minutes: workout.durationMinutes > 0 ? workout.durationMinutes : nil,
                    moves: workout.setCount == 0 || workout.isRecordedHistory ? nil : try WorkoutData.decode(workout.details),
                    recorded: try workout.recordedHistory()))
            }
            for row in try context.fetch(FetchDescriptor<RemovedRecord>()) {
                result.append(JournalRecord(id: row.key, modified: row.revision, kind: .deleted))
            }
            if context.hasChanges { try context.save() }
            return result
        } catch { context.rollback(); throw error }
    }

    private static func wholeSeconds(_ date: Date) -> Date {
        Date(timeIntervalSince1970: floor(date.timeIntervalSince1970))
    }

    static func apply(_ incoming: [JournalRecord], to context: ModelContext) throws {
        let changes = try Exchange.changes(from: incoming, to: snapshot(context))
        guard !changes.isEmpty else { return }
        let keys = Set(changes.map(\.id))
        do {
            for meal in try context.fetch(FetchDescriptor<Meal>()) {
                if let id = meal.syncID, keys.contains(id) { context.delete(meal) }
            }
            for workout in try context.fetch(FetchDescriptor<WorkoutSession>()) {
                if let id = workout.syncID, keys.contains(id) { context.delete(workout) }
            }
            for marker in try context.fetch(FetchDescriptor<RemovedRecord>()) where keys.contains(marker.key) {
                context.delete(marker)
            }
            for row in changes {
                switch row.kind {
                case .deleted:
                    let marker = RemovedRecord(key: row.id, revision: nil)
                    marker.revision = row.modified
                    context.insert(marker)
                case .meal:
                    guard let date = row.date, let title = row.title, let category = row.category else { throw TransferError.invalid }
                    let value = Meal(date: date, category: category, name: title,
                                     total: row.nutrition ?? Nutrition(), portionGrams: row.grams)
                    value.syncID = row.id
                    value.revision = row.modified
                    context.insert(value)
                case .workout:
                    guard let date = row.date, let title = row.title else { throw TransferError.invalid }
                    let value = try WorkoutSession(date: date, title: title, durationMinutes: row.minutes ?? 0, moves: row.moves ?? [], recorded: row.recorded)
                    value.syncID = row.id
                    value.revision = row.modified
                    context.insert(value)
                }
            }
            try context.save()
        } catch { context.rollback(); throw error }
    }
}
