import Foundation
import SwiftData

/// Executes widget task actions against the same App Group store as the app.
@MainActor
enum WidgetTaskActionService {
    static func toggle(taskID: UUID) -> Bool {
        guard let container = try? PersistenceController().makeContainer() else { return false }
        let context = container.mainContext
        let store = TaskStore(modelContext: context)
        store.quadrantTaskMutationRecorder = { mutation in
            guard case let .upsert(id) = mutation else { return }
            let activeProfileID = UserDefaults(suiteName: PersistenceController.defaultAppGroupIdentifier)?
                .string(forKey: "MicrosoftTodo.activeProfileID")
            try enqueueLinkedTask(id, in: context, activeProfileID: activeProfileID)
        }
        let descriptor = FetchDescriptor<QuadrantTask>(predicate: #Predicate { $0.id == taskID })
        guard let task = try? context.fetch(descriptor).first else { return false }
        return store.toggleTask(task)
    }

    static func enqueueLinkedTask(_ taskID: UUID, in context: ModelContext, activeProfileID: String?) throws {
        guard let rawID = activeProfileID,
              let profileID = UUID(uuidString: rawID),
              let profile = try context.fetch(FetchDescriptor<MicrosoftTodoSyncProfile>(
                predicate: #Predicate { $0.id == profileID }
              )).first, profile.hasCompletedInitialMerge else { return }
        let taskLinks = try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>(
            predicate: #Predicate { $0.localTaskIdentifier == taskID }
        ))
        guard taskLinks.allSatisfy({ $0.profileIdentifier == profileID }) else { return }
        let link: MicrosoftTodoTaskLink
        if let existingLink = taskLinks
            .filter({ $0.state != .localOnly && $0.state != .pendingLocalDeletion && $0.state != .remotelyDeleted })
            .sorted(by: { ($0.remoteTaskIdentifier != nil) && ($1.remoteTaskIdentifier == nil) })
            .first {
            link = existingLink
        } else {
            guard taskLinks.isEmpty, profile.isEnabled else { return }
            link = MicrosoftTodoTaskLink(profileIdentifier: profile.id, localTaskIdentifier: taskID)
            context.insert(link)
        }

        let operations = try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>())
        let existing = operations.filter { $0.profileIdentifier == profile.id && $0.localTaskIdentifier == taskID }
        let kind: MicrosoftTodoOperationKind = link.remoteTaskIdentifier == nil ? .create : .update
        link.state = .pendingUpload
        link.updatedAt = .now
        let operation = existing.sorted { $0.updatedAt > $1.updatedAt }.first
        guard let operation else {
            context.insert(MicrosoftTodoSyncOperation(
                profileIdentifier: profile.id,
                localTaskIdentifier: taskID,
                remoteTaskIdentifier: link.remoteTaskIdentifier,
                operationKind: kind,
                expectedRemoteETag: link.remoteETag,
                localUpdatedAt: try context.fetch(FetchDescriptor<QuadrantTask>()).first { $0.id == taskID }?.updatedAt
            ))
            return
        }
        operation.operationKind = operation.operationKind == .create && kind == .update ? .create : kind
        operation.remoteTaskIdentifier = link.remoteTaskIdentifier ?? operation.remoteTaskIdentifier
        operation.expectedRemoteETag = link.remoteETag ?? operation.expectedRemoteETag
        operation.localUpdatedAt = (try context.fetch(FetchDescriptor<QuadrantTask>()).first { $0.id == taskID })?.updatedAt
        operation.state = .queued
        operation.nextAttemptAt = nil
        operation.lastErrorMessage = nil
        operation.updatedAt = .now
        for duplicate in existing where duplicate.id != operation.id { context.delete(duplicate) }
    }
}
