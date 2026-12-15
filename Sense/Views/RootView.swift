import SwiftUI
import SenseKit

struct RootView: View {
    @EnvironmentObject private var store: DataStore
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        ZStack {
            ScreenBackground()
            if store.settings.onboarded {
                MainTabs()
                    .transition(.opacity)
            } else {
                OnboardingView()
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.35), value: store.settings.onboarded)
        .sheet(isPresented: $router.settingsRequested) {
            SettingsView()
                .presentationBackground(Palette.background)
        }
        .fullScreenCover(isPresented: $router.breatheRequested) {
            BreatheView()
        }
    }
}

struct MainTabs: View {
    @EnvironmentObject private var router: AppRouter

    var body: some View {
        TabView(selection: $router.tab) {
            MonitorView().tag(AppRouter.Tab.monitor).toolbar(.hidden, for: .tabBar)
            SessionsView().tag(AppRouter.Tab.sessions).toolbar(.hidden, for: .tabBar)
            SummaryView().tag(AppRouter.Tab.summary).toolbar(.hidden, for: .tabBar)
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { TabBar(selection: $router.tab) }
    }
}

/// A floating glass bar: three large targets, the selected one lit.
struct TabBar: View {
    /// Space to leave under scrolling content so its last controls can scroll clear of the bar.
    static let clearance: CGFloat = 120

    @Binding var selection: AppRouter.Tab
    @EnvironmentObject private var recorder: SessionRecorder

    private struct Item: Identifiable {
        var tab: AppRouter.Tab
        var icon: String
        var title: String
        var id: AppRouter.Tab { tab }
    }

    private let items: [Item] = [
        Item(tab: .monitor, icon: "waveform.path.ecg", title: "Monitor"),
        Item(tab: .sessions, icon: "list.bullet", title: "Sessions"),
        Item(tab: .summary, icon: "chart.bar", title: "Summary"),
    ]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(items) { item in
                let tab = item.tab, icon = item.icon, title = item.title
                let on = selection == tab
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: 4) {
                        ZStack(alignment: .topTrailing) {
                            Image(systemName: icon).font(.system(size: 19, weight: on ? .semibold : .regular))
                            if tab == .monitor, recorder.isRunning {
                                Circle().fill(Palette.green).frame(width: 7, height: 7).offset(x: 6, y: -2)
                            }
                        }
                        Text(title).font(SenseFont.medium(11, relativeTo: .caption2))
                    }
                    .foregroundStyle(on ? Palette.foreground : Palette.secondary)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .background {
                        if on { Capsule().fill(Color.white.opacity(0.08)) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(6)
        .background {
            Capsule()
                .fill(LinearGradient(colors: [Color(hex: 0x1E2125), Color(hex: 0x0E1013)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .shadow(color: .black.opacity(0.55), radius: 18, y: 8)
        }
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.1), lineWidth: 1))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(
            LinearGradient(colors: [Palette.background.opacity(0), Palette.background], startPoint: .top, endPoint: .center)
                .ignoresSafeArea()
        )
        .sensoryFeedback(.selection, trigger: selection)
    }
}
