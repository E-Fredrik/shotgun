import CoreLocation
import SwiftUI

struct Launcher: Identifiable {
    var name: String
    var symbol: String
    var color: Color
    var link: String
    var bundle: String
    var id: String { name }
    var url: URL { URL(string: link)! }
    var playsMusic: Bool { ["Apple Music", "SoundCloud", "YouTube Music", "Podcasts"].contains(name) }

    static let all = [
        Launcher(name: "Spotify", symbol: "waveform", color: .init(red: 0.07, green: 0.50, blue: 0.24), link: "spotify:", bundle: "com.spotify.client"),
        Launcher(name: "Apple Music", symbol: "music.note", color: .init(red: 0.93, green: 0.18, blue: 0.30), link: "music://", bundle: "com.apple.Music"),
        Launcher(name: "SoundCloud", symbol: "cloud.fill", color: .init(red: 1, green: 0.33, blue: 0), link: "soundcloud://", bundle: "com.soundcloud.TouchApp"),
        Launcher(name: "Google Maps", symbol: "map.fill", color: .init(red: 0.10, green: 0.45, blue: 0.91), link: "comgooglemaps://", bundle: "com.google.Maps"),
        Launcher(name: "Waze", symbol: "car.fill", color: .init(red: 0.05, green: 0.52, blue: 0.68), link: "waze://", bundle: "com.waze.iphone"),
        Launcher(name: "YouTube Music", symbol: "play.circle.fill", color: .init(red: 0.80, green: 0.08, blue: 0.10), link: "youtubemusic://", bundle: "com.google.ios.youtubemusic"),
        Launcher(name: "Podcasts", symbol: "mic.fill", color: .init(red: 0.52, green: 0.25, blue: 0.76), link: "podcasts://", bundle: "com.apple.podcasts"),
        Launcher(name: "WhatsApp", symbol: "message.fill", color: .init(red: 0.06, green: 0.50, blue: 0.36), link: "whatsapp://", bundle: "net.whatsapp.WhatsApp"),
        Launcher(name: "Telegram", symbol: "paperplane.fill", color: .init(red: 0.11, green: 0.47, blue: 0.70), link: "tg://", bundle: "ph.telegra.Telegraph"),
        Launcher(name: "Messages", symbol: "bubble.left.fill", color: .init(red: 0.10, green: 0.52, blue: 0.20), link: "sms:", bundle: "com.apple.MobileSMS"),
        Launcher(name: "Gojek", symbol: "bag.fill", color: .init(red: 0.00, green: 0.48, blue: 0.10), link: "gojek://", bundle: "com.go-jek.ios"),
        Launcher(name: "Grab", symbol: "takeoutbag.and.cup.and.straw.fill", color: .init(red: 0.00, green: 0.46, blue: 0.24), link: "grab://", bundle: "com.grabtaxi.iphone"),
    ]
    static let installed: [Launcher] = {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-allapps") { return all }
        #endif
        return all.filter { UIApplication.shared.canOpenURL($0.url) }
    }()

    /// Starts navigation in the Google Maps app, or on Google's website when the app is missing. Needs no key.
    static func googleMaps(to place: Place, by stops: [Place]) -> URL {
        var url = URLComponents(string: "https://www.google.com/maps/dir/")!
        url.queryItems = ["api": "1", "destination": "\(place.latitude),\(place.longitude)", "travelmode": "driving", "dir_action": "navigate"]
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        if !stops.isEmpty { url.queryItems?.append(.init(name: "waypoints", value: stops.map { "\($0.latitude),\($0.longitude)" }.joined(separator: "|"))) }
        return url.url!
    }
}

/// Everything that can stand on the app pages and in the sidebar: other apps, and what Shotgun does itself.
struct HomeApp: Identifiable {
    enum Action { case open(URL), saveParking(Place), findCar, settings, sidebar, news, cameras, trips, dashcam, ranks, page(Page), library }
    var name: String, symbol: String, color: Color, action: Action, bundle: String? = nil
    var id: String { name }
    static let perPage = 8

    /// Shotgun's own three pages.
    static let pages = [
        HomeApp(name: "Maps", symbol: "location.fill", color: .blue, action: .page(.drive), bundle: "com.apple.Maps"),
        HomeApp(name: "Music", symbol: "music.note", color: .init(red: 0.98, green: 0.24, blue: 0.33), action: .page(.music), bundle: "com.apple.Music"),
        HomeApp(name: "Phone", symbol: "phone.fill", color: .green, action: .page(.calls), bundle: "com.apple.mobilephone"),
    ]
    /// The app pages also show those of the three that are not in the sidebar, so nothing can get lost.
    static func home(_ settings: Settings, _ nav: NavModel) -> [HomeApp] { pages.filter { !settings.sidebar.contains($0.name) } + all(settings, nav) }

