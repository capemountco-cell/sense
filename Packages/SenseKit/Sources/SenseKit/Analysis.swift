import Foundation

/// Average, minimum and maximum of a set of readings.
public struct HRStats: Equatable, Sendable {
    public var average: Double
    public var minimum: Double
    public var maximum: Double
    public var count: Int

    public init?(_ samples: [HRSample]) {
        guard !samples.isEmpty else { return nil }
        var sum = 0.0, lo = Double.infinity, hi = -Double.infinity
        for s in samples {
            sum += s.bpm
            lo = min(lo, s.bpm)
            hi = max(hi, s.bpm)
        }
        average = sum / Double(samples.count)
        minimum = lo
        maximum = hi
        count = samples.count
    }
}

/// Finds heart-rate excursions: stretches where readings cross an absolute threshold, or rise
/// far above the rolling resting mean that came before them.
public enum EventDetector {
    /// At least this many earlier readings are needed before a rise counts against the rolling mean.
    public static let minimumBaselineSamples = 3

    public static func detect(_ samples: [HRSample], thresholds t: Thresholds) -> [HREvent] {
        guard !samples.isEmpty else { return [] }
        var events: [HREvent] = []

        // Rolling window of resting readings (readings inside an event are kept out of it).
        var window: [HRSample] = []
        var windowHead = 0
        var windowSum = 0.0

        struct Open {
            var start: Date
            var last: Date
            var baseline: Double
            var peak: Double
            var level: AlertLevel
            var sum: Double
            var count: Int
            var high: Bool
        }
        var open: Open?

        func close(_ o: Open) {
            let ev = HREvent(start: o.start, end: o.last, peak: o.peak, baseline: o.baseline,
                             mean: o.sum / Double(o.count), level: o.level)
            if ev.duration >= t.minimumEventDuration { events.append(ev) }
        }

        for s in samples {
            // Drop readings that have left the window.
            while windowHead < window.count, window[windowHead].time < s.time.addingTimeInterval(-t.baselineWindow) {
                windowSum -= window[windowHead].bpm
                windowHead += 1
            }
            let n = window.count - windowHead
            let baseline: Double? = n >= minimumBaselineSamples ? windowSum / Double(n) : nil

            if var o = open {
                let level = AlertLevel.of(bpm: s.bpm, baseline: o.baseline, thresholds: t)
                if level != .none, level.isHigh == o.high {
                    o.last = s.time
                    o.peak = o.high ? max(o.peak, s.bpm) : min(o.peak, s.bpm)
                    if level.severity > o.level.severity { o.level = level }
                    o.sum += s.bpm
                    o.count += 1
                    open = o
                    continue
                }
                close(o)
                open = nil
            }

            let level = AlertLevel.of(bpm: s.bpm, baseline: baseline, thresholds: t)
            if level != .none {
                open = Open(start: s.time, last: s.time, baseline: baseline ?? s.bpm, peak: s.bpm, level: level,
                            sum: s.bpm, count: 1, high: level.isHigh)
            } else {
                window.append(s)
                windowSum += s.bpm
            }
        }
        if let o = open { close(o) }
        return events
    }
}

/// How the body seems to be doing right now.
public enum BodyState: String, Sendable {
    case settled, rising, elevated, low

    public var label: String {
        switch self {
        case .settled: return "Settled"
        case .rising: return "Rising"
        case .elevated: return "Elevated"
        case .low: return "Low"
        }
    }

    public static func of(level: AlertLevel, delta: Double?, thresholds t: Thresholds) -> BodyState {
        if level.isHigh { return .elevated }
        if level.isLow { return .low }
        if let d = delta, d >= t.highDelta1 / 2 { return .rising }
        return .settled
    }
}

/// Live numbers for the monitor screen: current, rolling mean (µ), change (Δ), and alert level.
public struct LiveStats: Sendable {
    public var thresholds: Thresholds
    public private(set) var recent: [HRSample] = []
    public private(set) var level: AlertLevel = .none
    public private(set) var lastAlertAt: Date?
    public private(set) var lastAlertLevel: AlertLevel = .none
    /// Minimum time between repeat alerts of the same or lower severity.
    public var alertCooldown: TimeInterval = 60
    /// While heart rate stays out of range, remind again this often (nil: alert once per episode).
    public var repeatInterval: TimeInterval? = 120

    public init(thresholds: Thresholds = .init()) {
        self.thresholds = thresholds
    }

    public var current: Double? { recent.last?.bpm }
    public var lastUpdate: Date? { recent.last?.time }

    /// Rolling mean over the baseline window, including the latest reading.
    public var mean: Double? {
        guard !recent.isEmpty else { return nil }
        return recent.reduce(0) { $0 + $1.bpm } / Double(recent.count)
    }

    /// Latest reading minus the rolling mean.
    public var delta: Double? {
        guard let c = current, let m = mean else { return nil }
        return c - m
    }

    public var state: BodyState { BodyState.of(level: level, delta: delta, thresholds: thresholds) }

    public mutating func reset() {
        recent = []
        level = .none
        lastAlertAt = nil
        lastAlertLevel = .none
    }

