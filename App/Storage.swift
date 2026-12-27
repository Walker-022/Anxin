import Foundation
import SwiftData

@MainActor
enum LocalStore {
    static func open(temporary: Bool = false) throws -> ModelContainer {
        let schema = Schema([Meal.self, WorkoutPlan.self, WorkoutDraft.self, WorkoutSession.self,
                             RemovedRecord.self, ChatMemory.self, ChatMessage.self])
        let config: ModelConfiguration
        if temporary {
            config = ModelConfiguration(schema: schema, isStoredInMemoryOnly: true)
        } else {
            let manager = FileManager.default
            let base = try manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            var folder = base.appendingPathComponent("Personal", isDirectory: true)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true,
                                        attributes: [.protectionKey: FileProtectionType.complete])
            var options = URLResourceValues()
            options.isExcludedFromBackup = true
            try folder.setResourceValues(options)
            config = ModelConfiguration("Personal", schema: schema, url: folder.appendingPathComponent("Anxin.store"),
                                        cloudKitDatabase: .none)
        }
        let container = try ModelContainer(for: schema, configurations: [config])
        container.mainContext.autosaveEnabled = false
        return container
    }

    static func clear(_ context: ModelContext) throws {
        do {
            try context.delete(model: RemovedRecord.self)
            try context.delete(model: Meal.self)
            try context.delete(model: WorkoutSession.self)
            try context.delete(model: WorkoutDraft.self)
            try context.delete(model: WorkoutPlan.self)
            try context.delete(model: ChatMessage.self)
            try context.delete(model: ChatMemory.self)
            try context.save()
        } catch {
            context.rollback()
            throw error
        }
    }
}