    static func all(_ settings: Settings, _ nav: NavModel) -> [HomeApp] {
        var own: [HomeApp] = []
        if let here = nav.location?.coordinate {
            own.append(.init(name: "Save parking", symbol: "parkingsign", color: .blue, action: .saveParking(Place(name: "My car", detail: "", latitude: here.latitude, longitude: here.longitude))))
        }
        if settings.car != nil { own.append(.init(name: "Find my car", symbol: "figure.walk", color: .orange, action: .findCar)) }
        own.append(.init(name: "Road news", symbol: "exclamationmark.triangle.fill", color: .yellow, action: .news))
        own.append(.init(name: "Road cameras", symbol: "video.fill", color: .teal, action: .cameras))
        own.append(.init(name: "Dashcam", symbol: "record.circle", color: .red, action: .dashcam))
        own.append(.init(name: "TripRank", symbol: "trophy.fill", color: .purple, action: .ranks))
        own.append(.init(name: "Trip log", symbol: "road.lanes", color: .green, action: .trips))
        own.append(.init(name: "Settings", symbol: "gearshape.fill", color: .gray, action: .settings))
        own.append(.init(name: "Edit sidebar", symbol: "sidebar.left", color: .indigo, action: .sidebar))
        let others = Launcher.installed.map { HomeApp(name: $0.name, symbol: $0.symbol, color: $0.color, action: $0.name == "Spotify" ? .library : .open($0.url), bundle: $0.bundle) }
        // Our own apps stay on the first page.
        let first = perPage - 7
        return Array(others.prefix(first)) + own + Array(others.dropFirst(first))
    }
    static func pages(_ settings: Settings, _ nav: NavModel) -> Int { (home(settings, nav).count + perPage - 1) / perPage }
}

/// A button that does what the app does, on a page or in the sidebar.
struct HomeAppButton<Face: View>: View {
    let app: HomeApp
    @ViewBuilder let face: Face
    @Environment(Settings.self) private var settings
    @Environment(Player.self) private var player
    @Environment(Library.self) private var library
    @Environment(NavModel.self) private var nav
    @Environment(\.openPage) private var openPage
    @Environment(\.openSheet) private var openSheet
    @State private var saved = false
    var body: some View {
        Button {
            switch app.action {
            case .open(let url):
                if let music = Launcher.all.first(where: { $0.name == app.name }), music.playsMusic { player.opened = music }
                UIApplication.shared.open(url)
            case .saveParking(let place): settings.car = place; saved.toggle()
            case .findCar: nav.findCar()
            case .settings: openSheet(.settings)
            case .sidebar: openSheet(.sidebar)
            case .page(let page): openPage(page)
            case .library: library.screen = .library; openPage(.music)
            case .news: openSheet(.news)
            case .cameras: openSheet(.cameras)
            case .dashcam: openSheet(.dashcam)
            case .ranks: nav.keepTrip(); openSheet(.ranks)
            case .trips: nav.keepTrip(); openSheet(.trips)
            }
        } label: { face }
        .buttonStyle(Press()).accessibilityLabel(app.name).sensoryFeedback(.success, trigger: saved)
    }
}

struct AppsPage: View {
    let page: Int
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    var body: some View {
        let apps = HomeApp.home(settings, nav).dropFirst(page * HomeApp.perPage).prefix(HomeApp.perPage)
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 28) {
            ForEach(apps) { app in
                HomeAppButton(app: app) {
                    VStack(spacing: 6) {
                        AppIcon(symbol: app.symbol, color: app.color, bundle: app.bundle)
                        Text(app.name).font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
                    }
                    .foregroundStyle(Color.primary).frame(maxWidth: .infinity)
                }
            }
        }
        // The empty parts can be swiped too.
        .frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
    }
}

/// Which apps stand under Maps, Music and Phone.
struct SidebarPage: View {
    var standalone = false
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    var body: some View {
        List {
            Section {
                ForEach((HomeApp.pages + HomeApp.all(settings, nav)).filter { $0.name != "Edit sidebar" }) { app in
                    let on = settings.sidebar.contains(app.name)
                    Button { if on { settings.sidebar.removeAll { $0 == app.name } } else { settings.sidebar.append(app.name) } } label: {
                        HStack(spacing: 14) {
                            AppIcon(symbol: app.symbol, color: app.color, size: 36, bundle: app.bundle)
                            Text(app.name).foregroundStyle(Color.primary)
                            Spacer()
                            Image(systemName: on ? "checkmark.circle.fill" : "plus.circle").font(.system(size: 24)).foregroundStyle(on ? .green : .blue)
                        }
                    }
                    .accessibilityLabel(app.name).accessibilityAddTraits(on ? .isSelected : [])
                }
            } footer: { Text("Tap to add or remove. New ones come at the end. Maps, Music and Phone move to the app pages when you remove them. The last button always stays.") }
        }
        .navigationTitle("Edit sidebar").navigationBarTitleDisplayMode(.inline)
        .toolbar { if standalone { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } } }
    }
}

