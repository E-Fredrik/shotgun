import CoreTelephony
import Network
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
            // Light by day because it is easier to read in the sun, dark by night, like the car screen.
            // ponytail: fixed 6:00 to 18:00, right near the equator. Use real sunset times for places far from it.
            TimelineView(.everyMinute) { now in
                Dash().preferredColorScheme((6..<18).contains(Calendar.current.component(.hour, from: now.date)) ? .light : .dark)
            }
            .environment(settings).environment(nav).environment(spotify)
        }
    }
}

enum Page: String {
    /// dash shows the turn, the player and the map together. Every other page fills the screen.
    case dash = "Dashboard", drive = "Maps", music = "Music", calls = "Phone", apps = "All apps"
    var showsMap: Bool { self == .dash || self == .drive }
}

struct Dash: View {
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @Environment(Spotify.self) private var spotify
    @Environment(\.scenePhase) private var scene
    @Environment(\.colorScheme) private var scheme
    @State private var page = Page.dash
    @State private var search: SearchGoal?
    @State private var following = true
    @State private var stripHeight: CGFloat = 0
    @State private var appPage = 0
    /// Where a finger has pulled the page, and where a new page slides in from.
    @GestureState private var pull: CGFloat = 0
    @State private var slide: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        GeometryReader { box in
            let wide = box.size.width > box.size.height
            let right = settings.driverOnRight, safe = box.safeAreaInsets, dock = Dock.size + 10
            let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            // Room around the cards, measured from the edges of the screen, because the map goes under everything.
            let area = wide
                ? EdgeInsets(top: safe.top + 8, leading: safe.leading + (right ? 4 : dock), bottom: safe.bottom + 8, trailing: safe.trailing + (right ? dock : 4))
                : EdgeInsets(top: safe.top + 8, leading: 10, bottom: safe.bottom + dock, trailing: 10)
            ZStack {
                // The map lives on next to the other pages so guidance never restarts. Off the screen, not just
                // see-through: an invisible map would still catch the touches meant for the page on top.
                DrivePage(wide: wide, full: page == .drive, area: area.lowered(by: nav.calls.since == nil ? 0 : stripHeight + 10), page: $page, following: $following, search: $search)
                    .ignoresSafeArea().offset(x: page.showsMap ? shift : 5000).accessibilityHidden(!page.showsMap)
                    .highPriorityGesture(swipe, including: page == .dash ? .all : .subviews)
                layout {
                    if wide, !right { Dock(page: $page, wide: true, overMap: page == .drive) }
                    content(wide: wide).padding(.horizontal, wide ? 4 : 10).padding(.vertical, 8).padding(right ? .trailing : .leading, wide ? 6 : 0)
                    if !wide || right { Dock(page: $page, wide: wide, overMap: page == .drive) }
                }
                // White on the dimmed cover, day and night.
                .environment(\.colorScheme, page == .music ? .dark : scheme)
            }
        }
        .background { ground.ignoresSafeArea() }
        .tint(.blue)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .persistentSystemOverlays(.hidden)
        .fullScreenCover(item: $search) { goal in
            SearchPage(title: goal.title, kind: goal.kind) { place in
                switch goal.use {
                case .go: page = .drive; nav.choose(place)
                case .stop: page = .drive; nav.add(stop: place)
                case .home: settings.home = place
                case .work: settings.work = place
                }
            }
            .presentationBackground(.regularMaterial)
        }
        .onChange(of: nav.phase) { following = true }
        .onChange(of: page) { following = true; if page == .dash { appPage = 0 } }
        .onChange(of: scene, initial: true) { UIApplication.shared.isIdleTimerDisabled = scene == .active }
        .task(id: scene) { if scene == .active { await watchTraffic() } }
        .task(id: scene) {
            guard scene == .active else { return }
            while !Task.isCancelled {
                let wait = await spotify.refresh()
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    private var shift: CGFloat { calm ? 0 : pull + slide }

    /// The dashboard and the app pages lie side by side. From the dashboard both directions lead to the apps.
    private var swipe: some Gesture {
        DragGesture(minimumDistance: 18)
            .updating($pull) { move, pull, _ in if abs(move.translation.width) > abs(move.translation.height) { pull = move.translation.width } }
            .onEnded { move in
                let x = move.translation.width
                guard abs(x) > 50, abs(x) > abs(move.translation.height) else { return }
                turnPage(x < 0 ? 1 : -1)
            }
    }

    private func turnPage(_ step: Int) {
        if page == .dash { appPage = 0; page = .apps }
        else if appPage + step < 0 { page = .dash }
        else if appPage + step < HomeApp.pages(settings, nav) { appPage += step }
        else { return }
        // Only the shift is animated. Animating the page change too would resize the map frame by frame.
        slide = CGFloat(step) * 260
        Task { withAnimation(.spring(duration: 0.35, bounce: 0)) { slide = 0 } }
    }

    /// Jams change slowly. Every two minutes stays far under TomTom's free monthly number.
    private func watchTraffic() async {
        while !Task.isCancelled {
            await nav.traffic.refresh(around: nav.location?.coordinate)
            try? await Task.sleep(for: .seconds(nav.location == nil ? 3 : 120))
        }
    }

    /// Every app has its own ground: the cover for music, a plain one for the phone, the wallpaper for the rest.
    @ViewBuilder private var ground: some View {
        switch page {
        case .music: CoverGround(url: spotify.track?.art)
        case .calls: Color(.systemGroupedBackground)
        default: Wallpaper()
        }
    }

    private func content(wide: Bool) -> some View {
        VStack(spacing: 10) {
            if let since = nav.calls.since { CallStrip(since: since).onGeometryChange(for: CGFloat.self, of: \.size.height) { stripHeight = $0 } }
            if !page.showsMap, let guidance = nav.guidance {
                Button { page = .drive } label: {
                    TimelineView(.periodic(from: .now, by: 2)) { TurnStrip(guidance: guidance, trouble: nav.trouble(at: $0.date)) }
                }
                .buttonStyle(Press())
            }
            Group {
                switch page {
                case .dash, .drive: Color.clear.allowsHitTesting(false)
                case .music: MusicPage(wide: wide)
                case .calls: CallsPage()
                case .apps: AppsPage(page: appPage).offset(x: shift).highPriorityGesture(swipe)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .bottom) { if page == .dash || page == .apps { PageDots(count: HomeApp.pages(settings, nav) + 1, now: page == .dash ? 0 : appPage + 1).offset(y: 9) } }
    }
}

struct PageDots: View {
    let count: Int, now: Int
    var body: some View {
        HStack(spacing: 7) { ForEach(0..<count, id: \.self) { Circle().fill(Color.primary.opacity($0 == now ? 0.85 : 0.28)).frame(width: 6, height: 6) } }
            .allowsHitTesting(false).accessibilityHidden(true)
    }
}

extension EdgeInsets {
    func lowered(by y: CGFloat) -> EdgeInsets { .init(top: top + y, leading: leading, bottom: bottom, trailing: trailing) }
}

/// Warm at the top, cool at the bottom, like the wallpaper of a car screen. Dimmed at night.
struct Wallpaper: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        MeshGradient(width: 3, height: 3, points: [[0, 0], [0.45, 0], [1, 0], [0, 0.45], [0.5, 0.5], [1, 0.4], [0, 1], [0.5, 1], [1, 1]], colors: [
            Color(red: 0.27, green: 0.06, blue: 0.26), Color(red: 0.86, green: 0.14, blue: 0.10), Color(red: 0.98, green: 0.24, blue: 0.10),
            Color(red: 1.00, green: 0.55, blue: 0.25), Color(red: 1.00, green: 0.58, blue: 0.30), Color(red: 0.99, green: 0.52, blue: 0.42),
            Color(red: 0.70, green: 0.55, blue: 1.00), Color(red: 0.93, green: 0.62, blue: 1.00), Color(red: 0.42, green: 0.90, blue: 1.00),
        ])
        .overlay { if scheme == .dark { Color(red: 0.03, green: 0.02, blue: 0.08).opacity(0.62) } }
    }
}

extension Color {
    /// The see-through cards on the wallpaper.
    static let card = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.08, alpha: 0.5) : UIColor(white: 1, alpha: 0.5) })
    /// Buttons on those cards.
    static let lift = Color(UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 1, alpha: 0.16) : UIColor(white: 1, alpha: 0.5) })
}