    /// Adds a reading. Returns a level when it is worth alerting the user about.
    @discardableResult
    public mutating func add(_ s: HRSample) -> AlertLevel? {
        let prior = recent.filter { $0.time >= s.time.addingTimeInterval(-thresholds.baselineWindow) && $0.time < s.time }
        let baseline: Double? = prior.count >= EventDetector.minimumBaselineSamples
            ? prior.reduce(0) { $0 + $1.bpm } / Double(prior.count) : nil
        recent = prior + [s]

        let previous = level
        let new = AlertLevel.of(bpm: s.bpm, baseline: baseline, thresholds: thresholds)
        level = new
        guard new != .none else { return nil }
        if new == previous {
            // Still out of range: a gentle reminder until it settles.
            guard let every = repeatInterval, let last = lastAlertAt, s.time.timeIntervalSince(last) >= every else { return nil }
            lastAlertAt = s.time
            lastAlertLevel = new
            return new
        }
        let cooledDown = lastAlertAt.map { s.time.timeIntervalSince($0) >= alertCooldown } ?? true
        let worse = new.severity > lastAlertLevel.severity || new.isHigh != lastAlertLevel.isHigh
        guard cooledDown || worse else { return nil }
        lastAlertAt = s.time
        lastAlertLevel = new
        return new
    }
}

/// Result of a standing (orthostatic) check: how much heart rate rose, and stayed up, within 10 minutes
/// of standing compared with the resting mean just before.
public struct OrthostaticResult: Equatable, Sendable {
    public var baseline: Double
    public var peakSustained: Double
    public var rise: Double { peakSustained - baseline }
    public var timeToPeak: TimeInterval
    public var observed: TimeInterval
    /// A sustained rise of 30 bpm or more, or a sustained heart rate of 120 bpm or more, within 10 minutes of
    /// standing: the heart-rate part of the usual tilt/stand-test criteria.
    public var meetsCriterion: Bool { rise >= OrthostaticAnalyzer.requiredRise || peakSustained >= OrthostaticAnalyzer.requiredSustainedHR }
    public var criterionReason: String? {
        if rise >= OrthostaticAnalyzer.requiredRise { return "Rise of 30 bpm or more" }
        if peakSustained >= OrthostaticAnalyzer.requiredSustainedHR { return "Held 120 bpm or more" }
        return nil
    }
    /// True once the full 10 minutes after standing were recorded.
    public var isComplete: Bool { observed >= OrthostaticAnalyzer.window - 15 }
}

public enum OrthostaticAnalyzer {
    public static let requiredRise: Double = 30
    public static let requiredSustainedHR: Double = 120
    public static let window: TimeInterval = 600
    public static let sustain: TimeInterval = 30
    public static let baselineSpan: TimeInterval = 120

    /// Returns nil without at least one resting reading before standing and one after.
    public static func analyze(samples: [HRSample], standUpAt: Date) -> OrthostaticResult? {
        let before = samples.filter { $0.time < standUpAt && $0.time >= standUpAt.addingTimeInterval(-baselineSpan) }
        let after = samples.filter { $0.time >= standUpAt && $0.time <= standUpAt.addingTimeInterval(window) }
        guard !before.isEmpty, let lastAfter = after.last else { return nil }
        let baseline = before.reduce(0) { $0 + $1.bpm } / Double(before.count)

        // Sustained = the lowest reading across a 30-second stretch, so a single spike doesn't count.
        var best = -Double.infinity
        var bestTime = standUpAt
        for i in after.indices {
            let t0 = after[i].time
            var lo = Double.infinity
            var reached = t0
            var j = i
            while j < after.count, after[j].time <= t0.addingTimeInterval(sustain) {
                lo = min(lo, after[j].bpm)
                reached = after[j].time
                j += 1
            }
            guard reached.timeIntervalSince(t0) >= sustain * 0.8 else { continue }
            if lo > best {
                best = lo
                bestTime = t0
            }
        }
        if best == -Double.infinity {
            // Not 30 seconds of data yet: use the lowest reading so far (conservative).
            best = after.map(\.bpm).min() ?? baseline
        }
        return OrthostaticResult(baseline: baseline, peakSustained: best,
                                 timeToPeak: bestTime.timeIntervalSince(standUpAt),
                                 observed: lastAfter.time.timeIntervalSince(standUpAt))
    }
}

/// Helpers for drawing heart-rate lines.
public enum ChartData {
    /// Averages readings into at most `maxPoints` buckets, keeping the highest and lowest bucket extremes.
    public static func downsample(_ samples: [HRSample], maxPoints: Int) -> [HRSample] {
        guard samples.count > maxPoints, maxPoints > 1 else { return samples }
        let size = Double(samples.count) / Double(maxPoints)
        var out: [HRSample] = []
        out.reserveCapacity(maxPoints)
        var i = 0.0
        while Int(i) < samples.count {
            let lo = Int(i), hi = min(samples.count, Int(i + size))
            let bucket = samples[lo..<max(hi, lo + 1)]
            let avg = bucket.reduce(0) { $0 + $1.bpm } / Double(bucket.count)
            // Keep the extreme that's furthest from the bucket mean so peaks survive.
            let ext = bucket.max { abs($0.bpm - avg) < abs($1.bpm - avg) } ?? bucket[bucket.startIndex]
            out.append(HRSample(time: bucket[bucket.startIndex].time, bpm: abs(ext.bpm - avg) > 8 ? ext.bpm : avg))
            i += size
        }
        return out
    }

    public struct Run: Identifiable, Sendable {
        public var id: Int
        public var level: AlertLevel
        public var points: [HRSample]
    }

    /// Splits a line into runs that share an absolute alert band, overlapping one point so the line is continuous.
    public static func runs(_ samples: [HRSample], thresholds t: Thresholds) -> [Run] {
        var out: [Run] = []
        for s in samples {
            let level = AlertLevel.of(bpm: s.bpm, baseline: nil, thresholds: t)
            if var last = out.last, last.level == level {
                last.points.append(s)
                out[out.count - 1] = last
            } else {
                var pts = [s]
                if let prev = out.last?.points.last { pts.insert(prev, at: 0) }
                out.append(Run(id: out.count, level: level, points: pts))
            }
        }
        return out
    }
}
