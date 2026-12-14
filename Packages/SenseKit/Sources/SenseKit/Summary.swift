import Foundation

/// One day's numbers for the summary charts.
public struct DayStat: Identifiable, Hashable, Sendable {
    public var date: Date
    public var sessions: Int
    public var maxHR: Double?
    public var maxLevel: AlertLevel
    public var highAlerts: Int
    public var veryHighAlerts: Int
    public var lowAlerts: Int
    public var symptoms: Int
    public var exercises: Int
    public var id: Date { date }
}

/// The weekly recovery summary.
public struct WeekSummary: Sendable {
    public var interval: DateInterval
    public var completedSessions: Int
    public var exercises: Int
    /// Share of exercises after which the user noticed a shift; nil with no check-ins.
    public var shiftNoticedFraction: Double?
    public var activations: Int
    public var averageActivation: TimeInterval?
    public var symptomCount: Int
    public var averageHR: Double?
    public var days: [DayStat]

    public static func make(sessions: [SessionRecord], exercises: [ExerciseRecord], containing date: Date,
                            calendar: Calendar, thresholds: Thresholds) -> WeekSummary {
        let interval = calendar.dateInterval(of: .weekOfYear, for: date)
            ?? DateInterval(start: calendar.startOfDay(for: date), duration: 7 * 86_400)
        let inWeek = sessions.filter { !$0.deleted && $0.isFinished && interval.contains($0.start) }
        let ex = exercises.filter { !$0.deleted && interval.contains($0.date) }

        var activations: [HREvent] = []
        var days: [DayStat] = []
        var allSamples: [HRSample] = []
        for offset in 0..<7 {
            guard let day = calendar.date(byAdding: .day, value: offset, to: interval.start) else { continue }
            let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day.addingTimeInterval(86_400)
            let ds = inWeek.filter { $0.start >= day && $0.start < next }
            var events: [HREvent] = []
            var maxHR: Double?
            for s in ds {
                events += s.events(thresholds)
                if let st = s.stats { maxHR = max(maxHR ?? 0, st.maximum) }
                allSamples += s.samples
            }
            activations += events.filter(\.level.isHigh)
            let worst: AlertLevel = maxHR.map { AlertLevel.of(bpm: $0, baseline: nil, thresholds: thresholds) } ?? .none
            days.append(DayStat(
                date: day,
                sessions: ds.count,
                maxHR: maxHR,
                maxLevel: worst,
                highAlerts: events.filter { $0.level == .high1 }.count,
                veryHighAlerts: events.filter { $0.level == .high2 }.count,
                lowAlerts: events.filter(\.level.isLow).count,
                symptoms: ds.reduce(0) { $0 + $1.symptoms.count },
                exercises: ex.filter { $0.date >= day && $0.date < next }.count
            ))
        }
        let checked = ex.filter { $0.shift != nil }
        return WeekSummary(
            interval: interval,
            completedSessions: inWeek.count,
            exercises: ex.count,
            shiftNoticedFraction: checked.isEmpty ? nil : Double(checked.filter(\.noticedShift).count) / Double(checked.count),
            activations: activations.count,
            averageActivation: activations.isEmpty ? nil : activations.reduce(0) { $0 + $1.duration } / Double(activations.count),
            symptomCount: inWeek.reduce(0) { $0 + $1.symptoms.count },
            averageHR: HRStats(allSamples)?.average,
            days: days
        )
    }
}

public enum Streak {
    /// Consecutive days with at least one finished session, ending today (or yesterday if none yet today).
    public static func current(sessionDates: [Date], today: Date, calendar: Calendar) -> Int {
        let days = Set(sessionDates.map { calendar.startOfDay(for: $0) })
        var day = calendar.startOfDay(for: today)
        if !days.contains(day) {
            guard let y = calendar.date(byAdding: .day, value: -1, to: day), days.contains(y) else { return 0 }
            day = y
        }
        var n = 0
        while days.contains(day) {
            n += 1
            guard let prev = calendar.date(byAdding: .day, value: -1, to: day) else { break }
            day = prev
        }
        return n
    }

    /// Which days of the week containing `date` had a finished session (first weekday first).
    public static func week(sessionDates: [Date], containing date: Date, calendar: Calendar) -> [Bool] {
        guard let interval = calendar.dateInterval(of: .weekOfYear, for: date) else { return Array(repeating: false, count: 7) }
        let days = Set(sessionDates.map { calendar.startOfDay(for: $0) })
        return (0..<7).map { i in
            guard let d = calendar.date(byAdding: .day, value: i, to: interval.start) else { return false }
            return days.contains(calendar.startOfDay(for: d))
        }
    }
}
