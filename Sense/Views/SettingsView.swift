import SwiftUI
import UserNotifications
import SenseKit

struct SettingsView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var watch: WatchBridge
    @EnvironmentObject private var ble: BLEHeartRateManager
    @EnvironmentObject private var cloud: CloudSync
    @EnvironmentObject private var healthHR: HealthHeartRateReader
    @State private var checkingHealth = false
    @State private var addingTime = false
    @State private var newTime = Calendar.current.date(bySettingHour: 18, minute: 0, second: 0, of: Date()) ?? Date()
    @State private var notificationsDenied = false
    @State private var showSensor = false
    @State private var confirmDeleteAll = false
    @State private var share: ShareItem?
    @FocusState private var nameFocused: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    ScreenHeader { EmptyView() } trailing: {
                        IconButton(systemName: "xmark", label: "Close settings") { dismiss() }
                    }
                        .padding(.horizontal, -20)
                    Text("Settings").font(SenseFont.light(32, relativeTo: .largeTitle)).foregroundStyle(Palette.foreground)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    profile
                    reminders
                    alerts
                    devices
                    backup
                    data
                    about
                }
                .padding(.horizontal, 20)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .background(ScreenBackground())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: String.self) { route in
                switch route {
                case "thresholds": ThresholdsView()
                default: BackupView()
                }
            }
        }
        .sheet(isPresented: $addingTime) { addTimeSheet }
        .sheet(isPresented: $showSensor) { NavigationStack { SensorSetupView() } }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
        .confirmationDialog("Delete all sessions and exercises?", isPresented: $confirmDeleteAll, titleVisibility: .visible) {
            Button("Delete everything", role: .destructive) { store.deleteAll() }
        } message: {
            Text("This can't be undone. If backup is on, it's removed from the backup too.")
        }
        .task {
            await checkNotifications()
            await healthHR.refreshLatest()
        }
    }

    // MARK: Sections

    private func card<C: View>(_ title: String, glow: Color = Palette.blue, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).eyebrow()
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(glow, radius: 24, intensity: 0.07)
    }

    private var profile: some View {
        card("Profile") {
            HStack {
                Text("Name").font(SenseFont.regular(16)).foregroundStyle(Palette.secondary)
                TextField("", text: $store.settings.name, prompt: Text("Your name").foregroundStyle(Palette.tertiary))
                    .font(SenseFont.regular(17))
                    .foregroundStyle(Palette.foreground)
                    .multilineTextAlignment(.trailing)
                    .focused($nameFocused)
                    .submitLabel(.done)
                Image(systemName: "pencil").foregroundStyle(Palette.orange).accessibilityHidden(true)
            }
            .frame(minHeight: 48)
            .contentShape(Rectangle())
            .onTapGesture { nameFocused = true }
        }
    }

    private var reminders: some View {
        card("Reminders", glow: Palette.orange) {
            Text("Choose when Sense reminds you to check in. At each time, start a monitoring session on your Apple Watch.")
                .font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
            Toggle("Daily reminders", isOn: $store.settings.remindersEnabled)
                .font(SenseFont.regular(16)).tint(Palette.green).frame(minHeight: 48)
            if notificationsDenied {
                Button("Notifications are off · Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.pill(.ghost))
            }
            if store.settings.remindersEnabled {
                ForEach(store.settings.reminders) { r in
                    HStack {
                        Image(systemName: "alarm").foregroundStyle(Palette.orange)
                        Text(r.date(on: Date(), calendar: .current).shortTime).font(SenseFont.regular(17)).foregroundStyle(Palette.foreground)
                        Spacer()
                        Button {
                            store.settings.reminders.removeAll { $0 == r }
                        } label: {
                            Image(systemName: "xmark.circle.fill").font(.system(size: 22)).foregroundStyle(Palette.orange.opacity(0.8))
                                .frame(width: 44, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove reminder")
                    }
                    .padding(.leading, 14)
                    .frame(minHeight: 52)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.white.opacity(0.05)))
                }
                Button { addingTime = true } label: { Label("Add a time", systemImage: "plus") }
                    .buttonStyle(.pill(.ink))
            }
        }
    }

    private var addTimeSheet: some View {
        VStack(spacing: 20) {
            Text("Add a reminder").font(SenseFont.medium(18)).foregroundStyle(Palette.foreground).padding(.top, 24)
            DatePicker("Time", selection: $newTime, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel).labelsHidden()
            Button("Add") {
                let c = Calendar.current.dateComponents([.hour, .minute], from: newTime)
                store.settings.reminders = ReminderTime.adding(ReminderTime(hour: c.hour ?? 9, minute: c.minute ?? 0), to: store.settings.reminders)
                addingTime = false
                Task {
                    await ReminderScheduler.requestAuthorization()
                    await checkNotifications()
                }
            }
            .buttonStyle(.pill)
            .padding(.horizontal, 20)
            Spacer()
        }
        .presentationDetents([.medium])
        .presentationBackground(Palette.card)
    }

    private var alerts: some View {
        let t = store.settings.thresholds
        return card("Alerts", glow: Palette.rose) {
            Toggle("Haptic alerts on iPhone", isOn: $store.settings.hapticAlerts)
                .font(SenseFont.regular(16)).tint(Palette.green).frame(minHeight: 48)
            Toggle(isOn: $store.settings.repeatAlerts) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Remind until it settles").font(SenseFont.regular(16))
                    Text("Every 2 minutes while heart rate stays out of range").font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
                }
            }
            .tint(Palette.green).frame(minHeight: 52)
            if let until = store.settings.alertsPausedUntil, until > Date() {
                HStack {
                    Image(systemName: "bell.slash").foregroundStyle(Palette.amber)
                    Text("Paused until \(until.shortTime)").font(SenseFont.regular(15)).foregroundStyle(Palette.foreground)
                    Spacer()
                    Button("Resume") { store.settings.alertsPausedUntil = nil }
                        .buttonStyle(.pill(.ink, fullWidth: false))
                }
                .frame(minHeight: 52)
            } else {
                HStack(spacing: 8) {
                    Button("Pause 1 h") { store.settings.alertsPausedUntil = Date().addingTimeInterval(3600) }
                        .buttonStyle(.pill(.ink))
                    Button("Pause 3 h") { store.settings.alertsPausedUntil = Date().addingTimeInterval(3 * 3600) }
                        .buttonStyle(.pill(.ink))
                }
                Text("For social settings or after activity. Sessions keep recording.")
                    .font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
            }
            NavigationLink(value: "thresholds") {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Thresholds").font(SenseFont.regular(16)).foregroundStyle(Palette.foreground)
                        Text("High \(Int(t.highAbsolute1))/\(Int(t.highAbsolute2)) · Rise +\(Int(t.highDelta1))/+\(Int(t.highDelta2)) · Low \(Int(t.lowAbsolute1))/\(Int(t.lowAbsolute2))")
                            .font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Palette.tertiary)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var devices: some View {
        card("Devices", glow: Palette.blue) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Image(systemName: "applewatch").font(.system(size: 20)).foregroundStyle(Palette.blue).frame(width: 28)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Apple Watch · Health").font(SenseFont.regular(16)).foregroundStyle(Palette.foreground)
                        Text(healthStatus.text)
                            .font(SenseFont.regular(13)).foregroundStyle(healthStatus.ok ? Palette.secondary : Palette.rose)
                    }
                    Spacer()
                    Button {
                        checkingHealth = true
                        Task {
                            await healthHR.refreshLatest()
                            checkingHealth = false
                        }
                    } label: {
                        if checkingHealth { ProgressView() } else { Text("Check") }
                    }
                    .font(SenseFont.medium(15))
                    .frame(minWidth: 64, minHeight: 44)
                    .accessibilityLabel("Check Health access")
                }
                .frame(minHeight: 52)
                if healthHR.access == .noData {
                    Text(HealthHelp.turnOnAccess)
                        .font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Button { showSensor = true } label: {
                HStack {
                    Image(systemName: "sensor.tag.radiowaves.forward").font(.system(size: 18)).foregroundStyle(Palette.rose).frame(width: 28)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Heart-rate sensor").font(SenseFont.regular(16)).foregroundStyle(Palette.foreground)
                        Text(ble.isConnected ? "\(ble.connectedName ?? "Sensor") · connected" : (store.settings.lastSensorName ?? "Set up a Bluetooth chest strap or arm band"))
                            .font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Palette.tertiary)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var healthStatus: (text: String, ok: Bool) {
        switch healthHR.access {
        case .unknown: return ("Tap Check to test reading heart rate", true)
        case .noData: return ("Can't see heart rate in Health", false)
        case .failed(let why): return (why, false)
        case .working:
            guard let latest = healthHR.latest else { return ("Reading heart rate", true) }
            return ("Working · last \(Format.bpm(latest.bpm)) bpm \(latest.time.formatted(.relative(presentation: .named)))", true)
        }
    }

    private var backup: some View {
        card("Cloud backup", glow: Palette.violet) {
            NavigationLink(value: "backup") {
                HStack {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(store.settings.cloudBackup ? "On" : "Off").font(SenseFont.regular(16)).foregroundStyle(Palette.foreground)
                        Text(store.settings.cloudBackup
                             ? (cloud.lastSynced.map { "Last synced \($0.formatted(.relative(presentation: .named)))" } ?? "Not synced yet")
                             : "Back up sessions and restore them on a new phone")
                            .font(SenseFont.regular(13)).foregroundStyle(cloud.lastError != nil && store.settings.cloudBackup ? Palette.rose : Palette.secondary)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(Palette.tertiary)
                }
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var data: some View {
        card("Your data", glow: Palette.green) {
            Button { exportAll() } label: { Label("Export all sessions (CSV)", systemImage: "square.and.arrow.up") }
                .buttonStyle(.pill(.ink))
                .disabled(store.sessions.isEmpty)
            Button("Delete all data") { confirmDeleteAll = true }
                .buttonStyle(.pill(.danger))
        }
    }

    private var about: some View {
        VStack(spacing: 10) {
            MarkDisc(size: 44)
            Text("Sense \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "")")
                .font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
            Text("Sense is a wellbeing tool, not a medical device. It measures heart rate only (no blood pressure) and can't diagnose any condition. If you feel faint, have chest pain or are worried, contact a clinician or emergency services.")
                .font(SenseFont.regular(12)).foregroundStyle(Palette.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(.top, 8)
    }

    private func exportAll() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Sense sessions.csv")
        try? CSVExporter.sessions(store.sessions, thresholds: store.settings.thresholds).write(to: url, atomically: true, encoding: .utf8)
        share = ShareItem(items: [url])
    }

    private func checkNotifications() async {
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        notificationsDenied = status == .denied
    }
}

/// Alert thresholds, as large tappable steppers.
struct ThresholdsView: View {
    @EnvironmentObject private var store: DataStore

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                group("Upper thresholds", color: Palette.orange, note: "Alert when heart rate goes above a level, or rises this far above your rolling average.") {
                    stepper("Absolute · level 1", \.highAbsolute1, range: 80...220, color: Palette.orange)
                    stepper("Absolute · level 2", \.highAbsolute2, range: 81...230, color: Palette.rose)
                    stepper("Rise · level 1", \.highDelta1, range: 5...100, color: Palette.orange, prefix: "+")
                    stepper("Rise · level 2", \.highDelta2, range: 6...120, color: Palette.rose, prefix: "+")
                }
                group("Lower thresholds", color: Palette.blue, note: "Alert when heart rate drops below a level.") {
                    stepper("Absolute · level 1", \.lowAbsolute1, range: 30...80, color: Palette.blue)
                    stepper("Absolute · level 2", \.lowAbsolute2, range: 25...79, color: Palette.violet)
                }
                group("Rolling average", color: Palette.green, note: "How far back µ (your resting average) looks.") {
                    HStack(spacing: 8) {
                        ForEach([120.0, 300, 600], id: \.self) { w in
                            ChoiceChip(title: "\(Int(w / 60)) min", selected: store.settings.thresholds.baselineWindow == w, tint: Palette.green) {
                                store.settings.thresholds.baselineWindow = w
                            }
                            .frame(maxWidth: .infinity)
                        }
                    }
                }
                Button("Reset to defaults") { store.settings.thresholds = Thresholds() }
                    .buttonStyle(.pill(.ghost))
            }
            .padding(20)
        }
        .background(ScreenBackground())
        .navigationTitle("Thresholds")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbar(.visible, for: .navigationBar)
    }

    private func group<C: View>(_ title: String, color: Color, note: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(SenseFont.medium(18)).foregroundStyle(color)
            Text(note).font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
            content()
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass(color, radius: 24, intensity: 0.1)
    }

    private func stepper(_ label: String, _ key: WritableKeyPath<Thresholds, Double>, range: ClosedRange<Double>, color: Color, prefix: String = "") -> some View {
        let value = store.settings.thresholds[keyPath: key]
        return HStack(spacing: 10) {
            Text(label).font(SenseFont.regular(16)).foregroundStyle(Palette.foreground)
            Spacer()
            stepButton("minus", label: "Decrease \(label)") { set(key, value - 1, range) }
            Text("\(prefix)\(Int(value))")
                .font(SenseFont.semibold(18)).monospacedDigit()
                .foregroundStyle(Palette.background)
                .frame(minWidth: 64, minHeight: 40)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(color))
                .accessibilityLabel("\(label) \(Int(value))")
            stepButton("plus", label: "Increase \(label)") { set(key, value + 1, range) }
        }
        .frame(minHeight: 52)
    }

    private func stepButton(_ icon: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Palette.foreground)
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .buttonRepeatBehavior(.enabled)
        .accessibilityLabel(label)
    }

    private func set(_ key: WritableKeyPath<Thresholds, Double>, _ v: Double, _ range: ClosedRange<Double>) {
        var t = store.settings.thresholds
        t[keyPath: key] = min(max(v, range.lowerBound), range.upperBound)
        store.settings.thresholds = t.sanitized()
    }
}

