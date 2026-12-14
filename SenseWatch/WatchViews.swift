import SwiftUI
import WatchKit
import SenseKit

struct WatchRootView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        NavigationStack {
            if workout.isRunning {
                LiveSessionView()
            } else {
                StartView()
            }
        }
        .onAppear { workout.phone.activate() }
    }
}

struct StartView: View {
    @EnvironmentObject private var workout: WorkoutManager

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                MarkDisc(size: 40)
                Text(workout.settings.name.isEmpty ? "Ready when you are" : "Hi, \(workout.settings.name)")
                    .font(SenseFont.regular(16))
                    .foregroundStyle(Palette.foreground)
                    .multilineTextAlignment(.center)
                Button {
                    Task { await workout.start() }
                } label: {
                    HStack {
                        if workout.isStarting { ProgressView().tint(Palette.background) } else { Image(systemName: "play.fill") }
                        Text("Start session")
                    }
                    .font(SenseFont.medium(16))
                    .foregroundStyle(Palette.background)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Capsule().fill(Palette.foreground))
                }
                .buttonStyle(.plain)
                .disabled(workout.isStarting)

                if let e = workout.errorText {
                    Text(e).font(SenseFont.regular(13)).foregroundStyle(Palette.rose).multilineTextAlignment(.center)
                }
                if let next = workout.nextReminder {
                    Text("Next check-in \(next.formatted(date: .omitted, time: .shortened))")
                        .font(SenseFont.regular(13)).foregroundStyle(Palette.orange)
                }
                NavigationLink {
                    WatchBreatheView()
                } label: {
                    Label("Breathe", systemImage: "wind")
                        .font(SenseFont.medium(15))
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                if let last = workout.lastFinished { LastSessionCard(session: last, thresholds: workout.settings.thresholds) }
            }
            .padding(.horizontal, 4)
        }
        .navigationTitle("Sense")
    }
}

struct LastSessionCard: View {
    var session: SessionRecord
    var thresholds: Thresholds

    var body: some View {
        let st = session.stats
        VStack(alignment: .leading, spacing: 4) {
            Text("Last session").eyebrow()
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(Format.duration(session.duration)).font(SenseFont.regular(15)).foregroundStyle(Palette.green)
                    Text("µ \(Format.bpm(st?.average))").font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
                }
                Spacer()
                if let st {
                    Text(Format.bpm(st.maximum))
                        .font(SenseFont.semibold(16)).foregroundStyle(Palette.background)
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Palette.level(session.worstLevel(thresholds))))
                }
            }
        }
        .padding(10)
        .glass(Palette.green, radius: 16, intensity: 0.12)
    }
}

/// Live numbers, then controls on the next page.
struct LiveSessionView: View {
    @EnvironmentObject private var workout: WorkoutManager
    @State private var confirmEnd = false

    var body: some View {
        TabView {
            metrics
            controls
        }
        .tabViewStyle(.verticalPage)
        .navigationBarBackButtonHidden(true)
        .confirmationDialog("End session?", isPresented: $confirmEnd) {
            Button("End session", role: .destructive) { Task { await workout.stop() } }
            Button("Keep going", role: .cancel) {}
        }
    }

