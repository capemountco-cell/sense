import Foundation
import UIKit
import SenseKit

/// Runs monitoring sessions: records a Bluetooth sensor or the watch's Health readings on the phone,
/// or mirrors a session the Sense watch app is recording. Keeps the live numbers (current, µ, Δ) and raises alerts.
@MainActor
final class SessionRecorder: ObservableObject {
    @Published private(set) var live = LiveStats()
    /// A sensor session being recorded on this phone.
    @Published private(set) var active: SessionRecord?
    /// A session running on the watch.
    @Published private(set) var watchSessionID: UUID?
    @Published private(set) var watchStart: Date?
    @Published private(set) var standUpAt: Date?
    @Published private(set) var startingWatch = false
    @Published private(set) var lastAlert: (level: AlertLevel, bpm: Double, at: Date)?
    @Published var notice: String?
    /// The session that just finished, so the monitor can offer to open it.
    @Published var justFinished: UUID?

    private let store: DataStore
    private let ble: BLEHeartRateManager
    private let watch: WatchBridge
    private let health: HealthAccess
    /// Symptoms added on the phone during a watch session, merged when the watch sends the session.
    private var pendingSymptoms: [UUID: [Symptom]] = [:]
    private var pendingStandUp: [UUID: Date] = [:]
    private var pendingActivities: [UUID: [String]] = [:]
    private var watchStaleTimer: Timer?
    private var healthQuietCheck: Task<Void, Never>?