/// Turn backup on, sync, see the recovery code, restore on a new phone, or delete the backup.
struct BackupView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var cloud: CloudSync
    @State private var revealCode = false
    @State private var restoreCode = ""
    @State private var restoreResult: String?
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 12) {
                    Toggle("Back up to the cloud", isOn: Binding(get: { store.settings.cloudBackup }, set: { on in
                        store.settings.cloudBackup = on
                        if on { Task { await cloud.sync() } }
                    }))
                    .font(SenseFont.regular(16)).tint(Palette.green).frame(minHeight: 48)
                    Text("Sessions, symptoms, notes, exercises and settings are copied to a private backup tied to this phone's recovery code. No account or email needed.")
                        .font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                    if store.settings.cloudBackup {
                        InfoRow(label: "Last synced", value: cloud.lastSynced.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Never")
                        InfoRow(label: "Waiting to upload", value: "\(store.pendingCount)")
                        if let e = cloud.lastError {
                            Text(e).font(SenseFont.regular(14)).foregroundStyle(Palette.rose)
                        }
                        Button {
                            Task { await cloud.sync() }
                        } label: {
                            if cloud.isSyncing { ProgressView().tint(Palette.background) } else { Label("Sync now", systemImage: "arrow.triangle.2.circlepath") }
                        }
                        .buttonStyle(.pill)
                        .disabled(cloud.isSyncing)
                    }
                }
                .padding(18)
                .glass(Palette.violet, radius: 24, intensity: 0.12)

                if store.settings.cloudBackup {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Recovery code").font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
                        Text("Keep this somewhere safe. On a new phone, paste it below to bring your data back. Anyone with the code can read the backup.")
                            .font(SenseFont.regular(14)).foregroundStyle(Palette.secondary)
                        if revealCode {
                            Text(cloud.recoveryCode)
                                .font(.system(size: 13, design: .monospaced))
                                .foregroundStyle(Palette.foreground)
                                .textSelection(.enabled)
                                .padding(12)
                                .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.05)))
                            Button { UIPasteboard.general.string = cloud.recoveryCode } label: { Label("Copy code", systemImage: "doc.on.doc") }
                                .buttonStyle(.pill(.ink))
                        } else {
                            Button("Show recovery code") { revealCode = true }.buttonStyle(.pill(.ink))
                        }
                    }
                    .padding(18)
                    .glass(Palette.blue, radius: 24, intensity: 0.08)
                }

                VStack(alignment: .leading, spacing: 12) {
                    Text("Restore from another phone").font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
                    TextField("", text: $restoreCode, prompt: Text("Paste a recovery code").foregroundStyle(Palette.tertiary), axis: .vertical)
                        .font(.system(size: 14, design: .monospaced))
                        .autocorrectionDisabled()
                        .textInputAutocapitalization(.never)
                        .padding(14)
                        .frame(minHeight: 52)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white.opacity(0.05)))
                    Button("Restore") {
                        Task {
                            store.settings.cloudBackup = true
                            let ok = await cloud.restore(code: restoreCode)
                            restoreResult = ok ? "Restored. Your sessions are back." : (cloud.lastError ?? "Couldn't restore.")
                            if ok { restoreCode = "" }
                        }
                    }
                    .buttonStyle(.pill(.ghost))
                    .disabled(restoreCode.trimmingCharacters(in: .whitespacesAndNewlines).count < 40 || cloud.isSyncing)
                    if let r = restoreResult {
                        Text(r).font(SenseFont.regular(14)).foregroundStyle(r.hasPrefix("Restored") ? Palette.green : Palette.rose)
                    }
                }
                .padding(18)
                .glass(Palette.green, radius: 24, intensity: 0.06)

                if store.settings.cloudBackup {
                    Button("Delete cloud backup") { confirmDelete = true }
                        .buttonStyle(.pill(.danger))
                }
            }
            .padding(20)
        }
        .background(ScreenBackground())
        .navigationTitle("Cloud backup")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbar(.visible, for: .navigationBar)
        .confirmationDialog("Delete the cloud backup?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete backup", role: .destructive) { Task { _ = await cloud.deleteBackup() } }
        } message: {
            Text("Data on this phone stays. Backup is turned off.")
        }
    }
}
