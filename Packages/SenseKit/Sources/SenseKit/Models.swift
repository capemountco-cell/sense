import Foundation

/// One heart-rate reading.
public struct HRSample: Codable, Hashable, Sendable {
    public var time: Date
    public var bpm: Double
    public init(time: Date, bpm: Double) {
        self.time = time
        self.bpm = bpm
    }
}

/// Where a session's heart rate came from.
public enum SessionSource: String, Codable, Sendable, CaseIterable, Identifiable {
    /// Sense's own watch app, streaming live over WatchConnectivity.
    case watch
    /// Heart rate the Apple Watch saves to Apple Health, read on the iPhone. Works without the watch app.
    case health
    /// A Bluetooth heart-rate sensor connected to the iPhone.
    case sensor
    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .watch: return "Apple Watch"
        case .health: return "Apple Watch via Health"
        case .sensor: return "HR sensor"
        }
    }

    /// Fits a three-way picker.
    public var shortLabel: String {
        switch self {
        case .watch: return "Watch app"
        case .health: return "Health"
        case .sensor: return "Sensor"
        }
    }

    /// SF Symbol name.
    public var symbol: String {
        switch self {
        case .watch: return "applewatch"
        case .health: return "heart.text.square"
        case .sensor: return "sensor.tag.radiowaves.forward"
        }
    }

    /// Sessions this source records on the iPhone (the watch app records its own).
    public var recordsOnPhone: Bool { self != .watch }
}

extension HRSample {
    /// The readings from `incoming` that come after `last`, in time order and without repeats.
    /// Health delivers samples in batches, sometimes late or out of order; live stats need them in sequence.
    public static func newer(_ incoming: [HRSample], than last: Date?) -> [HRSample] {
        var seen = Set<Date>()
        return incoming
            .filter { s in last.map { s.time > $0 } ?? true }
            .filter { $0.bpm >= 25 && $0.bpm <= 250 }
            .sorted { $0.time < $1.time }
            .filter { seen.insert($0.time).inserted }
    }
}

/// How far from normal a reading is. Negative values are low heart rate, positive are high.
public enum AlertLevel: Int, Codable, Sendable, CaseIterable {
    case low2 = -2, low1 = -1, none = 0, high1 = 1, high2 = 2

    public var severity: Int { abs(rawValue) }
    public var isHigh: Bool { rawValue > 0 }
    public var isLow: Bool { rawValue < 0 }

    public var label: String {
        switch self {
        case .low2: return "Very low"
        case .low1: return "Low"
        case .none: return "In range"
        case .high1: return "Elevated"
        case .high2: return "High"
        }
    }

    /// What to try right now (posture first, then fluids and breathing).
    public var advice: String {
        switch self {
        case .high1, .high2: return "Sit or lie down, sip some water, and try a slow breath out."
        case .low1, .low2: return "Sit down and rest. If you feel faint, lie down with your legs raised."
        case .none: return ""
        }
    }

    /// The level of a single reading against the thresholds. `baseline` is the recent resting mean.
    public static func of(bpm: Double, baseline: Double?, thresholds t: Thresholds) -> AlertLevel {
        let delta = baseline.map { bpm - $0 } ?? 0
        if bpm >= t.highAbsolute2 || delta >= t.highDelta2 { return .high2 }
        if bpm >= t.highAbsolute1 || delta >= t.highDelta1 { return .high1 }
        if bpm <= t.lowAbsolute2 { return .low2 }
        if bpm <= t.lowAbsolute1 { return .low1 }
        return .none
    }
}

/// User-adjustable alert thresholds.
public struct Thresholds: Codable, Equatable, Sendable {
    public var highAbsolute1: Double = 125
    public var highAbsolute2: Double = 150
    public var highDelta1: Double = 30
    public var highDelta2: Double = 50
    public var lowAbsolute1: Double = 55
    public var lowAbsolute2: Double = 45
    /// How far back the rolling resting mean looks.
    public var baselineWindow: TimeInterval = 300
    /// Shorter excursions than this are ignored.
    public var minimumEventDuration: TimeInterval = 5

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Thresholds.defaults
        highAbsolute1 = try c.decodeIfPresent(Double.self, forKey: .highAbsolute1) ?? d.highAbsolute1
        highAbsolute2 = try c.decodeIfPresent(Double.self, forKey: .highAbsolute2) ?? d.highAbsolute2
        highDelta1 = try c.decodeIfPresent(Double.self, forKey: .highDelta1) ?? d.highDelta1
        highDelta2 = try c.decodeIfPresent(Double.self, forKey: .highDelta2) ?? d.highDelta2
        lowAbsolute1 = try c.decodeIfPresent(Double.self, forKey: .lowAbsolute1) ?? d.lowAbsolute1
        lowAbsolute2 = try c.decodeIfPresent(Double.self, forKey: .lowAbsolute2) ?? d.lowAbsolute2
        baselineWindow = try c.decodeIfPresent(Double.self, forKey: .baselineWindow) ?? d.baselineWindow
        minimumEventDuration = try c.decodeIfPresent(Double.self, forKey: .minimumEventDuration) ?? d.minimumEventDuration
    }

    public static let defaults = Thresholds()

    /// Keeps level 2 beyond level 1 and everything in a sane range.
    public func sanitized() -> Thresholds {
        var t = self
        t.highAbsolute1 = min(max(t.highAbsolute1, 80), 220)
        t.highAbsolute2 = min(max(t.highAbsolute2, t.highAbsolute1 + 1), 230)
        t.highDelta1 = min(max(t.highDelta1, 5), 100)
        t.highDelta2 = min(max(t.highDelta2, t.highDelta1 + 1), 120)
        t.lowAbsolute1 = min(max(t.lowAbsolute1, 30), 80)
        t.lowAbsolute2 = min(max(t.lowAbsolute2, 25), t.lowAbsolute1 - 1)
        return t
    }
}

