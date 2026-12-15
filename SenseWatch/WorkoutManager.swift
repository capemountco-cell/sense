import Foundation
import HealthKit
import WatchKit
import SenseKit

/// Runs a monitoring session as a HealthKit workout, which is what lets the watch read heart
/// rate every few seconds with the screen down. The workout is discarded at the end, so
/// sessions don't show up as exercise in Activity.
@MainActor
final class WorkoutManager: NSObject, ObservableObject {
    static let shared = WorkoutManager()

    @Published private(set) var isRunning = false
    @Published private(set) var isStarting = false
    @Published private(set) var live = LiveStats()
    @Published private(set) var startDate: Date?
    @Published private(set) var standUpAt: Date?
    @Published private(set) var lastFinished: SessionRecord?
    @Published var errorText: String?
    @Published var settings: AppSettings

    let healthStore = HKHealthStore()
    let phone = PhoneLink()
    private var session: HKWorkoutSession?
    private var builder: HKLiveWorkoutBuilder?
    private var record: SessionRecord?

    private static let settingsKey = "settings"

    override init() {
        if let d = UserDefaults.standard.data(forKey: Self.settingsKey), let s = try? JSONDecoder().decode(AppSettings.self, from: d) {
            settings = s
        } else {
            settings = AppSettings()
        }
        super.init()
        phone.workout = self
        live = LiveStats(thresholds: settings.thresholds)
    }

    func apply(settings s: AppSettings) {
        settings = s
        live.thresholds = s.thresholds
        live.repeatInterval = s.repeatAlerts ? 120 : nil
        if let d = try? JSONEncoder().encode(s) { UserDefaults.standard.set(d, forKey: Self.settingsKey) }
    }

    var nextReminder: Date? {
        settings.remindersEnabled ? ReminderTime.next(of: settings.reminders, after: Date(), calendar: .current) : nil
    }

    // MARK: Authorization

    func requestAuthorization() async -> Bool {
        guard HKHealthStore.isHealthDataAvailable() else { return false }
        do {
            try await healthStore.requestAuthorization(toShare: [HKObjectType.workoutType()],
                                                       read: [HKQuantityType(.heartRate), HKObjectType.workoutType()])
            return true
        } catch {
            return false
        }
    }

    // MARK: Session

    func start() async {
        guard !isRunning, !isStarting else { return }
        isStarting = true
        defer { isStarting = false }
        errorText = nil
        _ = await requestAuthorization()

        let config = HKWorkoutConfiguration()
        config.activityType = .mindAndBody
        config.locationType = .indoor
        do {
            let session = try HKWorkoutSession(healthStore: healthStore, configuration: config)
            let builder = session.associatedWorkoutBuilder()
            builder.dataSource = HKLiveWorkoutDataSource(healthStore: healthStore, workoutConfiguration: config)
            session.delegate = self
            builder.delegate = self
            self.session = session
            self.builder = builder

            let start = Date()
            session.startActivity(with: start)
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                builder.beginCollection(withStart: start) { ok, error in
                    if ok { cont.resume() } else { cont.resume(throwing: error ?? CocoaError(.featureUnsupported)) }
                }
            }
            let rec = SessionRecord(start: start, source: .watch, deviceName: "Apple Watch")
            record = rec
            startDate = start
            standUpAt = nil
            var l = LiveStats(thresholds: settings.thresholds)
            l.repeatInterval = settings.repeatAlerts ? 120 : nil
            live = l
            isRunning = true
            WKInterfaceDevice.current().play(.start)
            phone.sendState(running: true, id: rec.id, start: start)
        } catch {
            session?.end()
            session = nil
            builder = nil
            errorText = "Couldn't start. Check that Sense can read heart rate in the Health settings on your iPhone."
        }
    }

    func stop() async {
        guard isRunning else { return }
        let end = Date()
        isRunning = false
        session?.end()
        if let builder {
            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                builder.endCollection(withEnd: end) { _, _ in cont.resume() }
            }
            builder.discardWorkout()
        }
        session = nil
        builder = nil
        WKInterfaceDevice.current().play(.stop)

        guard var rec = record else { return }
        rec.end = end
        rec.standUpAt = standUpAt
        rec.updatedAt = Date()
        record = nil
        lastFinished = rec
        phone.sendSession(rec)
        phone.sendState(running: false, id: rec.id, start: rec.start)
        startDate = nil
        standUpAt = nil
    }

    func markStandUp(at date: Date = Date()) {
        guard isRunning else { return }
        standUpAt = date
        WKInterfaceDevice.current().play(.click)
    }

    var currentSamples: [HRSample] { record?.samples ?? [] }

    // MARK: Readings

    fileprivate func ingest(bpm: Double, at date: Date) {
        guard isRunning, var rec = record else { return }
        let s = HRSample(time: date, bpm: bpm)
        if let last = rec.samples.last, last.time >= date { return }
        rec.samples.append(s)
        record = rec
        if let level = live.add(s), !settings.alertsPaused(at: date) {
            WKInterfaceDevice.current().play(level.isHigh ? (level.severity >= 2 ? .failure : .directionUp) : .directionDown)
        }
        phone.sendHeartRate(id: rec.id, bpm: bpm, at: date)
    }
}

extension WorkoutManager: HKWorkoutSessionDelegate {
    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didChangeTo toState: HKWorkoutSessionState,
                                    from fromState: HKWorkoutSessionState, date: Date) {}

    nonisolated func workoutSession(_ workoutSession: HKWorkoutSession, didFailWithError error: Error) {
        Task { @MainActor in
            self.errorText = "The session stopped unexpectedly."
            await self.stop()
        }
    }
}

extension WorkoutManager: HKLiveWorkoutBuilderDelegate {
    nonisolated func workoutBuilderDidCollectEvent(_ workoutBuilder: HKLiveWorkoutBuilder) {}

    nonisolated func workoutBuilder(_ workoutBuilder: HKLiveWorkoutBuilder, didCollectDataOf collectedTypes: Set<HKSampleType>) {
        let hr = HKQuantityType(.heartRate)
        guard collectedTypes.contains(hr), let stats = workoutBuilder.statistics(for: hr),
              let q = stats.mostRecentQuantity() else { return }
        let bpm = q.doubleValue(for: HKUnit.count().unitDivided(by: .minute()))
        let at = stats.mostRecentQuantityDateInterval()?.end ?? Date()
        Task { @MainActor in self.ingest(bpm: bpm, at: at) }
    }
}
