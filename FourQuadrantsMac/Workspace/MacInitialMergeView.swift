import SwiftUI

struct MacInitialMergeView: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject var syncService: SyncService
    @State private var selectedIDs: Set<UUID> = []
    @State private var profileID: UUID?

    init(syncService: SyncService) {
        self.syncService = syncService
        _profileID = State(initialValue: syncService.pendingMergeProfileID)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Text("首次合并").font(.title2.weight(.semibold))
                    if let account = syncService.accountName {
                        Label(account, systemImage: "person.crop.circle")
                            .font(.subheadline.weight(.medium))
                            .privacySensitive()
                    }
                    Text("sync_pending_merge_detail")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("稍后") {
                    dismiss()
                }
                Button("开始同步") {
                    Task {
                        await syncService.completeInitialMerge(profileID: profileID, includedLocalTaskIDs: selectedIDs)
                        if !syncService.needsInitialMerge { dismiss() }
                    }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(18)
            Divider()
            List(syncService.pendingInitialTasks) { task in
                Toggle(isOn: selection(for: task.id)) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(task.title)
                            .strikethrough(task.isCompleted)
                        Text(selectedIDs.contains(task.id) ? String(localized: "将上传到 Microsoft To Do") : String(localized: "仅保留在本地"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func selection(for id: UUID) -> Binding<Bool> {
        Binding(get: { selectedIDs.contains(id) }, set: { value in
            if value { selectedIDs.insert(id) } else { selectedIDs.remove(id) }
        })
    }
}
