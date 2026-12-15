import SwiftUI
import SenseKit

struct SessionsView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var router: AppRouter
    @State private var filter: Filter = .all
    @State private var share: ShareItem?
    @State private var pendingDelete: SessionRecord?

    enum Filter: String, CaseIterable, Identifiable {
        case all = "All", alerts = "With alerts", symptoms = "With symptoms", standing = "Standing checks"
        var id: String { rawValue }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 10, pinnedViews: []) {
                    ScreenHeader {
                        IconButton(systemName: "gearshape", label: "Settings") { router.settingsRequested = true }
                    } trailing: {
                        IconButton(systemName: "square.and.arrow.up", label: "Export all sessions") { exportAll() }
                            .disabled(store.sessions.isEmpty)
                    }
                    .padding(.horizontal, -20)

                    filters
                    if filtered.isEmpty {
                        empty
                    }
                    ForEach(groups) { group in
                        SectionTitle(title: dayTitle(group.day), meta: "\(group.sessions.count)")
                            .padding(.top, 10)
                        ForEach(group.sessions) { s in
                            NavigationLink(value: s.id) { SessionRow(session: s, thresholds: store.settings.thresholds) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(role: .destructive) { pendingDelete = s } label: { Label("Delete session", systemImage: "trash") }
                                }
                        }
                    }
                }
                .padding(.horizontal, 20)
                .padding(.bottom, TabBar.clearance)
            }
            .scrollIndicators(.hidden)
            .background(ScreenBackground())
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: UUID.self) { SessionDetailView(sessionID: $0) }
        }
        .sheet(item: $share) { ShareSheet(items: $0.items) }
        .confirmationDialog("Delete this session?", isPresented: Binding(get: { pendingDelete != nil }, set: { if !$0 { pendingDelete = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                if let s = pendingDelete { store.delete(s.id) }
                pendingDelete = nil
            }
        } message: {
            Text("Its heart-rate readings, symptoms and notes will be removed.")
        }
    }

    private var filters: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Filter.allCases) { f in
                    ChoiceChip(title: f.rawValue, selected: filter == f, tint: Palette.foreground) { filter = f }
                }
            }
            .padding(.horizontal, 2)
        }
    }

    private var filtered: [SessionRecord] {
        let t = store.settings.thresholds
        switch filter {
        case .all: return store.sessions
        case .alerts: return store.sessions.filter { !$0.events(t).isEmpty }
        case .symptoms: return store.sessions.filter { !$0.symptoms.isEmpty }
        case .standing: return store.sessions.filter { $0.standUpAt != nil }
        }
    }

    private struct DayGroup: Identifiable {
        var day: Date
        var sessions: [SessionRecord]
        var id: Date { day }
    }

    private var groups: [DayGroup] {
        let cal = Calendar.current
        let dict = Dictionary(grouping: filtered) { cal.startOfDay(for: $0.start) }
        return dict.keys.sorted(by: >).map { DayGroup(day: $0, sessions: dict[$0] ?? []) }
    }

    private func dayTitle(_ d: Date) -> String {
        let cal = Calendar.current
        if cal.isDateInToday(d) { return "Today" }
        if cal.isDateInYesterday(d) { return "Yesterday" }
        return d.formatted(.dateTime.weekday(.wide).month(.wide).day())
    }

    private var empty: some View {
        VStack(spacing: 10) {
            Image(systemName: "list.bullet.rectangle").font(.system(size: 30)).foregroundStyle(Palette.secondary)
            Text(filter == .all ? "No sessions yet" : "Nothing matches this filter")
                .font(SenseFont.regular(17)).foregroundStyle(Palette.foreground)
            Text(filter == .all ? "Start a session from Monitor or your Apple Watch." : "Try another filter.")
                .font(SenseFont.regular(15)).foregroundStyle(Palette.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 220)
        .glass(Palette.blue, radius: 24, intensity: 0.08)
    }

    private func exportAll() {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("Sense sessions.csv")
        try? CSVExporter.sessions(store.sessions, thresholds: store.settings.thresholds).write(to: url, atomically: true, encoding: .utf8)
        share = ShareItem(items: [url])
    }
}
