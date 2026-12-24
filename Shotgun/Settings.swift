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
    var muted: Bool { didSet { save(muted, "muted") } }
    var spotifyClientID: String { didSet { save(spotifyClientID, "spotifyClientID") } }
    var trafficKey: String { didSet { Keychain.set(trafficKey, "trafficKey") } }
    var home: Place? { didSet { save(home, "home") } }
    var work: Place? { didSet { save(work, "work") } }
    /// Where the car was left.
    var car: Place? { didSet { save(car, "car") } }
    var favorites: [Place] { didSet { save(favorites, "favorites") } }
    var recents: [Place] { didSet { save(recents, "recents") } }
    /// Names of the apps the driver put into the sidebar, in order.
    var sidebar: [String] { didSet { save(sidebar, "sidebar") } }
    var callers: [Caller] { didSet { save(callers, "callers") } }

    @ObservationIgnored private let store = UserDefaults.standard

    init() {
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-reset") {
            store.removePersistentDomain(forName: Bundle.main.bundleIdentifier!)
            Keychain.set("", "spotifyRefresh"); Keychain.set("", "trafficKey")
        }
        #endif
        func load<T: Decodable>(_ key: String) -> T? {
            UserDefaults.standard.data(forKey: key).flatMap { try? JSONDecoder().decode(T.self, from: $0) }
        }
        driverOnRight = load("driverOnRight") ?? true
        avoidTolls = load("avoidTolls") ?? false
        traffic = load("traffic") ?? true
        muted = load("muted") ?? false
        speedLimit = load("speedLimit") ?? 0
        carName = load("carName")
        spotifyClientID = load("spotifyClientID") ?? ""
        trafficKey = Keychain.get("trafficKey") ?? ""
        home = load("home"); work = load("work")
        car = load("car")
        recents = load("recents") ?? []
        favorites = load("favorites") ?? []
        callers = load("callers") ?? []
        sidebar = load("sidebar") ?? []
    }

    func isFavorite(_ place: Place) -> Bool { favorites.contains { $0.id == place.id } }
    func toggleFavorite(_ place: Place) {
        if isFavorite(place) { favorites.removeAll { $0.id == place.id } } else { favorites.insert(place, at: 0) }
    }

    func remember(_ place: Place) {
        recents = Array(([place] + recents.filter { $0.id != place.id }).prefix(12))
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
