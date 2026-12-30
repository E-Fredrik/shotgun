import CoreLocation
import SwiftUI

/// Short hints on the way: rain ahead, a break, fuel, a service. One at a time, spoken once, gone by itself.
@MainActor @Observable final class Tips {
    struct Tip: Identifiable, Equatable {
        enum Act: Equatable { case stop(String), serviced }
        var id = UUID()
        var symbol: String, title: String, detail: String
        var act: Act?
        static func == (a: Self, b: Self) -> Bool { a.id == b.id }
    }
    private(set) var now: Tip?
    /// The usual trip from here at this time.
    private(set) var habit: Habit?
    @ObservationIgnored private let settings: Settings
    @ObservationIgnored private let nav: NavModel
    @ObservationIgnored private var hide: Task<Void, Never>?
    @ObservationIgnored private var askedRain = Date.distantPast
    @ObservationIgnored private var rainTrip: Place?
    @ObservationIgnored private var saidRain: (trip: Place, heavy: Bool)?
    @ObservationIgnored private var breaks: (trip: Date, said: Int)?
    @ObservationIgnored private var saidFuel = -Double.infinity
    @ObservationIgnored private var saidService = false
    @ObservationIgnored private var base = "https://api.open-meteo.com"

    init(settings: Settings, nav: NavModel) {
        self.settings = settings; self.nav = nav
        #if DEBUG
        if let fake = ProcessInfo.processInfo.environment["WEATHER_BASE"] { base = fake }
        #endif
    }

    /// Runs while the app is on screen.
    func watch() async {
        while !Task.isCancelled {
            await findHabit()
            if now == nil, !nav.walking, let next = await nextTip() { show(next) }
            try? await Task.sleep(for: .seconds(nav.location == nil ? 3 : 20))
        }
    }

    private func show(_ tip: Tip) {
        now = tip
        if nav.isDriving || (nav.speed ?? 0) > 10 { nav.announce("\(tip.title). \(tip.detail)", language: "en-US") }
        hide?.cancel()
        hide = Task { try? await Task.sleep(for: .seconds(20)); if !Task.isCancelled { now = nil } }
    }
    func close() { hide?.cancel(); now = nil }

    private func nextTip() async -> Tip? {
        // Nothing may talk into a turn.
        if nav.isTurnNear(at: .now) { return nil }
        if let tip = await rain() { return tip }
        return rest() ?? fuel() ?? service()
    }

