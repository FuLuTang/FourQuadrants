import Combine
import Foundation
import MSAL
import SwiftData
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// A compact, presentation-focused view of the Microsoft bridge.
///
/// This deliberately reports the bridge as a whole. Individual task and outbox
/// records remain implementation details of the synchronizer.
enum SyncPresentationState: Equatable {
    case inactive
    case connecting
    case syncing
    case pendingInitialMerge
    case notYetSynced
    case succeeded(lastSync: Date?)
    case failed(message: String)
}

/// Privacy-safe aggregate of one ordinary synchronization. Task content,
/// account data, Graph identifiers, and access tokens are never recorded.
struct MicrosoftTodoSyncDiagnosticReport: Codable, Equatable {
    var startedAt: Date
    var finishedAt: Date?
    var succeeded: Bool?
    var pulledEntries = 0
    var imported = 0
    var updated = 0
    var deleted = 0
    var pendingLocalPreserved = 0
    var observations: [String: [String: Int]] = [:]
    var patchFields: [String: Int] = [:]
    var errorSummary: String?
}

@MainActor
final class SyncService: ObservableObject {
    static let shared = SyncService()
    // V3 begins retaining Microsoft-owned recurrence/time/status shadows, so
    // older delta links are deliberately replaced by a fresh baseline pull.
    private static let taskDeltaQueryVersion = 3
    private static let automaticSyncDelay: Duration = .seconds(1)
    private static let activeProfileKey = "MicrosoftTodo.activeProfileID"
    private var profileDefaults: UserDefaults? {
        #if os(iOS)
        UserDefaults(suiteName: PersistenceController.defaultAppGroupIdentifier)
        #else
        .standard
        #endif
    }

    @Published private(set) var isSyncing = false
    @Published private(set) var isSigningIn = false
    @Published private(set) var lastSyncTime: Date?
    @Published private(set) var isAuthenticated = false
    @Published var errorMessage: String?
    @Published private(set) var accountName: String?
    @Published private(set) var pendingInitialTasks: [QuadrantTask] = []
    private(set) var pendingMergeProfileID: UUID?
    @Published private(set) var isPresentingInitialMerge = false
    @Published private(set) var syncDiagnosticReport: MicrosoftTodoSyncDiagnosticReport?

    var needsInitialMerge: Bool { isPresentingInitialMerge && !pendingInitialTasks.isEmpty }
    var hasDeferredInitialMerge: Bool {
        activeProfile.map { !$0.hasCompletedInitialMerge } ?? false
    }
    var isSyncEnabled: Bool { activeProfile?.isEnabled ?? false }

    /// The sole state surface used by the app chrome and Sync Center.
    /// It is intentionally computed from the synchronizer's existing source of
    /// truth so displaying state cannot alter Graph or outbox behavior.
    var syncPresentationState: SyncPresentationState {
        Self.presentationState(
            isSigningIn: isSigningIn, isSyncing: isSyncing, errorMessage: errorMessage,
            profile: isAuthenticated ? activeProfile : nil, lastSyncTime: lastSyncTime
        )
    }

    static func presentationState(
        isSigningIn: Bool, isSyncing: Bool, errorMessage: String?,
        profile: MicrosoftTodoSyncProfile?, lastSyncTime: Date?
    ) -> SyncPresentationState {
        if isSigningIn { return .connecting }
        if isSyncing { return .syncing }
        if let errorMessage { return .failed(message: errorMessage) }
        guard let profile, profile.isEnabled else { return .inactive }
        guard profile.hasCompletedInitialMerge else { return .pendingInitialMerge }
        guard let lastSyncTime else { return .notYetSynced }
        return .succeeded(lastSync: lastSyncTime)
    }

    static func canSynchronize(_ profile: MicrosoftTodoSyncProfile?) -> Bool {
        guard let profile else { return false }
        return profile.isEnabled && profile.hasCompletedInitialMerge
    }

    private var modelContext: ModelContext?
    private weak var taskStore: TaskStore?
    private let graph = MicrosoftGraphClient()
    private var application: MSALPublicClientApplication?
    private var currentAccount: MSALAccount?
    private var activeProfile: MicrosoftTodoSyncProfile?
    private var signInAttemptID: UUID?
    private var scheduledSyncTask: Task<Void, Never>?
    private var retrySyncTask: Task<Void, Never>?
    private var requiresAnotherSync = false
    private var activeDiagnosticReport: MicrosoftTodoSyncDiagnosticReport?

    private init() {
        if let data = UserDefaults.standard.data(forKey: "MicrosoftTodo.syncDiagnosticReport"),
           let report = try? JSONDecoder().decode(MicrosoftTodoSyncDiagnosticReport.self, from: data) {
            syncDiagnosticReport = report
        }
    }

    /// Runs normal synchronization; this method creates no probe task and writes
    /// no task data beyond ordinary user-initiated sync behavior.
    func runSyncDiagnostic() async {
        guard !isSyncing, !isSigningIn, Self.canSynchronize(activeProfile) else { return }
        activeDiagnosticReport = MicrosoftTodoSyncDiagnosticReport(startedAt: Date())
        await synchronize()
        guard var report = activeDiagnosticReport else { return }
        report.finishedAt = Date()
        report.succeeded = errorMessage == nil && (lastSyncTime.map { $0 >= report.startedAt } ?? false)
        report.errorSummary = errorMessage
        syncDiagnosticReport = report
        activeDiagnosticReport = nil
        if let data = try? JSONEncoder().encode(report) {
            UserDefaults.standard.set(data, forKey: "MicrosoftTodo.syncDiagnosticReport")
        }
    }

