import SwiftUI
import SenseKit

/// A guided breathing exercise, then a short check-in about what shifted.
struct BreatheView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var recorder: SessionRecorder
    @Environment(\.dismiss) private var dismiss
    @State private var pattern = BreathPattern.calm
    @State private var cycles = 5
    @State private var startedAt: Date?
    @State private var finished: ExerciseRecord?
    @State private var lastPhase: BreathPattern.Phase?

    var body: some View {
        ZStack {
            ScreenBackground()
            if let rec = finished {
                ExerciseFeedbackView(record: rec) { updated in
                    store.save(updated)
                    dismiss()
                } onAgain: {
                    store.save(rec)
                    finished = nil
                    startedAt = Date()
                }
            } else if let start = startedAt {
                running(start)
            } else {
                setup
            }
        }
    }

    private var closeButton: some View {
        HStack {
            Spacer()
            IconButton(systemName: "xmark", label: "Close") {
                if let start = startedAt, Date().timeIntervalSince(start) > pattern.cycleLength {
                    finish(start: start, completedCycles: Int(Date().timeIntervalSince(start) / pattern.cycleLength))
                } else {
                    dismiss()
                }
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 52)
    }

    private var setup: some View {
        VStack(spacing: 0) {
            closeButton
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("Take a moment").font(SenseFont.light(36, relativeTo: .largeTitle)).foregroundStyle(Palette.foreground)
                    Text("Slow breathing with a longer out-breath helps your heart rate settle. Follow the circle.")
                        .font(SenseFont.regular(17)).foregroundStyle(Palette.secondary)
                    if let bpm = recorder.live.current, recorder.isRunning {
                        Text("Right now: \(Format.bpm(bpm)) bpm · \(recorder.live.state.label)")
                            .font(SenseFont.medium(15)).foregroundStyle(Palette.state(recorder.live.state))
                    }
                    Text("Pattern").eyebrow()
                    VStack(spacing: 10) {
                        ForEach(BreathPattern.all) { p in
                            Button { pattern = p } label: {
                                HStack {
                                    Text(p.name).font(SenseFont.regular(17))
                                    Spacer()
                                    if pattern == p { Image(systemName: "checkmark.circle.fill").foregroundStyle(Palette.green) }
                                }
                                .foregroundStyle(Palette.foreground)
                                .padding(.horizontal, 18)
                                .frame(minHeight: 56)
                                .glass(pattern == p ? Palette.green : Palette.blue, radius: 18, intensity: pattern == p ? 0.18 : 0.05)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    Text("Cycles").eyebrow()
                    HStack(spacing: 8) {
                        ForEach([3, 5, 8, 10], id: \.self) { n in
                            ChoiceChip(title: "\(n)", selected: cycles == n, tint: Palette.foreground) { cycles = n }
                                .frame(maxWidth: .infinity)
                        }
                    }
                    Text("About \(Format.duration(pattern.cycleLength * Double(cycles)))")
                        .font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                }
                .padding(20)
            }
            Button { startedAt = Date() } label: { Label("Begin", systemImage: "play.fill") }
                .buttonStyle(.pill)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
    }

    private func running(_ start: Date) -> some View {
        VStack(spacing: 0) {
            closeButton
            Spacer()
            TimelineView(.animation) { ctx in
                let elapsed = ctx.date.timeIntervalSince(start)
                let total = pattern.cycleLength * Double(cycles)
                let p = pattern.phase(at: elapsed)
                let scale = Self.scale(p.phase, p.progress)
                VStack(spacing: 36) {
                    ZStack {
                        Circle()
                            .fill(RadialGradient(colors: [Palette.blue.opacity(0.55), Palette.violet.opacity(0.15), .clear],
                                                 center: .center, startRadius: 10, endRadius: 170))
                            .scaleEffect(scale)
                        Circle()
                            .strokeBorder(Color.white.opacity(0.25), lineWidth: 1)
                            .scaleEffect(scale)
                        VStack(spacing: 6) {
                            Text(p.phase.rawValue).font(SenseFont.light(30, relativeTo: .title)).foregroundStyle(Palette.foreground)
                            Text("\(Int(p.remaining.rounded(.up)))").font(SenseFont.light(22)).monospacedDigit().foregroundStyle(Palette.secondary)
                        }
                    }
                    .frame(width: 300, height: 300)
                    VStack(spacing: 8) {
                        Text("Cycle \(min(Int(elapsed / pattern.cycleLength) + 1, cycles)) of \(cycles)")
                            .font(SenseFont.regular(16)).foregroundStyle(Palette.secondary)
                        ProgressView(value: min(elapsed, total), total: total).tint(Palette.blue).frame(width: 200)
                    }
                }
                .onChange(of: p.phase) { _, new in
                    lastPhase = new
                }
                .onChange(of: elapsed >= total) { _, done in
                    if done { finish(start: start, completedCycles: cycles) }
                }
                .accessibilityElement(children: .combine)
            }
            .sensoryFeedback(.impact(weight: .light), trigger: lastPhase)
            Spacer()
            Text("Breathe in through your nose, out slowly through your mouth.")
                .font(SenseFont.regular(14)).foregroundStyle(Palette.tertiary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
                .padding(.bottom, 24)
        }
    }

    private static func scale(_ phase: BreathPattern.Phase, _ progress: Double) -> Double {
        switch phase {
        case .inhale: return 0.55 + 0.45 * progress
        case .hold: return 1
        case .exhale: return 1 - 0.45 * progress
        case .rest: return 0.55
        }
    }

    private func finish(start: Date, completedCycles: Int) {
        guard finished == nil else { return }
        finished = ExerciseRecord(date: start, pattern: pattern.name, duration: Date().timeIntervalSince(start), cycles: max(completedCycles, 1))
        startedAt = nil
    }
}

/// "How much did your system shift?" check-in after an exercise.
struct ExerciseFeedbackView: View {
    @State var record: ExerciseRecord
    var onDone: (ExerciseRecord) -> Void
    var onAgain: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    HStack(alignment: .center) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Exercise complete").eyebrow(Palette.green)
                            Text("\(record.cycles) cycles · \(Format.duration(record.duration))")
                                .font(SenseFont.regular(15)).foregroundStyle(Palette.secondary)
                        }
                        Spacer()
                        Button(action: onAgain) {
                            Text("Again?")
                                .font(SenseFont.medium(15))
                                .foregroundStyle(Palette.foreground)
                                .frame(width: 84, height: 84)
                                .background(Circle().fill(RadialGradient(colors: [Palette.orange.opacity(0.35), Palette.card], center: .topTrailing, startRadius: 0, endRadius: 80)))
                                .overlay(Circle().strokeBorder(Color.white.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                    }

                    VStack(alignment: .leading, spacing: 10) {
                        Text("How much did your system shift?").font(SenseFont.medium(17)).foregroundStyle(Palette.foreground)
                        HStack(spacing: 6) {
                            ForEach(0...5, id: \.self) { n in
                                Button { record.shift = n } label: {
                                    Text("\(n)")
                                        .font(SenseFont.medium(17))
                                        .frame(maxWidth: .infinity, minHeight: 48)
                                        .foregroundStyle(record.shift == n ? Palette.background : Palette.foreground)
                                        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(record.shift == n ? Palette.orange : Color.white.opacity(0.07)))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("\(n) of 5")
                            }
                        }
                        HStack {
                            Text("No change"); Spacer(); Text("Much calmer")
                        }
                        .font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
                    }

                    chips("What changed in your body?", ExerciseRecord.bodyChangeOptions, \.bodyChanges)
                    chips("Where did you land emotionally?", ExerciseRecord.emotionOptions, \.emotions)
                }
                .padding(20)
            }
            Button("Done") { onDone(record) }
                .buttonStyle(.pill)
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
        .padding(.top, 12)
    }

    private func chips(_ title: String, _ options: [String], _ key: WritableKeyPath<ExerciseRecord, [String]>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(SenseFont.medium(17)).foregroundStyle(Palette.foreground)
            FlowLayout(spacing: 8) {
                ForEach(options, id: \.self) { o in
                    let on = record[keyPath: key].contains(o)
                    ChoiceChip(title: o, selected: on) {
                        if on { record[keyPath: key].removeAll { $0 == o } } else { record[keyPath: key].append(o) }
                    }
                }
            }
        }
    }
}
