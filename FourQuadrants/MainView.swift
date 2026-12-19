import SwiftData
import SwiftUI
import UIKit

struct MainView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(TaskStore.self) private var taskStore
    @State private var selectedTab: Tab = .quadrant

    private enum Tab: Hashable { case daily, quadrant, list, settings }

    var body: some View {
        TabView(selection: Binding(
            get: { selectedTab },
            set: { newValue in
                if newValue == selectedTab && newValue == .daily {
                    NotificationCenter.default.post(name: .scrollDailyToNow, object: nil)
                    return
                }

                guard newValue != selectedTab else { return }

                UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
                selectedTab = newValue
            }
        )) {
            DailyView().tag(Tab.daily).tabItem { Label("tab_daily", systemImage: "calendar") }
            QuadrantViewContainer(taskStore: taskStore).tag(Tab.quadrant).tabItem { Label("tab_quadrants", systemImage: "square.grid.2x2") }
            ListView(taskStore: taskStore).tag(Tab.list).tabItem { Label("tab_list", systemImage: "list.bullet") }
            SettingsView().tag(Tab.settings).tabItem { Label("tab_settings", systemImage: "gear") }
        }
        .toolbarBackground(.visible, for: .tabBar)
        .toolbarBackground(Color(.systemGray6), for: .tabBar)
        .ignoresSafeArea(.container, edges: [.bottom])
        .onAppear {
            LiveActivityManager.shared.startTimerIfNeeded(container: modelContext.container)
            WidgetSnapshotService.write(context: modelContext)
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                LiveActivityManager.shared.checkTask(context: modelContext)
                WidgetSnapshotService.write(context: modelContext)
                Task { await SyncService.shared.synchronize() }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: .widgetRoute)) { notification in
            guard let route = notification.object as? WidgetRoute else { return }
            switch route {
            case .today:
                selectedTab = .daily
            case .quadrant, .task:
                selectedTab = .quadrant
            }
        }
        .alert("保存失败", isPresented: Binding(
            get: { taskStore.lastErrorMessage != nil },
            set: { if !$0 { taskStore.dismissLastError() } }
        )) {
            Button("好", role: .cancel) { taskStore.dismissLastError() }
        } message: {
            Text(taskStore.lastErrorMessage ?? String(localized: "请重试。"))
        }
    }
}

#Preview {
    let container = try! PersistenceController.inMemoryContainer()
    MainView().modelContainer(container).environment(TaskStore(modelContext: container.mainContext))
}