    private func rain() async -> Tip? {
        guard settings.rainAhead, nav.isDriving, let trip = nav.phase.place else { return nil }
        guard rainTrip != trip || Date.now.timeIntervalSince(askedRain) > 600 else { return nil }
        let spots = nav.rainSpots()
        guard spots.count > 1 else { return nil }
        rainTrip = trip; askedRain = .now
        guard let (data, response) = try? await URLSession.shared.data(for: URLRequest(url: RouteRain.link(base, spots), timeoutInterval: 15)), (response as? HTTPURLResponse)?.statusCode == 200,
              let rain = RouteRain.read(data, spots: spots, at: .now) else { return nil }
        // Once for rain, and once more when it turns into heavy rain.
        if let said = saidRain, said.trip == trip, said.heavy || !rain.heavy { return nil }
        let place = spots[rain.spot].place, mark = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: place.latitude, longitude: place.longitude), preferredLocale: Locale(identifier: "id_ID")).first
        guard nav.isDriving, nav.phase.place == trip else { return nil }
        saidRain = (trip, rain.heavy)
        return Tip(symbol: rain.heavy ? "cloud.heavyrain.fill" : "cloud.rain.fill", title: rain.words(near: mark?.subLocality ?? mark?.locality), detail: "\(rain.chance)% likely, says Open-Meteo")
    }

    private func rest() -> Tip? {
        guard settings.breaks, let trip = nav.runningTrip else { return nil }
        let count = Self.breaksDue(after: trip.seconds)
        if breaks?.trip != trip.start { breaks = (trip.start, 0) }
        guard count > breaks!.said else { return nil }
        breaks!.said = count
        return Tip(symbol: "cup.and.saucer.fill", title: "Time for a break", detail: "\(Format.duration(trip.seconds)) on the road", act: .stop("Rest area"))
    }
    /// After two hours, then every hour.
    nonisolated static func breaksDue(after seconds: Double) -> Int { seconds < 7200 ? 0 : 1 + Int((seconds - 7200) / 3600) }

    private func fuel() -> Tip? {
        guard settings.fuelEvery > 0, let since = settings.fuelSince else { return nil }
        let km = settings.kilometres(since: since)
        guard km >= Double(settings.fuelEvery), km - saidFuel >= 30 else { return nil }
        saidFuel = km
        return Tip(symbol: "fuelpump.fill", title: "Time to fill up", detail: "\(Int(km)) km since the last time", act: .stop("Fuel"))
    }
    private func service() -> Tip? {
        guard !saidService, settings.serviceEvery > 0, let since = settings.serviceSince else { return nil }
        let km = settings.kilometres(since: since)
        guard km >= Double(settings.serviceEvery) else { return nil }
        saidService = true
        return Tip(symbol: "wrench.and.screwdriver.fill", title: "Time for a service", detail: "\(Int(km)) km since the last one", act: .serviced)
    }

    private func findHabit() async {
        guard settings.usualTrips, nav.phase == .idle, let here = nav.location, (nav.speed ?? 0) < 15 else { if habit != nil { habit = nil }; return }
        let known = [settings.home, settings.work].compactMap { $0 } + settings.favorites + settings.recents
        var new = Habit.guess(settings.trips, at: .now, from: here.coordinate, known: known)
        if let old = habit, let next = new, RouteTracker.metres(old.place.coordinate, next.place.coordinate) < 300 { return }
        // A drive without a route ends somewhere without a name.
        if let place = new?.place, place.name.isEmpty {
            let mark = try? await CLGeocoder().reverseGeocodeLocation(CLLocation(latitude: place.latitude, longitude: place.longitude), preferredLocale: Locale(identifier: "id_ID")).first
            new?.place.name = mark?.thoroughfare ?? mark?.subLocality ?? "Usual place"
        }
        if habit != new { habit = new }
    }
}

struct TipBox: View {
    let tip: Tips.Tip
    let floating: Bool
    @Environment(Tips.self) private var tips
    @Environment(Settings.self) private var settings
    @Environment(NavModel.self) private var nav
    @Environment(\.openSearch) private var openSearch
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: tip.symbol).font(.system(size: 22)).foregroundStyle(.white).frame(width: 44, height: 44).background(.blue, in: .rect(cornerRadius: 11))
            VStack(alignment: .leading, spacing: 2) {
                Text(tip.title).font(.system(size: 17, weight: .semibold)).lineLimit(2).minimumScaleFactor(0.8)
                Text(tip.detail).font(.system(size: 14, weight: .medium)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            switch tip.act {
            case .stop(let name): BigButton("Find", .blue) { tips.close(); openSearch(SearchGoal(use: nav.isDriving ? .stop : .go, kind: PlaceSearch.named(name))) }
            case .serviced: BigButton("Done", .blue) { settings.serviceSince = .now; tips.close() }
            case nil: EmptyView()
            }
            RoundButton("Close the hint", "xmark") { tips.close() }
        }
        .padding(10).panel(floating: floating).accessibilityIdentifier("tip")
    }
}

/// Beside the search on the dashboard, like the button for the next appointment.
struct HabitButton: View {
    let habit: Habit
    @Environment(NavModel.self) private var nav
    var body: some View {
        Button { nav.choose(habit.place) } label: {
            VStack(alignment: .leading, spacing: 0) {
                Text(habit.place.name).font(.system(size: 18, weight: .bold))
                Text("Usually at \(habit.clock)").font(.system(size: 14, weight: .medium)).monospacedDigit().opacity(0.85)
            }
            .lineLimit(1).foregroundStyle(.white).padding(.horizontal, 16).frame(maxWidth: .infinity, minHeight: 50, alignment: .leading).background(.blue, in: .capsule)
        }
        .buttonStyle(Press()).accessibilityElement(children: .combine).accessibilityIdentifier("habit")
    }
}

extension EnvironmentValues { @Entry var openSearch: (SearchGoal) -> Void = { _ in } }
