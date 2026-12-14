import SwiftUI
import SenseKit

/// First run: what Sense does, the user's name, their daily check-in times, and permissions.
struct OnboardingView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var model: AppModel
    @State private var step = 0
    @State private var name = ""
    @State private var reminders = ReminderTime.defaults
    @State private var addingTime = false
    @State private var newTime = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
    @FocusState private var nameFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                if step > 0 {
                    IconButton(systemName: "chevron.left", label: "Back") { withAnimation { step -= 1 } }
                } else {
                    Color.clear.frame(width: 44, height: 44)
                }
                Spacer()
                Wordmark()
                Spacer()
                Color.clear.frame(width: 44, height: 44)
            }
            .padding(.horizontal, 20)
            .frame(height: 52)

            progress.padding(.top, 8)

            ScrollView {
                Group {
                    switch step {
                    case 0: welcome
                    case 1: nameStep
                    case 2: remindersStep
                    default: permissionsStep
                    }
                }
                .padding(.horizontal, 20)
                .padding(.top, 24)
                .padding(.bottom, 24)
                .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            }
            .scrollDismissesKeyboard(.interactively)

            footer
                .padding(.horizontal, 20)
                .padding(.bottom, 12)
        }
        .sheet(isPresented: $addingTime) { addTimeSheet }
    }

    private var progress: some View {
        HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { i in
                Capsule().fill(i <= step ? Palette.foreground : Color.white.opacity(0.12)).frame(height: 3)
            }
        }
        .padding(.horizontal, 20)
        .accessibilityLabel("Step \(step + 1) of 4")
    }

    // MARK: Steps

    private var welcome: some View {
        VStack(alignment: .leading, spacing: 20) {
            MarkDisc(size: 84).frame(maxWidth: .infinity)
                .padding(.vertical, 12)
            VStack(alignment: .leading, spacing: 10) {
                Text("Catch stress while it's happening")
                    .font(SenseFont.light(36, relativeTo: .largeTitle))
                    .foregroundStyle(Palette.foreground)
                Text("Sense watches your heart rate through your Apple Watch or a Bluetooth sensor, flags when your body shifts, and shows how it responds over time.")
                    .font(SenseFont.regular(17))
                    .foregroundStyle(Palette.secondary)
            }
            VStack(spacing: 12) {
                feature("applewatch", "Real-time sessions", "Start on your watch. Live heart rate, rolling average and change.", Palette.blue)
                feature("arrow.up.heart", "Rises flagged", "Alerts when heart rate jumps, plus a 10-minute standing check for a 30 bpm rise.", Palette.orange)
                feature("chart.bar", "Your week at a glance", "Sessions, activations, exercises and how often you noticed a shift.", Palette.green)
            }
        }
    }

    private func feature(_ icon: String, _ title: String, _ text: String, _ color: Color) -> some View {
        HStack(alignment: .top, spacing: 14) {
            IconChip(systemName: icon, tint: color)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
                Text(text).font(SenseFont.regular(15)).foregroundStyle(Palette.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .glass(color, radius: 20, intensity: 0.16)
    }

    private var nameStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("What should we call you?")
                .font(SenseFont.light(34, relativeTo: .largeTitle))
                .foregroundStyle(Palette.foreground)
            Text("Used in your reminders and summaries. It stays on your phone.")
                .font(SenseFont.regular(17)).foregroundStyle(Palette.secondary)
            TextField("", text: $name, prompt: Text("Your first name").foregroundStyle(Palette.tertiary))
                .font(SenseFont.regular(20))
                .foregroundStyle(Palette.foreground)
                .textContentType(.givenName)
                .submitLabel(.next)
                .focused($nameFocused)
                .onSubmit { next() }
                .padding(.horizontal, 18)
                .frame(minHeight: 58)
                .glass(Palette.blue, radius: 18, intensity: 0.12)
        }
        .onAppear { nameFocused = true }
    }

    private var remindersStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("You know your day. Set the moments that matter.")
                .font(SenseFont.light(32, relativeTo: .largeTitle))
                .foregroundStyle(Palette.foreground)
            Text("At each time you'll get a reminder. Then start a monitoring session on your Apple Watch.")
                .font(SenseFont.regular(17)).foregroundStyle(Palette.secondary)
            VStack(spacing: 10) {
                ForEach(reminders) { r in
                    HStack {
                        Image(systemName: "alarm").foregroundStyle(Palette.orange)
                        Text(r.date(on: Date(), calendar: .current).shortTime)
                            .font(SenseFont.regular(18)).foregroundStyle(Palette.foreground)
                        Spacer()
                        Button {
                            reminders.removeAll { $0 == r }
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 22))
                                .foregroundStyle(Palette.secondary)
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove \(r.date(on: Date(), calendar: .current).shortTime)")
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, 6)
                    .frame(minHeight: 56)
                    .glass(Palette.orange, radius: 18, intensity: 0.08)
                }
                Button { addingTime = true } label: {
                    Label("Add a time", systemImage: "plus")
                }
                .buttonStyle(.pill(.ghost))
            }
        }
    }

    private var addTimeSheet: some View {
        VStack(spacing: 20) {
            Text("Add a reminder").font(SenseFont.medium(18)).foregroundStyle(Palette.foreground).padding(.top, 24)
            DatePicker("Time", selection: $newTime, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
            Button("Add") {
                let c = Calendar.current.dateComponents([.hour, .minute], from: newTime)
                reminders = ReminderTime.adding(ReminderTime(hour: c.hour ?? 9, minute: c.minute ?? 0), to: reminders)
                addingTime = false
            }
            .buttonStyle(.pill)
            .padding(.horizontal, 20)
            Spacer()
        }
        .presentationDetents([.medium])
        .presentationBackground(Palette.card)
    }

    private var permissionsStep: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Two quick permissions")
                .font(SenseFont.light(34, relativeTo: .largeTitle))
                .foregroundStyle(Palette.foreground)
            Text("Notifications deliver your check-in reminders and heart-rate alerts. Health lets Sense open its watch app and read heart rate during a session.")
                .font(SenseFont.regular(17)).foregroundStyle(Palette.secondary)
            feature("bell.badge", "Notifications", "Reminders at your chosen times, and alerts when your heart rate shifts.", Palette.amber)
            feature("heart.text.square", "Apple Health", "Heart rate during sessions only. Nothing leaves your phone unless you turn on backup.", Palette.rose)
            Text("Sense is a wellbeing tool, not a medical device. It doesn't measure blood pressure or diagnose any condition. Talk to a clinician about your results.")
                .font(SenseFont.regular(13, relativeTo: .footnote))
                .foregroundStyle(Palette.tertiary)
        }
    }

    // MARK: Footer

    private var footer: some View {
        Button(step == 3 ? "Allow and start" : (step == 0 ? "Get started" : "Continue")) { next() }
            .buttonStyle(.pill)
            .accessibilityIdentifier("onboarding.next")
    }

    private func next() {
        nameFocused = false
        if step < 3 {
            withAnimation(.easeInOut(duration: 0.3)) { step += 1 }
            return
        }
        Task {
            await ReminderScheduler.requestAuthorization()
            await model.health.requestAuthorization()
            var s = store.settings
            s.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            s.reminders = reminders.sorted()
            s.onboarded = true
            store.settings = s
        }
    }
}
