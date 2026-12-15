import SwiftUI
import SenseKit

/// Pick symptoms; tap again to step through mild → moderate → severe → off.
struct SymptomPickerView: View {
    var title: String
    var initial: [Symptom]
    var initialActivities: [String] = []
    var onSave: ([Symptom], [String]) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var picked: [String: Int] = [:]
    @State private var custom = ""
    @State private var activities: Set<String> = []

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    Text("What were you doing?").font(SenseFont.medium(17)).foregroundStyle(Palette.foreground)
                    FlowLayout(spacing: 8) {
                        ForEach(SessionRecord.activityOptions, id: \.self) { a in
                            ChoiceChip(title: a, selected: activities.contains(a), tint: Palette.blue) {
                                if activities.contains(a) { activities.remove(a) } else { activities.insert(a) }
                            }
                        }
                    }
                    Text("Symptoms").font(SenseFont.medium(17)).foregroundStyle(Palette.foreground).padding(.top, 6)
                    Text("Tap once for mild, again for moderate, again for severe.")
                        .font(SenseFont.regular(15)).foregroundStyle(Palette.secondary)
                    FlowLayout(spacing: 8) {
                        ForEach(allNames, id: \.self) { name in
                            let sev = picked[name]
                            ChoiceChip(title: name, selected: sev != nil, tint: color(sev ?? 1),
                                       detail: sev.map { Symptom.severityLabel($0) }) {
                                cycle(name)
                            }
                        }
                    }
                    HStack(spacing: 10) {
                        TextField("", text: $custom, prompt: Text("Something else…").foregroundStyle(Palette.tertiary))
                            .font(SenseFont.regular(16))
                            .padding(.horizontal, 16)
                            .frame(minHeight: 48)
                            .background(Capsule().fill(Color.white.opacity(0.06)))
                            .submitLabel(.done)
                            .onSubmit(addCustom)
                        Button("Add", action: addCustom)
                            .buttonStyle(.pill(.ink, fullWidth: false))
                            .disabled(custom.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                .padding(20)
            }
            .background(Palette.background)
            .safeAreaInset(edge: .bottom) {
                Button("Save") {
                    let now = Date()
                    onSave(picked.map { Symptom(name: $0.key, severity: $0.value, time: now) }.sorted { $0.name < $1.name },
                           SessionRecord.activityOptions.filter { activities.contains($0) })
                    dismiss()
                }
                .buttonStyle(.pill)
                .padding(.horizontal, 20)
                .padding(.bottom, 8)
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .onAppear {
            picked = Dictionary(initial.map { ($0.name, $0.severity) }, uniquingKeysWith: { a, _ in a })
            activities = Set(initialActivities)
        }
    }

    private var allNames: [String] {
        let extra = picked.keys.filter { !Symptom.catalog.contains($0) }.sorted()
        return Symptom.catalog + extra
    }

    private func cycle(_ name: String) {
        switch picked[name] {
        case nil: picked[name] = 1
        case 1: picked[name] = 2
        case 2: picked[name] = 3
        default: picked[name] = nil
        }
    }

    private func color(_ sev: Int) -> Color {
        sev >= 3 ? Palette.rose : (sev == 2 ? Palette.orange : Palette.amber)
    }

    private func addCustom() {
        let name = custom.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        picked[name] = picked[name] ?? 1
        custom = ""
    }
}
