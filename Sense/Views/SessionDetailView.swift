import SwiftUI
import Charts
import SenseKit

struct SessionDetailView: View {
    let sessionID: UUID
    @EnvironmentObject private var store: DataStore
    @Environment(\.dismiss) private var dismiss
    @State private var notes = ""
    @State private var showSymptoms = false
    @State private var share: ShareItem?
    @State private var confirmDelete = false
    @State private var selected: Date?
    @FocusState private var notesFocused: Bool

    var body: some View {
        Group {
            if let s = store.session(sessionID) {
                content(s)
            } else {
                Text("This session was deleted.").font(SenseFont.regular(16)).foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(ScreenBackground())
        .navigationTitle("Session")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbar(.visible, for: .navigationBar)
        .sheet(item: $share) { ShareSheet(items: $0.items) }
    }

    private func content(_ s: SessionRecord) -> some View {
        let t = store.settings.thresholds
        let events = s.events(t)
        let stats = s.stats
        return ScrollView {
            VStack(spacing: 14) {
                header(s, stats)
                chartCard(s, events)
                if s.standUpAt != nil { StandingCard(session: s) }
                if !events.isEmpty { eventsCard(s, events) }
                symptomsCard(s)
                notesCard(s)
                actions(s)
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { notes = s.notes }
        .onDisappear { saveNotes() }
        .sheet(isPresented: $showSymptoms) {
            SymptomPickerView(title: "Symptoms & activity", initial: s.symptoms, initialActivities: s.activities) { list, acts in
                guard var cur = store.session(sessionID) else { return }
                cur.symptoms = list
                cur.activities = acts
                store.save(cur)
            }
        }
        .confirmationDialog("Delete this session?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                store.delete(sessionID)
                dismiss()
            }
        }
        .toolbar {
            ToolbarItem(placement: .keyboard) {
                HStack { Spacer(); Button("Done") { notesFocused = false; saveNotes() } }
            }
        }
    }

    private func header(_ s: SessionRecord, _ stats: HRStats?) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                Text(s.start.formatted(.dateTime.weekday(.wide).month(.wide).day()))
                    .font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                Text("\(s.start.timeString) – \(s.lastTime.timeString)")
                    .font(SenseFont.light(26, relativeTo: .title)).foregroundStyle(Palette.foreground)
                    .minimumScaleFactor(0.7).lineLimit(1)
                HStack(spacing: 10) {
                    Label(Format.duration(s.duration), systemImage: "clock").foregroundStyle(Palette.green)
                    Label(s.deviceName ?? s.source.label, systemImage: s.source == .watch ? "applewatch" : "sensor.tag.radiowaves.forward")
                        .foregroundStyle(Palette.secondary)
                }
                .font(SenseFont.regular(14)).labelStyle(CompactLabel())
            }
            HStack(spacing: 0) {
                stat("Average", Format.bpm(stats?.average), Palette.foreground)
                stat("Lowest", Format.bpm(stats?.minimum), Palette.blue)
                stat("Highest", Format.bpm(stats?.maximum), Palette.level(AlertLevel.of(bpm: stats?.maximum ?? 0, baseline: nil, thresholds: store.settings.thresholds)))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .glass(Palette.blue, radius: 26)
    }

    private func stat(_ label: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).eyebrow()
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text(value).font(SenseFont.light(32, relativeTo: .title)).monospacedDigit().foregroundStyle(color)
                Text("bpm").font(SenseFont.regular(12)).foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func chartCard(_ s: SessionRecord, _ events: [HREvent]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Heart rate").font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
                Spacer()
                if let sel = selected, let p = nearest(s.samples, to: sel) {
                    Text("\(Format.bpm(p.bpm)) bpm · \(p.time.timeString)").font(SenseFont.regular(13)).monospacedDigit().foregroundStyle(Palette.secondary)
                } else {
                    Text("Drag to inspect").font(SenseFont.regular(13)).foregroundStyle(Palette.tertiary)
                }
            }
            if s.samples.count < 2 {
                Text("Not enough readings to draw a chart.").font(SenseFont.regular(15)).foregroundStyle(Palette.secondary)
                    .frame(maxWidth: .infinity, minHeight: 180)
            } else {
                HeartRateChart(samples: s.samples, thresholds: store.settings.thresholds, events: events,
                               standUpAt: s.standUpAt, selected: $selected)
                    .frame(height: 240)
            }
            legend
        }
        .padding(18)
        .glass(Palette.green, radius: 24, intensity: 0.10)
    }

    private var legend: some View {
        HStack(spacing: 14) {
            ForEach([AlertLevel.none, .high1, .high2, .low1], id: \.self) { l in
                HStack(spacing: 5) {
                    Circle().fill(Palette.level(l)).frame(width: 8, height: 8)
                    Text(l.label).font(SenseFont.regular(12)).foregroundStyle(Palette.secondary)
                }
            }
        }
    }

