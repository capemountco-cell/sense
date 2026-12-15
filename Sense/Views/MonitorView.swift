import SwiftUI
import Charts
import SenseKit

struct MonitorView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var recorder: SessionRecorder
    @EnvironmentObject private var ble: BLEHeartRateManager
    @EnvironmentObject private var watch: WatchBridge
    @EnvironmentObject private var healthHR: HealthHeartRateReader
    @EnvironmentObject private var router: AppRouter
    @State private var path = NavigationPath()
    @State private var showSymptoms = false
    @State private var showSensor = false
    @State private var confirmStop = false

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(spacing: 14) {
                    ScreenHeader {
                        IconButton(systemName: "gearshape", label: "Settings") { router.settingsRequested = true }
                    } trailing: {
                        IconButton(systemName: "sensor.tag.radiowaves.forward", label: "Heart-rate sensor") { showSensor = true }
                    }
                    .padding(.horizontal, -20)

                    dayHeading
                    overviewCard
                    if let id = recorder.justFinished, let s = store.session(id) { finishedCard(s) }
                    chartCard
                    recentSessions
                    BreatheCard { router.breatheRequested = true }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, TabBar.clearance)
            }
            .scrollIndicators(.hidden)
            .background(ScreenBackground())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { SessionDetailView(sessionID: $0) }
        }
        .sheet(isPresented: $showSymptoms) {
            SymptomPickerView(title: "How are you feeling?", initial: []) { recorder.addSymptoms($0, activities: $1) }
        }
        .sheet(isPresented: $showSensor) { NavigationStack { SensorSetupView() } }
        .alert("Notice", isPresented: Binding(get: { recorder.notice != nil }, set: { if !$0 { recorder.notice = nil } })) {
            Button("OK") { recorder.notice = nil }
            if recorder.notice?.contains("sensor") == true { Button("Set up sensor") { recorder.notice = nil; showSensor = true } }
        } message: {
            Text(recorder.notice ?? "")
        }
        .confirmationDialog("End this session?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("End session", role: .destructive) { recorder.stop() }
            Button("Keep going", role: .cancel) {}
        }
        .onChange(of: router.startRequested) { _, requested in
            guard requested else { return }
            router.startRequested = false
            Task { await recorder.start() }
        }
    }

    // MARK: Heading

    private var dayHeading: some View {
        VStack(spacing: 2) {
            Text(recorder.isRunning ? "Session running" : "Today").eyebrow()
            Text(Date().formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                .font(SenseFont.regular(17)).foregroundStyle(Palette.foreground)
        }
        .frame(maxWidth: .infinity, minHeight: 44)
    }

    // MARK: Overview

    private var recordingLine: String {
        switch recorder.runningSource {
        case .watch: return "Recording on your Apple Watch"
        case .health: return "Reading your Apple Watch through Health"
        default: return "Recording from \(ble.connectedName ?? "your sensor")"
        }
    }

    private var statusLine: (Bool, String) {
        let src = recorder.runningSource ?? recorder.source
        if src == .health {
            if recorder.isRunning {
                if let last = recorder.activeSamples.last {
                    let age = Date().timeIntervalSince(last.time)
                    return (age < 120, age < 60 ? "Health · Receiving" : "Health · Last reading \(Format.duration(age)) ago")
                }
                return (false, "Health · Waiting for a reading")
            }
            if let latest = healthHR.latest {
                let age = Date().timeIntervalSince(latest.time)
                return (age < 600, "Health · \(Format.bpm(latest.bpm)) bpm \(age < 60 ? "just now" : "\(Format.duration(age)) ago")")
            }
            return (false, "Health · No heart rate yet")
        }
        if src == .watch {
            if recorder.watchSessionID != nil { return (true, "Apple Watch · Session running") }
            if !watch.isPaired { return (false, "Apple Watch · Not paired") }
            if !watch.isAppInstalled { return (false, "Apple Watch · Install Sense on your watch") }
            return (watch.isReachable, watch.isReachable ? "Apple Watch · Ready" : "Apple Watch · Waiting")
        }
        return (ble.isConnected, "\(ble.connectedName ?? store.settings.lastSensorName ?? "HR sensor") · \(ble.status.label)")
    }

    /// The reading to show: live while a session runs, otherwise the newest one Health has.
    private var nowReading: (bpm: Double?, note: String) {
        if let current = recorder.live.current { return (current, "Latest reading") }
        if !recorder.isRunning, recorder.source == .health, let latest = healthHR.latest {
            let age = Date().timeIntervalSince(latest.time)
            return (latest.bpm, "From Apple Health, \(age < 60 ? "just now" : "\(Format.duration(age)) ago")")
        }
        return (nil, "Start a session to see live readings")
    }

    private var overviewCard: some View {
        let live = recorder.live
        let hasData = live.current != nil
        let tint = hasData ? Palette.state(live.state) : Palette.orange
        let now = nowReading
        return VStack(alignment: .leading, spacing: 4) {
            VStack(alignment: .leading, spacing: 6) {
                if recorder.isRunning, let start = recorder.sessionStart {
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("Session · \(Format.clock(ctx.date.timeIntervalSince(start)))")
                            .font(SenseFont.light(28, relativeTo: .title))
                            .monospacedDigit()
                            .foregroundStyle(Palette.foreground)
                    }
                    Text(recordingLine).font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                } else {
                    Text(store.settings.name.isEmpty ? "Heart rate" : "\(store.settings.name)'s heart rate")
                        .font(SenseFont.light(28, relativeTo: .title)).foregroundStyle(Palette.foreground)
                }
                HStack {
                    StatusDot(on: statusLine.0, label: statusLine.1)
                    Spacer()
                    if hasData { Text(live.state.label).eyebrow(Palette.state(live.state)) }
                }
            }
            .padding(.bottom, 10)

            StatRow(head: "Heart rate now", value: Format.bpm(now.bpm), tail: "bpm", note: now.note, tint: tint)
            StatRow(head: "Rolling average", value: Format.bpm(live.mean), tail: "bpm",
                    note: "Your level over the last few minutes", tint: tint)
            StatRow(head: "Change", value: Format.signed(live.delta), tail: "bpm from average",
                    note: "A sustained rise of 30 or more after standing is worth noting", tint: tint, last: true)

            if recorder.isRunning, live.level != .none {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: live.level.isHigh ? "arrow.up.heart" : "arrow.down.heart").foregroundStyle(Palette.level(live.level))
                    Text(live.level.advice).font(SenseFont.regular(15)).foregroundStyle(Palette.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.level(live.level).opacity(0.12)))
                .padding(.top, 10)
            }

            if let stand = recorder.standUpAt { standingProgress(since: stand).padding(.top, 10) }

            VStack(spacing: 10) {
                if recorder.isRunning {
                    HStack(spacing: 10) {
                        Button { showSymptoms = true } label: { Label("Symptom", systemImage: "plus") }
                            .buttonStyle(.pill(.ink))
                        Button { recorder.markStandUp() } label: { Label(recorder.standUpAt == nil ? "I stood up" : "Stood again", systemImage: "figure.stand") }
                            .buttonStyle(.pill(.ink))
                    }
                    Button("Stop session") { confirmStop = true }
                        .buttonStyle(.pill(.danger))
                } else {
                    Button {
                        Task { await recorder.start() }
                    } label: {
                        if recorder.startingWatch {
                            ProgressView().tint(Palette.background)
                        } else {
                            Label("Start session", systemImage: "play.fill")
                        }
                    }
                    .buttonStyle(.pill)
                    .disabled(recorder.startingWatch)
                    if recorder.source == .health {
                        Text("For readings every few seconds, start a workout on your Apple Watch (Mind & Body or Other) first.")
                            .font(SenseFont.regular(13, relativeTo: .footnote))
                            .foregroundStyle(Palette.tertiary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
            .padding(.top, 14)
        }
        .padding(20)
        .glass(tint, radius: 28, intensity: 0.16)
        .animation(.easeInOut(duration: 0.3), value: recorder.isRunning)
    }

    // MARK: Chart

    private var chartCard: some View {
        let samples = recorder.live.recent
        let peak = samples.map(\.bpm).max()
        return VStack(alignment: .leading, spacing: 14) {
            CardHead(title: "Heart rate · live",
                     status: peak.map { "Peak \(Format.bpm($0)) bpm" } ?? "No readings yet",
                     color: Palette.rose)
            Group {
                if samples.count >= 2 {
                    LiveChart(samples: samples, thresholds: store.settings.thresholds)
                } else {
                    Text("Your heart rate is drawn here during a session.")
                        .font(SenseFont.regular(14)).foregroundStyle(Palette.tertiary)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(height: 160)
        }
        .padding(18)
        .glass(Palette.rose, radius: 24, intensity: 0.10)
    }

    private func standingProgress(since stand: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            let elapsed = min(ctx.date.timeIntervalSince(stand), OrthostaticAnalyzer.window)
            let result = OrthostaticAnalyzer.analyze(samples: recorder.activeSamples, standUpAt: stand)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Standing check").font(SenseFont.medium(15)).foregroundStyle(Palette.foreground)
                    Spacer()
                    Text("\(Format.clock(elapsed)) of 10:00").font(SenseFont.regular(14)).monospacedDigit().foregroundStyle(Palette.secondary)
                }
                ProgressView(value: elapsed, total: OrthostaticAnalyzer.window).tint(result?.meetsCriterion == true ? Palette.orange : Palette.green)
                if let r = result {
                    Text("Sustained rise \(Format.signed(r.rise)) bpm from \(Format.bpm(r.baseline)) resting")
                        .font(SenseFont.regular(14)).foregroundStyle(r.meetsCriterion ? Palette.orange : Palette.secondary)
                } else {
                    Text("Needs a minute of resting readings before you stood.")
                        .font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.white.opacity(0.05)))
        }
    }

    private func finishedCard(_ s: SessionRecord) -> some View {
        NavigationLink(value: s.id) {
            HStack(spacing: 14) {
                IconChip(systemName: "checkmark", tint: Palette.green)
                VStack(alignment: .leading, spacing: 3) {
                    Text("Session saved").font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
                    Text("\(Format.duration(s.duration)) · add symptoms or notes").font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Palette.secondary)
            }
            .padding(16)
            .frame(minHeight: 64)
            .glass(Palette.green, radius: 20, intensity: 0.14)
        }
        .buttonStyle(.plain)
    }

    // MARK: Recent

    private var recentSessions: some View {
        VStack(spacing: 10) {
            CardHead(title: "Recent sessions",
                     status: store.sessions.isEmpty ? "None yet" : "\(store.sessions.count) saved",
                     color: Palette.green)
                .padding(.top, 8)
                .padding(.horizontal, 4)
            if store.sessions.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "waveform.path.ecg").font(.system(size: 26)).foregroundStyle(Palette.secondary)
                    Text("Your sessions will appear here").font(SenseFont.regular(15)).foregroundStyle(Palette.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
                .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).strokeBorder(Color.white.opacity(0.12), style: StrokeStyle(lineWidth: 1, dash: [4, 4])))
            } else {
                ForEach(store.sessions.prefix(5)) { s in
                    NavigationLink(value: s.id) { SessionRow(session: s, thresholds: store.settings.thresholds) }
                        .buttonStyle(.plain)
                }
                if store.sessions.count > 5 {
                    Button("See all sessions") { router.tab = .sessions }.buttonStyle(.pill(.ghost))
                }
            }
        }
    }
}