/// The strip on the driver's side: time, battery and network on top, the apps, and at the end the button that
/// shows the dashboard, or all apps when the dashboard is already there, like CarPlay's.
struct Dock: View {
    static let size: CGFloat = 70
    @Binding var page: Page
    let wide: Bool
    let overMap: Bool
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav

    var body: some View {
        let layout = wide ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            // In portrait the status bar already shows these.
            if wide {
                VStack(spacing: 3) {
                    TimelineView(.everyMinute) { now in
                        Text(now.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                            .font(.system(size: 19, weight: .semibold)).monospacedDigit().fixedSize()
                    }
                    NetworkLabel()
                    BatteryLabel()
                }
                .padding(.top, 12).padding(.bottom, 4)
            }
            // Scrolls when the driver added more than fits.
            if wide { ScrollView(showsIndicators: false) { VStack(spacing: 8) { apps }.padding(.vertical, 3) }.scrollBounceBehavior(.basedOnSize) }
            else if extras.isEmpty { apps }
            else { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 0) { apps } }.scrollBounceBehavior(.basedOnSize, axes: .horizontal) }
            item(page == .dash ? .apps : .dash) {
                Group { if page == .dash { dots } else { board } }.frame(width: 46, height: 46)
            }
            // Next to a scrolling list it takes only its own room.
            .fixedSize(horizontal: !wide && !extras.isEmpty, vertical: false)
        }
        .padding(wide ? .bottom : .horizontal, wide ? 4 : 14).padding(.vertical, wide ? 0 : 6)
        .frame(width: wide ? Self.size : nil, height: wide ? nil : Self.size)
        .frame(maxHeight: wide ? .infinity : nil)
        // Over the map it has to hide the street names behind the clock.
        .background(overMap ? AnyShapeStyle(.regularMaterial) : AnyShapeStyle(Color.card.opacity(0.7)), ignoresSafeAreaEdges: .all)
    }

    private var extras: [HomeApp] {
        if settings.sidebar.isEmpty { return [] }
        let all = HomeApp.all(settings, nav)
        return settings.sidebar.compactMap { name in all.first { $0.name == name } }
    }
    @ViewBuilder private var apps: some View {
        item(.drive) { MapsIcon() }
        item(.music) { AppIcon(symbol: "music.note", color: .pink, size: 46) }
        item(.calls) { AppIcon(symbol: "phone.fill", color: .green, size: 46) }
        ForEach(extras) { app in
            HomeAppButton(app: app) { AppIcon(symbol: app.symbol, color: app.color, size: 46).frame(minWidth: wide ? 56 : 72, minHeight: 52).contentShape(.rect) }
        }
    }

    private var dots: some View {
        Grid(horizontalSpacing: 2.5, verticalSpacing: 2.5) {
            ForEach(0..<2, id: \.self) { _ in GridRow { ForEach(0..<4, id: \.self) { _ in RoundedRectangle(cornerRadius: 1.5).frame(width: 9, height: 9) } } }
        }
    }
    private var board: some View {
        HStack(spacing: 2.5) {
            // An explicit colour: on a material, a bare shape turns grey.
            VStack(spacing: 2.5) { RoundedRectangle(cornerRadius: 3).fill(Color(.label)); RoundedRectangle(cornerRadius: 3).fill(Color(.label)) }.frame(width: 16)
            RoundedRectangle(cornerRadius: 3).fill(Color(.label)).frame(width: 19)
        }
        .frame(height: 23)
    }

    private func item(_ target: Page, @ViewBuilder icon: () -> some View) -> some View {
        Button { page = target } label: {
            icon()
                .overlay { if page == target { RoundedRectangle(cornerRadius: 13).stroke(.primary.opacity(0.8), lineWidth: 2.5).padding(-2.5) } }
                .frame(minWidth: wide ? 56 : 72, maxWidth: wide ? nil : .infinity, minHeight: 52).contentShape(.rect)
        }
        .buttonStyle(Press()).foregroundStyle(Color.primary).accessibilityLabel(target.rawValue).accessibilityAddTraits(page == target ? .isSelected : [])
    }
}

