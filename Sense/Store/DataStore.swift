import Foundation
import SwiftUI
import WidgetKit
import SenseKit

/// All of the user's data, saved as JSON files in Application Support.
/// Each session is its own file, so saving one never rewrites the others.
@MainActor
final class DataStore: ObservableObject {
    @Published private(set) var sessions: [SessionRecord] = []
    @Published private(set) var exercises: [ExerciseRecord] = []
    @Published var settings: AppSettings {
        didSet {
            guard !suppressObservers, settings != oldValue else { return }
            // Writing a @Published property inside its own didSet runs didSet again; the fresh
            // timestamp would make every pass look like a change and recurse until the stack overflows.
            suppressObservers = true
            settings.updatedAt = Date()
            suppressObservers = false
            writeSettings()
            markDirty(.settings, AppSettingsID.id)
            settingsChanged?(settings)
            refreshWidget()
        }
    }

    /// Called whenever settings change (reminders and watch need to hear about it).
    var settingsChanged: ((AppSettings) -> Void)?
    /// Called after anything that should be backed up changes.
    var dataChanged: (() -> Void)?
    /// Live heart rate for the widget.
    var liveBPM: Int?
    var isLive = false

    private var suppressObservers = false
    private var allSessions: [UUID: SessionRecord] = [:]
    private var allExercises: [UUID: ExerciseRecord] = [:]
    private(set) var syncState = SyncState()

    let calendar: Calendar = {
        var c = Calendar.current
        c.firstWeekday = 2
        return c
    }()

    private let root: URL
    private var sessionsDir: URL { root.appendingPathComponent("sessions", isDirectory: true) }
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    enum AppSettingsID { static let id = UUID(uuidString: "5E45E000-0000-4000-8000-000000000001")! }

    enum Kind: String, Codable { case session, exercise, settings }

    struct SyncState: Codable {
        var cursor: String?
        var lastSynced: Date?
        var dirty: [String: Kind] = [:] // uuid -> kind
    }

    init(root: URL? = nil) {
        let base = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Sense", isDirectory: true)
        self.root = base
        self.settings = AppSettings()
        try? FileManager.default.createDirectory(at: sessionsDir, withIntermediateDirectories: true)
        load()
    }

    // MARK: Loading