/// A past session: when, how long, its average, and a peak disc coloured by the worst level reached.
struct SessionRow: View {
    var session: SessionRecord
    var thresholds: Thresholds

    var body: some View {
        let stats = session.stats
        let level = session.worstLevel(thresholds)
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(SenseFont.regular(18, relativeTo: .headline)).foregroundStyle(Palette.foreground)
                HStack(spacing: 14) {
                    Label(Format.duration(session.duration), systemImage: "clock")
                        .foregroundStyle(Palette.green)
                    Text("µ \(Format.bpm(stats?.average))").foregroundStyle(Palette.rose.opacity(0.9))
                    if !session.symptoms.isEmpty {
                        Label("\(session.symptoms.count)", systemImage: "list.bullet.clipboard").foregroundStyle(Palette.amber)
                    }
                    if session.source != .watch {
                        Image(systemName: session.source.symbol).foregroundStyle(Palette.secondary)
                    }
                }
                .font(SenseFont.regular(14, relativeTo: .subheadline))
                .labelStyle(CompactLabel())
                if !session.notes.isEmpty {
                    Text(session.notes).font(SenseFont.regular(13)).foregroundStyle(Palette.secondary).lineLimit(1)
                }
            }
            Spacer(minLength: 8)
            if let stats {
                PeakBadge(peak: stats.maximum, delta: stats.maximum - stats.average, level: level)
            }
            Image(systemName: "chevron.right").font(.system(size: 14, weight: .semibold)).foregroundStyle(Palette.tertiary)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .frame(minHeight: 84)
        .glass(Palette.level(level), radius: 22, intensity: 0.10)
        .contentShape(Rectangle())
    }

    private var title: String {
        let cal = Calendar.current
        if cal.isDateInToday(session.start) { return session.start.timeString }
        if cal.isDateInYesterday(session.start) { return "Yesterday, \(session.start.shortTime)" }
        return session.start.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }
}