    private var metrics: some View {
        let live = workout.live
        let state = live.state
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(live.current == nil ? "Reading…" : state.label).eyebrow(Palette.state(state))
                Spacer()
                if let start = workout.startDate {
                    Text(timerInterval: start...Date.distantFuture, countsDown: false)
                        .font(SenseFont.regular(13)).monospacedDigit().foregroundStyle(Palette.secondary)
                        .frame(maxWidth: 60, alignment: .trailing)
                }
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: "heart.fill").font(.system(size: 20)).foregroundStyle(Palette.level(live.level))
                    .symbolEffect(.pulse)
                Text(Format.bpm(live.current))
                    .font(SenseFont.light(52)).monospacedDigit().foregroundStyle(Palette.foreground)
                    .contentTransition(.numericText())
            }
            HStack(spacing: 12) {
                Text("µ \(Format.bpm(live.mean))")
                Text("Δ \(Format.signed(live.delta))")
            }
            .font(SenseFont.regular(17)).monospacedDigit().foregroundStyle(Palette.secondary)
            if live.level != .none {
                Text(live.level.advice).font(SenseFont.regular(12)).foregroundStyle(Palette.level(live.level))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let stand = workout.standUpAt {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    let r = OrthostaticAnalyzer.analyze(samples: workout.currentSamples, standUpAt: stand)
                    Text("Standing \(Format.clock(min(ctx.date.timeIntervalSince(stand), 600))) · \(r.map { Format.signed($0.rise) } ?? "--")")
                        .font(SenseFont.regular(13)).foregroundStyle(r?.meetsCriterion == true ? Palette.orange : Palette.green)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .padding(.horizontal, 4)
        .background(
            RadialGradient(colors: [Palette.state(state).opacity(0.3), .clear], center: .topTrailing, startRadius: 0, endRadius: 160)
                .ignoresSafeArea()
        )
    }

    private var controls: some View {
        ScrollView {
            VStack(spacing: 8) {
                Button {
                    workout.markStandUp()
                } label: {
                    Label(workout.standUpAt == nil ? "I stood up" : "Stood again", systemImage: "figure.stand")
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                NavigationLink {
                    WatchBreatheView()
                } label: {
                    Label("Breathe", systemImage: "wind").frame(maxWidth: .infinity, minHeight: 46)
                }
                Button(role: .destructive) {
                    confirmEnd = true
                } label: {
                    Label("End session", systemImage: "stop.fill").frame(maxWidth: .infinity, minHeight: 46)
                }
                .tint(Palette.rose)
            }
            .font(SenseFont.medium(15))
        }
    }
}

/// A short guided breath on the wrist, then a one-tap check-in.
struct WatchBreatheView: View {
    @EnvironmentObject private var workout: WorkoutManager
    @Environment(\.dismiss) private var dismiss
    @State private var start: Date?
    @State private var done = false
    @State private var lastPhase: BreathPattern.Phase?
    private let pattern = BreathPattern.calm
    private let cycles = 4

    var body: some View {
        Group {
            if done {
                checkIn
            } else if let start {
                TimelineView(.animation) { ctx in
                    let elapsed = ctx.date.timeIntervalSince(start)
                    let p = pattern.phase(at: elapsed)
                    let scale = p.phase == .inhale ? 0.5 + 0.5 * p.progress : (p.phase == .exhale ? 1 - 0.5 * p.progress : (p.phase == .hold ? 1 : 0.5))
                    ZStack {
                        Circle().fill(RadialGradient(colors: [Palette.blue.opacity(0.6), .clear], center: .center, startRadius: 4, endRadius: 80))
                            .scaleEffect(scale)
                        Text(p.phase.rawValue).font(SenseFont.regular(16)).foregroundStyle(Palette.foreground)
                    }
                    .onChange(of: p.phase) { _, new in
                        lastPhase = new
                        WKInterfaceDevice.current().play(new == .inhale ? .directionUp : (new == .exhale ? .directionDown : .click))
                    }
                    .onChange(of: elapsed >= pattern.cycleLength * Double(cycles)) { _, finished in
                        if finished { done = true }
                    }
                }
            } else {
                VStack(spacing: 10) {
                    Text("Breathe in for 4, hold for 4, out for 6.").font(SenseFont.regular(15)).multilineTextAlignment(.center)
                    Button("Begin") { start = Date() }
                        .font(SenseFont.medium(16))
                }
            }
        }
        .navigationTitle("Breathe")
    }

    private var checkIn: some View {
        ScrollView {
            VStack(spacing: 8) {
                Text("Did something shift?").font(SenseFont.regular(16)).multilineTextAlignment(.center)
                ForEach([0, 2, 4, 5], id: \.self) { n in
                    Button(Self.shiftLabel(n)) { save(shift: n) }
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
        }
    }

    private static func shiftLabel(_ n: Int) -> String {
        switch n {
        case 0: return "No change"
        case 2: return "A little"
        case 4: return "Calmer"
        default: return "Much calmer"
        }
    }

    private func save(shift: Int) {
        let rec = ExerciseRecord(date: start ?? Date(), pattern: pattern.name,
                                 duration: pattern.cycleLength * Double(cycles), cycles: cycles, shift: shift)
        workout.phone.sendExercise(rec)
        dismiss()
    }
}
