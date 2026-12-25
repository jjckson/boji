import SwiftUI
import SwiftData

@main struct BojiApp: App {
    let container: ModelContainer
    @State private var store: AppStore
    init() {
        do {
            container = try ModelContainer(for: LocalRecord.self, PendingMutation.self, LocalAttachment.self, PendingPhoneReceipt.self, TrainingProgramDraft.self)
        } catch {
            fatalError("本地资料库无法打开，请保留设备数据并检查错误：\(error)")
        }
        let initialStore = AppStore(context: container.mainContext)
        _store = State(initialValue: initialStore)
        WatchWorkoutBridge.shared.configure()
        initialStore.prepareWelcome()
        // Keep a watch-owned activity when HealthKit wakes the phone in the background.
        #if DEBUG
        let restoreActivity = !ProcessInfo.processInfo.arguments.contains("-bojiDisableWorkoutActivity")
        #else
        let restoreActivity = true
        #endif
        let shouldRestore = restoreActivity && !WatchWorkoutBridge.shared.mayHaveActiveWorkout
        Task { @MainActor in
            initialStore.processWorkoutCommands()
            initialStore.finishInactiveWorkouts()
            if shouldRestore { await initialStore.restoreWorkoutActivity() }
        }
    }
    var body: some Scene {
        WindowGroup { RootView().environment(store).modelContainer(container) }
    }
}