struct CompactLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 4) {
            configuration.icon.font(.system(size: 12))
            configuration.title
        }
    }
}

/// The last few minutes of heart rate, coloured by alert band.
struct LiveChart: View {
    var samples: [HRSample]
    var thresholds: Thresholds

    var body: some View {
        let pts = ChartData.downsample(samples, maxPoints: 150)
        let runs = ChartData.runs(pts, thresholds: thresholds)
        let lo = (pts.map(\.bpm).min() ?? 60) - 8
        let hi = (pts.map(\.bpm).max() ?? 100) + 8
        Chart {
            ForEach(runs) { run in
                ForEach(run.points, id: \.time) { p in
                    LineMark(x: .value("Time", p.time), y: .value("BPM", p.bpm), series: .value("Run", run.id))
                        .foregroundStyle(Palette.level(run.level))
                        .interpolationMethod(.monotone)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                }
            }
        }
        .chartYScale(domain: lo...hi)
        .chartXAxis(.hidden)
        .chartYAxis {
            AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { _ in
                AxisGridLine().foregroundStyle(Color.white.opacity(0.06))
                AxisValueLabel().foregroundStyle(Palette.tertiary).font(SenseFont.regular(10))
            }
        }
        .accessibilityLabel("Live heart rate chart")
    }
}
