import Foundation

/// Everything the user sets up. Decoding tolerates missing keys so older saves keep loading.
public struct AppSettings: Codable, Equatable, Sendable {
    public var name: String = ""
    public var reminders: [ReminderTime] = ReminderTime.defaults
    public var remindersEnabled: Bool = true
    public var thresholds: Thresholds = .init()
    public var hapticAlerts: Bool = true
    /// Keep reminding while heart rate stays out of range.
    public var repeatAlerts: Bool = true
    /// Alerts are silent until this time (for social settings, or after exertion).
    public var alertsPausedUntil: Date?
    public var autoConnect: Bool = true
    public var autoReconnect: Bool = true
    public var lastSensorID: String?
    public var lastSensorName: String?
    /// Health is the default: it works with a free sideload, where the watch app can't be installed.
    public var preferredSource: SessionSource = .health
    public var cloudBackup: Bool = false
    public var onboarded: Bool = false
    public var updatedAt: Date = .distantPast

    public init() {}

    public func alertsPaused(at date: Date) -> Bool {
        alertsPausedUntil.map { date < $0 } ?? false
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AppSettings()
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? d.name
        reminders = try c.decodeIfPresent([ReminderTime].self, forKey: .reminders) ?? d.reminders
        remindersEnabled = try c.decodeIfPresent(Bool.self, forKey: .remindersEnabled) ?? d.remindersEnabled
        thresholds = try c.decodeIfPresent(Thresholds.self, forKey: .thresholds) ?? d.thresholds
        hapticAlerts = try c.decodeIfPresent(Bool.self, forKey: .hapticAlerts) ?? d.hapticAlerts
        repeatAlerts = try c.decodeIfPresent(Bool.self, forKey: .repeatAlerts) ?? d.repeatAlerts
        alertsPausedUntil = try c.decodeIfPresent(Date.self, forKey: .alertsPausedUntil)
        autoConnect = try c.decodeIfPresent(Bool.self, forKey: .autoConnect) ?? d.autoConnect
        autoReconnect = try c.decodeIfPresent(Bool.self, forKey: .autoReconnect) ?? d.autoReconnect
        lastSensorID = try c.decodeIfPresent(String.self, forKey: .lastSensorID)
        lastSensorName = try c.decodeIfPresent(String.self, forKey: .lastSensorName)
        preferredSource = try c.decodeIfPresent(SessionSource.self, forKey: .preferredSource) ?? d.preferredSource
        cloudBackup = try c.decodeIfPresent(Bool.self, forKey: .cloudBackup) ?? d.cloudBackup
        onboarded = try c.decodeIfPresent(Bool.self, forKey: .onboarded) ?? d.onboarded
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? d.updatedAt
    }
}

/// What the Home Screen widget shows. Written by the app into the shared app-group container.
public struct WidgetSnapshot: Codable, Equatable, Sendable {
    public var generatedAt: Date
    public var name: String
    public var lastBPM: Int?
    public var lastSessionStart: Date?
    public var lastSessionPeak: Int?
    public var lastSessionAverage: Int?
    public var lastSessionLevel: AlertLevel
    public var lastSessionDuration: TimeInterval?
    public var sessionsToday: Int
    public var weekDays: [Bool]
    public var streak: Int
    public var nextReminder: Date?
    public var isLive: Bool

    public init(generatedAt: Date = Date(), name: String = "", lastBPM: Int? = nil, lastSessionStart: Date? = nil,
                lastSessionPeak: Int? = nil, lastSessionAverage: Int? = nil, lastSessionLevel: AlertLevel = .none,
                lastSessionDuration: TimeInterval? = nil, sessionsToday: Int = 0,
                weekDays: [Bool] = Array(repeating: false, count: 7), streak: Int = 0, nextReminder: Date? = nil,
                isLive: Bool = false) {
        self.generatedAt = generatedAt
        self.name = name
        self.lastBPM = lastBPM
        self.lastSessionStart = lastSessionStart
        self.lastSessionPeak = lastSessionPeak
        self.lastSessionAverage = lastSessionAverage
        self.lastSessionLevel = lastSessionLevel
        self.lastSessionDuration = lastSessionDuration
        self.sessionsToday = sessionsToday
        self.weekDays = weekDays
        self.streak = streak
        self.nextReminder = nextReminder
        self.isLive = isLive
    }

    public static func make(sessions: [SessionRecord], settings: AppSettings, liveBPM: Int?, isLive: Bool,
                            now: Date, calendar: Calendar) -> WidgetSnapshot {
        let done = sessions.filter { !$0.deleted && $0.isFinished }.sorted { $0.start > $1.start }
        let last = done.first
        let dates = done.map(\.start)
        return WidgetSnapshot(
            generatedAt: now,
            name: settings.name,
            lastBPM: liveBPM ?? last?.samples.last.map { Int($0.bpm.rounded()) },
            lastSessionStart: last?.start,
            lastSessionPeak: last?.stats.map { Int($0.maximum.rounded()) },
            lastSessionAverage: last?.stats.map { Int($0.average.rounded()) },
            lastSessionLevel: last?.worstLevel(settings.thresholds) ?? .none,
            lastSessionDuration: last?.duration,
            sessionsToday: done.filter { calendar.isDate($0.start, inSameDayAs: now) }.count,
            weekDays: Streak.week(sessionDates: dates, containing: now, calendar: calendar),
            streak: Streak.current(sessionDates: dates, today: now, calendar: calendar),
            nextReminder: settings.remindersEnabled ? ReminderTime.next(of: settings.reminders, after: now, calendar: calendar) : nil,
            isLive: isLive
        )
    }
}