/// A symptom noted during or after a session.
public struct Symptom: Codable, Hashable, Sendable, Identifiable {
    public var name: String
    /// 1 mild, 2 moderate, 3 severe.
    public var severity: Int
    public var time: Date?
    public var id: String { name }
    public init(name: String, severity: Int, time: Date? = nil) {
        self.name = name
        self.severity = min(max(severity, 1), 3)
        self.time = time
    }

    public static let catalog = [
        "Dizziness", "Lightheaded", "Palpitations", "Racing heart", "Chest tightness",
        "Short of breath", "Fatigue", "Brain fog", "Nausea", "Headache",
        "Shaky", "Sweating", "Blurred vision", "Anxious", "Near fainting",
    ]
    public static func severityLabel(_ s: Int) -> String {
        switch s { case 1: return "Mild"; case 2: return "Moderate"; default: return "Severe" }
    }
}

/// A heart-rate excursion found in a session.
public struct HREvent: Hashable, Codable, Sendable, Identifiable {
    public var start: Date
    public var end: Date
    /// Highest reading for a high event, lowest for a low one.
    public var peak: Double
    /// Resting mean just before the event began.
    public var baseline: Double
    public var mean: Double
    public var level: AlertLevel
    public var id: Date { start }
    public var duration: TimeInterval { end.timeIntervalSince(start) }
    public var delta: Double { peak - baseline }

    public init(start: Date, end: Date, peak: Double, baseline: Double, mean: Double, level: AlertLevel) {
        self.start = start
        self.end = end
        self.peak = peak
        self.baseline = baseline
        self.mean = mean
        self.level = level
    }
}

/// One monitoring session.
public struct SessionRecord: Identifiable, Hashable, Sendable {
    public var id: UUID
    public var start: Date
    public var end: Date?
    public var source: SessionSource
    public var deviceName: String?
    public var samples: [HRSample]
    public var symptoms: [Symptom]
    public var notes: String
    public var standUpAt: Date?
    /// What the user was doing ("Standing", "Shower", …).
    public var activities: [String]
    public var updatedAt: Date
    public var deleted: Bool

    public static let activityOptions = ["Lying down", "Sitting", "Standing", "Walking", "Showering", "Eating",
                                         "Working", "Exercise", "Socialising", "Hot room", "After sleep", "Stressful moment"]

    public init(id: UUID = UUID(), start: Date, end: Date? = nil, source: SessionSource, deviceName: String? = nil,
                samples: [HRSample] = [], symptoms: [Symptom] = [], notes: String = "", standUpAt: Date? = nil,
                activities: [String] = [], updatedAt: Date = Date(), deleted: Bool = false) {
        self.id = id
        self.start = start
        self.end = end
        self.source = source
        self.deviceName = deviceName
        self.samples = samples
        self.symptoms = symptoms
        self.notes = notes
        self.standUpAt = standUpAt
        self.activities = activities
        self.updatedAt = updatedAt
        self.deleted = deleted
    }

    public var isFinished: Bool { end != nil }
    public var lastTime: Date { end ?? samples.last?.time ?? start }
    public var duration: TimeInterval { max(0, lastTime.timeIntervalSince(start)) }
    public var stats: HRStats? { HRStats(samples) }

    public func events(_ t: Thresholds) -> [HREvent] { EventDetector.detect(samples, thresholds: t) }

    /// The most severe high level reached, else the most severe low level.
    public func worstLevel(_ t: Thresholds) -> AlertLevel {
        let ev = events(t)
        if let h = ev.filter(\.level.isHigh).map(\.level).max(by: { $0.severity < $1.severity }) { return h }
        if let l = ev.filter(\.level.isLow).map(\.level).max(by: { $0.severity < $1.severity }) { return l }
        return .none
    }

    public func orthostatic() -> OrthostaticResult? {
        guard let s = standUpAt else { return nil }
        return OrthostaticAnalyzer.analyze(samples: samples, standUpAt: s)
    }
}

extension SessionRecord: Codable {
    enum CodingKeys: String, CodingKey {
        case id, start, end, source, deviceName, samples, symptoms, notes, standUpAt, activities, updatedAt, deleted
    }