/// A small map with the car on it.
struct MapsIcon: View {
    var body: some View {
        Canvas { g, size in
            let k = size.width / 48
            func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint { .init(x: x * k, y: y * k) }
            func line(_ a: CGPoint, _ b: CGPoint, _ c: Color, _ w: CGFloat) { g.stroke(Path { $0.move(to: a); $0.addLine(to: b) }, with: .color(c), lineWidth: w * k) }
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.96, green: 0.95, blue: 0.91)))
            g.fill(Path { $0.addLines([p(0, 0), p(20, 0), p(0, 21)]) }, with: .color(Color(red: 0.55, green: 0.86, blue: 0.48)))
            g.fill(Path { $0.addLines([p(48, 17), p(48, 48), p(30, 30)]) }, with: .color(Color(red: 0.50, green: 0.82, blue: 0.96)))
            line(p(22, -1), p(49, 27), .white, 7); line(p(22, -1), p(49, 27), Color(red: 1, green: 0.83, blue: 0.30), 4.5)
            line(p(20, 0), p(20, 48), .white, 12); line(p(20, 0), p(20, 48), .blue, 8)
            g.fill(Path(ellipseIn: CGRect(x: 9 * k, y: 18 * k, width: 22 * k, height: 22 * k)), with: .color(.white))
            g.fill(Path(ellipseIn: CGRect(x: 11 * k, y: 20 * k, width: 18 * k, height: 18 * k)), with: .color(.blue))
            g.fill(Path { $0.addLines([p(20, 22.5), p(25, 34.5), p(20, 32), p(15, 34.5)]) }, with: .color(.white))
        }
        .frame(width: 46, height: 46).clipShape(.rect(cornerRadius: 11))
    }
}

