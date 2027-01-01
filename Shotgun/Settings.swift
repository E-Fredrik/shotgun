import Foundation
import Security

struct Caller: Codable, Hashable, Identifiable {
    var name: String
    var number: String
    var id: String { name + number }
    var url: URL? { URL(string: "tel:" + number.filter { ("0"..."9").contains($0) || "+*#".contains($0) }.replacingOccurrences(of: "#", with: "%23")) }
}

@Observable final class Settings {
    var driverOnRight: Bool { didSet { save(driverOnRight, "driverOnRight") } }
    var avoidTolls: Bool { didSet { save(avoidTolls, "avoidTolls") } }
    var traffic: Bool { didSet { save(traffic, "traffic") } }
    /// The speed badge turns red above this. 0 is off.
    var speedLimit: Int { didSet { save(speedLimit, "speedLimit") } }
    /// The name of the car's Bluetooth.
    var carName: String? { didSet { save(carName, "carName") } }
    /// Bluetooth that is not the car, so it is not learned again.
    var notCar: String? { didSet { save(notCar, "notCar") } }
    /// Google's live map instead of Apple's.
    var googleMap: Bool { didSet { save(googleMap, "googleMap") } }
    var muted: Bool { didSet { save(muted, "muted") } }
    var spotifyClientID: String { didSet { save(spotifyClientID, "spotifyClientID") } }
    // The count belongs to the key, so another key starts at zero.
    var trafficKey: String { didSet { Keychain.set(trafficKey, "trafficKey"); if trafficKey != oldValue { tomtomAsks = MonthCount() } } }
    /// Takes over when TomTom refuses the first one.
    var trafficKey2: String { didSet { Keychain.set(trafficKey2, "trafficKey2"); if trafficKey2 != oldValue { tomtomAsks2 = MonthCount() } } }
    var hereKey: String { didSet { Keychain.set(hereKey, "hereKey") } }
    var googleKey: String { didSet { Keychain.set(googleKey, "googleKey") } }
    var roadNews: Bool { didSet { save(roadNews, "roadNews") } }
    /// News already shown once.
    var seenNews: [String] { didSet { save(seenNews, "seenNews") } }
    var tomtomAsks: MonthCount { didSet { save(tomtomAsks, "tomtomAsks") } }
    var tomtomAsks2: MonthCount { didSet { save(tomtomAsks2, "tomtomAsks2") } }
    var hereAsks: MonthCount { didSet { save(hereAsks, "hereAsks") } }
    var googleTrips: MonthCount { didSet { save(googleTrips, "googleTrips") } }
    var home: Place? { didSet { save(home, "home") } }
    var work: Place? { didSet { save(work, "work") } }
    /// Every drive, newest first.
    var trips: [Trip] { didSet { save(trips, "trips") } }
    var kmPerLitre: Int { didSet { save(kmPerLitre, "kmPerLitre") } }
    var fuelPrice: Int { didSet { save(fuelPrice, "fuelPrice") } }
    /// Kilometres between two times at the pump, 0 is off.
    var fuelEvery: Int { didSet { save(fuelEvery, "fuelEvery") } }
    var fuelSince: Date? { didSet { save(fuelSince, "fuelSince") } }
    var serviceEvery: Int { didSet { save(serviceEvery, "serviceEvery") } }
    var serviceSince: Date? { didSet { save(serviceSince, "serviceSince") } }
    var rainAhead: Bool { didSet { save(rainAhead, "rainAhead") } }
    var breaks: Bool { didSet { save(breaks, "breaks") } }
    var usualTrips: Bool { didSet { save(usualTrips, "usualTrips") } }
    var radar: Bool { didSet { save(radar, "radar") } }
    /// Friends see where this car is. Off until the driver says so. dropCar: switched off, but the server was not told yet.
    var shareCar: Bool { didSet { save(shareCar, "shareCar") } }
    var dropCar: Bool { didSet { save(dropCar, "dropCar") } }
    var carShape: LiveCar.Shape { didSet { save(carShape.rawValue, "carShape") } }
    var carTint: LiveCar.Tint { didSet { save(carTint.rawValue, "carTint") } }
    var crashCheck: Bool { didSet { save(crashCheck, "crashCheck") } }
    /// The camera of the dashcam.
    var lens: Lens { didSet { save(lens, "lens") } }
    var dashcamAlone: Bool { didSet { save(dashcamAlone, "dashcamAlone") } }
    var dashcamMinutes: Int { didSet { save(dashcamMinutes, "dashcamMinutes") } }
    /// Read the calendar and say when to leave.
    var tellLeave: Bool { didSet { save(tellLeave, "tellLeave") } }
    /// Where the car was left.
    var car: Place? { didSet { save(car, "car") } }
    var favorites: [Place] { didSet { save(favorites, "favorites") } }
    var recents: [Place] { didSet { save(recents, "recents") } }
    /// Names of everything in the sidebar, in order. Maps, Music and Phone can go too.
    var sidebar: [String] { didSet { save(sidebar, "dock") } }
    var callers: [Caller] { didSet { save(callers, "callers") } }
    /// Spotify's own mixes, which no list of Spotify's Web API names.
    var madeForYou: [Shelf] { didSet { save(madeForYou, "madeForYou") } }
    /// Mixes the driver took away, so they are not found again.
    var madeHidden: [String] { didSet { save(madeHidden, "madeHidden") } }

