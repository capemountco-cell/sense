import SwiftUI
import SenseKit

/// Find, connect and manage a Bluetooth heart-rate sensor.
struct SensorSetupView: View {
    @EnvironmentObject private var ble: BLEHeartRateManager
    @EnvironmentObject private var store: DataStore
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                statusCard
                if ble.isConnected { deviceCard }
                optionsCard
                if !ble.isConnected { nearbyCard }
                Text("Works with chest straps and arm bands that use the standard Bluetooth heart-rate profile, such as Polar, Garmin HRM, Wahoo and Coospo.")
                    .font(SenseFont.regular(13)).foregroundStyle(Palette.tertiary)
                    .padding(.horizontal, 4)
            }
            .padding(20)
        }
        .background(ScreenBackground())
        .navigationTitle("Heart-rate sensor")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(Palette.background, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() }.font(SenseFont.medium(16)) }
        }
        .onAppear {
            ble.activate()
            if !ble.isConnected { ble.startScan() }
        }
        .onChange(of: ble.status) { _, s in
            if s == .idle, !ble.isConnected { ble.startScan() }
        }
        .onDisappear { ble.stopScan() }
    }

    private var statusCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            StatusDot(on: ble.status != .off && ble.status != .unauthorized && ble.status != .unsupported, label: "Bluetooth")
            StatusDot(on: ble.isConnected, label: ble.isConnected ? "Connected to \(ble.connectedName ?? "sensor")" : ble.status.label)
            StatusDot(on: ble.lastBPM != nil, label: ble.lastBPM.map { "Heart rate \($0) bpm" } ?? "No heart rate yet")
            if ble.sensorContact == false {
                Text("The sensor reports no skin contact. Moisten the strap's pads and tighten it a little.")
                    .font(SenseFont.regular(14)).foregroundStyle(Palette.amber)
            }
            if ble.status == .unauthorized {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.pill(.ghost))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(20)
        .glass(ble.isConnected ? Palette.green : Palette.blue, radius: 24)
    }

    private var deviceCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(ble.connectedName ?? "Sensor").font(SenseFont.medium(18)).foregroundStyle(Palette.green).padding(.bottom, 6)
            if let v = ble.info.manufacturer { InfoRow(label: "Make", value: v) }
            if let v = ble.info.model { InfoRow(label: "Model", value: v) }
            if let v = ble.info.hardware { InfoRow(label: "Hardware", value: v) }
            if let v = ble.info.firmware { InfoRow(label: "Firmware", value: v) }
            if let v = ble.info.software { InfoRow(label: "Software", value: v) }
            if let b = ble.info.battery {
                InfoRow(label: "Battery", value: "\(b)%", valueColor: b <= 15 ? Palette.rose : Palette.foreground)
            }
            HStack(spacing: 10) {
                Button("Disconnect") { ble.disconnect() }.buttonStyle(.pill(.danger))
                Button("Forget") { ble.forget() }.buttonStyle(.pill(.ghost))
            }
            .padding(.top, 10)
        }
        .padding(20)
        .glass(Palette.green, radius: 24, intensity: 0.12)
    }

    private var optionsCard: some View {
        VStack(spacing: 4) {
            Toggle("Auto-connect last known sensor", isOn: $store.settings.autoConnect)
                .frame(minHeight: 48)
            Divider().overlay(Palette.hairline)
            Toggle("Reconnect if it drops out", isOn: $store.settings.autoReconnect)
                .frame(minHeight: 48)
        }
        .font(SenseFont.regular(16))
        .tint(Palette.green)
        .padding(.horizontal, 20)
        .padding(.vertical, 8)
        .glass(Palette.blue, radius: 24, intensity: 0.06)
    }

    private var nearbyCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Nearby sensors").font(SenseFont.medium(16)).foregroundStyle(Palette.foreground)
                Spacer()
                if ble.status == .scanning { ProgressView().tint(Palette.secondary) }
            }
            if ble.discovered.isEmpty {
                Text(ble.status == .scanning ? "Put your strap on (sensors wake on skin contact)…" : "Tap Search to look for sensors.")
                    .font(SenseFont.regular(15)).foregroundStyle(Palette.secondary)
            }
            ForEach(ble.discovered) { d in
                Button {
                    ble.connect(d.id)
                } label: {
                    HStack {
                        Image(systemName: "heart.circle").font(.system(size: 22)).foregroundStyle(Palette.rose)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(d.name).font(SenseFont.regular(16)).foregroundStyle(Palette.foreground)
                            if d.id.uuidString == store.settings.lastSensorID {
                                Text("Last used").font(SenseFont.regular(13)).foregroundStyle(Palette.secondary)
                            }
                        }
                        Spacer()
                        Text(ble.status == .connecting ? "Connecting…" : "Connect")
                            .font(SenseFont.medium(15)).foregroundStyle(Palette.blue)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 56)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.05)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button(ble.status == .scanning ? "Searching…" : "Search again") { ble.startScan() }
                .buttonStyle(.pill(.ghost))
                .disabled(ble.status == .scanning)
        }
        .padding(20)
        .glass(Palette.violet, radius: 24, intensity: 0.1)
    }
}
