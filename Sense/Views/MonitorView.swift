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
                        IconButton(systemName: "wind", label: "Breathing exercise") { router.breatheRequested = true }
                    } trailing: {
                        IconButton(systemName: "sensor.tag.radiowaves.forward", label: "Heart-rate sensor") { showSensor = true }
                    }
                    .padding(.horizontal, -20)

                    hero
                    if !recorder.isRunning { sourcePicker }
                    liveCard
                    if let id = recorder.justFinished, let s = store.session(id) { finishedCard(s) }
                    streakCard
                    recentSessions
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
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

    // MARK: Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(Date().formatted(.dateTime.weekday(.wide)))
                .font(SenseFont.regular(14, relativeTo: .subheadline)).foregroundStyle(Palette.secondary)
            if recorder.isRunning, let start = recorder.sessionStart {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("Session · \(Format.clock(ctx.date.timeIntervalSince(start)))")
                        .font(SenseFont.light(32, relativeTo: .largeTitle))
                        .monospacedDigit()
                        .foregroundStyle(Palette.foreground)
                }
                Text(recordingLine)
                    .font(SenseFont.regular(16)).foregroundStyle(Palette.secondary)
            } else {
                Text(greeting)
                    .font(SenseFont.light(32, relativeTo: .largeTitle))
                    .foregroundStyle(Palette.foreground)
                    .fixedSize(horizontal: false, vertical: true)
                Text(nextCheckIn)
                    .font(SenseFont.regular(16)).foregroundStyle(Palette.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(22)
        .glass(recorder.isRunning ? Palette.state(recorder.live.state) : Palette.blue, radius: 28)
    }

    private var recordingLine: String {
        switch recorder.runningSource {
        case .watch: return "Recording on your Apple Watch"
        case .health: return "Reading your Apple Watch through Health"
        default: return "Recording from \(ble.connectedName ?? "your sensor")"
        }
    }

    private var greeting: String {
        let h = Calendar.current.component(.hour, from: Date())
        let part = h < 12 ? "Good morning" : (h < 18 ? "Good afternoon" : "Good evening")
        return store.settings.name.isEmpty ? part : "\(part), \(store.settings.name)"
    }

    private var nextCheckIn: String {
        guard store.settings.remindersEnabled,
              let next = ReminderTime.next(of: store.settings.reminders, after: Date(), calendar: .current) else {
            return "Start a session whenever you want to check in."
        }
        let day = Calendar.current.isDateInToday(next) ? "" : " tomorrow"
        return "Next check-in at \(next.shortTime)\(day)"
    }

    // MARK: Source

    private var sourcePicker: some View {
        HStack(spacing: 8) {
            ForEach(SessionSource.allCases) { src in
                let on = store.settings.preferredSource == src
                Button {
                    store.settings.preferredSource = src
                    if src == .sensor { ble.activate() }
                    if src == .health { Task { await healthHR.refreshLatest() } }
                } label: {
                    Label(src.shortLabel, systemImage: src.symbol)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .font(SenseFont.medium(15))
                        .frame(maxWidth: .infinity, minHeight: 48)
                        .foregroundStyle(on ? Palette.background : Palette.foreground)
                        .background(Capsule().fill(on ? Palette.foreground : Color.white.opacity(0.06)))
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Palette.card))
        .overlay(Capsule().strokeBorder(Palette.hairline, lineWidth: 1))
    }

    // MARK: Live

    private var statusLine: (Bool, String) {
        let src = recorder.runningSource ?? store.settings.preferredSource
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

    private var liveCard: some View {
        let live = recorder.live
        let state = live.state
        let hasData = live.current != nil
        return VStack(alignment: .leading, spacing: 18) {
            HStack {
                StatusDot(on: statusLine.0, label: statusLine.1)
                Spacer()
                if hasData {
                    Text(state.label).eyebrow(Palette.state(state))
                }
            }

            HStack(alignment: .center, spacing: 18) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Image(systemName: "heart.fill")
                            .font(.system(size: 26))
                            .foregroundStyle(hasData ? Palette.level(live.level == .none ? .none : live.level) : Palette.tertiary)
                            .symbolEffect(.pulse, isActive: recorder.isRunning)
                        BigNumber(value: Format.bpm(live.current), unit: "bpm", size: 64)
                    }
                    HStack(spacing: 22) {
                        metric("µ", Format.bpm(live.mean), "Rolling average")
                        metric("Δ", Format.signed(live.delta), "Change from average")
                    }
                }
                Spacer(minLength: 0)
            }

            if live.recent.count >= 2 {
                LiveChart(samples: live.recent, thresholds: store.settings.thresholds)
                    .frame(height: 90)
            }

            if recorder.isRunning, live.level != .none {
                HStack(alignment: .top, spacing: 10) {
                    Image(systemName: live.level.isHigh ? "arrow.up.heart" : "arrow.down.heart").foregroundStyle(Palette.level(live.level))
                    Text(live.level.advice).font(SenseFont.regular(15)).foregroundStyle(Palette.foreground)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Palette.level(live.level).opacity(0.12)))
            }

            if let stand = recorder.standUpAt { standingProgress(since: stand) }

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
                if store.settings.preferredSource == .sensor, !ble.isConnected {
                    Button("Connect a sensor") { showSensor = true }.buttonStyle(.pill(.ghost))
                }
                if store.settings.preferredSource == .health {
                    Text("For readings every few seconds, start a workout on your Apple Watch (Mind & Body or Other) before you start the session.")
                        .font(SenseFont.regular(13, relativeTo: .footnote))
                        .foregroundStyle(Palette.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(20)
        .glass(hasData ? Palette.state(state) : Palette.blue, radius: 28, intensity: 0.22)
        .animation(.easeInOut(duration: 0.3), value: recorder.isRunning)
    }

    private func metric(_ symbol: String, _ value: String, _ label: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(symbol).font(SenseFont.regular(18)).foregroundStyle(Palette.secondary)
            Text(value).font(SenseFont.light(28, relativeTo: .title)).monospacedDigit().foregroundStyle(Palette.foreground)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label) \(value)")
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

    // MARK: Streak

    private var streakCard: some View {
        let dates = store.sessions.filter(\.isFinished).map(\.start)
        let streak = Streak.current(sessionDates: dates, today: Date(), calendar: store.calendar)
        let week = Streak.week(sessionDates: dates, containing: Date(), calendar: store.calendar)
        let todayIndex = (store.calendar.component(.weekday, from: Date()) + 5) % 7
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("\(streak) day\(streak == 1 ? "" : "s") streak").font(SenseFont.regular(16)).foregroundStyle(Palette.foreground)
                Spacer()
                Text("This week").font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
            }
            WeekDots(days: week, todayIndex: todayIndex)
            Text(week[safe: todayIndex] == true ? "Checked in today. Nice." : "Check in today to keep your streak.")
                .font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
        }
        .padding(18)
        .glass(Palette.amber, radius: 24, intensity: 0.08)
    }

    // MARK: Recent

    private var recentSessions: some View {
        VStack(spacing: 10) {
            SectionTitle(title: "Recent sessions", meta: store.sessions.isEmpty ? nil : "\(store.sessions.count)")
                .padding(.top, 8)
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
