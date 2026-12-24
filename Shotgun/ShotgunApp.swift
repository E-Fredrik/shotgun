import CoreTelephony
import Network
import SwiftUI

@main struct ShotgunApp: App {
    @State private var settings: Settings
    @State private var nav: NavModel
    @State private var spotify: Spotify
    @State private var player: Player
    @State private var car: CarSound

    init() {
        let settings = Settings()
        _settings = State(initialValue: settings)
        let nav = NavModel(settings: settings), car = CarSound(settings: settings)
        car.parked = { [weak nav] in
            guard let here = nav?.location?.coordinate else { return }
            settings.car = Place(name: "My car", detail: "", latitude: here.latitude, longitude: here.longitude)
        }
        _nav = State(initialValue: nav)
        _car = State(initialValue: car)
        let spotify = Spotify(settings: settings)
        _spotify = State(initialValue: spotify)
        _player = State(initialValue: Player(spotify: spotify))
    }

    var body: some Scene {
        WindowGroup {
            // Like CarPlay: dark glass and white text always, only the map is light by day because it is easier to read in the sun.
            // ponytail: fixed 6:00 to 18:00, right near the equator. Use real sunset times for places far from it.
            TimelineView(.everyMinute) { now in
                Dash().environment(\.isDay, (6..<18).contains(Calendar.current.component(.hour, from: now.date)))
            }
            .preferredColorScheme(.dark).environment(settings).environment(nav).environment(spotify).environment(player).environment(car)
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
    @Environment(Player.self) private var player
    /// The side where the camera is. The other side has no notch, so things can go up to the edge there.
    @State private var notchLeft = true
    @State private var page = Page.dash
    @State private var search: SearchGoal?
    @State private var following = true
    @State private var stripHeight: CGFloat = 0
    @State private var appPage = 0
    @State private var leaveAtOnce = false
    /// Where a finger has pulled the page, and where a new page slides in from.
    @GestureState private var pull: CGFloat = 0
    @State private var slide: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var calm

    var body: some View {
        GeometryReader { box in
            let wide = box.size.width > box.size.height
            let right = settings.driverOnRight, safe = box.safeAreaInsets, dock = Dock.size + 10
            let layout = wide ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 16))
            let lead = wide ? (notchLeft ? safe.leading : 12) : 10, trail = wide ? (notchLeft ? 12 : safe.trailing) : 10
            let top = wide ? 10 : safe.top + 6, low: CGFloat = wide ? 16 : 14
            // Room around the cards, measured from the edges of the screen, because the map goes under everything.
            let area = wide
                ? EdgeInsets(top: top, leading: lead + (right ? 0 : dock), bottom: low, trailing: trail + (right ? dock : 0))
                : EdgeInsets(top: top, leading: lead, bottom: low + Dock.size + 16, trailing: trail)
            let keyboard = safe.bottom > 100
            ZStack {
                // The map lives on next to the other pages so guidance never restarts. Off the screen, not just
                // see-through: an invisible map would still catch the touches meant for the page on top.
                DrivePage(wide: wide, full: page == .drive, area: area.lowered(by: nav.calls.since == nil ? 0 : stripHeight + 10), page: $page, following: $following, search: $search, swipe: AnyGesture(swipe.map { _ in }))
                    .ignoresSafeArea().offset(x: page.showsMap ? shift : 5000).accessibilityHidden(!page.showsMap)
                // The clock of iOS is white, the map by day is not.
                if !wide, page == .drive { LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: safe.top + 24).frame(maxHeight: .infinity, alignment: .top).ignoresSafeArea().allowsHitTesting(false) }
                layout {
                    if wide, !right { Dock(page: $page, wide: true) }
                    content(wide: wide)
                    if !wide || right { Dock(page: $page, wide: wide) }
                }
                .padding(.leading, lead - safe.leading).padding(.trailing, trail - safe.trailing)
                .padding(.top, top - safe.top).padding(.bottom, keyboard ? 6 : low - safe.bottom)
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
        .onChange(of: Wish.shared.goal, initial: true) { grant() }
        .onChange(of: nav.phase) { following = true; if leaveAtOnce, case .preview = nav.phase { leaveAtOnce = false; nav.go() } }
        .onChange(of: page) { following = true; if page == .dash { appPage = 0 } }
        .onChange(of: scene, initial: true) { UIApplication.shared.isIdleTimerDisabled = scene == .active }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in findNotch() }
        .onAppear { UIDevice.current.beginGeneratingDeviceOrientationNotifications(); findNotch() }
        .task(id: scene) { if scene == .active { await watchTraffic() } }
        .task(id: scene) { if scene == .active { await player.watch() } }
        .task(id: scene) { if scene == .active { await RealIcons.shared.load(RealIcons.apple + ["com.google.Maps"] + Launcher.installed.map(\.bundle)) } }
        .task(id: scene) {
            guard scene == .active else { return }
            while !Task.isCancelled {
                let wait = await spotify.refresh()
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    /// "Drive home": goes there at once, or asks for the address the first time.
    private func grant() {
        guard let goal = Wish.shared.goal else { return }
        Wish.shared.goal = nil
        page = .drive
        if let place = goal == .home ? settings.home : settings.work { leaveAtOnce = true; nav.choose(place) } else { search = SearchGoal(use: goal == .home ? .home : .work) }
    }

    private func findNotch() {
        Task {
            // The screen turns a moment after the phone.
            for _ in 0..<4 {
                if let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene { notchLeft = scene.effectiveGeometry.interfaceOrientation != .landscapeLeft }
                try? await Task.sleep(for: .milliseconds(300))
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
        case .music: CoverGround(url: player.track?.art, image: player.cover)
        case .calls: Color.black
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
        .overlay(alignment: .bottom) { if page == .dash || page == .apps { PageDots(count: HomeApp.pages(settings, nav) + 1, now: page == .dash ? 0 : appPage + 1).offset(y: 11) } }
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

/// Two dark folds of light, green and blue. Calm, so the cards and the road stand out.
struct Wallpaper: View {
    var body: some View {
        Canvas { g, size in
            let w = size.width, h = size.height, long = max(w, h)
            func disc(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ colors: [Color], from: UnitPoint, to: UnitPoint, edge: Color) {
                let box = CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), path = Path(ellipseIn: box)
                func spot(_ u: UnitPoint) -> CGPoint { .init(x: box.minX + u.x * box.width, y: box.minY + u.y * box.height) }
                g.fill(path, with: .linearGradient(Gradient(colors: colors), startPoint: spot(from), endPoint: spot(to)))
                g.stroke(path, with: .linearGradient(Gradient(colors: [edge, .clear]), startPoint: spot(from), endPoint: spot(to)), lineWidth: 1.5)
            }
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .linearGradient(Gradient(colors: [Color(red: 0.01, green: 0.03, blue: 0.05), Color(red: 0.02, green: 0.06, blue: 0.20)]), startPoint: .zero, endPoint: .init(x: w, y: h)))
            disc(w * 0.30, h * 0.02, long * 0.46, [Color(red: 0.16, green: 0.50, blue: 0.43), Color(red: 0.03, green: 0.18, blue: 0.19), .black.opacity(0.2)], from: .init(x: 0.95, y: 0.75), to: .init(x: 0.1, y: 0.2), edge: Color(red: 0.55, green: 0.95, blue: 0.80).opacity(0.7))
            disc(w * 0.92, h * 1.02, long * 0.52, [Color(red: 0.18, green: 0.42, blue: 0.98), Color(red: 0.06, green: 0.17, blue: 0.55), Color(red: 0.01, green: 0.03, blue: 0.16)], from: .init(x: 0.2, y: 0.12), to: .init(x: 0.8, y: 0.85), edge: Color(red: 0.62, green: 0.80, blue: 1).opacity(0.8))
        }
        .background(.black)
    }
}

extension EnvironmentValues { @Entry var isDay = true }

extension Color {
    /// Buttons on glass.
    static let lift = Color.white.opacity(0.16)
}

/// The capsule on the driver's side: time, network and battery on top, the apps, and at the end the button that
/// shows the dashboard, or all apps when the dashboard is already there, like CarPlay's.
struct Dock: View {
    static let size: CGFloat = 68
    @Binding var page: Page
    let wide: Bool
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav

    var body: some View {
        let layout = wide ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 0))
        layout {
            // In portrait the status bar already shows these.
            if wide {
                VStack(spacing: 4) {
                    TimelineView(.everyMinute) { now in
                        Text(now.date, format: .dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
                            .font(.system(size: 20, weight: .semibold)).monospacedDigit().fixedSize()
                    }
                    NetworkLabel()
                    BatteryLabel()
                }
            }
            // Scrolls when the driver added more than fits.
            if wide { ScrollView(showsIndicators: false) { VStack(spacing: 8) { apps }.padding(.vertical, 2) }.scrollBounceBehavior(.basedOnSize) }
            else if extras.isEmpty { apps }
            else { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 0) { apps } }.scrollBounceBehavior(.basedOnSize, axes: .horizontal) }
            item(page == .dash ? .apps : .dash) {
                Group { if page == .dash { dots } else { board } }.foregroundStyle(.black.opacity(0.8))
                    .frame(width: 44, height: 44).background(.white.opacity(0.78), in: .circle)
            }
            // Next to a scrolling list it takes only its own room.
            .fixedSize(horizontal: !wide && !extras.isEmpty, vertical: false)
        }
        .padding(.vertical, wide ? 14 : 0).padding(.horizontal, wide ? 0 : 6)
        .frame(width: wide ? Self.size : nil, height: wide ? nil : Self.size)
        .frame(maxHeight: wide ? .infinity : nil)
        .clipShape(.rect(cornerRadius: 30))
        .glass(30, strong: page == .drive)
    }

    private var extras: [HomeApp] {
        if settings.sidebar.isEmpty { return [] }
        let all = HomeApp.all(settings, nav)
        return settings.sidebar.compactMap { name in all.first { $0.name == name } }
    }
    @ViewBuilder private var apps: some View {
        item(.drive) { AppIcon(symbol: "location.fill", color: .blue, size: 46, bundle: "com.apple.Maps") }
        item(.music) { AppIcon(symbol: "music.note", color: .init(red: 0.98, green: 0.24, blue: 0.33), size: 46, bundle: "com.apple.Music") }
        item(.calls) { AppIcon(symbol: "phone.fill", color: .green, size: 46, bundle: "com.apple.mobilephone") }
        ForEach(extras) { app in
            HomeAppButton(app: app) { AppIcon(symbol: app.symbol, color: app.color, size: 46, bundle: app.bundle).frame(minWidth: wide ? Self.size : 72, minHeight: 50).contentShape(.rect) }
        }
    }

    private var dots: some View {
        Grid(horizontalSpacing: 3, verticalSpacing: 3) {
            ForEach(0..<3, id: \.self) { _ in GridRow { ForEach(0..<3, id: \.self) { _ in RoundedRectangle(cornerRadius: 1.5).frame(width: 5.5, height: 5.5) } } }
        }
    }
    private var board: some View {
        HStack(spacing: 2.5) {
            VStack(spacing: 2.5) { RoundedRectangle(cornerRadius: 2.5); RoundedRectangle(cornerRadius: 2.5) }.frame(width: 9)
            RoundedRectangle(cornerRadius: 2.5).frame(width: 13)
        }
        .frame(height: 18)
    }

    private func item(_ target: Page, @ViewBuilder icon: () -> some View) -> some View {
        Button { page = target } label: {
            icon()
                .frame(minWidth: wide ? Self.size : 72, maxWidth: wide ? nil : .infinity, minHeight: 50).contentShape(.rect)
        }
        .buttonStyle(Press()).accessibilityLabel(target.rawValue).accessibilityAddTraits(page == target ? .isSelected : [])
    }
}

/// The real icon of an app when it is known, else a symbol on a colour.
struct AppIcon: View {
    let symbol: String
    let color: Color
    var size: CGFloat = 66
    var bundle: String? = nil
    var body: some View {
        if let bundle, let real = RealIcons.shared.images[bundle] {
            Image(uiImage: real).resizable().interpolation(.high).frame(width: size, height: size).clipShape(.rect(cornerRadius: size * 0.22))
        } else {
            Image(systemName: symbol).font(.system(size: size * 0.5, weight: .medium)).foregroundStyle(.white)
                .frame(width: size, height: size).background(color.gradient, in: .rect(cornerRadius: size * 0.2237))
        }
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

extension View {
    /// A button or text field on glass.
    func field(_ radius: CGFloat = 18) -> some View { background(Color.lift, in: .rect(cornerRadius: radius)) }
    /// Apple's Liquid Glass, tinted dark so that white text stays readable over a bright map.
    func glass(_ radius: CGFloat, strong: Bool = false) -> some View {
        glassEffect(.regular.tint(Color(red: 0.05, green: 0.07, blue: 0.13).opacity(strong ? 0.72 : 0.5)), in: .rect(cornerRadius: radius))
    }
    func card() -> some View { glass(22) }
    /// A card on the dashboard, or a darker one that floats on the big map.
    func panel(floating: Bool) -> some View { glass(floating ? 26 : 22, strong: floating) }
}

/// "5G", "4G", "Wi-Fi" or "Offline". iOS does not tell apps how many bars there are.
struct NetworkLabel: View {
    @State private var name = ""
    var body: some View {
        Text(name).font(.system(size: 14, weight: .semibold)).fixedSize()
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
        // The battery of the iOS status bar: the number inside, the filling behind it.
        HStack(spacing: 1.5) {
            ZStack(alignment: .leading) {
                Rectangle().fill(.white.opacity(0.38))
                Rectangle().fill(color).frame(width: 32 * CGFloat(max(0, level)))
                HStack(spacing: 0) {
                    Text(level < 0 ? "--" : "\(Int((level * 100).rounded()))").font(.system(size: 13, weight: .bold)).monospacedDigit()
                    if charging { Image(systemName: "bolt.fill").font(.system(size: 8, weight: .bold)) }
                }
                .foregroundStyle(level > 0.5 && !charging ? .black : .white).frame(width: 32)
            }
            .frame(width: 32, height: 17).clipShape(.rect(cornerRadius: 5.5))
            Capsule().fill(.white.opacity(0.5)).frame(width: 2, height: 6)
        }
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
        return level >= 0 && level <= 0.2 ? .red : .white
    }
    private func read() { level = UIDevice.current.batteryLevel; state = UIDevice.current.batteryState }
}