    private func load() {
        if let d = try? Data(contentsOf: root.appendingPathComponent("settings.json")),
           let s = try? decoder.decode(AppSettings.self, from: d) {
            suppressObservers = true
            settings = s
            suppressObservers = false
        }
        if let d = try? Data(contentsOf: root.appendingPathComponent("sync.json")),
           let s = try? decoder.decode(SyncState.self, from: d) {
            syncState = s
        }
        if let d = try? Data(contentsOf: root.appendingPathComponent("exercises.json")),
           let list = try? decoder.decode([ExerciseRecord].self, from: d) {
            allExercises = Dictionary(list.map { ($0.id, $0) }, uniquingKeysWith: { a, b in a.updatedAt > b.updatedAt ? a : b })
        }
        let files = (try? FileManager.default.contentsOfDirectory(at: sessionsDir, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.pathExtension == "json" {
            if let d = try? Data(contentsOf: f), let s = try? decoder.decode(SessionRecord.self, from: d) {
                allSessions[s.id] = s
            }
        }
        // A sensor session that was still running when the app was closed: finish it where it stopped.
        if let d = try? Data(contentsOf: activeURL), var s = try? decoder.decode(SessionRecord.self, from: d) {
            if s.samples.count >= 2 {
                s.end = s.samples.last?.time
                s.updatedAt = Date()
                allSessions[s.id] = s
                writeSession(s)
                markDirty(.session, s.id)
            }
            try? FileManager.default.removeItem(at: activeURL)
        }
        publish()
    }

    private func publish() {
        sessions = allSessions.values.filter { !$0.deleted }.sorted { $0.start > $1.start }
        exercises = allExercises.values.filter { !$0.deleted }.sorted { $0.date > $1.date }
    }

    // MARK: Sessions

    func session(_ id: UUID) -> SessionRecord? { allSessions[id].flatMap { $0.deleted ? nil : $0 } }

    func save(_ session: SessionRecord) {
        var s = session
        s.updatedAt = Date()
        allSessions[s.id] = s
        writeSession(s)
        markDirty(.session, s.id)
        publish()
        refreshWidget()
        dataChanged?()
    }

    /// A session that came from the watch: keep whatever the phone already added (symptoms, notes).
    func mergeIncoming(_ incoming: SessionRecord) {
        var s = incoming
        if let existing = allSessions[s.id] {
            if s.symptoms.isEmpty { s.symptoms = existing.symptoms }
            if s.notes.isEmpty { s.notes = existing.notes }
            if s.standUpAt == nil { s.standUpAt = existing.standUpAt }
            if s.activities.isEmpty { s.activities = existing.activities }
        }
        save(s)
    }

    func delete(_ id: UUID) {
        guard var s = allSessions[id] else { return }
        s.deleted = true
        s.samples = []
        s.symptoms = []
        s.notes = ""
        save(s)
    }

    // MARK: Active (in-progress) session draft

    private var activeURL: URL { root.appendingPathComponent("active.json") }

    func saveDraft(_ s: SessionRecord) {
        if let d = try? encoder.encode(s) { try? d.write(to: activeURL, options: .atomic) }
    }

    func clearDraft() { try? FileManager.default.removeItem(at: activeURL) }

    // MARK: Exercises

    func save(_ exercise: ExerciseRecord) {
        var e = exercise
        e.updatedAt = Date()
        allExercises[e.id] = e
        writeExercises()
        markDirty(.exercise, e.id)
        publish()
        dataChanged?()
    }

    // MARK: Everything

    func deleteAll() {
        for id in Array(allSessions.keys) where !(allSessions[id]?.deleted ?? true) { delete(id) }
        for (id, var e) in allExercises where !e.deleted {
            e.deleted = true
            e.updatedAt = Date()
            allExercises[id] = e
            markDirty(.exercise, id)
        }
        writeExercises()
        publish()
        refreshWidget()
        dataChanged?()
    }

    // MARK: Sync support

    struct Change {
        var id: UUID
        var kind: Kind
        var payload: Data
        var updatedAt: Date
        var deleted: Bool
    }

    func pendingChanges(limit: Int = 200) -> [Change] {
        var out: [Change] = []
        for (key, kind) in syncState.dirty.prefix(limit) {
            guard let id = UUID(uuidString: key) else { continue }
            switch kind {
            case .session:
                if let s = allSessions[id], let d = try? encoder.encode(s) {
                    out.append(Change(id: id, kind: kind, payload: d, updatedAt: s.updatedAt, deleted: s.deleted))
                }
            case .exercise:
                if let e = allExercises[id], let d = try? encoder.encode(e) {
                    out.append(Change(id: id, kind: kind, payload: d, updatedAt: e.updatedAt, deleted: e.deleted))
                }
            case .settings:
                var s = settings
                s.lastSensorID = nil // device-specific
                if let d = try? encoder.encode(s) {
                    out.append(Change(id: id, kind: kind, payload: d, updatedAt: settings.updatedAt, deleted: false))
                }
            }
        }
        return out
    }

    func markSynced(_ sent: [Change], cursor: String?) {
        for c in sent {
            let current: Date? = switch c.kind {
            case .session: allSessions[c.id]?.updatedAt
            case .exercise: allExercises[c.id]?.updatedAt
            case .settings: settings.updatedAt
            }
            // Only clear if nothing changed while the request was in flight.
            if current == c.updatedAt { syncState.dirty[c.id.uuidString] = nil }
        }
        syncState.cursor = cursor ?? syncState.cursor
        syncState.lastSynced = Date()
        writeSync()
        objectWillChange.send()
    }

    /// Applies a record from the backup if it is newer than ours.
    func applyRemote(kind: Kind, payload: Data) {
        switch kind {
        case .session:
            guard let s = try? decoder.decode(SessionRecord.self, from: payload) else { return }
            if let mine = allSessions[s.id], mine.updatedAt >= s.updatedAt { return }
            allSessions[s.id] = s
            writeSession(s)
        case .exercise:
            guard let e = try? decoder.decode(ExerciseRecord.self, from: payload) else { return }
            if let mine = allExercises[e.id], mine.updatedAt >= e.updatedAt { return }
            allExercises[e.id] = e
            writeExercises()
        case .settings:
            guard var s = try? decoder.decode(AppSettings.self, from: payload), s.updatedAt > settings.updatedAt else { return }
            s.lastSensorID = settings.lastSensorID
            s.cloudBackup = settings.cloudBackup
            s.onboarded = true
            suppressObservers = true
            settings = s
            suppressObservers = false
            writeSettings()
            syncState.dirty[AppSettingsID.id.uuidString] = nil
            settingsChanged?(s)
        }
    }

    func finishApplyingRemote() {
        publish()
        refreshWidget()
    }

    func resetSyncCursor() {
        syncState.cursor = nil
        // Everything local should be uploaded to the (new) backup.
        for s in allSessions.values { syncState.dirty[s.id.uuidString] = .session }
        for e in allExercises.values { syncState.dirty[e.id.uuidString] = .exercise }
        syncState.dirty[AppSettingsID.id.uuidString] = .settings
        writeSync()
    }

    var pendingCount: Int { syncState.dirty.count }

    private func markDirty(_ kind: Kind, _ id: UUID) {
        syncState.dirty[id.uuidString] = kind
        writeSync()
    }

    // MARK: Files

    private func writeSession(_ s: SessionRecord) {
        if let d = try? encoder.encode(s) {
            try? d.write(to: sessionsDir.appendingPathComponent("\(s.id.uuidString).json"), options: .atomic)
        }
    }

    private func writeExercises() {
        if let d = try? encoder.encode(Array(allExercises.values)) {
            try? d.write(to: root.appendingPathComponent("exercises.json"), options: .atomic)
        }
    }

    private func writeSettings() {
        if let d = try? encoder.encode(settings) {
            try? d.write(to: root.appendingPathComponent("settings.json"), options: .atomic)
        }
    }

    private func writeSync() {
        if let d = try? encoder.encode(syncState) {
            try? d.write(to: root.appendingPathComponent("sync.json"), options: .atomic)
        }
    }

    // MARK: Widget

    private var lastWidgetReload = Date.distantPast

    func refreshWidget(force: Bool = true) {
        let snap = WidgetSnapshot.make(sessions: sessions, settings: settings, liveBPM: isLive ? liveBPM : nil,
                                       isLive: isLive, now: Date(), calendar: calendar)
        WidgetStore.write(snap)
        // WidgetKit budgets reloads; while live, refresh at most once a minute.
        if force || Date().timeIntervalSince(lastWidgetReload) > 60 {
            lastWidgetReload = Date()
            WidgetCenter.shared.reloadTimelines(ofKind: SenseShared.widgetKind)
        }
    }
}