    func copyableSyncDiagnosticText() -> String {
        guard let report = syncDiagnosticReport else { return "No synchronization diagnostic report is available." }
        let observationText = report.observations.sorted { $0.key < $1.key }.map { field, values in
            "\(field): " + values.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
        }.joined(separator: "\n")
        let patches = report.patchFields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: ", ")
        return "Microsoft To Do sync diagnostic\nstarted=\(report.startedAt)\nfinished=\(report.finishedAt?.description ?? "")\nsucceeded=\(report.succeeded?.description ?? "")\npulled=\(report.pulledEntries) imported=\(report.imported) updated=\(report.updated) deleted=\(report.deleted) pendingLocalPreserved=\(report.pendingLocalPreserved)\npatchFields: \(patches)\nobservations:\n\(observationText)\nerror=\(report.errorSummary ?? "")"
    }

    func configure(modelContext: ModelContext, taskStore: TaskStore) {
        clearSession()
        self.modelContext = modelContext
        self.taskStore = taskStore
        taskStore.quadrantTaskMutationRecorder = { [weak self] mutation in
            try self?.recordDurableMutation(mutation)
        }
        taskStore.quadrantTaskMutationDidCommit = { [weak self] in
            self?.scheduleAutomaticSync()
        }
        restoreCachedAccount()
        do {
            try repairStoredDueDateKeys()
            try modelContext.save()
        } catch {
            errorMessage = userFacingError(error)
        }
        repairSyncRecordsForActiveProfile()
        restorePendingInitialMerge()
        schedulePendingRetryIfNeeded()
        if errorMessage == nil, Self.canSynchronize(activeProfile) {
            scheduleAutomaticSync()
        }
    }

    func signIn() async {
        guard !isSigningIn, !isAuthenticated, !isSyncing else { return }
        let attemptID = UUID()
        signInAttemptID = attemptID
        isSigningIn = true
        errorMessage = nil
        // A canceled or failed attempt can still leave an account in MSAL's cache.
        // Only a fully prepared profile is eligible for automatic restoration.
        profileDefaults?.set("", forKey: Self.activeProfileKey)

        do {
            let result = try await acquireInteractiveToken()
            guard signInAttemptID == attemptID else { return }
            let profile = try await prepareProfile(result, attemptID: attemptID)
            guard signInAttemptID == attemptID else { return }
            activeProfile = profile
            try prepareInitialMergeIfNeeded(present: true)
            activate(account: result.account, profile: profile)
            signInAttemptID = nil
            isSigningIn = false
            if Self.canSynchronize(profile) {
                await synchronize(initialToken: result.accessToken)
            }
        } catch {
            guard signInAttemptID == attemptID else { return }
            clearSession()
            let failure = error as NSError
            if failure.domain == MSALErrorDomain, failure.code == MSALError.userCanceled.rawValue { return }
            errorMessage = userFacingError(error)
        }
    }

    func cancelSignIn() {
        guard isSigningIn else { return }
        signInAttemptID = nil
        isSigningIn = false
        _ = MSALPublicClientApplication.cancelCurrentWebAuthSession()
        errorMessage = nil
    }

    func completeInitialMerge(profileID: UUID?, includedLocalTaskIDs: Set<UUID>) async {
        guard let profile = activeProfile, let context = modelContext,
              profile.id == profileID, pendingMergeProfileID == profile.id,
              !profile.hasCompletedInitialMerge else { return }
        do {
            // Revalidate ownership in case another window or the widget changed a task.
            let presentedIDs = Set(pendingInitialTasks.map(\.id))
            for task in try Self.unlinkedTasks(in: context) where presentedIDs.contains(task.id) {
                let state: MicrosoftTodoLinkState = includedLocalTaskIDs.contains(task.id) ? .pendingUpload : .localOnly
                let link = MicrosoftTodoTaskLink(profileIdentifier: profile.id, localTaskIdentifier: task.id, state: state)
                context.insert(link)
                if state != .localOnly {
                    enqueueOperation(
                        kind: .create,
                        profile: profile,
                        localTaskID: task.id,
                        remoteTaskID: nil,
                        expectedETag: nil,
                        localUpdatedAt: task.updatedAt
                    )
                }
            }
            profile.hasCompletedInitialMerge = true
            profile.updatedAt = Date()
            try context.save()
            clearInitialMerge()
            await synchronize()
        } catch {
            context.rollback()
            errorMessage = userFacingError(error)
        }
    }

    private func clearInitialMerge() {
        pendingMergeProfileID = nil
        pendingInitialTasks = []
        isPresentingInitialMerge = false
    }

    func cancelInitialMerge() {
        isPresentingInitialMerge = false
    }

    func resumeInitialMerge() {
        do {
            try prepareInitialMergeIfNeeded(present: true)
            if Self.canSynchronize(activeProfile) { scheduleAutomaticSync() }
        } catch {
            errorMessage = userFacingError(error)
        }
    }

    func setSyncEnabled(_ enabled: Bool) {
        guard let profile = activeProfile, let modelContext else { return }
        objectWillChange.send()
        profile.isEnabled = enabled
        profile.updatedAt = Date()
        do {
            try modelContext.save()
            errorMessage = nil
            if enabled { resumeInitialMerge() }
            else { cancelScheduledSync() }
        } catch {
            modelContext.rollback()
            errorMessage = userFacingError(error)
        }
    }

    func synchronize() async {
        await synchronize(initialToken: nil)
    }

    private func synchronize(initialToken: String?) async {
        guard !isSigningIn, !isSyncing, isAuthenticated, let profile = activeProfile,
              Self.canSynchronize(profile) else { return }
        scheduledSyncTask?.cancel()
        scheduledSyncTask = nil
        isSyncing = true
        defer { isSyncing = false }

        var didRetryAfterDeltaReset = false
        repeat {
            requiresAnotherSync = false
            let shouldRetryAfterDeltaReset = await synchronize(profile: profile, initialToken: initialToken)
            if shouldRetryAfterDeltaReset, didRetryAfterDeltaReset {
                errorMessage = String(localized: "Microsoft To Do 同步游标重置后仍然失败，请稍后重试。")
                break
            }
            didRetryAfterDeltaReset = didRetryAfterDeltaReset || shouldRetryAfterDeltaReset
            requiresAnotherSync = requiresAnotherSync || shouldRetryAfterDeltaReset
        } while requiresAnotherSync && profile.isEnabled && !Task.isCancelled
    }

    private func synchronize(profile: MicrosoftTodoSyncProfile, initialToken: String?) async -> Bool {
        do {
            try await performSynchronization(profile: profile, initialToken: initialToken)
            return false
        } catch is CancellationError {
            errorMessage = String(localized: "sync_error_cancelled")
            return false
        } catch let error as MicrosoftGraphError {
            if requiresDeltaReset(error) {
                profile.deltaLink = nil
                saveContext()
                return true
            } else {
                errorMessage = userFacingError(error)
                return false
            }
        } catch {
            let failure = error as NSError
            if failure.domain == MSALErrorDomain, failure.code == MSALError.interactionRequired.rawValue {
                // Silent retries cannot renew consent. Offer an interactive sign-in
                // without losing the account's task links or queued changes.
                profileDefaults?.set("", forKey: Self.activeProfileKey)
                clearSession()
                errorMessage = String(localized: "请在 Microsoft 登录窗口中完成授权。")
            } else {
                errorMessage = userFacingError(error)
            }
            return false
        }
    }

    private func performSynchronization(profile: MicrosoftTodoSyncProfile, initialToken: String?) async throws {
        errorMessage = nil
        try repairSyncRecords(profile: profile)
        try repairStoredDueDateKeys()
        try modelContext?.save()
        let token: String
        if let initialToken { token = initialToken }
        else { token = try await acquireSilentToken() }
        try await pullRemoteChanges(profile: profile, token: token)
        try await pushLocalChanges(profile: profile, token: token)
        guard let modelContext else { throw SyncError.notConfigured }
        let previousSync = profile.lastSuccessfulSyncAt
        let finishedAt = Date()
        profile.lastSuccessfulSyncAt = finishedAt
        profile.updatedAt = finishedAt
        do {
            try modelContext.save()
        } catch {
            profile.lastSuccessfulSyncAt = previousSync
            throw error
        }
        lastSyncTime = finishedAt
        WidgetSnapshotService.write(context: modelContext)
    }

    func signOut() {
        guard !isSyncing else {
            errorMessage = String(localized: "sync_error_busy")
            return
        }
        do {
            if let application, let currentAccount { try application.remove(currentAccount) }
        } catch {
            errorMessage = userFacingError(error)
            return
        }
        profileDefaults?.set("", forKey: Self.activeProfileKey)
        clearSession()
        syncDiagnosticReport = nil
        UserDefaults.standard.removeObject(forKey: "MicrosoftTodo.syncDiagnosticReport")
    }

    private func cancelScheduledSync() {
        scheduledSyncTask?.cancel()
        scheduledSyncTask = nil
        retrySyncTask?.cancel()
        retrySyncTask = nil
        requiresAnotherSync = false
    }

    private func clearSession() {
        cancelScheduledSync()
        clearInitialMerge()
        signInAttemptID = nil
        isSigningIn = false
        currentAccount = nil
        activeProfile = nil
        isAuthenticated = false
        accountName = nil
        lastSyncTime = nil
        errorMessage = nil
    }

    private func activate(account: MSALAccount, profile: MicrosoftTodoSyncProfile) {
        currentAccount = account
        activeProfile = profile
        profileDefaults?.set(profile.id.uuidString, forKey: Self.activeProfileKey)
        accountName = account.username ?? profile.displayName
        lastSyncTime = profile.lastSuccessfulSyncAt
        isAuthenticated = true
    }

    private func prepareProfile(_ result: MSALResult, attemptID: UUID) async throws -> MicrosoftTodoSyncProfile {
        guard let context = modelContext else { throw SyncError.notConfigured }
        guard let accountIdentifier = result.account.identifier, !accountIdentifier.isEmpty,
              !result.accessToken.isEmpty else { throw SyncError.authenticationFailed }
        let descriptor = FetchDescriptor<MicrosoftTodoSyncProfile>(predicate: #Predicate {
            $0.accountIdentifier == accountIdentifier
        })
        if let existing = try context.fetch(descriptor).first { return existing }
        let defaultList = try await findDefaultList(token: result.accessToken)
        guard signInAttemptID == attemptID else { throw CancellationError() }
        let profile = MicrosoftTodoSyncProfile(
            accountIdentifier: accountIdentifier,
            displayName: result.account.username ?? String(localized: "sync_default_account_name"),
            defaultListIdentifier: defaultList.id
        )
        context.insert(profile)
        do {
            try context.save()
            return profile
        } catch {
            context.rollback()
            throw error
        }
    }

    private func findDefaultList(token: String) async throws -> MicrosoftTodoList {
        var nextURL: URL?
        repeat {
            let page = try await graph.listDeltaPage(url: nextURL, token: token)
            if let list = page.value.first(where: { $0.wellknownListName == "defaultList" }) { return list }
            nextURL = try page.nextLink.map { try Self.checkedDeltaLink($0) }
        } while nextURL != nil
        throw SyncError.defaultListNotFound
    }

    // Never infer deletions from a truncated full scan.
    static func checkedDeltaLink(_ value: String?) throws -> URL {
        guard let value, let url = URL(string: value),
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == "graph.microsoft.com",
              url.user == nil, url.password == nil, url.port == nil || url.port == 443,
              !url.path.isEmpty else { throw MicrosoftGraphError.invalidResponse }
        return url
    }

    private func pullRemoteChanges(profile: MicrosoftTodoSyncProfile, token: String) async throws {
        let needsDeltaQueryUpgrade = UserDefaults.standard.integer(forKey: deltaQueryVersionKey(for: profile)) < Self.taskDeltaQueryVersion
        var nextURL = needsDeltaQueryUpgrade ? nil : try profile.deltaLink.map { try Self.checkedDeltaLink($0) }
        let isFullScan = nextURL == nil
        var seenRemoteTaskIDs: Set<String> = []
        var finalDeltaLink: String?
        repeat {
            let page = try await graph.taskDeltaPage(listID: profile.defaultListIdentifier, url: nextURL, token: token)
            activeDiagnosticReport?.pulledEntries += page.value.count
            seenRemoteTaskIDs.formUnion(page.value.filter { $0.removed == nil }.map(\.id))
            try apply(page.value, profile: profile)
            try modelContext?.save()
            nextURL = try page.nextLink.map { try Self.checkedDeltaLink($0) }
            finalDeltaLink = page.deltaLink
        } while nextURL != nil
        _ = try Self.checkedDeltaLink(finalDeltaLink)
        if isFullScan {
            try reconcileMissingRemoteTasks(profile: profile, seenRemoteTaskIDs: seenRemoteTaskIDs)
        }
        if let finalDeltaLink {
            profile.deltaLink = finalDeltaLink
            UserDefaults.standard.set(Self.taskDeltaQueryVersion, forKey: deltaQueryVersionKey(for: profile))
        }
        if let context = modelContext {
            WidgetSnapshotService.write(context: context)
        }
    }

    private func reconcileMissingRemoteTasks(
        profile: MicrosoftTodoSyncProfile,
        seenRemoteTaskIDs: Set<String>
    ) throws {
        guard let context = modelContext else { throw SyncError.notConfigured }
        let profileID = profile.id
        let links = try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>(predicate: #Predicate {
            $0.profileIdentifier == profileID
        }))
        for link in links {
            guard let remoteID = link.remoteTaskIdentifier, !seenRemoteTaskIDs.contains(remoteID) else { continue }
            guard try !Self.hasForeignLink(taskID: link.localTaskIdentifier, profileID: profileID, in: context) else { continue }
            switch link.state {
            case .pendingUpload, .remoteCreated, .unknownCreateResult:
                link.remoteTaskIdentifier = nil
                link.remoteETag = nil
                link.remoteLastModifiedAt = nil
                enqueueOperation(
                    kind: .create,
                    profile: profile,
                    localTaskID: link.localTaskIdentifier,
                    remoteTaskID: nil,
                    expectedETag: nil,
                    localUpdatedAt: try localTask(id: link.localTaskIdentifier)?.updatedAt
                )
            case .pendingLocalDeletion:
                removeOperations(profileID: profileID, localTaskID: link.localTaskIdentifier)
                removeTombstones(profileID: profileID, localTaskID: link.localTaskIdentifier)
                context.delete(link)
            case .linked, .remotelyDeleted:
                if let task = try localTask(id: link.localTaskIdentifier) { context.delete(task) }
                removeOperations(profileID: profileID, localTaskID: link.localTaskIdentifier)
                context.delete(link)
            case .localOnly:
                break
            }
        }
    }

    private func apply(_ remoteTasks: [MicrosoftTodoTask], profile: MicrosoftTodoSyncProfile) throws {
        guard let context = modelContext else { throw SyncError.notConfigured }
        let profileIdentifier = profile.id
        let allLinks = try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>())
        let foreignIDs = Set(allLinks.filter { $0.profileIdentifier != profileIdentifier }.map(\.localTaskIdentifier))
        let links = allLinks.filter { $0.profileIdentifier == profileIdentifier }
        // Duplicate links keep the one canonicalLink would select.
        var linksByRemoteID = Dictionary(links.compactMap { link in
            link.remoteTaskIdentifier.map { ($0, link) }
        }, uniquingKeysWith: { linkSortOrder($1, $0) ? $1 : $0 })
        let linksByLocalID = Dictionary(links.map { ($0.localTaskIdentifier, $0) }, uniquingKeysWith: { linkSortOrder($1, $0) ? $1 : $0 })
        let localTasks = try context.fetch(FetchDescriptor<QuadrantTask>())
        var localByID = Dictionary(localTasks.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var reservedIDs = Set(localByID.keys).union(allLinks.map(\.localTaskIdentifier))
        let tombstones = try context.fetch(FetchDescriptor<MicrosoftTodoDeletionTombstone>(predicate: #Predicate { $0.profileIdentifier == profileIdentifier }))
        let deletedRemoteIDs = Set(tombstones.map(\.remoteTaskIdentifier))
        let operations = try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>(predicate: #Predicate {
            $0.profileIdentifier == profileIdentifier
        }))
        // A pull is allowed to advance the remote cursor, but it must not erase
        // a local update that is still waiting to be delivered. This covers
        // queued, retryable, in-flight, uncertain, conflict, and permanent
        // update/create records; delete operations remain governed by the
        // tombstone path below.
        let pendingLocalTaskIDs = Set(
            operations
                .filter { operation in
                    Self.isLocalMutationOperation(operation)
                }
                .map(\.localTaskIdentifier)
        )

        for remote in remoteTasks {
            recordDiagnosticObservation(remote)
            let metadataLocalID = remote.fourQuadrantsMetadata?.localTaskIdentifier.flatMap(UUID.init(uuidString:))
            // Metadata alone cannot claim a local task. Only recover a pending
            // create belonging to this account and without a known remote ID.
            let link = linksByRemoteID[remote.id] ?? metadataLocalID.flatMap { id -> MicrosoftTodoTaskLink? in
                guard let candidate = linksByLocalID[id], candidate.remoteTaskIdentifier == nil,
                      candidate.state == .pendingUpload || candidate.state == .unknownCreateResult else { return nil }
                return candidate
            }
            if let link, foreignIDs.contains(link.localTaskIdentifier) || link.state == .localOnly { continue }
            if remote.removed != nil {
                guard let link else { continue }
                if pendingLocalTaskIDs.contains(link.localTaskIdentifier), link.state != .pendingLocalDeletion { continue }
                activeDiagnosticReport?.deleted += 1
                if let task = localByID[link.localTaskIdentifier] { context.delete(task) }
                removeOperations(profileID: profile.id, localTaskID: link.localTaskIdentifier)
                removeTombstones(profileID: profile.id, localTaskID: link.localTaskIdentifier)
                context.delete(link)
                continue
            }

            // A local delete is durable intent. A stale delta entry must not restore that task.
            guard !deletedRemoteIDs.contains(remote.id) else { continue }

            let remoteModifiedAt = parseDate(remote.lastModifiedDateTime) ?? Date()
            if let link, let local = localByID[link.localTaskIdentifier] {
                link.remoteTaskIdentifier = remote.id
                if link.state == .pendingLocalDeletion { continue }
                if pendingLocalTaskIDs.contains(link.localTaskIdentifier) {
                    activeDiagnosticReport?.pendingLocalPreserved += 1
                    continue
                }
                if Self.shouldKeepPendingLocalChange(
                    linkState: link.state,
                    localUpdatedAt: local.updatedAt,
                    remoteModifiedAt: remoteModifiedAt,
                    lastSyncedRemoteModifiedAt: link.remoteLastModifiedAt,
                    lastSyncedRemoteETag: link.remoteETag,
                    remoteETag: remote.eTag
                ) {
                    continue
                }
                update(local, from: remote)
                activeDiagnosticReport?.updated += 1
                updateRemoteShadow(link, from: remote, local: local, remoteModifiedAt: remoteModifiedAt)
            } else {
                let localID = metadataLocalID.flatMap { reservedIDs.contains($0) ? nil : $0 } ?? UUID()
                let task = makeLocalTask(from: remote, id: localID)
                context.insert(task)
                localByID[localID] = task
                reservedIDs.insert(localID)
                let newLink = MicrosoftTodoTaskLink(
                    profileIdentifier: profile.id,
                    localTaskIdentifier: task.id,
                    remoteTaskIdentifier: remote.id,
                    state: .linked
                )
                newLink.remoteETag = remote.eTag
                updateRemoteShadow(newLink, from: remote, local: task, remoteModifiedAt: remoteModifiedAt)
                context.insert(newLink)
                linksByRemoteID[remote.id] = newLink
                activeDiagnosticReport?.imported += 1
            }
        }
    }

    private func pushLocalChanges(profile: MicrosoftTodoSyncProfile, token: String) async throws {
        guard let context = modelContext else { throw SyncError.notConfigured }
        let profileIdentifier = profile.id
        let operations = try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>(predicate: #Predicate { $0.profileIdentifier == profileIdentifier }))
            .filter { $0.state != .permanentFailure }
            .filter { $0.nextAttemptAt.map { $0 <= Date() } ?? true }
            .sorted { $0.createdAt < $1.createdAt }

        for operation in operations {
            // Older versions could already have queued a second account's upload.
            if try Self.hasForeignLink(taskID: operation.localTaskIdentifier, profileID: profile.id, in: context) {
                operation.state = .permanentFailure
                operation.nextAttemptAt = nil
                operation.lastErrorMessage = String(localized: "此任务关联了多个 Microsoft 账户，已停止同步该任务。")
                try context.save()
                continue
            }
            do {
                try await deliver(operation, profile: profile, token: token)
                try context.save()
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                recordFailure(for: operation, error: error)
                try context.save()
            }
        }
        schedulePendingRetryIfNeeded()
        let remainingOperations = try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>(predicate: #Predicate {
            $0.profileIdentifier == profileIdentifier
        }))
        if let blocked = remainingOperations.first(where: { $0.state == .permanentFailure }) {
            throw SyncError.blockedOperation(blocked.lastErrorMessage ?? String(localized: "同步遇到问题"))
        }
        if !remainingOperations.isEmpty {
            throw SyncError.pendingOperationsFailed(remainingOperations.count)
        }
    }

    private func recordDurableMutation(_ mutation: TaskStore.QuadrantTaskMutation) throws {
        guard let profile = activeProfile, let context = modelContext else { return }

        switch mutation {
        case let .upsert(taskID):
            guard try !Self.hasForeignLink(taskID: taskID, profileID: profile.id, in: context) else { return }
            let link = try canonicalLink(profileID: profile.id, localTaskID: taskID, in: context)
            guard profile.hasCompletedInitialMerge || link != nil else { return }
            guard link?.state != .localOnly else { return }
            let task = try localTask(id: taskID)
            let localUpdatedAt = task?.updatedAt ?? Date()

            let durableLink: MicrosoftTodoTaskLink
            if let link {
                durableLink = link
                durableLink.state = durableLink.remoteTaskIdentifier == nil ? .pendingUpload : .pendingUpload
                durableLink.updatedAt = Date()
            } else {
                durableLink = MicrosoftTodoTaskLink(profileIdentifier: profile.id, localTaskIdentifier: taskID)
                context.insert(durableLink)
            }

            enqueueOperation(
                kind: durableLink.remoteTaskIdentifier == nil ? .create : .update,
                profile: profile,
                localTaskID: taskID,
                remoteTaskID: durableLink.remoteTaskIdentifier,
                expectedETag: durableLink.remoteETag,
                localUpdatedAt: localUpdatedAt
            )

        case let .delete(taskID):
            guard let link = try canonicalLink(profileID: profile.id, localTaskID: taskID, in: context) else { return }

            if let remoteTaskID = link.remoteTaskIdentifier {
                link.state = .pendingLocalDeletion
                link.updatedAt = Date()
                upsertTombstone(
                    profile: profile,
                    localTaskID: taskID,
                    remoteTaskID: remoteTaskID,
                    remoteETag: link.remoteETag
                )
                enqueueOperation(
                    kind: .delete,
                    profile: profile,
                    localTaskID: taskID,
                    remoteTaskID: remoteTaskID,
                    expectedETag: link.remoteETag,
                    localUpdatedAt: nil
                )
            } else {
                removeOperations(profileID: profile.id, localTaskID: taskID)
                context.delete(link)
            }
        }
    }

    private func scheduleAutomaticSync() {
        guard Self.canSynchronize(activeProfile) else { return }
        if isSyncing {
            requiresAnotherSync = true
            return
        }
        guard scheduledSyncTask == nil else { return }
        scheduledSyncTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: Self.automaticSyncDelay)
            } catch is CancellationError {
                return
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.scheduledSyncTask = nil
            await self?.synchronize()
        }
    }

    private func deliver(
        _ operation: MicrosoftTodoSyncOperation,
        profile: MicrosoftTodoSyncProfile,
        token: String
    ) async throws {
        switch operation.operationKind {
        case .create:
            try await deliverCreate(operation, profile: profile, token: token)
        case .update:
            try await deliverUpdate(operation, profile: profile, token: token)
        case .delete:
            try await deliverDelete(operation, profile: profile, token: token)
        }
    }

    private func deliverCreate(
        _ operation: MicrosoftTodoSyncOperation,
        profile: MicrosoftTodoSyncProfile,
        token: String
    ) async throws {
        guard let context = modelContext else { throw SyncError.notConfigured }
        guard let link = try canonicalLink(profileID: profile.id, localTaskID: operation.localTaskIdentifier, in: context) else {
            context.delete(operation)
            return
        }
        guard let task = try localTask(id: operation.localTaskIdentifier) else {
            context.delete(operation)
            context.delete(link)
            return
        }

        if let remoteID = link.remoteTaskIdentifier {
            operation.operationKind = .update
            operation.remoteTaskIdentifier = remoteID
            operation.state = .queued
            try await deliverUpdate(operation, profile: profile, token: token)
            return
        }

        if operation.state == .uncertain || operation.state == .inFlight {
            if let recovered = try await findRemoteTask(
                localTaskID: task.id,
                operationID: operation.operationIdentifier,
                listID: profile.defaultListIdentifier,
                token: token
            ) {
                link.remoteTaskIdentifier = recovered.id
                link.remoteETag = recovered.eTag
                link.remoteLastModifiedAt = parseDate(recovered.lastModifiedDateTime)
                link.state = .remoteCreated
                link.updatedAt = Date()
                operation.remoteTaskIdentifier = recovered.id
                operation.operationKind = .update
                operation.state = .queued
                operation.updatedAt = Date()
                try context.save()
                try await deliverUpdate(operation, profile: profile, token: token)
                return
            }
            operation.state = .queued
        }

        operation.state = .inFlight
        operation.updatedAt = Date()
        try context.save()

        let created = try await graph.createTask(
            listID: profile.defaultListIdentifier,
            payload: payload(for: task, profile: profile, operationIdentifier: operation.operationIdentifier, includingMetadata: true),
            token: token
        )

        // This checkpoint turns a successful remote POST into durable local knowledge before another request.
        updateRemoteShadow(link, from: created, local: task, remoteModifiedAt: parseDate(created.lastModifiedDateTime) ?? Date())
        link.state = .remoteCreated
        operation.remoteTaskIdentifier = created.id
        operation.operationKind = .update
        operation.state = .queued
        operation.updatedAt = Date()
        try context.save()

        try await deliverUpdate(operation, profile: profile, token: token)
    }

    private func deliverUpdate(
        _ operation: MicrosoftTodoSyncOperation,
        profile: MicrosoftTodoSyncProfile,
        token: String
    ) async throws {
        guard let context = modelContext else { throw SyncError.notConfigured }
        guard let link = try canonicalLink(profileID: profile.id, localTaskID: operation.localTaskIdentifier, in: context) else {
            context.delete(operation)
            return
        }
        guard let task = try localTask(id: operation.localTaskIdentifier) else {
            if let remoteID = link.remoteTaskIdentifier {
                upsertTombstone(profile: profile, localTaskID: link.localTaskIdentifier, remoteTaskID: remoteID, remoteETag: link.remoteETag)
                operation.operationKind = .delete
                operation.remoteTaskIdentifier = remoteID
                try await deliverDelete(operation, profile: profile, token: token)
            } else {
                context.delete(operation)
                context.delete(link)
            }
            return
        }
        guard let remoteID = link.remoteTaskIdentifier else {
            operation.operationKind = .create
            operation.state = .queued
            try await deliverCreate(operation, profile: profile, token: token)
            return
        }

        operation.state = .inFlight
        operation.updatedAt = Date()
        try context.save()

        let latestRemote: MicrosoftTodoTask
        do {
            latestRemote = try await graph.fetchTask(listID: profile.defaultListIdentifier, taskID: remoteID, token: token)
        } catch let error as MicrosoftGraphError where isNotFound(error) {
            deleteLocallyDeletedRemoteTask(task, link: link, in: context)
            context.delete(operation)
            removeTombstones(profileID: profile.id, localTaskID: task.id)
            return
        }

        let initialPayload = patchPayload(for: task, remote: latestRemote, link: link, profile: profile)
        let needsMetadataUpdate = metadataNeedsUpdate(task, remote: latestRemote)
        if initialPayload.isEmptyPatch, !needsMetadataUpdate {
            updateRemoteShadow(link, from: latestRemote, local: task, remoteModifiedAt: parseDate(latestRemote.lastModifiedDateTime) ?? Date())
            context.delete(operation)
            return
        }

        let remote: MicrosoftTodoTask
        if initialPayload.isEmptyPatch {
            // An extension-only edit has no task PATCH at all.
            remote = latestRemote
        } else {
            do {
            recordPatchFields(initialPayload)
            remote = try await graph.updateTask(
                listID: profile.defaultListIdentifier,
                taskID: remoteID,
                payload: initialPayload,
                eTag: latestRemote.eTag,
                token: token
            )
        } catch let error as MicrosoftGraphError where isPreconditionFailure(error) {
            let refreshed = try await graph.fetchTask(listID: profile.defaultListIdentifier, taskID: remoteID, token: token)
            let remoteModifiedAt = parseDate(refreshed.lastModifiedDateTime) ?? .distantPast
            guard task.updatedAt >= remoteModifiedAt else {
                update(task, from: refreshed)
                link.remoteETag = refreshed.eTag
                link.remoteLastModifiedAt = remoteModifiedAt
                link.lastSyncedLocalUpdatedAt = task.updatedAt
                link.state = .linked
                link.updatedAt = Date()
                context.delete(operation)
                return
            }
            let retryPayload = patchPayload(for: task, remote: refreshed, link: link, profile: profile)
            recordPatchFields(retryPayload)
            remote = try await graph.updateTask(
                listID: profile.defaultListIdentifier,
                taskID: remoteID,
                payload: retryPayload,
                eTag: refreshed.eTag,
                token: token
            )
        } catch let error as MicrosoftGraphError where isNotFound(error) {
            deleteLocallyDeletedRemoteTask(task, link: link, in: context)
            context.delete(operation)
            removeTombstones(profileID: profile.id, localTaskID: task.id)
            return
            }
        }

        if needsMetadataUpdate {
            let metadata = metadata(for: task, operationIdentifier: operation.operationIdentifier)
            do {
                try await graph.updateTaskMetadata(listID: profile.defaultListIdentifier, taskID: remoteID, metadata: metadata, token: token)
            } catch let error as MicrosoftGraphError where isNotFound(error) {
                do {
                    try await graph.createTaskMetadata(listID: profile.defaultListIdentifier, taskID: remoteID, metadata: metadata, token: token)
                } catch let createError as MicrosoftGraphError where isNotFound(createError) {
                    deleteLocallyDeletedRemoteTask(task, link: link, in: context)
                    context.delete(operation)
                    removeTombstones(profileID: profile.id, localTaskID: task.id)
                    return
                }
            }
        }

        updateRemoteShadow(link, from: remote, local: task, remoteModifiedAt: parseDate(remote.lastModifiedDateTime) ?? Date())
        context.delete(operation)
    }

    private func deliverDelete(
        _ operation: MicrosoftTodoSyncOperation,
        profile: MicrosoftTodoSyncProfile,
        token: String
    ) async throws {
        guard let context = modelContext else { throw SyncError.notConfigured }
        let tombstone = try tombstone(profileID: profile.id, localTaskID: operation.localTaskIdentifier, in: context)
        let remoteID = tombstone?.remoteTaskIdentifier ?? operation.remoteTaskIdentifier
        guard let remoteID else {
            context.delete(operation)
            return
        }

        do {
            try await graph.deleteTask(
                listID: profile.defaultListIdentifier,
                taskID: remoteID,
                eTag: tombstone?.remoteETag ?? operation.expectedRemoteETag,
                token: token
            )
        } catch let error as MicrosoftGraphError where isNotFound(error) {
            // A 404 already satisfies the desired delete state.
        } catch let error as MicrosoftGraphError where isPreconditionFailure(error) {
            do {
                let latest = try await graph.fetchTask(
                    listID: profile.defaultListIdentifier,
                    taskID: remoteID,
                    token: token
                )
                try await graph.deleteTask(
                    listID: profile.defaultListIdentifier,
                    taskID: remoteID,
                    eTag: latest.eTag,
                    token: token
                )
            } catch let retryError as MicrosoftGraphError where isNotFound(retryError) {
                // The task disappeared while resolving the precondition failure.
            }
        }

        if let link = try canonicalLink(profileID: profile.id, localTaskID: operation.localTaskIdentifier, in: context) {
            context.delete(link)
        }
        if let tombstone { context.delete(tombstone) }
        context.delete(operation)
    }

    private func recordFailure(for operation: MicrosoftTodoSyncOperation, error: Error) {
        operation.attemptCount += 1
        operation.lastErrorMessage = userFacingError(error)
        operation.updatedAt = Date()

        if operation.operationKind == .create, isUncertainCreateResult(error) {
            operation.state = .uncertain
            if let context = modelContext,
               let link = try? canonicalLink(profileID: operation.profileIdentifier, localTaskID: operation.localTaskIdentifier, in: context) {
                link.state = .unknownCreateResult
                link.updatedAt = Date()
            }
        } else if isRetryable(error) {
            operation.state = .retryableFailure
        } else if let graphError = error as? MicrosoftGraphError, isPreconditionFailure(graphError) {
            operation.state = .conflict
        } else {
            operation.state = .permanentFailure
        }

        if operation.state == .permanentFailure {
            operation.nextAttemptAt = nil
        } else {
            let delay = retryDelay(for: error, attempt: operation.attemptCount)
            operation.nextAttemptAt = Date().addingTimeInterval(delay)
        }
        errorMessage = operation.lastErrorMessage
    }

    private func retryDelay(for error: Error, attempt: Int) -> TimeInterval {
        if case let MicrosoftGraphError.throttled(delay) = error { return delay }
        return min(pow(2, Double(max(attempt - 1, 0))), 300)
    }

    private func isRetryable(_ error: Error) -> Bool {
        if case MicrosoftGraphError.throttled = error { return true }
        if case let MicrosoftGraphError.httpStatus(status, _) = error { return status == 429 || (500 ... 599).contains(status) }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain
    }

    private func isUncertainCreateResult(_ error: Error) -> Bool {
        if case let MicrosoftGraphError.httpStatus(status, _) = error { return (500 ... 599).contains(status) }
        let nsError = error as NSError
        return nsError.domain == NSURLErrorDomain
    }

    private func isPreconditionFailure(_ error: MicrosoftGraphError) -> Bool {
        if case let .httpStatus(status, _) = error { return status == 412 }
        return false
    }

    private func findRemoteTask(
        localTaskID: UUID,
        operationID: UUID,
        listID: String,
        token: String
    ) async throws -> MicrosoftTodoTask? {
        var nextURL: URL?
        repeat {
            let page = try await graph.taskDeltaPage(listID: listID, url: nextURL, token: token)
            if let match = page.value.first(where: {
                guard let metadata = $0.fourQuadrantsMetadata, $0.removed == nil else { return false }
                if metadata.operationIdentifier == operationID.uuidString { return true }
                return metadata.operationIdentifier == nil && metadata.localTaskIdentifier == localTaskID.uuidString
            }) {
                return match
            }
            nextURL = try page.nextLink.map { try Self.checkedDeltaLink($0) }
        } while nextURL != nil
        return nil
    }

    private func canonicalLink(
        profileID: UUID,
        localTaskID: UUID,
        in context: ModelContext
    ) throws -> MicrosoftTodoTaskLink? {
        let descriptor = FetchDescriptor<MicrosoftTodoTaskLink>(predicate: #Predicate {
            $0.profileIdentifier == profileID && $0.localTaskIdentifier == localTaskID
        })
        let links = try context.fetch(descriptor)
        guard let selected = links.sorted(by: linkSortOrder).first else { return nil }
        for duplicate in links where duplicate.id != selected.id {
            moveOperations(from: duplicate, to: selected, in: context)
            context.delete(duplicate)
        }
        return selected
    }

    private func linkSortOrder(_ lhs: MicrosoftTodoTaskLink, _ rhs: MicrosoftTodoTaskLink) -> Bool {
        switch (lhs.remoteTaskIdentifier != nil, rhs.remoteTaskIdentifier != nil) {
        case (true, false): return true
        case (false, true): return false
        default: return lhs.updatedAt > rhs.updatedAt
        }
    }

    private func moveOperations(
        from source: MicrosoftTodoTaskLink,
        to destination: MicrosoftTodoTaskLink,
        in context: ModelContext
    ) {
        let profileID = source.profileIdentifier
        let localTaskID = source.localTaskIdentifier
        let descriptor = FetchDescriptor<MicrosoftTodoSyncOperation>(predicate: #Predicate {
            $0.profileIdentifier == profileID && $0.localTaskIdentifier == localTaskID
        })
        guard let operations = try? context.fetch(descriptor) else { return }
        for operation in operations {
            if operation.remoteTaskIdentifier == nil {
                operation.remoteTaskIdentifier = destination.remoteTaskIdentifier
            }
        }
    }

    private func enqueueOperation(
        kind: MicrosoftTodoOperationKind,
        profile: MicrosoftTodoSyncProfile,
        localTaskID: UUID,
        remoteTaskID: String?,
        expectedETag: String?,
        localUpdatedAt: Date?
    ) {
        guard let context = modelContext else { return }
        let profileID = profile.id
        let descriptor = FetchDescriptor<MicrosoftTodoSyncOperation>(predicate: #Predicate {
            $0.profileIdentifier == profileID && $0.localTaskIdentifier == localTaskID
        })
        let existing = (try? context.fetch(descriptor)) ?? []
        let operation = existing.sorted { $0.updatedAt > $1.updatedAt }.first

        if let operation {
            operation.operationKind = operation.operationKind == .create && kind == .update ? .create : kind
            operation.remoteTaskIdentifier = remoteTaskID ?? operation.remoteTaskIdentifier
            operation.expectedRemoteETag = expectedETag ?? operation.expectedRemoteETag
            operation.localUpdatedAt = localUpdatedAt ?? operation.localUpdatedAt
            operation.state = .queued
            operation.nextAttemptAt = nil
            operation.lastErrorMessage = nil
            operation.updatedAt = Date()
            for duplicate in existing where duplicate.id != operation.id { context.delete(duplicate) }
            return
        }

        context.insert(MicrosoftTodoSyncOperation(
            profileIdentifier: profileID,
            localTaskIdentifier: localTaskID,
            remoteTaskIdentifier: remoteTaskID,
            operationKind: kind,
            expectedRemoteETag: expectedETag,
            localUpdatedAt: localUpdatedAt
        ))
    }

    private func removeOperations(profileID: UUID, localTaskID: UUID) {
        guard let context = modelContext else { return }
        let descriptor = FetchDescriptor<MicrosoftTodoSyncOperation>(predicate: #Predicate {
            $0.profileIdentifier == profileID && $0.localTaskIdentifier == localTaskID
        })
        for operation in (try? context.fetch(descriptor)) ?? [] { context.delete(operation) }
    }

    private func tombstone(
        profileID: UUID,
        localTaskID: UUID,
        in context: ModelContext
    ) throws -> MicrosoftTodoDeletionTombstone? {
        let descriptor = FetchDescriptor<MicrosoftTodoDeletionTombstone>(predicate: #Predicate {
            $0.profileIdentifier == profileID && $0.localTaskIdentifier == localTaskID
        })
        let tombstones = try context.fetch(descriptor)
        guard let selected = tombstones.sorted(by: { $0.updatedAt > $1.updatedAt }).first else { return nil }
        for duplicate in tombstones where duplicate.id != selected.id { context.delete(duplicate) }
        return selected
    }

    private func upsertTombstone(
        profile: MicrosoftTodoSyncProfile,
        localTaskID: UUID,
        remoteTaskID: String,
        remoteETag: String?
    ) {
        guard let context = modelContext else { return }
        if let existing = try? tombstone(profileID: profile.id, localTaskID: localTaskID, in: context) {
            existing.remoteTaskIdentifier = remoteTaskID
            existing.remoteETag = remoteETag ?? existing.remoteETag
            existing.updatedAt = Date()
        } else {
            context.insert(MicrosoftTodoDeletionTombstone(
                profileIdentifier: profile.id,
                localTaskIdentifier: localTaskID,
                remoteTaskIdentifier: remoteTaskID,
                remoteETag: remoteETag
            ))
        }
    }

    private func removeTombstones(profileID: UUID, localTaskID: UUID) {
        guard let context = modelContext else { return }
        let descriptor = FetchDescriptor<MicrosoftTodoDeletionTombstone>(predicate: #Predicate {
            $0.profileIdentifier == profileID && $0.localTaskIdentifier == localTaskID
        })
        for tombstone in (try? context.fetch(descriptor)) ?? [] { context.delete(tombstone) }
    }

    private func repairStoredDueDateKeys() throws {
        guard let context = modelContext else { throw SyncError.notConfigured }
        let tasks = try context.fetch(FetchDescriptor<QuadrantTask>())
        for task in tasks where task.dueDateKey == nil && task.dueAt != nil {
            task.restoreLegacyDueDateKeyIfNeeded()
        }
    }

    private func restorePendingInitialMerge() {
        do {
            try prepareInitialMergeIfNeeded(present: true)
        } catch {
            errorMessage = userFacingError(error)
        }
    }

    private func prepareInitialMergeIfNeeded(present: Bool) throws {
        clearInitialMerge()
        guard let profile = activeProfile, !profile.hasCompletedInitialMerge else { return }
        guard let context = modelContext else { throw SyncError.notConfigured }
        let tasks = try Self.unlinkedTasks(in: context)
        if tasks.isEmpty {
            profile.hasCompletedInitialMerge = true
            profile.updatedAt = Date()
            do {
                try context.save()
            } catch {
                context.rollback()
                throw error
            }
        } else {
            pendingMergeProfileID = profile.id
            pendingInitialTasks = tasks
            isPresentingInitialMerge = present
        }
    }

    private func schedulePendingRetryIfNeeded() {
        retrySyncTask?.cancel()
        retrySyncTask = nil
        guard let context = modelContext, let profile = activeProfile, Self.canSynchronize(profile) else { return }
        let profileID = profile.id
        let operations = (try? context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>(predicate: #Predicate {
            $0.profileIdentifier == profileID
        }))) ?? []
        guard let nextAttempt = operations
            .filter({ $0.state != .permanentFailure })
            .compactMap(\.nextAttemptAt)
            .min() else { return }
        let delay = max(nextAttempt.timeIntervalSinceNow, 0)
        retrySyncTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: .seconds(delay))
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            self?.retrySyncTask = nil
            if self?.isSyncing == true {
                self?.requiresAnotherSync = true
                return
            }
            await self?.synchronize()
        }
    }

    private func repairSyncRecordsForActiveProfile() {
        guard let profile = activeProfile else { return }
        do {
            try repairSyncRecords(profile: profile)
            try modelContext?.save()
        } catch {
            errorMessage = userFacingError(error)
        }
    }

    private func repairSyncRecords(profile: MicrosoftTodoSyncProfile) throws {
        guard let context = modelContext else { throw SyncError.notConfigured }
        let profileID = profile.id
        let tasks = try context.fetch(FetchDescriptor<QuadrantTask>())
        let localTaskIDs = Set(tasks.map(\.id))
        let links = try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>(predicate: #Predicate { $0.profileIdentifier == profileID }))

        for localTaskID in Set(links.map(\.localTaskIdentifier)) {
            _ = try canonicalLink(profileID: profileID, localTaskID: localTaskID, in: context)
        }

        let deduplicatedLinks = try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>(predicate: #Predicate { $0.profileIdentifier == profileID }))
        for remoteTaskID in Set(deduplicatedLinks.compactMap(\.remoteTaskIdentifier)) {
            let collisions = deduplicatedLinks
                .filter { $0.remoteTaskIdentifier == remoteTaskID }
                .sorted(by: linkSortOrder)
            guard let primary = collisions.first else { continue }
            for duplicate in collisions.dropFirst() {
                duplicate.remoteTaskIdentifier = nil
                duplicate.remoteETag = nil
                duplicate.remoteLastModifiedAt = nil
                duplicate.state = .pendingUpload
                duplicate.updatedAt = Date()
                enqueueOperation(
                    kind: .create,
                    profile: profile,
                    localTaskID: duplicate.localTaskIdentifier,
                    remoteTaskID: nil,
                    expectedETag: nil,
                    localUpdatedAt: nil
                )
            }
            primary.updatedAt = Date()
        }

        let repairedLinks = try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>(predicate: #Predicate { $0.profileIdentifier == profileID }))
        for link in repairedLinks where !localTaskIDs.contains(link.localTaskIdentifier) {
            if let remoteID = link.remoteTaskIdentifier {
                upsertTombstone(profile: profile, localTaskID: link.localTaskIdentifier, remoteTaskID: remoteID, remoteETag: link.remoteETag)
                link.state = .pendingLocalDeletion
                enqueueOperation(kind: .delete, profile: profile, localTaskID: link.localTaskIdentifier, remoteTaskID: remoteID, expectedETag: link.remoteETag, localUpdatedAt: nil)
            } else {
                removeOperations(profileID: profileID, localTaskID: link.localTaskIdentifier)
                context.delete(link)
            }
        }

        let currentLinks = try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>(predicate: #Predicate { $0.profileIdentifier == profileID }))
        let linkedTaskIDs = Set(currentLinks.map(\.localTaskIdentifier))
        for task in tasks where linkedTaskIDs.contains(task.id) {
            guard let link = try canonicalLink(profileID: profileID, localTaskID: task.id, in: context), link.state != .localOnly else { continue }
            let localTaskID = task.id
            let operations = try context.fetch(FetchDescriptor<MicrosoftTodoSyncOperation>(predicate: #Predicate {
                $0.profileIdentifier == profileID && $0.localTaskIdentifier == localTaskID
            }))
            guard operations.isEmpty else { continue }
            if link.state == .pendingLocalDeletion, let remoteID = link.remoteTaskIdentifier {
                enqueueOperation(kind: .delete, profile: profile, localTaskID: task.id, remoteTaskID: remoteID, expectedETag: link.remoteETag, localUpdatedAt: nil)
            } else if link.state != .linked {
                enqueueOperation(kind: link.remoteTaskIdentifier == nil ? .create : .update, profile: profile, localTaskID: task.id, remoteTaskID: link.remoteTaskIdentifier, expectedETag: link.remoteETag, localUpdatedAt: task.updatedAt)
            }
        }
    }

    static func unlinkedTasks(in context: ModelContext) throws -> [QuadrantTask] {
        // A local-only decision must survive account changes too.
        let links = try context.fetch(FetchDescriptor<MicrosoftTodoTaskLink>())
        let linkedIDs = Set(links.map(\.localTaskIdentifier))
        return try context.fetch(FetchDescriptor<QuadrantTask>()).filter { !linkedIDs.contains($0.id) }
    }

    static func hasForeignLink(taskID: UUID, profileID: UUID, in context: ModelContext) throws -> Bool {
        var descriptor = FetchDescriptor<MicrosoftTodoTaskLink>(predicate: #Predicate {
            $0.localTaskIdentifier == taskID && $0.profileIdentifier != profileID
        })
        descriptor.fetchLimit = 1
        return try !context.fetch(descriptor).isEmpty
    }

    private func localTask(id: UUID) throws -> QuadrantTask? {
        guard let context = modelContext else { throw SyncError.notConfigured }
        let descriptor = FetchDescriptor<QuadrantTask>(predicate: #Predicate { $0.id == id })
        return try context.fetch(descriptor).first
    }

    private func remoteTaskIdentifier(for localTaskID: UUID, profileID: UUID) throws -> String? {
        guard let context = modelContext else { throw SyncError.notConfigured }
        let descriptor = FetchDescriptor<MicrosoftTodoTaskLink>(predicate: #Predicate {
            $0.profileIdentifier == profileID && $0.localTaskIdentifier == localTaskID
        })
        return try context.fetch(descriptor).first?.remoteTaskIdentifier
    }

    static func shouldKeepPendingLocalChange(
        linkState: MicrosoftTodoLinkState,
        localUpdatedAt: Date,
        remoteModifiedAt: Date,
        lastSyncedRemoteModifiedAt: Date?,
        lastSyncedRemoteETag: String?,
        remoteETag: String?
    ) -> Bool {
        guard linkState == .pendingUpload else { return false }

        let remoteChangedSinceLastSync: Bool
        if let lastSyncedRemoteETag, let remoteETag {
            remoteChangedSinceLastSync = lastSyncedRemoteETag != remoteETag
        } else if let lastSyncedRemoteModifiedAt {
            remoteChangedSinceLastSync = remoteModifiedAt > lastSyncedRemoteModifiedAt
        } else {
            remoteChangedSinceLastSync = false
        }
        return !remoteChangedSinceLastSync || localUpdatedAt >= remoteModifiedAt
    }

    private func makeLocalTask(from remote: MicrosoftTodoTask, id: UUID) -> QuadrantTask {
        let modifiedAt = parseDate(remote.lastModifiedDateTime) ?? Date()
        let metadata = remote.fourQuadrantsMetadata
        let task = QuadrantTask(
            id: id,
            title: remote.title ?? "",
            notes: remote.body?.content,
            createdAt: parseDate(remote.createdDateTime) ?? modifiedAt,
            updatedAt: modifiedAt,
            dueAt: nil,
            completedAt: remote.status == "completed" ? (parseDate(remote.completedDateTime) ?? modifiedAt) : nil,
            importance: importance(from: remote.importance),
            isUrgent: metadata?.manualIsUrgent ?? false,
            urgentThresholdDays: metadata?.hasUrgentThresholdDays == true ? metadata?.urgentThresholdDays : nil,
            originalUrgentThresholdDays: metadata?.hasOriginalUrgentThresholdDays == true ? metadata?.originalUrgentThresholdDays : nil,
            originalImportance: metadata?.hasOriginalImportance == true ? metadata.flatMap { ImportanceLevel(rawValue: $0.originalImportance ?? "") } : nil,
            isTop: metadata?.isTop ?? false
        )
        task.dueDateKey = dueDateKey(from: remote.dueDateTime)
        task.dueAt = task.dueDateKey.flatMap { TaskDueDate.date(for: $0) }
        return task
    }

    private func update(_ task: QuadrantTask, from remote: MicrosoftTodoTask) {
        let modifiedAt = parseDate(remote.lastModifiedDateTime) ?? Date()
        let hasTaskFieldObservation = remote.titleObservation.isObserved ||
            remote.bodyObservation.isObserved ||
            remote.dueDateTimeObservation.isObserved ||
            remote.statusObservation.isObserved ||
            remote.completedDateTimeObservation.isObserved ||
            remote.importanceObservation.isObserved
        switch remote.titleObservation {
        case let .value(title): task.title = title
        case .null: task.title = ""
        case .unobserved: break
        }
        switch remote.bodyObservation {
        case let .value(body): task.notes = body.content
        case .null: task.notes = nil
        case .unobserved: break
        }
        switch remote.dueDateTimeObservation {
        case let .value(dueDateTime):
            task.dueDateKey = dueDateKey(from: dueDateTime)
            task.dueAt = task.dueDateKey.flatMap { TaskDueDate.date(for: $0) }
        case .null:
            task.dueDateKey = nil
            task.dueAt = nil
        case .unobserved: break
        }
        switch remote.statusObservation {
        case let .value(status):
            task.completedAt = status == "completed" ? (parseDate(remote.completedDateTime) ?? modifiedAt) : nil
        case .null:
            task.completedAt = nil
        case .unobserved: break
        }
        switch remote.importanceObservation {
        case let .value(remoteImportance): task.importance = importance(from: remoteImportance)
        case .null: task.importance = .normal
        case .unobserved: break
        }
        if let metadata = remote.fourQuadrantsMetadata {
            task.manualIsUrgent = metadata.manualIsUrgent ?? task.manualIsUrgent
            task.urgentThresholdDays = metadata.hasUrgentThresholdDays == true ? metadata.urgentThresholdDays : nil
            task.originalUrgentThresholdDays = metadata.hasOriginalUrgentThresholdDays == true ? metadata.originalUrgentThresholdDays : nil
            task.originalImportance = metadata.hasOriginalImportance == true ? ImportanceLevel(rawValue: metadata.originalImportance ?? "") : nil
            task.isTop = metadata.isTop ?? task.isTop
        }
        if hasTaskFieldObservation { task.updatedAt = modifiedAt }
    }

    private func recordDiagnosticObservation(_ remote: MicrosoftTodoTask) {
        guard activeDiagnosticReport != nil else { return }
        recordObservation("title", remote.titleObservation)
        recordObservation("body", remote.bodyObservation)
        recordObservation("importance", remote.importanceObservation)
        recordObservation("status", remote.statusObservation)
        recordObservation("dueDateTime", remote.dueDateTimeObservation)
        recordObservation("completedDateTime", remote.completedDateTimeObservation)
        let recurrence: String
        switch remote.recurrence { case .unobserved: recurrence = "unobserved"; case .null: recurrence = "null"; case .value: recurrence = "value" }
        activeDiagnosticReport?.observations["recurrence", default: [:]][recurrence, default: 0] += 1
    }

    private func recordObservation<Value>(_ name: String, _ field: MicrosoftGraphField<Value>) where Value: Sendable {
        let state: String
        switch field { case .unobserved: state = "unobserved"; case .null: state = "null"; case .value: state = "value" }
        activeDiagnosticReport?.observations[name, default: [:]][state, default: 0] += 1
    }

    private func recordPatchFields(_ payload: MicrosoftTodoTaskPayload) {
        guard activeDiagnosticReport != nil else { return }
        if payload.includesTitle { activeDiagnosticReport?.patchFields["title", default: 0] += 1 }
        if payload.includesBody { activeDiagnosticReport?.patchFields["body", default: 0] += 1 }
        if payload.includesImportance { activeDiagnosticReport?.patchFields["importance", default: 0] += 1 }
        if payload.includesStatus { activeDiagnosticReport?.patchFields["status", default: 0] += 1 }
        if payload.includesDueDateTime { activeDiagnosticReport?.patchFields["dueDateTime", default: 0] += 1 }
    }

    private func payload(
        for task: QuadrantTask,
        profile: MicrosoftTodoSyncProfile,
        operationIdentifier: UUID? = nil,
        includingMetadata: Bool
    ) -> MicrosoftTodoTaskPayload {
        MicrosoftTodoTaskPayload(
            title: task.title,
            body: .init(content: task.notes ?? ""),
            importance: task.importance.rawValue,
            status: task.isCompleted ? "completed" : "notStarted",
            dueDateTime: task.effectiveDueDateKey.map {
                .init(dueDateKey: $0, timeZoneIdentifier: profile.taskTimeZoneIdentifier)
            },
            extensions: includingMetadata ? [metadata(for: task, operationIdentifier: operationIdentifier)] : nil
        )
    }

    /// Operations are deltas. In particular, do not serialize recurrence, and do
    /// not rebuild Graph's time-bearing dueDateTime from Four Quadrants' civil day.
    private func patchPayload(
        for task: QuadrantTask,
        remote: MicrosoftTodoTask,
        link: MicrosoftTodoTaskLink,
        profile: MicrosoftTodoSyncProfile
    ) -> MicrosoftTodoTaskPayload {
        let titleChanged = link.shadowTitleObserved ? link.shadowTitle != task.title : remote.title != task.title
        let notes = task.notes ?? ""
        let remoteNotes = remote.body?.content ?? ""
        let notesChanged = link.shadowNotesObserved ? (link.shadowNotes ?? "") != notes : remoteNotes != notes
        let importanceChanged = link.shadowImportanceObserved ? link.shadowImportanceRaw != task.importance.rawValue : remote.importance != task.importance.rawValue
        // Graph has richer status values. Keep deferred/waitingOnOthers/inProgress
        // unless the user explicitly toggled Four Quadrants completion.
        let completionChanged = link.shadowCompletedObserved ? link.shadowCompleted != task.isCompleted : ((remote.status == "completed") != task.isCompleted)
        let remoteDueKey = dueDateKey(from: remote.dueDateTime)
        let dueChanged = link.shadowDueDateObserved ? link.shadowDueDateKey != task.effectiveDueDateKey : remoteDueKey != task.effectiveDueDateKey
        return MicrosoftTodoTaskPayload(
            title: titleChanged ? task.title : nil,
            body: notesChanged ? .init(content: notes) : nil,
            importance: importanceChanged ? task.importance.rawValue : nil,
            status: completionChanged ? (task.isCompleted ? "completed" : "notStarted") : nil,
            dueDateTime: dueChanged ? task.effectiveDueDateKey.map { .init(dueDateKey: $0, timeZoneIdentifier: profile.taskTimeZoneIdentifier) } : nil,
            includesTitle: titleChanged,
            includesBody: notesChanged,
            includesImportance: importanceChanged,
            includesStatus: completionChanged,
            includesDueDateTime: dueChanged
        )
    }

    private func metadataNeedsUpdate(_ task: QuadrantTask, remote: MicrosoftTodoTask) -> Bool {
        guard let remoteMetadata = remote.fourQuadrantsMetadata else { return true }
        return remoteMetadata.manualIsUrgent != task.manualIsUrgent ||
            (remoteMetadata.hasUrgentThresholdDays == true ? remoteMetadata.urgentThresholdDays : nil) != task.urgentThresholdDays ||
            (remoteMetadata.hasOriginalUrgentThresholdDays == true ? remoteMetadata.originalUrgentThresholdDays : nil) != task.originalUrgentThresholdDays ||
            (remoteMetadata.hasOriginalImportance == true ? remoteMetadata.originalImportance : nil) != task.originalImportance?.rawValue ||
            remoteMetadata.isTop != task.isTop
    }

    private func updateRemoteShadow(
        _ link: MicrosoftTodoTaskLink,
        from remote: MicrosoftTodoTask,
        local task: QuadrantTask,
        remoteModifiedAt: Date
    ) {
        link.remoteTaskIdentifier = remote.id
        link.remoteETag = remote.eTag
        link.remoteLastModifiedAt = remoteModifiedAt
        link.lastSyncedLocalUpdatedAt = task.updatedAt
        if remote.recurrence.rawValue != "unobserved" {
            link.recurrenceObservationRaw = remote.recurrence.rawValue
            link.recurrenceJSON = remote.recurrence.encodedData
        }
        if remote.dueDateTimeObservation.isObserved {
            link.remoteDueDateTimeJSON = remote.dueDateTime.flatMap { try? JSONEncoder().encode($0) }
            link.shadowDueDateKey = task.effectiveDueDateKey
            link.shadowDueDateObserved = true
        }
        if remote.statusObservation.isObserved {
            link.remoteStatusRaw = remote.status
            link.shadowCompleted = task.isCompleted
            link.shadowCompletedObserved = true
        }
        if remote.titleObservation.isObserved {
            link.shadowTitle = task.title
            link.shadowTitleObserved = true
        }
        if remote.bodyObservation.isObserved {
            link.shadowNotes = task.notes
            link.shadowNotesObserved = true
        }
        if remote.importanceObservation.isObserved {
            link.shadowImportanceRaw = task.importance.rawValue
            link.shadowImportanceObserved = true
        }
        link.state = .linked
        link.updatedAt = Date()
    }

    private func metadata(for task: QuadrantTask, operationIdentifier: UUID? = nil) -> MicrosoftTodoTaskMetadata {
        MicrosoftTodoTaskMetadata(
            localTaskIdentifier: task.id.uuidString,
            manualIsUrgent: task.manualIsUrgent,
            urgentThresholdDays: task.urgentThresholdDays,
            originalUrgentThresholdDays: task.originalUrgentThresholdDays,
            originalImportance: task.originalImportance?.rawValue,
            isTop: task.isTop,
            operationIdentifier: operationIdentifier
        )
    }

    private func importance(from remoteValue: String?) -> ImportanceLevel {
        ImportanceLevel(rawValue: remoteValue ?? "") ?? .normal
    }

    static func isLocalMutationOperation(_ operation: MicrosoftTodoSyncOperation) -> Bool {
        operation.operationKind == .update || operation.operationKind == .create
    }

    private func deltaQueryVersionKey(for profile: MicrosoftTodoSyncProfile) -> String {
        "MicrosoftTodo.taskDeltaQueryVersion.\(profile.id.uuidString)"
    }

    static func restorableAccountIdentifier(
        savedProfileID: String?, profiles: [MicrosoftTodoSyncProfile], cachedAccountIDs: Set<String>
    ) -> String? {
        // Legacy installations did not save a selection. An explicit sign-out
        // stores an empty string so another cached identity cannot take over.
        let candidates = profiles.filter { profile in
            !profile.accountIdentifier.isEmpty && cachedAccountIDs.contains(profile.accountIdentifier) &&
            (savedProfileID == nil || savedProfileID == profile.id.uuidString)
        }
        guard candidates.count == 1 else { return nil }
        return candidates.first?.accountIdentifier
    }

    private func restoreCachedAccount() {
        guard let modelContext else { return }
        let savedProfileID = profileDefaults?.string(forKey: Self.activeProfileKey)
        guard savedProfileID != "" else { return }
        do {
            let profiles = try modelContext.fetch(FetchDescriptor<MicrosoftTodoSyncProfile>())
            guard !profiles.isEmpty else { return }
            let app = try makeApplication()
            let accounts = try app.allAccounts()
            guard let identifier = Self.restorableAccountIdentifier(
                savedProfileID: savedProfileID, profiles: profiles,
                cachedAccountIDs: Set(accounts.compactMap(\.identifier))
            ), let account = accounts.first(where: { $0.identifier == identifier }),
            let profile = profiles.first(where: {
                $0.accountIdentifier == identifier && (savedProfileID == nil || $0.id.uuidString == savedProfileID)
            }) else {
                profileDefaults?.set("", forKey: Self.activeProfileKey)
                return
            }
            activate(account: account, profile: profile)
        } catch {
            errorMessage = userFacingError(error)
        }
    }

    private func acquireInteractiveToken() async throws -> MSALResult {
        let app = try makeApplication()
        let parameters = MSALInteractiveTokenParameters(
            scopes: MSALConfig.scopes,
            webviewParameters: MSALWebviewParameters(authPresentationViewController: try presentationViewController())
        )
        parameters.promptType = .selectAccount
        return try await withCheckedThrowingContinuation { continuation in
            app.acquireToken(with: parameters) { result, error in
                if let error { continuation.resume(throwing: error) }
                else if let result { continuation.resume(returning: result) }
                else { continuation.resume(throwing: SyncError.authenticationFailed) }
            }
        }
    }

    private func acquireSilentToken() async throws -> String {
        guard let account = currentAccount else { throw SyncError.notAuthenticated }
        let app = try makeApplication()
        let parameters = MSALSilentTokenParameters(scopes: MSALConfig.scopes, account: account)
        let result: MSALResult = try await withCheckedThrowingContinuation { continuation in
            app.acquireTokenSilent(with: parameters) { result, error in
                if let error { continuation.resume(throwing: error) }
                else if let result { continuation.resume(returning: result) }
                else { continuation.resume(throwing: SyncError.authenticationFailed) }
            }
        }
        guard result.account.identifier == account.identifier, !result.accessToken.isEmpty else {
            throw SyncError.authenticationFailed
        }
        return result.accessToken
    }

    private func makeApplication() throws -> MSALPublicClientApplication {
        if let application { return application }
        let authority = try MSALAADAuthority(url: URL(string: MSALConfig.authority)!)
        let configuration = MSALPublicClientApplicationConfig(clientId: MSALConfig.clientID, redirectUri: MSALConfig.redirectUri, authority: authority)
        // The authority is a fixed Microsoft public-cloud endpoint, so it can be trusted locally.
        // This avoids a separate instance-discovery request before the system web session opens.
        configuration.knownAuthorities = [authority]
        // MSAL defaults to the shared com.microsoft.adalcache group. This app doesn't
        // need cross-app SSO, so keep tokens in this target's private Keychain group.
        // It avoids requiring the Keychain Sharing entitlement on every app variant.
        configuration.cacheConfig.keychainSharingGroup = Bundle.main.bundleIdentifier ?? MSALConfig.bundleID
        let application = try MSALPublicClientApplication(configuration: configuration)
        self.application = application
        return application
    }

    #if os(iOS)
    private func presentationViewController() throws -> UIViewController {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
              let root = scene.windows.first(where: \.isKeyWindow)?.rootViewController else {
            throw SyncError.presentationUnavailable
        }
        return topPresentationViewController(from: root)
    }

    private func topPresentationViewController(from controller: UIViewController) -> UIViewController {
        if let presented = controller.presentedViewController {
            return topPresentationViewController(from: presented)
        }
        if let navigation = controller as? UINavigationController,
           let visible = navigation.visibleViewController {
            return topPresentationViewController(from: visible)
        }
        if let tab = controller as? UITabBarController,
           let selected = tab.selectedViewController {
            return topPresentationViewController(from: selected)
        }
        return controller
    }
    #elseif os(macOS)
    private func presentationViewController() throws -> NSViewController {
        guard let controller = MacAuthenticationPresentation.viewController() else {
            throw SyncError.presentationUnavailable
        }
        return controller
    }
    #endif

    private func parseDate(_ value: String?) -> Date? {
        guard let value else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        let fallback = DateFormatter()
        fallback.locale = Locale(identifier: "en_US_POSIX")
        fallback.timeZone = TimeZone(secondsFromGMT: 0)
        fallback.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSSSSS"
        return fallback.date(from: value)
    }

    private func parseDate(_ value: MicrosoftTodoTask.DateTimeValue?) -> Date? {
        guard let value, let dateTime = value.dateTime else { return nil }
        if dateTime.hasSuffix("Z") {
            return parseDate(dateTime)
        }

        let timeZone = value.timeZone
            .map(MicrosoftGraphTimeZone.foundationIdentifier(for:))
            .flatMap(TimeZone.init(identifier:)) ?? .current
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        for format in ["yyyy-MM-dd'T'HH:mm:ss.SSSSSSS", "yyyy-MM-dd'T'HH:mm:ss.SSS", "yyyy-MM-dd'T'HH:mm:ss"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: dateTime) { return date }
        }
        return nil
    }

    private func dueDateKey(from value: MicrosoftTodoTask.DateTimeValue?) -> String? {
        guard let dateTime = value?.dateTime,
              dateTime.count >= 10 else { return nil }
        let key = String(dateTime.prefix(10))
        return TaskDueDate.isValid(key) ? key : nil
    }

    private func requiresDeltaReset(_ error: MicrosoftGraphError) -> Bool {
        if case let .httpStatus(status, message) = error {
            return status == 410 || message.localizedCaseInsensitiveContains("syncStateNotFound")
        }
        return false
    }

    private func isNotFound(_ error: MicrosoftGraphError) -> Bool {
        if case let .httpStatus(status, _) = error {
            return status == 404
        }
        return false
    }

    private func deleteLocallyDeletedRemoteTask(_ task: QuadrantTask, link: MicrosoftTodoTaskLink, in context: ModelContext) {
        context.delete(task)
        context.delete(link)
    }

    private func saveContext() {
        do { try modelContext?.save() }
        catch { errorMessage = userFacingError(error) }
    }

    private func userFacingError(_ error: Error) -> String {
        if let graphError = error as? MicrosoftGraphError {
            return graphError.errorDescription ?? String(localized: "Microsoft Graph 请求失败。")
        }
        if containsOfflineError(error) {
            return String(localized: "网络暂时不可用。")
        }
        let nsError = error as NSError
        if nsError.domain == MSALErrorDomain {
            return String(format: String(localized: "ms_login_failure"), nsError.code)
        }
        if let localizedError = error as? LocalizedError,
           let description = localizedError.errorDescription,
           !description.isEmpty {
            return description
        }
        return String(format: String(localized: "ms_sync_failure"), nsError.code)
    }

    private func containsOfflineError(_ error: Error) -> Bool {
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain,
           nsError.code == NSURLErrorNotConnectedToInternet {
            return true
        }
        return nsError.userInfo.values
            .compactMap { $0 as? NSError }
            .contains { containsOfflineError($0) }
    }

    private enum SyncError: LocalizedError {
        case notConfigured, notAuthenticated, defaultListNotFound, authenticationFailed, presentationUnavailable
        case pendingOperationsFailed(Int)
        case blockedOperation(String)
        var errorDescription: String? {
            switch self {
            case .notConfigured: String(localized: "同步服务尚未准备好。")
            case .notAuthenticated: String(localized: "请先连接 Microsoft 帐户。")
            case .defaultListNotFound: String(localized: "未找到 Microsoft To Do 的默认 Tasks 清单。")
            case .authenticationFailed: String(localized: "Microsoft 登录没有返回有效令牌。")
            case .presentationUnavailable: String(localized: "当前无法打开 Microsoft 登录页面。")
            case let .blockedOperation(message): message
            case let .pendingOperationsFailed(count): String(format: String(localized: "ms_sync_retry_count"), count)
            }
        }
    }
}