    private func nearest(_ samples: [HRSample], to d: Date) -> HRSample? {
        samples.min { abs($0.time.timeIntervalSince(d)) < abs($1.time.timeIntervalSince(d)) }
    }

    private func eventsCard(_ s: SessionRecord, _ events: [HREvent]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            CardHead(icon: "bolt.heart", title: "Alerts", status: "\(events.count) in this session", color: Palette.orange)
            ForEach(events) { e in
                NavigationLink {
                    EventDetailView(sessionID: s.id, event: e)
                } label: {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(e.start.timeString).font(SenseFont.regular(17)).foregroundStyle(Palette.foreground)
                            HStack(spacing: 12) {
                                Label(Format.duration(e.duration), systemImage: "clock").foregroundStyle(Palette.green)
                                Text("µ \(Format.bpm(e.baseline))").foregroundStyle(Palette.rose.opacity(0.9))
                                Text(e.level.label).foregroundStyle(Palette.level(e.level))
                            }
                            .font(SenseFont.regular(14)).labelStyle(CompactLabel())
                        }
                        Spacer()
                        PeakBadge(peak: e.peak, delta: e.delta, level: e.level, size: 52)
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(Palette.tertiary)
                    }
                    .padding(.vertical, 6)
                    .frame(minHeight: 64)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if e != events.last { Divider().overlay(Palette.hairline) }
            }
        }
        .padding(18)
        .glass(Palette.orange, radius: 24, intensity: 0.12)
    }

    private func symptomsCard(_ s: SessionRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHead(icon: "list.bullet.clipboard", title: "Symptoms",
                     status: s.symptoms.isEmpty ? "None noted" : "\(s.symptoms.count) noted", color: Palette.amber) {
                Button(s.symptoms.isEmpty && s.activities.isEmpty ? "Add" : "Edit") { showSymptoms = true }
                    .buttonStyle(.pill(.ink, fullWidth: false))
            }
            if !s.activities.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "figure.walk").foregroundStyle(Palette.blue)
                    Text(s.activities.joined(separator: " · ")).foregroundStyle(Palette.foreground)
                }
                .font(SenseFont.regular(15))
            }
            if !s.symptoms.isEmpty {
                FlowLayout(spacing: 8) {
                    ForEach(s.symptoms) { sym in
                        HStack(spacing: 6) {
                            Text(sym.name)
                            SeverityBars(severity: sym.severity)
                        }
                        .font(SenseFont.regular(15))
                        .foregroundStyle(Palette.foreground)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 40)
                        .background(Capsule().fill(Color.white.opacity(0.07)))
                        .accessibilityLabel("\(sym.name), \(Symptom.severityLabel(sym.severity))")
                    }
                }
            }
        }
        .padding(18)
        .glass(Palette.amber, radius: 24, intensity: 0.08)
    }

    private func notesCard(_ s: SessionRecord) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            CardHead(icon: "square.and.pencil", title: "Notes", status: nil)
            TextField("", text: $notes, prompt: Text("What were you doing? How did it feel?").foregroundStyle(Palette.tertiary), axis: .vertical)
                .font(SenseFont.regular(16))
                .foregroundStyle(Palette.foreground)
                .lineLimit(3...10)
                .focused($notesFocused)
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.05)))
                .onChange(of: notesFocused) { _, f in if !f { saveNotes() } }
        }
        .padding(18)
        .glass(Palette.violet, radius: 24, intensity: 0.08)
    }

    private func actions(_ s: SessionRecord) -> some View {
        VStack(spacing: 10) {
            Button { exportPDF(s) } label: { Label("Share PDF report", systemImage: "doc.richtext") }
                .buttonStyle(.pill)
            Button { exportCSV(s) } label: { Label("Export readings (CSV)", systemImage: "tablecells") }
                .buttonStyle(.pill(.ghost))
            Button("Delete session") { confirmDelete = true }
                .buttonStyle(.pill(.danger))
        }
        .padding(.top, 6)
    }

    private func saveNotes() {
        guard var cur = store.session(sessionID), cur.notes != notes else { return }
        cur.notes = notes
        store.save(cur)
    }

    private func exportCSV(_ s: SessionRecord) {
        let name = "Sense \(s.start.formatted(.iso8601.year().month().day())) \(s.start.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))).csv"
            .replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        try? CSVExporter.samples(s).write(to: url, atomically: true, encoding: .utf8)
        share = ShareItem(items: [url])
    }

    private func exportPDF(_ s: SessionRecord) {
        saveNotes()
        let current = store.session(sessionID) ?? s
        if let url = ReportRenderer.pdf(for: current, thresholds: store.settings.thresholds, name: store.settings.name) {
            share = ShareItem(items: [url])
        }
    }
}

