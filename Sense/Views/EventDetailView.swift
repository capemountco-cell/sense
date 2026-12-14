import SwiftUI
import SenseKit

/// One alert, zoomed in: a few minutes either side, with symptoms and notes from the session.
struct EventDetailView: View {
    let sessionID: UUID
    let event: HREvent
    @EnvironmentObject private var store: DataStore
    @State private var selected: Date?

    var body: some View {
        let s = store.session(sessionID)
        let window = (s?.samples ?? []).filter {
            $0.time >= event.start.addingTimeInterval(-300) && $0.time <= event.end.addingTimeInterval(300)
        }
        ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(event.level.isHigh ? "Rapid heart rate alert" : "Low heart rate alert")
                        .font(SenseFont.light(28, relativeTo: .title)).foregroundStyle(Palette.foreground)
                    Text(event.start.formatted(.dateTime.month(.abbreviated).day().year().hour().minute()))
                        .font(SenseFont.regular(15)).foregroundStyle(Palette.secondary)
                    HStack(spacing: 0) {
                        fig("Peak", Format.bpm(event.peak), Palette.level(event.level))
                        fig(event.level.isHigh ? "Rise" : "Drop", Format.signed(event.delta), Palette.foreground)
                        fig("Lasted", Format.duration(event.duration), Palette.green)
                    }
                    .padding(.top, 8)
                    Text("Compared with a resting average of \(Format.bpm(event.baseline)) bpm just before.")
                        .font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(20)
                .glass(Palette.level(event.level), radius: 26)

                if window.count >= 2 {
                    HeartRateChart(samples: window, thresholds: store.settings.thresholds, events: [event],
                                   standUpAt: s?.standUpAt.flatMap { abs($0.timeIntervalSince(event.start)) < 600 ? $0 : nil },
                                   selected: $selected)
                        .frame(height: 300)
                        .padding(16)
                        .glass(Palette.green, radius: 24, intensity: 0.08)
                }

                HStack(alignment: .top, spacing: 12) {
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Symptoms", systemImage: "list.bullet.clipboard").font(SenseFont.medium(15)).foregroundStyle(Palette.amber)
                        if let syms = s?.symptoms, !syms.isEmpty {
                            ForEach(syms) { sym in
                                HStack { Text(sym.name); Spacer(); SeverityBars(severity: sym.severity) }
                                    .font(SenseFont.regular(14)).foregroundStyle(Palette.foreground)
                            }
                        } else {
                            Text("None added").font(SenseFont.regular(14)).foregroundStyle(Palette.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                    .padding(16)
                    .glass(Palette.amber, radius: 20, intensity: 0.06)
                    VStack(alignment: .leading, spacing: 8) {
                        Label("Notes", systemImage: "square.and.pencil").font(SenseFont.medium(15)).foregroundStyle(Palette.violet)
                        Text(s?.notes.isEmpty == false ? s!.notes : "None added")
                            .font(SenseFont.regular(14))
                            .foregroundStyle(s?.notes.isEmpty == false ? Palette.foreground : Palette.tertiary)
                    }
                    .frame(maxWidth: .infinity, minHeight: 120, alignment: .topLeading)
                    .padding(16)
                    .glass(Palette.violet, radius: 20, intensity: 0.06)
                }
            }
            .padding(20)
        }
        .background(ScreenBackground())
        .navigationTitle("Alert")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
    }

    private func fig(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).eyebrow()
            Text(value).font(SenseFont.light(28, relativeTo: .title)).monospacedDigit().foregroundStyle(color)
                .minimumScaleFactor(0.7).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
