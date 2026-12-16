import SwiftUI

/// A compact, app-wide status affordance for the Microsoft To Do bridge.
///
/// The control intentionally represents the synchronizer as one status surface
/// rather than exposing the state of individual tasks in the board.
struct SyncStatusControl: View {
    @ObservedObject private var syncService: SyncService
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShowingDetails = false

    init(syncService: SyncService? = nil) {
        _syncService = ObservedObject(wrappedValue: syncService ?? .shared)
    }

    var body: some View {
        Button {
            isShowingDetails = true
        } label: {
            SyncStateIcon(state: syncService.syncPresentationState, size: 40)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(statusTitle))
        .accessibilityValue(Text(statusSummary))
        .accessibilityHint(Text("sync_status_details_hint"))
        .accessibilityAddTraits(.isButton)
        .sheet(isPresented: $isShowingDetails) {
            SyncStatusDetailsView(syncService: syncService)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        .transaction { transaction in
            if reduceMotion {
                transaction.animation = nil
            }
        }
    }

    private var statusTitle: String { syncService.syncPresentationState.localizedTitle }
    private var statusSummary: String { syncService.syncPresentationState.summary(isConnected: syncService.isAuthenticated) }
}

extension SyncPresentationState {
    var localizedTitle: String {
        switch self {
        case .connecting: return String(localized: "sync_status_connecting")
        case .syncing: return String(localized: "sync_status_syncing")
        case .pendingInitialMerge: return String(localized: "sync_pending_merge")
        case .notYetSynced: return String(localized: "sync_waiting_first")
        case .succeeded: return String(localized: "sync_status_succeeded")
        case .failed: return String(localized: "sync_status_failed")
        case .inactive: return String(localized: "sync_status_inactive")
        }
    }

    fileprivate func summary(isConnected: Bool) -> String {
        switch self {
        case .connecting: return String(localized: "sync_status_connecting_detail")
        case .syncing: return String(localized: "sync_status_syncing_detail")
        case .pendingInitialMerge: return String(localized: "sync_pending_merge_detail")
        case .notYetSynced: return String(localized: "sync_status_never_synced")
        case let .succeeded(lastSync):
            guard let lastSync else { return String(localized: "sync_status_never_synced") }
            return String(format: String(localized: "sync_status_last_sync_format"), lastSync.formatted(date: .abbreviated, time: .shortened))
        case let .failed(message): return message
        case .inactive:
            return isConnected ? String(localized: "自动同步已关闭。") : String(localized: "sync_status_inactive_detail")
        }
    }
}

struct SyncStateIcon: View {
    let state: SyncPresentationState
    let size: CGFloat

    var body: some View {
        Group {
            switch state {
            case .connecting, .syncing:
                ProgressView().controlSize(.small).tint(.accentColor)
            case .succeeded:
                Image(systemName: "checkmark").foregroundStyle(.white)
            case .failed:
                Image(systemName: "xmark").foregroundStyle(.white)
            case .pendingInitialMerge:
                Image(systemName: "checklist").foregroundStyle(.orange)
            case .notYetSynced:
                Image(systemName: "clock").foregroundStyle(.secondary)
            case .inactive:
                Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.secondary)
            }
        }
        .font(.system(size: size * 0.45, weight: .bold))
        .frame(width: size, height: size)
        .background(Circle().fill(backgroundColor))
        .accessibilityHidden(true)
    }

    private var backgroundColor: Color {
        switch state {
        case .succeeded: return .green
        case .failed: return .red
        default: return Color(.secondarySystemBackground)
        }
    }
}

struct SyncStatusDetailsView: View {
    @ObservedObject var syncService: SyncService
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    HStack(spacing: 14) {
                        SyncStateIcon(state: syncService.syncPresentationState, size: 42)

                        VStack(alignment: .leading, spacing: 4) {
                            Text(statusTitle)
                                .font(.headline)
                            Text(statusDescription)
                                .textSelection(.enabled)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(Text(statusTitle))
                    .accessibilityValue(Text(statusDescription))
                }

                Section(String(localized: "sync_status_details_section")) {
                    if let accountName = syncService.accountName,
                       syncService.isAuthenticated {
                        LabeledContent(String(localized: "sync_status_account"), value: accountName)
                    }

                    LabeledContent(String(localized: "sync_status_last_sync"), value: lastSyncText)

                    LabeledContent(
                        String(localized: "sync_status_automatic_sync"),
                        value: syncService.isSyncEnabled
                            ? String(localized: "sync_status_enabled")
                            : String(localized: "sync_status_disabled")
                    )
                }

                Section {
                    NavigationLink {
                        SyncCenterSettingsView()
                    } label: {
                        Label("sync_manage", systemImage: "gearshape")
                    }
                }
            }
            .navigationTitle(Text("sync_status_details_title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "done")) { dismiss() }
                }
            }
        }
    }

    private var statusTitle: String { syncService.syncPresentationState.localizedTitle }
    private var statusDescription: String { syncService.syncPresentationState.summary(isConnected: syncService.isAuthenticated) }

    private var lastSyncText: String {
        guard let lastSync = syncService.lastSyncTime else {
            return String(localized: "sync_status_never_synced")
        }
        return lastSync.formatted(date: .abbreviated, time: .shortened)
    }
}

#Preview("Sync status") {
    SyncStatusControl()
        .padding()
}