struct SeverityBars: View {
    var severity: Int
    var body: some View {
        HStack(spacing: 2) {
            ForEach(1...3, id: \.self) { i in
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(i <= severity ? (severity >= 3 ? Palette.rose : (severity == 2 ? Palette.orange : Palette.amber)) : Color.white.opacity(0.15))
                    .frame(width: 4, height: CGFloat(6 + i * 3))
            }
        }
        .accessibilityHidden(true)
    }
}

/// The 10-minute standing check result.
struct StandingCard: View {
    var session: SessionRecord

    var body: some View {
        let r = session.orthostatic()
        VStack(alignment: .leading, spacing: 12) {
            CardHead(icon: "figure.stand", title: "Standing check",
                     status: r.map { $0.criterionReason ?? "Rise under 30 bpm" } ?? "Not enough data",
                     color: r?.meetsCriterion == true ? Palette.orange : Palette.green)
            if let r {
                HStack(spacing: 0) {
                    figure("Resting", Format.bpm(r.baseline))
                    figure("Standing", Format.bpm(r.peakSustained))
                    figure("Rise", Format.signed(r.rise), color: r.meetsCriterion ? Palette.orange : Palette.foreground)
                }
                Text(explanation(r))
                    .font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Record at least a minute lying or sitting still, then tap “I stood up”, and keep recording for 10 minutes.")
                    .font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
            }
        }
        .padding(18)
        .glass(r?.meetsCriterion == true ? Palette.orange : Palette.green, radius: 24, intensity: 0.12)
    }

    private func figure(_ label: String, _ value: String, color: Color = Palette.foreground) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).eyebrow()
            Text(value).font(SenseFont.light(28, relativeTo: .title)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func explanation(_ r: OrthostaticResult) -> String {
        var s = "Heart rate held \(Format.bpm(abs(r.rise))) bpm \(r.rise >= 0 ? "above" : "below") your resting average for at least 30 seconds, \(Format.duration(r.timeToPeak)) after standing."
        if !r.isComplete { s += " Only \(Format.duration(r.observed)) of the 10 minutes were recorded." }
        if r.meetsCriterion {
            s += " A sustained rise of 30 bpm or more (or a heart rate held at 120 or more) within 10 minutes of standing, with symptoms and no big drop in blood pressure, is worth discussing with a clinician. This response is physiological, not a sign of anxiety. Sense can't measure blood pressure."
        }
        return s
    }
}

/// A session's heart rate, coloured by band, with alerts shaded and a standing marker.
struct HeartRateChart: View {
    var samples: [HRSample]
    var thresholds: Thresholds
    var events: [HREvent]
    var standUpAt: Date?
    @Binding var selected: Date?

    var body: some View {
        let pts = ChartData.downsample(samples, maxPoints: 400)
        let runs = ChartData.runs(pts, thresholds: thresholds)
        let lo = max(30, (pts.map(\.bpm).min() ?? 60) - 10)
        let hi = (pts.map(\.bpm).max() ?? 100) + 10
        Chart {
            ForEach(events) { e in
                RectangleMark(xStart: .value("Start", e.start), xEnd: .value("End", max(e.end, e.start.addingTimeInterval(2))),
                              yStart: .value("Low", lo), yEnd: .value("High", hi))
                    .foregroundStyle(Palette.level(e.level).opacity(0.12))
            }
            if thresholds.highAbsolute1 < hi {
                RuleMark(y: .value("Level 1", thresholds.highAbsolute1))
                    .foregroundStyle(Palette.orange.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4]))
            }
            if let stand = standUpAt {
                RuleMark(x: .value("Stood", stand))
                    .foregroundStyle(Palette.violet)
                    .lineStyle(StrokeStyle(lineWidth: 1.5))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Stood").font(SenseFont.medium(11)).foregroundStyle(Palette.violet)
                    }
            }
            ForEach(runs) { run in
                ForEach(run.points, id: \.time) { p in
                    LineMark(x: .value("Time", p.time), y: .value("BPM", p.bpm), series: .value("Run", run.id))
                        .foregroundStyle(Palette.level(run.level))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                }
            }
            if let sel = selected {
                RuleMark(x: .value("Selected", sel)).foregroundStyle(Color.white.opacity(0.35))
            }
        }
        .chartYScale(domain: lo...hi)
        .chartXSelection(value: $selected)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4)) { _ in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel(format: .dateTime.hour().minute()).foregroundStyle(Palette.tertiary).font(SenseFont.regular(11))
            }
        }
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel().foregroundStyle(Palette.tertiary).font(SenseFont.regular(11))
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Heart rate chart, \(samples.count) readings")
    }
}
