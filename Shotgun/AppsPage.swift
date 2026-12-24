import CoreLocation
import SwiftUI

struct Launcher: Identifiable {
    var name: String
    var symbol: String
    var color: Color
    var link: String
    var id: String { name }
    var url: URL { URL(string: link)! }

    static let all = [
        Launcher(name: "Google Maps", symbol: "map.fill", color: .init(red: 0.10, green: 0.45, blue: 0.91), link: "comgooglemaps://"),
        Launcher(name: "Waze", symbol: "car.fill", color: .init(red: 0.05, green: 0.52, blue: 0.68), link: "waze://"),
        Launcher(name: "Spotify", symbol: "waveform", color: .init(red: 0.07, green: 0.50, blue: 0.24), link: "spotify:"),
        Launcher(name: "YouTube Music", symbol: "play.circle.fill", color: .init(red: 0.80, green: 0.08, blue: 0.10), link: "youtubemusic://"),
        Launcher(name: "Podcasts", symbol: "mic.fill", color: .init(red: 0.52, green: 0.25, blue: 0.76), link: "podcasts://"),
        Launcher(name: "WhatsApp", symbol: "message.fill", color: .init(red: 0.06, green: 0.50, blue: 0.36), link: "whatsapp://"),
        Launcher(name: "Telegram", symbol: "paperplane.fill", color: .init(red: 0.11, green: 0.47, blue: 0.70), link: "tg://"),
        Launcher(name: "Messages", symbol: "bubble.left.fill", color: .init(red: 0.10, green: 0.52, blue: 0.20), link: "sms:"),
        Launcher(name: "Gojek", symbol: "bag.fill", color: .init(red: 0.00, green: 0.48, blue: 0.10), link: "gojek://"),
        Launcher(name: "Grab", symbol: "takeoutbag.and.cup.and.straw.fill", color: .init(red: 0.00, green: 0.46, blue: 0.24), link: "grab://"),
    ]
    static var installed: [Launcher] { all.filter { UIApplication.shared.canOpenURL($0.url) } }

    static func googleTraffic(at here: CLLocationCoordinate2D?) -> URL {
        let spot = here.map { String(format: "&center=%.5f,%.5f&zoom=14", $0.latitude, $0.longitude) } ?? ""
        return URL(string: "https://www.google.com/maps/@?api=1&map_action=map&layer=traffic" + spot)!
    }

    /// Starts navigation in the Google Maps app, or on Google's website when the app is missing. Needs no key.
    static func googleMaps(to place: Place, by stops: [Place], mode: String = "driving") -> URL {
        var url = URLComponents(string: "https://www.google.com/maps/dir/")!
        url.queryItems = ["api": "1", "destination": "\(place.latitude),\(place.longitude)", "travelmode": mode, "dir_action": "navigate"]
            .map { URLQueryItem(name: $0.key, value: $0.value) }
        if !stops.isEmpty { url.queryItems?.append(.init(name: "waypoints", value: stops.map { "\($0.latitude),\($0.longitude)" }.joined(separator: "|"))) }
        return url.url!
    }
}

struct AppsPage: View {
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @State private var settingsOpen = false
    @State private var apps: [Launcher] = []
    var body: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104), spacing: 12)], spacing: 26) {
                ForEach(apps) { app in tile(app.name, app.symbol, app.color) { UIApplication.shared.open(app.url) } }
                if let here = nav.location?.coordinate {
                    tile("Save parking", "parkingsign", .blue) {
                        settings.car = Place(name: "My car", detail: "", latitude: here.latitude, longitude: here.longitude)
                    }
                }
                if let car = settings.car {
                    tile("Find my car", "figure.walk", .orange) { UIApplication.shared.open(Launcher.googleMaps(to: car, by: [], mode: "walking")) }
                }
                tile("Settings", "gearshape.fill", .gray) { settingsOpen = true }
            }
            .padding(.vertical, 12)
        }
        .defaultScrollAnchor(.center, for: .alignment)
        .onAppear { apps = Launcher.installed }
        .fullScreenCover(isPresented: $settingsOpen) { SettingsPage() }
    }

    private func tile(_ name: String, _ symbol: String, _ color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                AppIcon(symbol: symbol, color: color)
                Text(name).font(.system(size: 14, weight: .medium)).lineLimit(1).minimumScaleFactor(0.75)
            }
            .foregroundStyle(.primary).frame(maxWidth: .infinity)
        }
        .buttonStyle(Press())
    }
}

struct SettingsPage: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(Settings.self) private var settings
    @Environment(Spotify.self) private var spotify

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
                }
                Section("Saved places") {
                    saved("Home", settings.home) { settings.home = nil }
                    saved("Work", settings.work) { settings.work = nil }
                    if !settings.recents.isEmpty { Button("Clear recent places", role: .destructive) { settings.recents = [] } }
                }
                if !settings.trafficKey.isEmpty { Section("Traffic") { Button("Remove the TomTom key", role: .destructive) { settings.trafficKey = "" } } }
                if spotify.isLoggedIn {
                    Section("Spotify") { Button("Log out of Spotify", role: .destructive) { spotify.logOut() } }
                }
            }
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