struct SettingsPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @Environment(Spotify.self) private var spotify
    @Environment(Agenda.self) private var agenda
    @State private var tomtom = false
    @State private var googleOpen = false

    var body: some View {
        @Bindable var settings = settings
        NavigationStack {
            Form {
                Section("Car") {
                    Picker("Driver sits on the", selection: $settings.driverOnRight) {
                        Text("Left").tag(false)
                        Text("Right").tag(true)
                    }
                    Toggle("Avoid toll roads", isOn: $settings.avoidTolls)
                    NavigationLink("Bluetooth, parking and Siri") { CarPage() }
                    Picker("Warn me above", selection: $settings.speedLimit) { Text("Off").tag(0); ForEach([40, 60, 80, 100], id: \.self) { Text("\($0) km/h").tag($0) } }
                    NavigationLink("Edit sidebar") { SidebarPage() }
                }
                Section("Saved places") {
                    saved("Home", settings.home) { settings.home = nil }
                    saved("Work", settings.work) { settings.work = nil }
                    if !settings.recents.isEmpty { Button("Clear recent places", role: .destructive) { settings.recents = [] } }
                }
                Section {
                    Toggle("Tell me when to leave", isOn: Binding { settings.tellLeave } set: { on in Task { await agenda.turn(on) } })
                    if agenda.refused { Button("Allow the calendar in iOS Settings") { UIApplication.shared.open(URL(string: UIApplication.openSettingsURLString)!) } }
                } header: { Text("Calendar") } footer: { Text("For appointments with an address in the next day and a half, with the usual traffic and 5 minutes to park. Open Shotgun once a day, so it sees new ones.") }
                Section {
                    Toggle("Rain on the route", isOn: $settings.rainAhead)
                    Toggle("Break after 2 hours", isOn: $settings.breaks)
                    Toggle("Suggest usual trips", isOn: $settings.usualTrips)
                    Toggle("Ask for help after a crash", isOn: $settings.crashCheck)
                } header: { Text("On the way") } footer: { Text("The crash check only works while Shotgun is on the screen, can miss a crash and never calls by itself. Fuel and service reminders are in the Trip log.") }
                Section("Traffic") {
                    Toggle("Road news on the map", isOn: $settings.roadNews)
                    Button("Google navigation") { googleOpen = true }
                    Button("Traffic colours on Apple's map") { tomtom = true }
                    if !settings.trafficKey.isEmpty { Button("Remove the TomTom key", role: .destructive) { settings.trafficKey = "" } }
                    if !settings.trafficKey2.isEmpty { Button("Remove the second TomTom key", role: .destructive) { settings.trafficKey2 = "" } }
                    if !settings.hereKey.isEmpty { Button("Remove the HERE key", role: .destructive) { settings.hereKey = "" } }
                }
                if spotify.isLoggedIn {
                    Section("Spotify") { Button("Log out of Spotify", role: .destructive) { spotify.logOut(); spotify.settings.madeForYou = []; spotify.settings.madeHidden = [] } }
                }
            }
            .fullScreenCover(isPresented: $tomtom) { TrafficPage() }
            .fullScreenCover(isPresented: $googleOpen) { GooglePage() }
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
    }

    @ViewBuilder private func saved(_ name: String, _ place: Place?, clear: @escaping () -> Void) -> some View {
        LabeledContent(name) {
            if let place { HStack { Text(place.name).lineLimit(1); Button("Remove", role: .destructive, action: clear) } } else { Text("Not set") }
        }
    }
}

/// Opened by the main screen, not by the button: buttons move while apps come and go, and would take their page with them.
enum Sheet: String, Identifiable {
    case settings, sidebar, news, cameras, traffic, trips, dashcam, ranks
    var id: Self { self }
    @ViewBuilder var page: some View {
        switch self {
        case .settings: SettingsPage()
        case .sidebar: NavigationStack { SidebarPage(standalone: true) }
        case .news: NewsPage()
        case .cameras: CamerasPage()
        case .traffic: TrafficPage()
        case .trips: TripsPage()
        case .dashcam: DashcamPage()
        case .ranks: RankPage()
        }
    }
}
extension EnvironmentValues {
    @Entry var openPage: (Page) -> Void = { _ in }
    @Entry var openSheet: (Sheet) -> Void = { _ in }
}