    @ObservationIgnored private let store = UserDefaults.standard

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-reset") {
            store.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
            Keychain.set("", "spotifyRefresh"); Keychain.set("", "trafficKey"); Keychain.set("", "trafficKey2"); Keychain.set("", "hereKey"); Keychain.set("", "googleKey")
        }
        #endif
        func load<T: Decodable>(_ key: String) -> T? {
            UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }
        driverOnRight = load("driverOnRight") ?? true
        avoidTolls = load("avoidTolls") ?? false
        traffic = load("traffic") ?? true
        muted = load("muted") ?? false
        googleMap = load("googleMap") ?? false
        speedLimit = load("speedLimit") ?? 0
        carName = load("carName")
        notCar = load("notCar")
        spotifyClientID = load("spotifyClientID") ?? ""
        trafficKey = Keychain.get("trafficKey") ?? ""
        trafficKey2 = Keychain.get("trafficKey2") ?? ""
        hereKey = Keychain.get("hereKey") ?? ""
        googleKey = Keychain.get("googleKey") ?? ""
        roadNews = load("roadNews") ?? true
        seenNews = load("seenNews") ?? []
        tomtomAsks = load("tomtomAsks") ?? MonthCount()
        tomtomAsks2 = load("tomtomAsks2") ?? MonthCount()
        hereAsks = load("hereAsks") ?? MonthCount()
        googleTrips = load("googleTrips") ?? MonthCount()
        home = load("home"); work = load("work")
        car = load("car")
        trips = load("trips") ?? []
        kmPerLitre = load("kmPerLitre") ?? 12
        // Pertalite, December 2026.
        fuelPrice = load("fuelPrice") ?? 10_000
        tellLeave = load("tellLeave") ?? false
        fuelEvery = load("fuelEvery") ?? 0
        fuelSince = load("fuelSince")
        serviceEvery = load("serviceEvery") ?? 0
        serviceSince = load("serviceSince")
        rainAhead = load("rainAhead") ?? true
        breaks = load("breaks") ?? true
        usualTrips = load("usualTrips") ?? true
        radar = load("radar") ?? true
        shareCar = load("shareCar") ?? false; dropCar = load("dropCar") ?? false
        carShape = load("carShape").flatMap(LiveCar.Shape.init) ?? .hatch; carTint = load("carTint").flatMap(LiveCar.Tint.init) ?? .blue
        crashCheck = load("crashCheck") ?? true
        lens = load("lens") ?? .normal
        dashcamAlone = load("dashcamAlone") ?? false
        dashcamMinutes = load("dashcamMinutes") ?? 15
        recents = load("recents") ?? []
        favorites = load("favorites") ?? []
        callers = load("callers") ?? []
        madeForYou = load("madeForYou") ?? []
        madeHidden = load("madeHidden") ?? []
        // Before, only the apps below Maps, Music and Phone were kept.
        sidebar = load("dock") ?? ["Maps", "Music", "Phone"] + (load("sidebar") ?? [])
    }

    func isFavorite(_ place: Place) -> Bool { favorites.contains { $0.id == place.id } }
    func toggleFavorite(_ place: Place) {
        if isFavorite(place) { favorites.removeAll { $0.id == place.id } } else { favorites.insert(place, at: 0) }
    }

    func remember(_ place: Place) {
        recents = Array(([place] + recents.filter { $0.id != place.id }).prefix(12))
    }

    func kilometres(since date: Date) -> Double { trips.filter { $0.start >= date }.reduce(0) { $0 + $1.metres } / 1000 }
    /// The running trip replaces what was kept of it before.
    func keep(_ trip: Trip) {
        // Rolling around a car park is no trip.
        guard trip.metres >= 300 else { return }
        if let at = trips.firstIndex(where: { $0.id == trip.id }) { if trips[at] != trip { trips[at] = trip } } else {
            var all = Array(([trip] + trips).prefix(1000))
            // Everything is written again every 15 s, so old ways would cost too much.
            if all.count > 30 { all[30].path = [] }
            trips = all
        }
    }

    private func save<T: Encodable>(_ value: T, _ key: String) { store.set(try? JSONEncoder().encode(value), forKey: key) }
}

enum Keychain {
    private static func query(_ key: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "shotgun", kSecAttrAccount: key]
    }
    static func get(_ key: String) -> String? {
        var out: AnyObject?
        SecItemCopyMatching(query(key).merging([kSecReturnData: true]) { $1 } as CFDictionary, &out)
        return (out as? Data).flatMap { String(data: $0, encoding: .utf8) }
    }
    /// An empty value removes the entry.
    static func set(_ value: String, _ key: String) {
        SecItemDelete(query(key) as CFDictionary)
        guard !value.isEmpty else { return }
        SecItemAdd(query(key).merging([kSecValueData: Data(value.utf8), kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]) { $1 } as CFDictionary, nil)
    }
}
