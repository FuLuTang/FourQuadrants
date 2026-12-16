import Foundation
import SwiftData
import Testing
@testable import FourQuadrants

@MainActor
struct MicrosoftTodoSessionTests {
    private func profile(_ account: String) -> MicrosoftTodoSyncProfile {
        MicrosoftTodoSyncProfile(
            accountIdentifier: account,
            displayName: "Same display name",
            defaultListIdentifier: "list-\(account)"
        )
    }

    @Test func restoresTheSelectedProfileRegardlessOfFetchOrder() {
        let first = profile("first")
        let selected = profile("selected")
        for profiles in [[first, selected], [selected, first]] {
            #expect(SyncService.restorableAccountIdentifier(
                savedProfileID: selected.id.uuidString,
                profiles: profiles,
                cachedAccountIDs: ["first", "selected"]
            ) == "selected")
        }
    }

    @Test func missingSelectedProfileOrAccountNeverSwitchesToAnotherUser() {
        let other = profile("other")
        let selected = profile("selected")
        #expect(SyncService.restorableAccountIdentifier(
            savedProfileID: selected.id.uuidString,
            profiles: [other, selected],
            cachedAccountIDs: ["other"]
        ) == nil)
        #expect(SyncService.restorableAccountIdentifier(
            savedProfileID: selected.id.uuidString,
            profiles: [other],
            cachedAccountIDs: ["other", "selected"]
        ) == nil)
    }

    @Test func onlyLegacyInstallationsMayInferAnUnambiguousAccount() {
        let profiles = [profile("old"), profile("current")]
        let cache: Set<String> = ["current", "unrelated"]
        #expect(SyncService.restorableAccountIdentifier(
            savedProfileID: nil, profiles: profiles, cachedAccountIDs: cache
        ) == "current")
        #expect(SyncService.restorableAccountIdentifier(
            savedProfileID: nil, profiles: profiles, cachedAccountIDs: ["old", "current"]
        ) == nil)
        #expect(SyncService.restorableAccountIdentifier(
            savedProfileID: nil, profiles: profiles, cachedAccountIDs: ["unrelated"]
        ) == nil)
        // An explicit sign-out must survive a restart even if MSAL retained an account.
        for savedID in ["", "invalid-uuid"] {
            #expect(SyncService.restorableAccountIdentifier(
                savedProfileID: savedID, profiles: profiles, cachedAccountIDs: cache
            ) == nil)
        }
    }

    @Test func syncRequiresAnEnabledProfileAndCompletedInitialMerge() {
        #expect(!SyncService.canSynchronize(nil))
        let current = profile("current")
        current.lastSuccessfulSyncAt = Date(timeIntervalSince1970: 123)
        #expect(!SyncService.canSynchronize(current))
        current.hasCompletedInitialMerge = true
        #expect(SyncService.canSynchronize(current))
        current.isEnabled = false
        #expect(!SyncService.canSynchronize(current))
    }

    @Test func firstLoginCannotReportSuccessBeforeMergeAndFirstSuccessfulSync() {
        let current = profile("current")
        let previous = Date(timeIntervalSince1970: 123)
        func state(_ date: Date?) -> SyncPresentationState {
            SyncService.presentationState(
                isSigningIn: false, isSyncing: false, errorMessage: nil,
                profile: current, lastSyncTime: date
            )
        }

        #expect(state(previous) == .pendingInitialMerge)
        current.hasCompletedInitialMerge = true
        #expect(state(nil) == .notYetSynced)
        #expect(state(previous) == .succeeded(lastSync: previous))
        current.isEnabled = false
        #expect(state(previous) == .inactive)
    }

    @Test func currentActivityAndErrorsTakePrecedenceOverEarlierSuccess() {
        let current = profile("current")
        current.hasCompletedInitialMerge = true
        func state(signingIn: Bool, syncing: Bool) -> SyncPresentationState {
            SyncService.presentationState(
                isSigningIn: signingIn, isSyncing: syncing, errorMessage: "Offline",
                profile: current, lastSyncTime: Date(timeIntervalSince1970: 123)
            )
        }
        #expect(state(signingIn: true, syncing: false) == .connecting)
        #expect(state(signingIn: false, syncing: true) == .syncing)
        #expect(state(signingIn: false, syncing: false) == .failed(message: "Offline"))
    }

    @Test func initialMergeExcludesEveryOwnedTaskEvenWhenPreviousAccountIsDisabled() throws {
        let container = try PersistenceController.inMemoryContainer()
        let context = container.mainContext
        let previous = profile("previous")
        previous.isEnabled = false
        let current = profile("current")
        context.insert(previous)
        context.insert(current)
        let unlinked = QuadrantTask(title: "Same title")
        context.insert(unlinked)
        let states: [MicrosoftTodoLinkState] = [
            .linked, .pendingUpload, .remoteCreated, .unknownCreateResult,
            .localOnly, .pendingLocalDeletion, .remotelyDeleted
        ]
        for owner in [previous, current] {
            for state in states {
                let task = QuadrantTask(title: unlinked.title)
                context.insert(task)
                context.insert(MicrosoftTodoTaskLink(
                    profileIdentifier: owner.id,
                    localTaskIdentifier: task.id,
                    remoteTaskIdentifier: state == .linked ? "remote" : nil,
                    state: state
                ))
            }
        }
        try context.save()
        let candidates = try SyncService.unlinkedTasks(in: context)
        #expect(candidates.map(\.id) == [unlinked.id])
    }

    @Test func foreignLinkBlocksUploadEvenWhenASecondLinkClaimsTheSameTask() throws {
        let container = try PersistenceController.inMemoryContainer()
        let context = container.mainContext
        let first = profile("first")
        let second = profile("second")
        let task = QuadrantTask(title: "Private")
        context.insert(first)
        context.insert(second)
        context.insert(task)
        func blocked(for owner: MicrosoftTodoSyncProfile) throws -> Bool {
            try SyncService.hasForeignLink(taskID: task.id, profileID: owner.id, in: context)
        }

        context.insert(MicrosoftTodoTaskLink(
            profileIdentifier: first.id, localTaskIdentifier: task.id, state: .localOnly
        ))
        let unrelated = QuadrantTask(title: task.title)
        context.insert(unrelated)
        context.insert(MicrosoftTodoTaskLink(
            profileIdentifier: second.id, localTaskIdentifier: unrelated.id, state: .linked
        ))
        try context.save()
        #expect(try !blocked(for: first))
        #expect(try blocked(for: second))
        context.insert(MicrosoftTodoTaskLink(
            profileIdentifier: second.id, localTaskIdentifier: task.id, state: .pendingUpload
        ))
        try context.save()
        #expect(try blocked(for: first))
        #expect(try blocked(for: second))
    }

    @Test func widgetDoesNotResumeAnOldAccountAfterSignOut() throws {
        let container = try PersistenceController.inMemoryContainer()
        let context = container.mainContext
        let owner = profile("signed-out")
        owner.hasCompletedInitialMerge = true
        let task = QuadrantTask(title: "Previously synced")
        let link = MicrosoftTodoTaskLink(
            profileIdentifier: owner.id, localTaskIdentifier: task.id,
            remoteTaskIdentifier: "remote", state: .linked
        )
        context.insert(owner)
        context.insert(task)
        context.insert(link)
        try context.save()

        let selections: [String?] = [nil, "", "invalid", UUID().uuidString]
        for selection in selections {
            try WidgetTaskActionService.enqueueLinkedTask(task.id, in: context, activeProfileID: selection)
        }
        try context.save()
        #expect(link.state == .linked)
        #expect(try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>()).count == 1)
    }

    @Test func widgetOnlyQueuesUpdatesForTheSoleOwnerOfATask() throws {
        let container = try PersistenceController.inMemoryContainer()
        let context = container.mainContext
        let first = profile("first")
        let second = profile("second")
        let task = QuadrantTask(title: "First account")
        context.insert(task)
        for owner in [first, second] {
            owner.hasCompletedInitialMerge = true
            context.insert(owner)
        }
        let link = MicrosoftTodoTaskLink(
            profileIdentifier: first.id, localTaskIdentifier: task.id,
            remoteTaskIdentifier: "first-remote", state: .linked
        )
        link.remoteETag = "revision"
        context.insert(link)
        try context.save()
        func enqueue(for owner: MicrosoftTodoSyncProfile) throws {
            try WidgetTaskActionService.enqueueLinkedTask(task.id, in: context, activeProfileID: owner.id.uuidString)
            try context.save()
        }
        try enqueue(for: second)
        #expect(link.state == .linked)
        #expect(try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>()).count == 1)

        try enqueue(for: first)
        let operations = try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>())
        #expect(operations.count == 1)
        let update = try #require(operations.first)
        #expect(update.operationKind == .update)
        #expect(update.profileIdentifier == first.id)
        #expect(update.localTaskIdentifier == task.id)
        #expect(update.remoteTaskIdentifier == "first-remote")
        #expect(update.expectedRemoteETag == "revision")

        // A stale second link must not allow either account to schedule another update.
        context.delete(update)
        context.insert(MicrosoftTodoTaskLink(
            profileIdentifier: second.id, localTaskIdentifier: task.id,
            remoteTaskIdentifier: "second-remote", state: .linked
        ))
        try context.save()
        try enqueue(for: first)
        try enqueue(for: second)
        #expect(try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>()).isEmpty)
    }

    @Test func widgetCreatesAnUnlinkedTaskOnlyAfterConsentForTheSelectedAccount() throws {
        let container = try PersistenceController.inMemoryContainer()
        let context = container.mainContext
        let previous = profile("previous")
        previous.hasCompletedInitialMerge = true
        let selected = profile("selected")
        let task = QuadrantTask(title: "Local task")
        context.insert(previous)
        context.insert(selected)
        context.insert(task)
        try context.save()
        func enqueue() throws {
            try WidgetTaskActionService.enqueueLinkedTask(task.id, in: context, activeProfileID: selected.id.uuidString)
            try context.save()
        }
        try enqueue()
        selected.hasCompletedInitialMerge = true
        selected.isEnabled = false
        try enqueue()
        #expect(try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>()).isEmpty)
        #expect(try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>()).isEmpty)

        selected.isEnabled = true
        try enqueue()
        try enqueue()
        let links = try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>())
        let operations = try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>())
        #expect(links.map(\.profileIdentifier) == [selected.id])
        #expect(operations.map(\.profileIdentifier) == [selected.id])
        #expect(operations.first?.operationKind == .create)
        #expect(operations.first?.localTaskIdentifier == task.id)
    }

    @Test func incompleteFullScanCannotBeTreatedAsDeletion() throws {
        for value: String? in [nil, "", "/v1.0/me", "http://graph.microsoft.com/v1.0/me",
                              "https://example.com/v1.0/me"] {
            #expect(throws: MicrosoftGraphError.self) { try SyncService.checkedDeltaLink(value) }
        }
        let link = "https://graph.microsoft.com/v1.0/me/todo/lists/123/tasks/delta?$deltatoken=a%2Bb"
        #expect(try SyncService.checkedDeltaLink(link).absoluteString == link)
    }
}
