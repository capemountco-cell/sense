import WidgetKit
import SwiftUI
import SenseKit

@main
struct SenseWidgetBundle: WidgetBundle {
    var body: some Widget {
        SenseStatusWidget()
    }
}

struct SenseEntry: TimelineEntry {
    var date: Date
    var snapshot: WidgetSnapshot?
}

struct SenseProvider: TimelineProvider {
    func placeholder(in context: Context) -> SenseEntry {
        SenseEntry(date: Date(), snapshot: WidgetSnapshot(lastBPM: 72, lastSessionStart: Date().addingTimeInterval(-3600),
                                                         lastSessionPeak: 118, lastSessionAverage: 81, lastSessionLevel: .none,
                                                         lastSessionDuration: 600, sessionsToday: 2,
                                                         weekDays: [true, true, false, true, false, false, false], streak: 2,
                                                         nextReminder: Date().addingTimeInterval(7200)))
    }

    func getSnapshot(in context: Context, completion: @escaping (SenseEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : SenseEntry(date: Date(), snapshot: WidgetStore.read()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<SenseEntry>) -> Void) {
        let snap = WidgetStore.read()
        let now = Date()
        var entries = [SenseEntry(date: now, snapshot: snap)]
        // Refresh just after the next reminder so "next check-in" moves on, and at midnight for "today".
        var next = Calendar.current.startOfDay(for: now.addingTimeInterval(86_400))
        if let r = snap?.nextReminder, r > now, r < next {
            next = r.addingTimeInterval(60)
            entries.append(SenseEntry(date: next, snapshot: snap))
        }
        completion(Timeline(entries: entries, policy: .after(min(next, now.addingTimeInterval(30 * 60)))))
    }
}

struct SenseStatusWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: SenseShared.widgetKind, provider: SenseProvider()) { entry in
            SenseWidgetView(entry: entry)
                .containerBackground(for: .widget) { WidgetBackground() }
        }
        .configurationDisplayName("Sense")
        .description("Your latest session, this week's check-ins and your next reminder.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct WidgetBackground: View {
    var body: some View {
        ZStack {
            Palette.background
            RadialGradient(colors: [Palette.blue.opacity(0.28), .clear], center: UnitPoint(x: 0.95, y: 0), startRadius: 0, endRadius: 220)
        }
    }
}

struct SenseWidgetView: View {
    var entry: SenseEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .systemMedium: medium
        default: small
        }
    }

    private var s: WidgetSnapshot? { entry.snapshot }

    private var heartColor: Color { Palette.level(s?.lastSessionLevel ?? .none) }

    // MARK: Home Screen

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("SENSE").font(SenseFont.light(11)).tracking(4).foregroundStyle(Palette.secondary)
                Spacer()
                if s?.isLive == true {
                    Text("LIVE").font(SenseFont.semibold(10)).tracking(1).foregroundStyle(Palette.green)
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "heart.fill").font(.system(size: 16)).foregroundStyle(heartColor)
                Text(s?.lastBPM.map(String.init) ?? "--")
                    .font(SenseFont.light(40)).monospacedDigit().foregroundStyle(Palette.foreground)
                    .minimumScaleFactor(0.6)
                Text("bpm").font(SenseFont.regular(11)).foregroundStyle(Palette.secondary)
            }
            Text(lastLine).font(SenseFont.regular(12)).foregroundStyle(Palette.secondary).lineLimit(1)
            Text(nextLine).font(SenseFont.medium(12)).foregroundStyle(Palette.orange).lineLimit(1)
        }
        .widgetURL(URL(string: "sense://monitor"))
    }

    private var medium: some View {
        HStack(spacing: 16) {
            small
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(s?.streak ?? 0)-day streak").font(SenseFont.regular(13)).foregroundStyle(Palette.foreground)
                    Spacer()
                    Text("\(s?.sessionsToday ?? 0) today").font(SenseFont.regular(12)).foregroundStyle(Palette.secondary)
                }
                weekDots
                Spacer(minLength: 0)
                Link(destination: URL(string: "sense://start")!) {
                    Label("Start session", systemImage: "play.fill")
                        .font(SenseFont.medium(13))
                        .foregroundStyle(Palette.background)
                        .frame(maxWidth: .infinity, minHeight: 36)
                        .background(Capsule().fill(Palette.foreground))
                }
            }
        }
    }

    private var weekDots: some View {
        let days = s?.weekDays ?? Array(repeating: false, count: 7)
        let letters = ["M", "T", "W", "T", "F", "S", "S"]
        return HStack(spacing: 0) {
            ForEach(0..<7, id: \.self) { i in
                VStack(spacing: 4) {
                    Circle().fill(days[safe: i] == true ? Palette.green : Color.white.opacity(0.1)).frame(width: 14, height: 14)
                    Text(letters[i]).font(SenseFont.regular(9)).foregroundStyle(Palette.secondary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private var lastLine: String {
        guard let s, let start = s.lastSessionStart else { return "No sessions yet" }
        let peak = s.lastSessionPeak.map { "peak \($0)" } ?? ""
        return "Last \(start.formatted(.relative(presentation: .named))) · \(peak)"
    }

    private var nextLine: String {
        guard let r = s?.nextReminder else { return "Tap to check in" }
        return "Next check-in \(r.formatted(date: .omitted, time: .shortened))"
    }

    // MARK: Lock Screen

    private var circular: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 0) {
                Image(systemName: "heart.fill").font(.system(size: 11))
                Text(s?.lastBPM.map(String.init) ?? "--").font(.system(size: 20, weight: .medium, design: .rounded)).monospacedDigit()
            }
        }
        .widgetURL(URL(string: "sense://monitor"))
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "heart.fill")
                Text(s?.lastBPM.map { "\($0) bpm" } ?? "Sense").font(.headline)
            }
            Text(lastLine).font(.caption).lineLimit(1)
            Text(nextLine).font(.caption).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(URL(string: "sense://monitor"))
    }

    @ViewBuilder private var inline: some View {
        if let r = s?.nextReminder {
            Text("Check-in \(r.formatted(date: .omitted, time: .shortened))")
        } else {
            Text("Sense · \(s?.sessionsToday ?? 0) today")
        }
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}
