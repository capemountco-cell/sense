import Foundation

/// A daily check-in time.
public struct ReminderTime: Codable, Hashable, Identifiable, Comparable, Sendable {
    public var hour: Int
    public var minute: Int
    public var id: String { "\(hour):\(minute)" }

    public init(hour: Int, minute: Int) {
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
    }

    public static func < (a: ReminderTime, b: ReminderTime) -> Bool {
        (a.hour, a.minute) < (b.hour, b.minute)
    }

    public static let defaults = [ReminderTime(hour: 9, minute: 0), ReminderTime(hour: 12, minute: 0),
                                  ReminderTime(hour: 16, minute: 0), ReminderTime(hour: 21, minute: 0)]

    /// The next time this reminder fires strictly after `date`.
    public func next(after date: Date, calendar: Calendar) -> Date? {
        calendar.nextDate(after: date, matching: DateComponents(hour: hour, minute: minute, second: 0),
                          matchingPolicy: .nextTime)
    }

    public static func next(of list: [ReminderTime], after date: Date, calendar: Calendar) -> Date? {
        list.compactMap { $0.next(after: date, calendar: calendar) }.min()
    }

    public func date(on day: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
    }

    /// Adds a time unless it is already there; keeps the list sorted.
    public static func adding(_ r: ReminderTime, to list: [ReminderTime]) -> [ReminderTime] {
        Array(Set(list + [r])).sorted()
    }
}