    /// Samples are stored compactly as a flat [secondsFromStart, bpm, ...] array.
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(start, forKey: .start)
        try c.encodeIfPresent(end, forKey: .end)
        try c.encode(source, forKey: .source)
        try c.encodeIfPresent(deviceName, forKey: .deviceName)
        var flat: [Double] = []
        flat.reserveCapacity(samples.count * 2)
        for s in samples {
            flat.append((s.time.timeIntervalSince(start) * 100).rounded() / 100)
            flat.append((s.bpm * 10).rounded() / 10)
        }
        try c.encode(flat, forKey: .samples)
        try c.encode(symptoms, forKey: .symptoms)
        try c.encode(notes, forKey: .notes)
        try c.encodeIfPresent(standUpAt, forKey: .standUpAt)
        try c.encode(activities, forKey: .activities)
        try c.encode(updatedAt, forKey: .updatedAt)
        try c.encode(deleted, forKey: .deleted)
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decodeIfPresent(Date.self, forKey: .end)
        source = try c.decodeIfPresent(SessionSource.self, forKey: .source) ?? .watch
        deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName)
        let flat = try c.decodeIfPresent([Double].self, forKey: .samples) ?? []
        var out: [HRSample] = []
        out.reserveCapacity(flat.count / 2)
        var i = 0
        while i + 1 < flat.count {
            out.append(HRSample(time: start.addingTimeInterval(flat[i]), bpm: flat[i + 1]))
            i += 2
        }
        samples = out
        symptoms = try c.decodeIfPresent([Symptom].self, forKey: .symptoms) ?? []
        notes = try c.decodeIfPresent(String.self, forKey: .notes) ?? ""
        standUpAt = try c.decodeIfPresent(Date.self, forKey: .standUpAt)
        activities = try c.decodeIfPresent([String].self, forKey: .activities) ?? []
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? start
        deleted = try c.decodeIfPresent(Bool.self, forKey: .deleted) ?? false
    }
}

/// A completed breathing exercise and the user's check-in afterwards.
public struct ExerciseRecord: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var date: Date
    public var pattern: String
    public var duration: TimeInterval
    public var cycles: Int
    /// 0 (no change) to 5 (much calmer); nil if skipped.
    public var shift: Int?
    public var bodyChanges: [String]
    public var emotions: [String]
    public var updatedAt: Date
    public var deleted: Bool

    public init(id: UUID = UUID(), date: Date, pattern: String, duration: TimeInterval, cycles: Int, shift: Int? = nil,
                bodyChanges: [String] = [], emotions: [String] = [], updatedAt: Date = Date(), deleted: Bool = false) {
        self.id = id
        self.date = date
        self.pattern = pattern
        self.duration = duration
        self.cycles = cycles
        self.shift = shift
        self.bodyChanges = bodyChanges
        self.emotions = emotions
        self.updatedAt = updatedAt
        self.deleted = deleted
    }

    public var noticedShift: Bool { (shift ?? 0) > 0 }

    public static let bodyChangeOptions = ["Softer body", "Slower heart", "Less tension", "Lighter", "Looser", "Clearer mind", "Warmer", "Nothing yet"]
    public static let emotionOptions = ["Calmer", "Grounded", "Relieved", "Accepting", "Steady", "Tired", "Frustrated", "Anxious"]
}

/// Breathing patterns, in seconds.
public struct BreathPattern: Hashable, Sendable, Identifiable {
    public var name: String
    public var inhale: Double
    public var hold: Double
    public var exhale: Double
    public var holdAfter: Double
    public var id: String { name }
    public var cycleLength: Double { inhale + hold + exhale + holdAfter }

    public init(name: String, inhale: Double, hold: Double, exhale: Double, holdAfter: Double = 0) {
        self.name = name
        self.inhale = inhale
        self.hold = hold
        self.exhale = exhale
        self.holdAfter = holdAfter
    }

    public static let calm = BreathPattern(name: "Calm 4·4·6", inhale: 4, hold: 4, exhale: 6)
    public static let box = BreathPattern(name: "Box 4·4·4·4", inhale: 4, hold: 4, exhale: 4, holdAfter: 4)
    public static let longExhale = BreathPattern(name: "Long exhale 4·8", inhale: 4, hold: 0, exhale: 8)
    public static let all = [calm, box, longExhale]

    public enum Phase: String, Sendable { case inhale = "Breathe in", hold = "Hold", exhale = "Breathe out", rest = "Rest" }

    /// The phase and how far through it (0...1) at `elapsed` seconds.
    public func phase(at elapsed: Double) -> (phase: Phase, progress: Double, remaining: Double) {
        let t = elapsed.truncatingRemainder(dividingBy: cycleLength)
        var acc = 0.0
        for (p, len) in [(Phase.inhale, inhale), (.hold, hold), (.exhale, exhale), (.rest, holdAfter)] where len > 0 {
            if t < acc + len { return (p, (t - acc) / len, acc + len - t) }
            acc += len
        }
        return (.inhale, 0, inhale)
    }
}
