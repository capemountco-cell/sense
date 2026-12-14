import SwiftUI
import Charts
import SenseKit

/// The weekly recovery summary, with charts for heart rate, alerts and symptoms.
struct SummaryView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var router: AppRouter
    @State private var weekOffset = 0

    private var referenceDate: Date {
        store.calendar.date(byAdding: .weekOfYear, value: weekOffset, to: Date()) ?? Date()
    }

    var body: some View {
        let w = WeekSummary.make(sessions: store.sessions, exercises: store.exercises, containing: referenceDate,
                                 calendar: store.calendar, thresholds: store.settings.thresholds)
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ScreenHeader { EmptyView() } trailing: {
                        IconButton(systemName: "wind", label: "Breathing exercise") { router.breatheRequested = true }
                    }
                    .padding(.horizontal, -20)
                    weekPicker(w)
                    overview(w)
                    maxChart(w)
                    alertsChart(w)
                    symptomsChart(w)
                    breatheCard
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .background(ScreenBackground())
            .toolbar(.hidden, for: .navigationBar)
        }
    }

    private func weekPicker(_ w: WeekSummary) -> some View {
        HStack {
            IconButton(systemName: "chevron.left", label: "Previous week") { weekOffset -= 1 }
            Spacer()
            VStack(spacing: 2) {
                Text(weekOffset == 0 ? "This week" : (weekOffset == -1 ? "Last week" : "Week of"))
                    .eyebrow()
                Text("\(w.interval.start.formatted(.dateTime.month(.abbreviated).day())) – \(w.interval.end.addingTimeInterval(-1).formatted(.dateTime.month(.abbreviated).day()))")
                    .font(SenseFont.regular(17)).foregroundStyle(Palette.foreground)
            }
            Spacer()
            IconButton(systemName: "chevron.right", label: "Next week") { weekOffset += 1 }
                .disabled(weekOffset >= 0)
                .opacity(weekOffset >= 0 ? 0.3 : 1)
        }
    }

    private func overview(_ w: WeekSummary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 4) {
                Text(store.settings.name.isEmpty ? "Recovery summary" : "\(store.settings.name)'s recovery")
                    .font(SenseFont.light(28, relativeTo: .title)).foregroundStyle(Palette.foreground)
                Text("Week overview").eyebrow()
            }
            .padding(.bottom, 10)
            row("You completed", value: "\(w.completedSessions)", tail: "monitoring session\(w.completedSessions == 1 ? "" : "s")",
                note: "Sessions you started and finished on your Apple Watch or sensor")
            row("You completed", value: "\(w.exercises)", tail: "exercise\(w.exercises == 1 ? "" : "s")",
                note: "Breathing cycles you finished")
            row("You noticed a shift", value: Format.percent(w.shiftNoticedFraction), tail: "of the time",
                note: "From your check-in after each exercise")
            row("Your body activated", value: "\(w.activations)", tail: "time\(w.activations == 1 ? "" : "s")",
                note: "Heart-rate rises above your thresholds")
            row("Each activation lasted", value: w.averageActivation.map { Format.duration($0) } ?? "--", tail: "on average",
                note: "From rising to settling again", last: true)
        }
        .padding(20)
        .glass(Palette.orange, radius: 28, intensity: 0.16)
    }

    private func row(_ head: String, value: String, tail: String, note: String, last: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(head).font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
                Text(value)
                    .font(SenseFont.semibold(15)).monospacedDigit()
                    .foregroundStyle(Palette.orange)
                    .padding(.horizontal, 10).padding(.vertical, 4)
                    .background(RoundedRectangle(cornerRadius: 8).fill(Palette.orange.opacity(0.15)))
                Text(tail).font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
            }
            .lineLimit(1).minimumScaleFactor(0.8)
            Text(note).font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { if !last { Rectangle().fill(Palette.hairline).frame(height: 1) } }
        .accessibilityElement(children: .combine)
    }

    private func dayLabel(_ d: Date) -> String {
        store.calendar.isDateInToday(d) ? "Today" : d.formatted(.dateTime.weekday(.abbreviated))
    }

    private func chartCard<C: View>(_ title: String, status: String, color: Color, @ViewBuilder chart: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            CardHead(title: title, status: status, color: color)
            chart().frame(height: 160)
        }
        .padding(18)
        .glass(color, radius: 24, intensity: 0.10)
    }

    private func maxChart(_ w: WeekSummary) -> some View {
        let maxes = w.days.compactMap(\.maxHR)
        return chartCard("Heart rate · max", status: maxes.max().map { "Peak \(Format.bpm($0)) bpm" } ?? "No sessions", color: Palette.rose) {
            Chart(w.days) { d in
                BarMark(x: .value("Day", dayLabel(d.date)), y: .value("Max", d.maxHR ?? 0))
                    .foregroundStyle(Palette.level(d.maxLevel).gradient)
                    .cornerRadius(5)
            }
            .chartYAxis { axis }
            .chartXAxis { xAxis }
        }
    }

    private func alertsChart(_ w: WeekSummary) -> some View {
        let total = w.days.reduce(0) { $0 + $1.highAlerts + $1.veryHighAlerts + $1.lowAlerts }
        return chartCard("Alerts", status: "\(total) this week", color: Palette.orange) {
            Chart {
                ForEach(w.days) { d in
                    BarMark(x: .value("Day", dayLabel(d.date)), y: .value("Count", d.highAlerts))
                        .foregroundStyle(by: .value("Level", "Elevated"))
                    BarMark(x: .value("Day", dayLabel(d.date)), y: .value("Count", d.veryHighAlerts))
                        .foregroundStyle(by: .value("Level", "High"))
                    BarMark(x: .value("Day", dayLabel(d.date)), y: .value("Count", d.lowAlerts))
                        .foregroundStyle(by: .value("Level", "Low"))
                }
            }
            .chartForegroundStyleScale(["Elevated": Palette.orange, "High": Palette.rose, "Low": Palette.blue])
            .chartLegend(position: .bottom, alignment: .leading)
            .chartYAxis { axis }
            .chartXAxis { xAxis }
        }
    }

    private func symptomsChart(_ w: WeekSummary) -> some View {
        chartCard("Symptoms", status: "\(w.symptomCount) noted", color: Palette.amber) {
            Chart(w.days) { d in
                BarMark(x: .value("Day", dayLabel(d.date)), y: .value("Symptoms", d.symptoms))
                    .foregroundStyle(Palette.amber.gradient)
                    .cornerRadius(5)
            }
            .chartYAxis { axis }
            .chartXAxis { xAxis }
        }
    }

    private var axis: some AxisContent {
        AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
            AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
            AxisValueLabel().foregroundStyle(Palette.tertiary).font(SenseFont.regular(11))
        }
    }

    private var xAxis: some AxisContent {
        AxisMarks { _ in
            AxisValueLabel().foregroundStyle(Palette.secondary).font(SenseFont.regular(11))
        }
    }

    private var breatheCard: some View {
        Button { router.breatheRequested = true } label: {
            HStack(spacing: 14) {
                IconChip(systemName: "wind", tint: Palette.blue)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Need support now?").font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
                    Text("Start a guided breathing exercise").font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.secondary)
            }
            .padding(16)
            .frame(minHeight: 68)
            .glass(Palette.blue, radius: 22, intensity: 0.12)
        }
        .buttonStyle(.plain)
    }
}
