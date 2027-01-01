import CoreTelephony
import Network
import SwiftUI
import notify

@main struct ShotgunApp: App {
    @State private var settings: Settings
    @State private var nav: NavModel
    @State private var spotify: Spotify
    @State private var player: Player
    @State private var library: Library
    @State private var car: CarSound
    @State private var google: GoogleDrive
    @State private var news: RoadNews
    @State private var forecast: Forecast
    @State private var agenda: Agenda
    @State private var tips: Tips
    @State private var cam: Dashcam
    @State private var jolts: Jolts
    @State private var friends: Friends
    @State private var radar: Radar
    @State private var live: LiveFriends

    init() {
        let settings = Settings()
        _settings = State(initialValue: settings)
        let nav = NavModel(settings: settings), car = CarSound(settings: settings)
        nav.inCar = { [weak car] in car?.moving(at: $0) ?? false }
        car.parked = { [weak nav] in
            guard let here = nav?.location?.coordinate else { return }
            settings.car = Place(name: "My car", detail: "", latitude: here.latitude, longitude: here.longitude)
        }
        _nav = State(initialValue: nav)
        _car = State(initialValue: car)
        _news = State(initialValue: RoadNews(settings: settings, nav: nav))
        _forecast = State(initialValue: Forecast(nav: nav))
        let tips = Tips(settings: settings, nav: nav)
        _tips = State(initialValue: tips)
        _radar = State(initialValue: Radar(settings: settings, nav: nav, tips: tips))
        let friends = Friends(settings: settings)
        _friends = State(initialValue: friends)
        _live = State(initialValue: LiveFriends(settings: settings, nav: nav, friends: friends))
        let cam = Dashcam(settings: settings, nav: nav)
        _cam = State(initialValue: cam)
        _jolts = State(initialValue: Jolts(settings: settings, nav: nav, cam: cam))
        _agenda = State(initialValue: Agenda(settings: settings, nav: nav))
        _google = State(initialValue: GoogleDrive(settings: settings, nav: nav))
        let spotify = Spotify(settings: settings)
        _spotify = State(initialValue: spotify)
        _player = State(initialValue: Player(spotify: spotify))
        _library = State(initialValue: Library(spotify: spotify))
    }

