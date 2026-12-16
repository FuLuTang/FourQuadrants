import SwiftData

/// The iOS app imports pre-V1 tasks separately before starting sync.
enum AppSchemaV1: VersionedSchema {
    static var versionIdentifier: Schema.Version { Schema.Version(1, 0, 0) }

    static var models: [any PersistentModel.Type] {
        [
            QuadrantTask.self,
            DailyTask.self,
            MicrosoftTodoSyncProfile.self,
            MicrosoftTodoTaskLink.self,
            MicrosoftTodoSyncOperation.self,
            MicrosoftTodoDeletionTombstone.self
        ]
    }
}
