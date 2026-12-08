import BackgroundTasks
import SwiftUI

@main
struct HousingTrackerApp: App {
    @StateObject private var store = BillStore()
    @StateObject private var workspace = Workspace()
    @StateObject private var committees = CommitteeStore()
    @Environment(\.scenePhase) private var scenePhase

    static let refreshTaskID = "org.garealtors.housingtracker.refresh"

    init() {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: Self.refreshTaskID, using: nil) { task in
            Self.handleBackgroundRefresh(task as! BGAppRefreshTask)
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(workspace)
                .environmentObject(committees)
                .task {
                    Notifier.requestPermission()   // for "became law" alerts
                    await store.refresh()
                    await committees.refresh()
                }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { Self.scheduleBackgroundRefresh() }
            if phase == .active { Task { await store.refresh(); await committees.refresh() } }
        }
    }

    /// Ask iOS to wake the app about every hour (iOS decides the exact time) to check for news and bill changes.
    static func scheduleBackgroundRefresh() {
        let req = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        req.earliestBeginDate = Date(timeIntervalSinceNow: 60 * 60)   // news updates hourly
        try? BGTaskScheduler.shared.submit(req)
    }

    static func handleBackgroundRefresh(_ task: BGAppRefreshTask) {
        scheduleBackgroundRefresh()
        let work = Task { @MainActor in
            await BillStore().refresh()
            await CommitteeStore().refresh()
            task.setTaskCompleted(success: true)
        }
        task.expirationHandler = { work.cancel() }
    }
}