/// A rounded app icon like the ones on the home screen.
struct AppIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 66
    var body: some View {
        Image(systemName: symbol).font(.system(size: size * 0.5, weight: .semibold)).foregroundStyle(.white)
            .frame(width: size, height: size).background(color.gradient, in: .rect(cornerRadius: size * 0.235))
    }
}

/// Big touch targets that answer at once.
struct Press: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(duration: configuration.isPressed ? 0.1 : 0.3, bounce: 0), value: configuration.isPressed)
    }
}

extension EnvironmentValues { @Entry var onBigMap = false }

/// The ground of a button on a card. White on the wallpaper, grey on the light cards over the big map.
private struct Field: ViewModifier {
    let radius: CGFloat
    @Environment(\.onBigMap) private var onBigMap
    func body(content: Content) -> some View { content.background(onBigMap ? Color(.systemGray).opacity(0.2) : .lift, in: .rect(cornerRadius: radius)) }
}

extension View {
    func field(_ radius: CGFloat = 18) -> some View { modifier(Field(radius: radius)) }
    func card() -> some View { background(Color.card, in: .rect(cornerRadius: 16)) }
    /// A card on the dashboard, or a solid one that floats on the big map.
    @ViewBuilder func panel(floating: Bool) -> some View {
        if floating { environment(\.onBigMap, true).background { RoundedRectangle(cornerRadius: 22).fill(.thickMaterial).shadow(color: .black.opacity(0.25), radius: 8, y: 2) } } else { card() }
    }
}

/// "5G", "4G", "Wi-Fi" or "Offline". iOS does not tell apps how many bars there are.
struct NetworkLabel: View {
    @State private var name = ""
    var body: some View {
        Text(name).font(.system(size: 13, weight: .semibold)).fixedSize()
            .task {
                for await path in NWPathMonitor() { name = Self.name(for: path) }
            }
    }
    private static func name(for path: NWPath) -> String {
        guard path.status == .satisfied else { return "Offline" }
        guard path.usesInterfaceType(.cellular) else { return "Wi-Fi" }
        switch CTTelephonyNetworkInfo().serviceCurrentRadioAccessTechnology?.values.first {
        case CTRadioAccessTechnologyNR, CTRadioAccessTechnologyNRNSA: return "5G"
        case CTRadioAccessTechnologyLTE: return "4G"
        case nil: return "Mobile"
        default: return "3G"
        }
    }
}

/// The battery of the phone, for landscape, where iOS hides the status bar.
struct BatteryLabel: View {
    @State private var level = UIDevice.current.batteryLevel
    @State private var state = UIDevice.current.batteryState

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: symbol)
            Text(level < 0 ? "--%" : "\(Int((level * 100).rounded()))%").monospacedDigit()
        }
        .font(.system(size: 12, weight: .semibold)).foregroundStyle(color).fixedSize()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(Int((max(0, level) * 100).rounded())) percent\(charging ? ", charging" : "")")
        .accessibilityIdentifier("battery")
        .onAppear { UIDevice.current.isBatteryMonitoringEnabled = true; read() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryLevelDidChangeNotification)) { _ in read() }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in read() }
    }

    private var charging: Bool { state == .charging || state == .full }
    private var color: Color {
        if charging { return .green }
        return level >= 0 && level <= 0.2 ? .red : .primary
    }
    private var symbol: String {
        if charging { return "battery.100percent.bolt" }
        switch level {
        case ..<0.13: return "battery.0percent"
        case ..<0.38: return "battery.25percent"
        case ..<0.63: return "battery.50percent"
        case ..<0.88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
    private func read() { level = UIDevice.current.batteryLevel; state = UIDevice.current.batteryState }
}
