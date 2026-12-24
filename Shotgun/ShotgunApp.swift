import SwiftUI

@main struct ShotgunApp: App {
    @State private var settings: Settings
    @State private var nav: NavModel
    @State private var spotify: Spotify

    init() {
        let settings = Settings()
        _settings = State(initialValue: settings)
        _nav = State(initialValue: NavModel(settings: settings))
        _spotify = State(initialValue: Spotify(settings: settings))
    }

    var body: some Scene {
        WindowGroup {
            Dash().environment(settings).environment(nav).environment(spotify)
        }
    }
}

enum Page: String, CaseIterable {
    case drive = "Drive", music = "Music", calls = "Calls", apps = "Apps"
    var symbol: String {
        switch self {
        case .drive: "location.north.fill"
        case .music: "music.note"
        case .calls: "phone.fill"
        case .apps: "square.grid.2x2.fill"
        }
    }
}

struct Dash: View {
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @Environment(Spotify.self) private var spotify
    @Environment(\.scenePhase) private var scene
    @State private var page = Page.drive
    @State private var searching = false

    var body: some View {
        GeometryReader { box in
            let wide = box.size.width > box.size.height
            let layout = wide ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
            layout {
                if wide, !settings.driverOnRight { Dock(page: $page, wide: true) }
                VStack(spacing: 8) {
                    if let since = nav.calls.since { CallStrip(since: since) }
                    if page != .drive, let guidance = nav.guidance {
                        Button { page = .drive } label: {
                            TimelineView(.periodic(from: .now, by: 2)) { TurnStrip(guidance: guidance, trouble: nav.trouble(at: $0.date)) }
                        }
                        .buttonStyle(Press())
                    }
                    ZStack {
                        // The map stays alive behind the other pages so guidance never restarts.
                        DrivePage(wide: wide, searching: $searching, openMusic: { page = .music })
                            .opacity(page == .drive ? 1 : 0)
                            .allowsHitTesting(page == .drive)
                            .accessibilityHidden(page != .drive)
                        switch page {
                        case .drive: EmptyView()
                        case .music: MusicPage(wide: wide)
                        case .calls: CallsPage()
                        case .apps: AppsPage()
                        }
                    }
                }
                if !wide || settings.driverOnRight { Dock(page: $page, wide: wide) }
            }
            .padding(wide ? .vertical : .horizontal, 8)
        }
        .background(Color.ground.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .persistentSystemOverlays(.hidden)
        .fullScreenCover(isPresented: $searching) {
            SearchPage(title: "Where to?") { nav.choose($0) }
        }
        .onChange(of: scene, initial: true) { UIApplication.shared.isIdleTimerDisabled = scene == .active }
        .task(id: scene) {
            guard scene == .active else { return }
            while !Task.isCancelled {
                let wait = await spotify.refresh()
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }
}

struct Dock: View {
    @Binding var page: Page
    let wide: Bool

    var body: some View {
        let layout = wide ? AnyLayout(VStackLayout(spacing: 0)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            // In portrait the status bar already shows the time.
            if wide {
                TimelineView(.everyMinute) { now in
                    Text(now.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                        .font(.system(size: 20, weight: .semibold)).monospacedDigit().fixedSize()
                }
                .frame(minWidth: 68, minHeight: 36)
            }
            ForEach(Page.allCases, id: \.self) { item in
                Button { page = item } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(page == item ? Color.ground : .white)
                        .frame(width: 60, height: 60)
                        .background(page == item ? Color.white : .clear, in: .rect(cornerRadius: 16))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(Press())
                .accessibilityLabel(item.rawValue)
                .accessibilityAddTraits(page == item ? .isSelected : [])
            }
        }
        .frame(width: wide ? 68 : nil, height: wide ? nil : 68)
    }
}

extension Color {
    static let ground = Color(red: 0.055, green: 0.06, blue: 0.075)
    static let panel = Color(red: 0.13, green: 0.14, blue: 0.165)
    /// Only for where you are going: route, turns, Go. No road or traffic colour looks like it.
    static let trip = Color.accentColor
    static let stale = Color(red: 0.34, green: 0.36, blue: 0.40)
}

/// Big touch targets that answer at once.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.55 : 1)
            .scaleEffect(configuration.isPressed ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

struct Panel<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content.frame(maxWidth: .infinity, maxHeight: .infinity).background(Color.panel, in: .rect(cornerRadius: 20))
    }
}
