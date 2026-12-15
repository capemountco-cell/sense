import SwiftUI
import UserNotifications
import SenseKit

@main
struct SenseApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .environmentObject(model.store)
                .environmentObject(model.recorder)
                .environmentObject(model.ble)
                .environmentObject(model.watch)
                .environmentObject(model.health.heartRate)
                .environmentObject(model.cloud)
                .environmentObject(model.router)
                .preferredColorScheme(.dark)
                .tint(Palette.foreground)
                .onOpenURL { model.router.open($0) }
                .onAppear { delegate.router = model.router }
        }
        .onChange(of: phase) { _, newPhase in
            if newPhase == .active { model.becameActive() }
        }
    }
}

/// Owns the app's long-lived services and wires them together.
@MainActor
final class AppModel: ObservableObject {
    let store: DataStore
    let ble: BLEHeartRateManager
    let watch: WatchBridge
    let health: HealthAccess
    let recorder: SessionRecorder
    let cloud: CloudSync
    let router = AppRouter()

    init() {
        let store = DataStore()
        self.store = store
        ble = BLEHeartRateManager(store: store)
        watch = WatchBridge()
        health = HealthAccess()
        recorder = SessionRecorder(store: store, ble: ble, watch: watch, health: health)
        cloud = CloudSync(store: store)

        store.settingsChanged = { [weak self] settings in
            guard let self else { return }
            self.recorder.thresholdsChanged()
            self.watch.send(settings: settings)
            Task { await ReminderScheduler.reschedule(settings) }
            self.cloud.scheduleSync()
        }
        store.dataChanged = { [weak self] in self?.cloud.scheduleSync() }

        ReminderScheduler.registerCategories()
        watch.activate()
        watch.send(settings: store.settings)
        // Only touch Bluetooth (and its permission prompt) if a sensor was set up before.
        if store.settings.lastSensorID != nil || store.settings.preferredSource == .sensor { ble.activate() }
        store.refreshWidget()
    }

    func becameActive() {
        store.refreshWidget()
        if store.settings.onboarded {
            Task { await health.heartRate.refreshLatest() }
        }
        Task { await ReminderScheduler.reschedule(store.settings) }
        if store.settings.cloudBackup { Task { await cloud.sync() } }
    }
}

/// Which tab is showing, and actions requested from outside (widget, notifications).
@MainActor
final class AppRouter: ObservableObject {
    enum Tab: Hashable { case monitor, sessions, summary }
    @Published var tab: Tab = .monitor
    @Published var startRequested = false
    @Published var breatheRequested = false
    @Published var settingsRequested = false

    func open(_ url: URL) {
        guard url.scheme == SenseShared.urlScheme else { return }
        switch url.host {
        case "start":
            tab = .monitor
            startRequested = true
        case "breathe":
            breatheRequested = true
        case "sessions": tab = .sessions
        case "summary": tab = .summary
        case "settings": settingsRequested = true
        default: tab = .monitor
        }
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    @MainActor var router: AppRouter?

    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        UNUserNotificationCenter.current().delegate = self
        return true
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound, .list]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let action = response.actionIdentifier
        let category = response.notification.request.content.categoryIdentifier
        await MainActor.run {
            if action == ReminderScheduler.breatheAction || (category == "SENSE_ALERT" && action == UNNotificationDefaultActionIdentifier) {
                router?.breatheRequested = true
            } else if action == ReminderScheduler.startAction || category == ReminderScheduler.category {
                router?.tab = .monitor
                router?.startRequested = action == ReminderScheduler.startAction
            }
        }
    }
}