    var body: some Scene {
        WindowGroup {
            // Like CarPlay: dark glass and white text always, only the map is light by day because it is easier to read in the sun.
            // ponytail: fixed 6:00 to 18:00, right near the equator. Use real sunset times for places far from it.
            TimelineView(.everyMinute) { now in
                Dash().environment(\.isDay, (6..<18).contains(Calendar.current.component(.hour, from: now.date)))
            }
            .preferredColorScheme(.dark).environment(settings).environment(nav).environment(spotify).environment(player).environment(library).environment(car).environment(google).environment(news).environment(forecast).environment(agenda).environment(tips).environment(cam).environment(jolts).environment(friends).environment(radar).environment(live)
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
    @Environment(Library.self) private var library
    @Environment(RoadNews.self) private var news
    @Environment(Forecast.self) private var forecast
    @Environment(Agenda.self) private var agenda
    @Environment(Tips.self) private var tips
    @Environment(Dashcam.self) private var cam
    @Environment(Jolts.self) private var jolts
    @Environment(Friends.self) private var friends
    @Environment(Radar.self) private var radar
    @Environment(LiveFriends.self) private var live
    /// The side where the camera is. The other side has no notch, so things can go up to the edge there.
    @State private var notchLeft = true
    @State private var page = Page.dash
    @State private var search: SearchGoal?
    @State private var following = true
    @State private var stripHeight: CGFloat = 0
    @State private var pager = Pager()
    @State private var sheet: Sheet?
    @State private var leaveAtOnce = false
    @State private var leaving = Leaving()
    @State private var turnHidden = false
    @State private var rest = Rest()
    @Environment(\.accessibilityReduceMotion) private var calm

    private var pages: some View {
        GeometryReader { box in
            let wide = box.size.width > box.size.height
            let right = settings.driverOnRight, safe = box.safeAreaInsets, dock = Dock.size + 10
            let layout = wide ? AnyLayout(HStackLayout(spacing: 10)) : AnyLayout(VStackLayout(spacing: 16))
            let lead: CGFloat = wide ? (notchLeft ? safe.leading : 12) : 10, trail: CGFloat = wide ? (notchLeft ? 12 : safe.trailing) : 10
            let top = wide ? 10 : safe.top + 6, low: CGFloat = wide ? 16 : 14
            // Room around the cards, measured from the edges of the screen, because the map goes under everything.
            let area = wide
                ? EdgeInsets(top: top, leading: lead + (right ? 0 : dock), bottom: low, trailing: trail + (right ? dock : 0))
                : EdgeInsets(top: top, leading: lead, bottom: low + Dock.size + 16, trailing: trail)
            let keyboard = safe.bottom > 100, across = box.size.width + safe.leading + safe.trailing
            ZStack {
                // The map lives on next to the other pages so guidance never restarts. Off the screen, not just
                // see-through: an invisible map would still catch the touches meant for the page on top.
                DrivePage(wide: wide, full: page == .drive, area: area.lowered(by: nav.calls.since == nil ? 0 : stripHeight + 10), nudge: rest.nudge, page: $page, following: $following, search: $search, pager: pager, across: across, leaving: leaving)
                    .ignoresSafeArea().modifier(Paged(pager: pager, index: 0, width: across, fixed: page == .drive ? 0 : page == .dash || page == .apps ? nil : 5000)).accessibilityHidden(!page.showsMap)
                // The clock of iOS is white, the map by day is not.
                if !wide, page == .drive { LinearGradient(colors: [.black.opacity(0.55), .clear], startPoint: .top, endPoint: .bottom).frame(height: safe.top + 24).frame(maxHeight: .infinity, alignment: .top).ignoresSafeArea().allowsHitTesting(false) }
                row(layout, wide: wide, right: right, across: across)
                .padding(.leading, lead - safe.leading).padding(.trailing, trail - safe.trailing)
                .padding(.top, top - safe.top).padding(.bottom, keyboard ? 6 : low - safe.bottom)
                .offset(rest.nudge)
            }
        }
        .background { ground.scaleEffect(1.03).offset(x: rest.nudge.width * 2, y: rest.nudge.height * 2).ignoresSafeArea() }
        .modifier(Resting(rest: rest))
    }

    var body: some View {
        pages
        .environment(\.openPage) { page = $0 }.environment(\.openSheet) { sheet = $0 }.environment(\.openSearch) { search = $0 }
        .fullScreenCover(item: $sheet) { $0.page }
        .tint(.blue)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .persistentSystemOverlays(.hidden)
        .fullScreenCover(item: $search) { goal in
            SearchPage(title: goal.title, kind: goal.kind) { place in
                switch goal.use {
                case .go: showMap(); nav.choose(place)
                case .stop: showMap(); nav.add(stop: place)
                case .home: settings.home = place
                case .work: settings.work = place
                }
            }
            .presentationBackground(.regularMaterial)
        }
        .onChange(of: jolts.asking) { if jolts.asking { sheet = nil; search = nil } }
        .fullScreenCover(isPresented: Binding { jolts.asking && sheet == nil && search == nil } set: { jolts.asking = $0 }) { HelpPage() }
        .fullScreenCover(isPresented: Binding { news.listOpen } set: { news.listOpen = $0 }) { NewsPage() }
        .onChange(of: Wish.shared.goal, initial: true) { grant() }
        .onChange(of: nav.phase) { old, now in
            // Next to the parked car a trip is over before it was seen loading.
            if case .loading = now { showMap() } else if old == .idle { showMap() }
            following = true; if leaveAtOnce, case .preview = nav.phase { leaveAtOnce = false; nav.go() } }
        .onChange(of: page) {
            following = true
            if page != .dash { leaving.drop() }
            if page != .music { library.screen = .playing }
            // The dashboard and the app pages stand where the swipe left them. Any other way there starts in place.
            if page != .apps { pager.jump(to: 0) } else if pager.at == 0 { pager.jump(to: 1) }
            nav.traffic.asleep = !page.showsMap
        }
        .onChange(of: settings.googleMap, initial: true) { nav.traffic.routeOnly = settings.googleMap }
        .onChange(of: calm, initial: true) { pager.calm = calm }
        .onAppear { pager.settled = { page = $0 == 0 ? .dash : .apps } }
        .onAppear { nav.traffic.isMoving = { [pager] in pager.isMoving } }
        .onChange(of: scene, initial: true) { UIApplication.shared.isIdleTimerDisabled = scene == .active }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in findNotch() }
        .onAppear { UIDevice.current.beginGeneratingDeviceOrientationNotifications(); findNotch() }
        .task(id: scene) { if scene == .active { await watchTraffic() } }
        .task(id: scene) { if scene == .active { await player.watch() } }
        .task(id: scene) { if scene == .active { await forecast.watch() } }
        .task(id: scene) { if scene == .active { await agenda.watch() } }
        .task(id: scene) { if scene == .active { await tips.watch() } }
        .task(id: scene) { if scene == .active { await cam.watch() } }
        .task(id: scene) { if scene == .active { await jolts.watch() } }
        .task(id: scene) { if scene == .active { await friends.watch() } }
        .task(id: scene) { if scene == .active { await radar.watch() } }
        .task(id: scene) { if scene == .active { await live.watch() } }
#if DEBUG
        .onAppear { if RankDemo.isOn { settings.trips = RankDemo.trips }; if RankDemo.isOn || ProcessInfo.processInfo.arguments.contains("-rankonly") { sheet = .ranks } }
#endif
        .onChange(of: scene) { if scene == .background { nav.keepTrip() } }
        .task(id: scene) { if scene == .active { await news.watch { page.showsMap && search == nil } } }
        .task(id: scene) { if scene == .active { await RealIcons.shared.load(RealIcons.apple + ["com.google.Maps"] + Launcher.installed.map(\.bundle)) } }
        .task(id: scene) {
            guard scene == .active else { return }
            while !Task.isCancelled {
                let wait = await spotify.refresh()
                try? await Task.sleep(for: .seconds(wait))
            }
        }
    }

    private func row(_ layout: AnyLayout, wide: Bool, right: Bool, across: CGFloat) -> some View {
        layout {
            if wide, !right { dock(wide: true) }
            content(wide: wide, across: across).overlay { LeavingStage(leaving: leaving).allowsHitTesting(false) }
            if !wide || right { dock(wide: wide) }
        }
    }
    private func dock(wide: Bool) -> some View {
        Dock(page: opening, wide: wide)
            .overlay { Shade(dark: rest.depth == .none ? 0 : 0.4).clipShape(.rect(cornerRadius: 30)) }
            .zIndex(1)
    }

    /// A trip starts where the driver is: on the dashboard, or in Maps when that is open.
    private func showMap() { if !page.showsMap { page = .dash } }

    /// "Drive home": goes there at once, or asks for the address the first time.
    private func grant() {
        guard let goal = Wish.shared.goal else { return }
        Wish.shared.goal = nil
        showMap()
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

    /// The button of the dashboard slides to the apps and back. All others open at once.
    private var opening: Binding<Page> {
        Binding { page } set: { new in
            if page == .dash, new == .apps { pager.go(to: 1) } else if page == .apps, new == .dash { pager.go(to: 0) } else if new == .dash { close() } else { page = new }
        }
    }

    /// Back to the dashboard: the big page shrinks into its card.
    private func close() {
        let old = page
        leaving.hold()
        page = .dash
        Task {
            // The cards must stand in their new places first. Behind another page they wait far off the screen.
            for _ in 0..<8 {
                try? await Task.sleep(for: .milliseconds(40))
                if leaving.map.minX < 2000 { break }
            }
            leaving.go(into: calm ? nil : old == .drive ? leaving.map : old == .music ? leaving.player : nil, covered: old == .drive ? leaving.covered : .init())
        }
    }

    /// Closed roads and jams every two minutes, the colours as they get old.
    private func watchTraffic() async {
        while !Task.isCancelled {
            await nav.traffic.refresh(around: nav.location?.coordinate)
            for _ in 0..<(nav.location == nil ? 1 : 8) {
                try? await Task.sleep(for: .seconds(nav.location == nil ? 3 : 15))
                if Task.isCancelled { return }
                nav.traffic.stream()
            }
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

    private func content(wide: Bool, across: CGFloat) -> some View {
        VStack(spacing: 10) {
            if let since = nav.calls.since { CallStrip(since: since).onGeometryChange(for: CGFloat.self, of: \.size.height) { stripHeight = $0 } }
            if !page.showsMap, let guidance = nav.guidance {
                Button { page = .drive } label: {
                    TimelineView(.periodic(from: .now, by: 2)) { TurnStrip(guidance: guidance, trouble: nav.trouble(at: $0.date)).opacity(nav.isTurnNear(at: $0.date) && !turnHidden ? 0 : 1) }
                }
                .buttonStyle(Press())
            }
            Group {
                switch page {
                case .drive: Color.clear.allowsHitTesting(false)
                case .music: MusicPage(wide: wide)
                case .calls: CallsPage()
                case .dash, .apps: appPages(across: across)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .overlay(alignment: .bottom) { if !page.showsMap, let tip = tips.now { TipBox(tip: tip, floating: true).frame(maxWidth: 560).padding(.bottom, 6).transition(.opacity) } }
        .overlay(alignment: wide ? .leading : .top) { if !page.showsMap { BigTurn(wide: wide, hidden: $turnHidden) } }
        .overlay(alignment: .bottom) { if page == .dash || page == .apps { PageDots(count: HomeApp.pages(settings, nav) + 1, pager: pager).offset(y: 11) } }
    }

    /// All app pages stand ready next to the dashboard, the first one on both sides of it.
    private func appPages(across: CGFloat) -> some View {
        let count = HomeApp.pages(settings, nav)
        return ZStack {
            Color.clear.allowsHitTesting(false)
            LeftPage(pager: pager).modifier(Paged(pager: pager, index: -1, width: across)).accessibilityHidden(true)
            ForEach(1...count, id: \.self) { i in
                AppsPage(page: i - 1).modifier(Swipes(pager: pager, width: across)).modifier(Paged(pager: pager, index: i, width: across, onlyInPlace: true))
            }
        }
        .onChange(of: count, initial: true) { pager.last = count }
    }
}

extension EdgeInsets {
    func moved(by d: CGSize) -> EdgeInsets { .init(top: top + d.height, leading: leading + d.width, bottom: bottom - d.height, trailing: trailing - d.width) }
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
    static let size: CGFloat = 74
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
            else if fits { apps }
            else { ScrollView(.horizontal, showsIndicators: false) { HStack(spacing: 0) { apps } }.scrollBounceBehavior(.basedOnSize, axes: .horizontal) }
            item(page == .dash ? .apps : .dash) {
                Group { if page == .dash { dots } else { board } }.foregroundStyle(.black.opacity(0.8))
                    .frame(width: 44, height: 44).background(.white.opacity(0.78), in: .circle)
            }
            // Next to a scrolling list it takes only its own room. An empty strip is all button.
            .fixedSize(horizontal: !wide && !fits, vertical: false)
        }
        .padding(.vertical, wide ? 14 : 0).padding(.horizontal, wide ? 0 : 6)
        .frame(width: wide ? Self.size : nil, height: wide ? nil : Self.size)
        .frame(maxHeight: wide ? .infinity : nil)
        .clipShape(.rect(cornerRadius: 30))
        .glass(30, strong: page == .drive)
    }

    /// Few enough to share the width evenly.
    private var fits: Bool { settings.sidebar.count <= 3 }
    @ViewBuilder private var apps: some View {
        let all = HomeApp.pages + HomeApp.all(settings, nav)
        ForEach(settings.sidebar.compactMap { name in all.first { $0.name == name } }) { app in
            let icon = AppIcon(symbol: app.symbol, color: app.color, size: 46, bundle: app.bundle)
            if case .page(let target) = app.action { item(target) { icon } }
            else { HomeAppButton(app: app) { icon.frame(minWidth: wide ? Self.size : 72, maxWidth: !wide && fits ? .infinity : nil, minHeight: 50).contentShape(.rect) } }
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
                .frame(minWidth: wide ? Self.size : 72).frame(maxWidth: wide ? nil : .infinity, minHeight: 50, alignment: settings.sidebar.isEmpty ? .trailing : .center).contentShape(.rect)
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

/// Big touch targets that answer at once: they sink in under the finger and spring back.
struct Press: ButtonStyle {
    /// Like the keys of the lock screen: the symbol shrinks and a round light comes up behind it.
    var lit = false
    func makeBody(configuration: Configuration) -> some View { Pressed(label: configuration.label, held: configuration.isPressed, lit: lit) }

    private struct Pressed: View {
        let label: Configuration.Label
        let held: Bool, lit: Bool
        /// A quick tap is over within a picture or two. It stays down long enough to be seen.
        @State private var down = false
        @State private var since = Date.distantPast
        @Environment(\.accessibilityReduceMotion) private var calm
        var body: some View {
            let down = down || held, calm = calm, lit = lit
            label
                .opacity(down ? (lit ? 0.85 : 0.7) : 1)
                // Large ones sink in by as many points as small ones, not by as much of their size.
                .visualEffect { view, box in view.scaleEffect(!down || calm ? 1 : lit ? 0.78 : max(0.86, 1 - 9 / max(1, box.size.width))) }
                .background { if lit { Circle().fill(.white.opacity(down ? 0.2 : 0)).scaleEffect(down || calm ? 1 : 0.6).padding(-4) } }
                .animation(down ? .spring(duration: 0.12, bounce: 0) : .spring(duration: 0.4, bounce: calm ? 0 : 0.4), value: down)
                .onChange(of: held) {
                    if held { self.down = true; since = .now; return }
                    let left = 0.13 - Date.now.timeIntervalSince(since)
                    Task { if left > 0 { try? await Task.sleep(for: .seconds(left)) }; if !held { self.down = false } }
                }
        }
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

/// "5G", "4G", "Wi-Fi" or "Offline", and before a mobile network its bars.
struct NetworkLabel: View {
    @State private var now = MobileNetwork()
    var body: some View {
        HStack(spacing: 4) {
            if let bars = now.bars { SignalBars(bars: bars, second: now.second) }
            Text(now.name).font(.system(size: 14, weight: .semibold)).fixedSize()
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(now.name + (now.bars.map { ", connection \(["none", "weak", "medium", "medium", "good"][$0])" } ?? "") + (now.second.map { $0 ? ", second SIM ready" : ", second SIM without service" } ?? "")).accessibilityIdentifier("network")
        .task {
            for await path in NWPathMonitor() { now = MobileNetwork(path) }
        }
    }
}

struct MobileNetwork: Equatable {
    var name = "", bars: Int?, second: Bool?
    init() {}
    /// iOS keeps the bars of its status bar to itself. What it does tell is how good the connection is now, in three steps, and
    /// which SIM cards have service. So the bars show the connection, and the dots of the second SIM only on or off.
    init(_ path: NWPath) {
        #if DEBUG
        if let fake = UserDefaults.standard.string(forKey: "fakecell") { (name, bars, second) = ("5G", Int(fake.prefix(1)), fake.hasSuffix("+") ? true : fake.hasSuffix("-") ? false : nil); return }
        #endif
        guard path.status == .satisfied else { name = "Offline"; return }
        guard path.usesInterfaceType(.cellular) else { name = "Wi-Fi"; return }
        let phone = CTTelephonyNetworkInfo(), sims = phone.serviceCurrentRadioAccessTechnology ?? [:], data = phone.dataServiceIdentifier
        name = Self.name(data.flatMap { sims[$0] } ?? sims.values.first)
        bars = switch path.linkQuality { case .good: 4; case .moderate: 2; case .minimal: 1; default: nil }
        let cards = phone.serviceSubscriberCellularProviders?.count ?? sims.count
        if cards > 1 { second = sims.contains { $0.key != data } }
    }
    static func name(_ technology: String?) -> String {
        switch technology {
        case CTRadioAccessTechnologyNR, CTRadioAccessTechnologyNRNSA: "5G"
        case CTRadioAccessTechnologyLTE: "4G"
        case nil: "Mobile"
        default: "3G"
        }
    }
}

/// Drawn like the ones of iOS: four bars, and with two SIM cards four dots under them.
struct SignalBars: View {
    let bars: Int
    let second: Bool?
    var body: some View {
        HStack(alignment: .bottom, spacing: 1.6) {
            ForEach(0..<4, id: \.self) { n in
                VStack(spacing: 1.6) {
                    Capsule().fill(.white.opacity(n < bars ? 1 : 0.35)).frame(width: 3, height: second == nil ? [4, 6, 8.5, 11][n] : [4, 5, 6.2, 7.6][n])
                    if let second { Circle().fill(.white.opacity(second ? 1 : 0.35)).frame(width: 3, height: 3) }
                }
            }
        }
        .frame(height: 12.5, alignment: .bottom)
    }
}

/// The battery of the phone, for landscape, where iOS hides the status bar. Number and picture side by side, like macOS 26.
struct BatteryLabel: View {
    /// In percent, -1 while unknown.
    @State private var level = -1
    @State private var state = UIDevice.current.batteryState
    @State private var saving = ProcessInfo.processInfo.isLowPowerModeEnabled

    var body: some View {
        HStack(spacing: 4) {
            Text(level < 0 ? "--" : "\(level)%").font(.system(size: 11.5, weight: .medium)).fixedSize()
            // The shape of macOS up to 26: an outline, a gap, the charge inside, a half round cap.
            HStack(spacing: 1) {
                ZStack {
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 4).strokeBorder(.white.opacity(0.55), lineWidth: 1)
                        RoundedRectangle(cornerRadius: 2.5).fill(color)
                            .frame(width: level > 0 ? max(1.5, 19 * CGFloat(level) / 100) : 0, height: 8).padding(.leading, 2)
                    }
                    .frame(width: 23, height: 12)
                    // The bolt or plug cuts a gap into the battery around itself.
                    if let mark {
                        let symbol = Image(systemName: mark).font(.system(size: 12, weight: .black)).rotationEffect(.degrees(state == .full ? -90 : 0))
                        ForEach(Self.around.indices, id: \.self) { symbol.offset(Self.around[$0]).blendMode(.destinationOut) }
                        symbol.foregroundStyle(.white)
                    }
                }
                .frame(width: 23, height: 16).drawingGroup()
                UnevenRoundedRectangle(bottomTrailingRadius: 2, topTrailingRadius: 2).fill(.white.opacity(0.55)).frame(width: 2, height: 5)
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Battery \(max(0, level)) percent\(state == .charging ? ", charging" : state == .full ? ", full" : "")\(saving ? ", low power" : "")")
        .accessibilityIdentifier("battery")
        // iOS only tells of the steps of 5, so the exact number is looked up.
        .task {
            UIDevice.current.isBatteryMonitoringEnabled = true
            while !Task.isCancelled { read(); try? await Task.sleep(for: .seconds(3)) }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.batteryStateDidChangeNotification)) { _ in read() }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange).receive(on: RunLoop.main)) { _ in read() }
    }

    /// The eight ways the cut reaches past the bolt or plug.
    private static let around = [(-1.0, -1.0), (0, -1.4), (1, -1), (-1.4, 0), (1.4, 0), (-1, 1), (0, 1.4), (1, 1)].map { CGSize(width: $0.0, height: $0.1) }
    private var mark: String? {
        switch state {
        case .charging: "bolt.fill"
        case .full: "powerplug.fill"
        default: nil
        }
    }
    /// Yellow in Low Power Mode, red when low on battery, else white, as on the Mac.
    private var color: Color {
        if saving { return .yellow }
        return state == .unplugged && level <= 20 ? .red : .white
    }
    private func read() {
        state = UIDevice.current.batteryState
        saving = ProcessInfo.processInfo.isLowPowerModeEnabled
        let rough = UIDevice.current.batteryLevel
        level = PowerSource.percent(near: rough) ?? (rough < 0 ? -1 : Int((rough * 100).rounded()))
        #if DEBUG
        if let fake = UserDefaults.standard.string(forKey: "fakebattery").flatMap(Int.init) {
            let power = UserDefaults.standard.string(forKey: "fakepower")
            level = fake; saving = power == "saver"
            state = power == "full" ? .full : power == "unplugged" || power == "saver" ? .unplugged : .charging
        }
        #endif
    }
}

/// The charge to the percent. UIDevice and IOKit only give steps of 5 since iOS 17, the system's power notice
/// still carries the real number in its lowest byte (97 while they said 95, iPhone 13, iOS 27).
enum PowerSource {
    static func percent(near rough: Float) -> Int? {
        var token: Int32 = 0
        var value: UInt64 = 0
        guard rough >= 0, notify_register_check("com.apple.system.powersources.percent", &token) == NOTIFY_STATUS_OK else { return nil }
        defer { notify_cancel(token) }
        guard notify_get_state(token, &value) == NOTIFY_STATUS_OK else { return nil }
        // Far from UIDevice's number means the byte is something else on this iOS.
        let exact = Int(value & 0xFF)
        return exact <= 100 && abs(exact - Int((rough * 100).rounded())) <= 5 ? exact : nil
    }
}
