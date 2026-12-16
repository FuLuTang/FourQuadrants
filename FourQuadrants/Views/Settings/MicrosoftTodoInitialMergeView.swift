import SwiftUI

struct MicrosoftTodoInitialMergeView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var syncService: SyncService
    @State private var selectedTaskIDs: Set<UUID> = []
    @State private var profileID: UUID?

    init(syncService: SyncService) {
        self.syncService = syncService
        _profileID = State(initialValue: syncService.pendingMergeProfileID)
    }

    var body: some View {
        NavigationStack {
            List {
                if let account = syncService.accountName {
                    Label(account, systemImage: "person.crop.circle")
                        .font(.subheadline.weight(.medium))
                        .privacySensitive()
                }
                Text("sync_pending_merge_detail")
                    .foregroundStyle(.secondary)
                ForEach(syncService.pendingInitialTasks) { task in
                    Toggle(isOn: selection(for: task.id)) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(task.title)
                                .strikethrough(task.isCompleted)
                            Text(selectedTaskIDs.contains(task.id) ? String(localized: "将上传到 Microsoft To Do") : String(localized: "仅保留在本地"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("首次同步")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("稍后") {
                        syncService.cancelInitialMerge()
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("开始同步") {
                        let identifiers = selectedTaskIDs
                        Task {
                            await syncService.completeInitialMerge(profileID: profileID, includedLocalTaskIDs: identifiers)
                            if !syncService.needsInitialMerge { dismiss() }
                        }
                    }
                }
            }
        }
    }

    private func selection(for id: UUID) -> Binding<Bool> {
        Binding(
            get: { selectedTaskIDs.contains(id) },
            set: { isSelected in
                if isSelected {
                    selectedTaskIDs.insert(id)
                } else {
                    selectedTaskIDs.remove(id)
                }
            }
        )
    }
}