    init(store: DataStore, ble: BLEHeartRateManager, watch: WatchBridge, health: HealthAccess) {
        self.store = store
        self.ble = ble
        self.watch = watch
        self.health = health
        live = freshLive()

        ble.onHeartRate = { [weak self] bpm, at in self?.ingest(bpm, at: at, from: .sensor) }
        health.heartRate.onSamples = { [weak self] samples in self?.ingestHealth(samples) }
        watch.onHeartRate = { [weak self] id, bpm, at in
            guard let self else { return }
            if self.watchSessionID != id { self.beginWatchMirror(id: id, start: at) }
            self.ingest(bpm, at: at, from: .watch)
        }
        watch.onState = { [weak self] running, id, start in
            guard let self else { return }
            if running, let id { self.beginWatchMirror(id: id, start: start ?? Date()) }
            if !running { self.endWatchMirror() }
        }
        watch.onSession = { [weak self] s in self?.receive(s) }
        watch.onExercise = { [weak self] e in self?.store.save(e) }

        // If the watch goes quiet for two minutes, stop showing its session as live.
        watchStaleTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.watchSessionID != nil, let last = self.live.lastUpdate,
                      Date().timeIntervalSince(last) > 120, self.watch.lastHeard.map({ Date().timeIntervalSince($0) > 120 }) ?? true
                else { return }
                self.endWatchMirror()
            }
        }
    }

    /// Picked automatically: a connected Bluetooth sensor, else Sense's watch app if it's installed,
    /// else the heart rate the Apple Watch saves to Apple Health.
    var source: SessionSource {
        if ble.isConnected { return .sensor }
        if watch.isPaired, watch.isAppInstalled { return .watch }
        return .health
    }
    var isRunning: Bool { active != nil || watchSessionID != nil }
    var runningSource: SessionSource? { active?.source ?? (watchSessionID != nil ? .watch : nil) }
    var sessionStart: Date? { active?.start ?? watchStart }
    var activeSamples: [HRSample] { active?.samples ?? live.recent }

    /// Which device's readings the monitor shows right now.
    private var displaySource: SessionSource {
        if watchSessionID != nil { return .watch }
        if let active { return active.source }
        return source
    }

    func thresholdsChanged() {
        live.thresholds = store.settings.thresholds
        live.repeatInterval = store.settings.repeatAlerts ? 120 : nil
    }

    private func freshLive() -> LiveStats {
        var l = LiveStats(thresholds: store.settings.thresholds)
        l.repeatInterval = store.settings.repeatAlerts ? 120 : nil
        return l
    }

    // MARK: Readings

    private func ingest(_ bpm: Double, at: Date, from: SessionSource) {
        guard from == displaySource else { return }
        let sample = HRSample(time: at, bpm: bpm)
        // Health can hand over readings that are minutes old; alert only on current ones.
        if let level = live.add(sample), isRunning, Date().timeIntervalSince(at) < 120 { alert(level, bpm: bpm, at: at) }
        if var s = active {
            s.samples.append(sample)
            active = s
            if s.samples.count % 30 == 0 { store.saveDraft(s) }
        }
        store.liveBPM = Int(bpm.rounded())
        store.isLive = isRunning
        if isRunning { store.refreshWidget(force: false) }
    }

    private func ingestHealth(_ samples: [HRSample]) {
        guard let s = active, s.source == .health else { return }
        let fresh = HRSample.newer(samples, than: s.samples.last?.time)
        guard !fresh.isEmpty else { return }
        for sample in fresh { ingest(sample.bpm, at: sample.time, from: .health) }
        if let device = health.heartRate.latestDevice, var a = active, a.deviceName != device {
            a.deviceName = device
            active = a
        }
        store.saveDraft(active ?? s)
    }

    private func alert(_ level: AlertLevel, bpm: Double, at: Date) {
        lastAlert = (level, bpm, at)
        guard store.settings.hapticAlerts, !store.settings.alertsPaused(at: at) else { return }
        let g = UINotificationFeedbackGenerator()
        g.notificationOccurred(level.severity >= 2 ? .error : .warning)
        if UIApplication.shared.applicationState != .active {
            ReminderScheduler.postAlert(level: level, bpm: bpm)
        }
    }

    // MARK: Start / stop

    func start() async {
        guard !isRunning else { return }
        live = freshLive()
        standUpAt = nil
        justFinished = nil
        switch source {
        case .sensor:
            guard ble.isConnected else {
                notice = "Connect your heart-rate sensor first."
                return
            }
            let s = SessionRecord(start: Date(), source: .sensor, deviceName: ble.connectedName)
            active = s
            store.saveDraft(s)
            store.isLive = true
            store.refreshWidget()
        case .health:
            guard health.isAvailable else {
                notice = "Apple Health isn't available on this device."
                return
            }
            if !(await health.requestAuthorization()), let why = health.lastError {
                notice = why
                return
            }
            let start = Date()
            let s = SessionRecord(start: start, source: .health, deviceName: health.heartRate.latestDevice ?? "Apple Watch")
            active = s
            store.saveDraft(s)
            store.isLive = true
            store.refreshWidget()
            health.heartRate.startStreaming(from: start)
            watchForQuietHealth(sessionID: s.id)
        case .watch:
            if watch.isPaired, !watch.isAppInstalled {
                notice = "Sense isn't installed on your Apple Watch. Choose Health to use the heart rate your watch saves to Apple Health."
                return
            }
            startingWatch = true
            defer { startingWatch = false }
            await health.requestAuthorization()
            do {
                try await health.startWatchApp()
                watch.send(command: WatchKey.Kind.startSession)
                notice = "Starting on your Apple Watch…"
            } catch {
                if watch.isReachable {
                    watch.send(command: WatchKey.Kind.startSession)
                    notice = "Starting on your Apple Watch…"
                } else {
                    notice = "Open Sense on your Apple Watch and tap Start. Your iPhone will follow along."
                }
            }
        }
    }

    /// If no reading arrives soon after starting, work out why and say so.
    private func watchForQuietHealth(sessionID: UUID) {
        healthQuietCheck?.cancel()
        healthQuietCheck = Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            guard let self, !Task.isCancelled, let s = self.active, s.id == sessionID, s.samples.isEmpty else { return }
            let access = await self.health.heartRate.refreshLatest()
            guard !Task.isCancelled, let now = self.active, now.id == sessionID, now.samples.isEmpty else { return }
            switch access {
            case .failed(let why):
                self.notice = why
            case .noData:
                self.notice = HealthHelp.turnOnAccess
            case .working, .unknown:
                self.notice = HealthHelp.startWorkout
            }
        }
    }

    func stop() {
        healthQuietCheck?.cancel()
        health.heartRate.stopStreaming()
        if var s = active {
            s.end = Date()
            if let st = standUpAt, s.standUpAt == nil { s.standUpAt = st }
            store.save(s)
            store.clearDraft()
            active = nil
            justFinished = s.id
        }
        if watchSessionID != nil {
            watch.send(command: WatchKey.Kind.stopSession)
            notice = "Ending the session on your Apple Watch…"
        }
        standUpAt = nil
        store.isLive = watchSessionID != nil
        store.refreshWidget()
    }

    /// Marks the moment the user stood up, for the 10-minute standing check.
    func markStandUp() {
        let now = Date()
        standUpAt = now
        if var s = active {
            s.standUpAt = now
            active = s
        }
        if let id = watchSessionID {
            pendingStandUp[id] = now
            watch.send(command: WatchKey.Kind.standUp, extra: [WatchKey.at: now.timeIntervalSince1970])
        }
    }

    func addSymptoms(_ list: [Symptom], activities: [String] = []) {
        guard !list.isEmpty || !activities.isEmpty else { return }
        if var s = active {
            for sym in list where !s.symptoms.contains(where: { $0.name == sym.name }) { s.symptoms.append(sym) }
            for a in activities where !s.activities.contains(a) { s.activities.append(a) }
            active = s
        } else if let id = watchSessionID {
            pendingSymptoms[id, default: []] += list
            pendingActivities[id, default: []] += activities
        }
    }

    // MARK: Watch mirroring

    private func beginWatchMirror(id: UUID, start: Date) {
        guard watchSessionID != id else { return }
        watchSessionID = id
        watchStart = start
        live = freshLive()
        standUpAt = nil
        notice = nil
        store.isLive = true
    }

    private func endWatchMirror() {
        guard watchSessionID != nil else { return }
        watchSessionID = nil
        watchStart = nil
        standUpAt = nil
        store.isLive = active != nil
        store.refreshWidget()
    }

    private func receive(_ incoming: SessionRecord) {
        var s = incoming
        if let extra = pendingSymptoms.removeValue(forKey: s.id) {
            for sym in extra where !s.symptoms.contains(where: { $0.name == sym.name }) { s.symptoms.append(sym) }
        }
        if s.standUpAt == nil, let st = pendingStandUp.removeValue(forKey: s.id) { s.standUpAt = st }
        for a in pendingActivities.removeValue(forKey: s.id) ?? [] where !s.activities.contains(a) { s.activities.append(a) }
        store.mergeIncoming(s)
        if s.id == watchSessionID {
            endWatchMirror()
            justFinished = s.id
        }
        notice = nil
    }
}

/// What to tell someone when Health readings don't arrive.
enum HealthHelp {
    static let turnOnAccess = "Sense can't see any heart rate in Apple Health. iPhone apps can't see Health data until you allow it: open the Settings app, then Privacy & Security → Health → Sense, and turn on Heart Rate. Then start the session again."
    static let startWorkout = "No new heart rate from Health yet. Start a workout on your Apple Watch (Mind & Body or Other) so it saves a reading every few seconds. Readings take a few seconds to reach your iPhone."
}
